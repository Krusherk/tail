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
/// - The registry pays min(loss, remainingBond) to the follower, first come first served.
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

    /// @notice Pay a follower's realized loss from the caller bond. First come, first served.
    function coverLoss(address caller, address follower, uint256 loss) external returns (uint256 paid) {
        // Vaults are clones created by the factory; only a registered vault may request cover.
        if (!_isVault(msg.sender)) revert NotFactory();
        if (loss == 0) return 0;
        Caller storage c = callers[caller];
        uint256 bond = c.bond;
        paid = loss > bond ? bond : loss;
        if (paid == 0) return 0;
        c.bond = uint128(bond - paid);
        usdt.safeTransfer(follower, paid);
        emit LossCovered(caller, follower, paid, c.bond);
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
