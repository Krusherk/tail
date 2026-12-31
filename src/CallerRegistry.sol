// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "./interfaces/IERC20.sol";
import {SafeTransfer} from "./libraries/SafeTransfer.sol";
import {MlDsa} from "./libraries/MlDsa.sol";

/// @title CallerRegistry
/// @notice Callers register an ML-DSA-65 public key hash and lock a USDT bond.
/// A caller with bond below `minBond` cannot take followers.
///
/// Bond design (kept simple):
/// - Bond is one USDT balance per caller, shared by that caller's followers.
/// - When a follower stops following or settles, the vault computes
///   loss = max(0, costBasis - navUsdt).
/// - Losses are recorded when a follower settles or unfollows.
/// - When the caller has no followers left, the bond is split pro rata by recorded loss.
/// - Bond cannot be withdrawn while followerCount > 0.
contract CallerRegistry {
    using SafeTransfer for IERC20;

    struct Caller {
        bytes32 pkHash;
        uint128 bond;
        uint64 followerCount;
        bool registered;
    }

    IERC20 public immutable usdt;
    address public factory;
    address public immutable deployer;
    uint256 public immutable minBond;

    mapping(address => Caller) public callers;
    mapping(address => uint256) public totalRecordedLoss;
    mapping(address => mapping(address => uint256)) public recordedLoss;
    mapping(address => mapping(address => uint256)) public claimable;
    mapping(address => address[]) private _claimants;

    event CallerRegistered(address indexed caller, bytes32 pkHash, uint256 bond);
    event BondDeposited(address indexed caller, uint256 amount, uint256 bond);
    event BondWithdrawn(address indexed caller, uint256 amount, uint256 bond);
    event LossCovered(address indexed caller, address indexed follower, uint256 paid, uint256 remainingBond);

    error NotFactory();
    error FactoryAlreadySet();
    error NotDeployer();
    error AlreadyRegistered();
    error NotRegistered();
    error BondTooSmall();
    error HasFollowers();
    error ZeroAmount();

    constructor(address usdt_, uint256 minBond_) {
        usdt = IERC20(usdt_);
        deployer = msg.sender;
        minBond = minBond_;
    }

    function setFactory(address factory_) external {
        if (msg.sender != deployer) revert NotDeployer();
        if (factory != address(0)) revert FactoryAlreadySet();
        factory = factory_;
    }

    function register(bytes calldata publicKey, uint256 bondAmount) external {
        Caller storage c = callers[msg.sender];
        if (c.registered) revert AlreadyRegistered();
        if (bondAmount < minBond) revert BondTooSmall();

        c.registered = true;
        c.pkHash = MlDsa.hashPublicKey(publicKey);
        usdt.safeTransferFrom(msg.sender, address(this), bondAmount);
        c.bond = uint128(bondAmount);

        emit CallerRegistered(msg.sender, c.pkHash, bondAmount);
    }

    function depositBond(uint256 amount) external {
        if (amount == 0) revert ZeroAmount();
        Caller storage c = callers[msg.sender];
        if (!c.registered) revert NotRegistered();
        usdt.safeTransferFrom(msg.sender, address(this), amount);
        uint256 next = uint256(c.bond) + amount;
        c.bond = uint128(next);
        emit BondDeposited(msg.sender, amount, next);
    }

    function withdrawBond(uint256 amount) external {
        Caller storage c = callers[msg.sender];
        if (!c.registered) revert NotRegistered();
        if (c.followerCount != 0) revert HasFollowers();
        if (amount == 0 || amount > c.bond) revert ZeroAmount();
        c.bond -= uint128(amount);
        usdt.safeTransfer(msg.sender, amount);
        emit BondWithdrawn(msg.sender, amount, c.bond);
    }

    function canAcceptFollowers(address caller) external view returns (bool) {
        Caller storage c = callers[caller];
        return c.registered && c.bond >= minBond;
    }

    function publicKeyHash(address caller) external view returns (bytes32) {
        return callers[caller].pkHash;
    }

    function incrementFollowers(address caller) external {
        if (msg.sender != factory) revert NotFactory();
        Caller storage c = callers[caller];
        if (!c.registered || c.bond < minBond) revert BondTooSmall();
        c.followerCount += 1;
    }

    function decrementFollowers(address caller) external {
        if (msg.sender != factory) revert NotFactory();
        Caller storage c = callers[caller];
        if (c.followerCount > 0) c.followerCount -= 1;
    }

    /// @notice Record a follower loss. Payment waits until the bond round is distributed.
    function coverLoss(address caller, address follower, uint256 loss) external returns (uint256 paid) {
        if (!_isVault(msg.sender)) revert NotFactory();
        if (loss == 0) return 0;
        if (recordedLoss[caller][follower] == 0) _claimants[caller].push(follower);
        recordedLoss[caller][follower] += loss;
        totalRecordedLoss[caller] += loss;
        return 0;
    }

    /// @notice Split the remaining bond across recorded losses. Callable when no followers remain.
    function distribute(address caller) public returns (uint256 paidTotal) {
        Caller storage c = callers[caller];
        if (c.followerCount != 0) return 0;
        uint256 totalLoss = totalRecordedLoss[caller];
        uint256 bond = c.bond;
        if (totalLoss == 0 || bond == 0) {
            _clearRound(caller);
            return 0;
        }
        uint256 payout = bond < totalLoss ? bond : totalLoss;
        address[] storage list = _claimants[caller];
        uint256 n = list.length;
        uint256 assigned;
        for (uint256 i = 0; i < n; i++) {
            address follower = list[i];
            uint256 loss = recordedLoss[caller][follower];
            uint256 share = i + 1 == n ? payout - assigned : (payout * loss) / totalLoss;
            assigned += share;
            claimable[caller][follower] += share;
            paidTotal += share;
        }
        c.bond = uint128(bond - paidTotal);
        _clearRound(caller);
    }

    /// @notice Pull a distributed bond share. Anyone can claim for a follower; funds go to the follower.
    function claimLoss(address caller, address follower) public returns (uint256 paid) {
        paid = claimable[caller][follower];
        if (paid == 0) return 0;
        claimable[caller][follower] = 0;
        usdt.safeTransfer(follower, paid);
        emit LossCovered(caller, follower, paid, callers[caller].bond);
    }

    function _clearRound(address caller) private {
        address[] storage list = _claimants[caller];
        for (uint256 i = 0; i < list.length; i++) {
            recordedLoss[caller][list[i]] = 0;
        }
        delete _claimants[caller];
        totalRecordedLoss[caller] = 0;
    }

    mapping(address => bool) public isVault;

    function setVault(address vault) external {
        if (msg.sender != factory) revert NotFactory();
        isVault[vault] = true;
    }

    function _isVault(address account) private view returns (bool) {
        return isVault[account];
    }
}
