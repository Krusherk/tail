// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "./interfaces/IERC20.sol";
import {ISwapAdapter} from "./interfaces/ISwapAdapter.sol";
import {SafeTransfer} from "./libraries/SafeTransfer.sol";
import {MlDsa} from "./libraries/MlDsa.sol";
import {CallerRegistry} from "./CallerRegistry.sol";
import {TailFactory} from "./TailFactory.sol";

struct TradeSignal {
    address caller;
    uint256 nonce;
    address tokenIn;
    address tokenOut;
    uint16 sizeBps;
    uint64 deadline;
    uint256 chainId;
}

/// @title TailVault
/// @notice One vault per follower. Holds that follower's USDT and copied positions.
/// Anyone may submit a caller-signed signal; funds move only after ML-DSA-65 verification.
contract TailVault {
    using SafeTransfer for IERC20;

    uint16 public constant MAX_TRADE_BPS = 1000; // 10%
    uint16 public constant MAX_SLIPPAGE_BPS = 300; // 3%
    uint16 public constant CALLER_FEE_BPS = 1000; // 10% of profit
    uint16 public constant PROTOCOL_FEE_BPS = 200; // 2% of profit
    uint16 public constant BPS = 10_000;

    bytes32 public constant SIGNAL_TYPEHASH = keccak256(
        "TailTradeSignal(address caller,uint256 nonce,address tokenIn,address tokenOut,uint16 sizeBps,uint64 deadline,uint256 chainId)"
    );

    address public factory;
    address public follower;
    address public caller;
    IERC20 public usdt;
    ISwapAdapter public adapter;
    CallerRegistry public registry;
    address public treasury;

    uint16 public maxLossBps;
    uint128 public minLiquidity;

    uint256 public costBasis;
    uint256 public highWaterMark;
    uint256 public lastNonce;
    bool public copying;
    bool public initialized;

    address[] public heldTokens;
    mapping(address => bool) public isHeld;

    uint256 private _locked;

    event Initialized(address indexed follower, address indexed caller);
    event Deposited(uint256 amount, uint256 costBasis, uint256 highWaterMark);
    event Withdrawn(uint256 amount, uint256 feeCaller, uint256 feeProtocol);
    event Copied(uint256 indexed nonce, address tokenIn, address tokenOut, uint256 amountIn, uint256 amountOut);
    event Skipped(uint256 indexed nonce, bytes32 reason);
    event LossLimitHit(uint256 nav, uint256 floor);
    event Settled(uint256 nav, uint256 lossPaid, uint256 feeCaller, uint256 feeProtocol);
    event Unfollowed(uint256 paidToFollower, uint256 lossPaid, uint256 feeCaller, uint256 feeProtocol);

    error AlreadyInitialized();
    error NotFollower();
    error NotFactory();
    error NotCopying();
    error BadSignal();
    error Expired();
    error BadNonce();
    error Replay();
    error TradeTooLarge();
    error Slippage();
    error Reentered();
    error ZeroAmount();
    error InsufficientUsdt();

    modifier nonReentrant() {
        if (_locked != 0) revert Reentered();
        _locked = 1;
        _;
        _locked = 0;
    }

    modifier onlyFollower() {
        if (msg.sender != follower) revert NotFollower();
        _;
    }

    function initialize(
        address factory_,
        address follower_,
        address caller_,
        address usdt_,
        address adapter_,
        address registry_,
        address treasury_,
        uint16 maxLossBps_,
        uint128 minLiquidity_
    ) external {
        if (initialized) revert AlreadyInitialized();
        initialized = true;
        factory = factory_;
        follower = follower_;
        caller = caller_;
        usdt = IERC20(usdt_);
        adapter = ISwapAdapter(adapter_);
        registry = CallerRegistry(registry_);
        treasury = treasury_;
        maxLossBps = maxLossBps_ == 0 ? 2000 : maxLossBps_;
        minLiquidity = minLiquidity_;
        copying = true;
        emit Initialized(follower_, caller_);
    }

    function deposit(uint256 amount) external onlyFollower nonReentrant {
        if (amount == 0) revert ZeroAmount();
        usdt.safeTransferFrom(msg.sender, address(this), amount);
        costBasis += amount;
        highWaterMark += amount;
        emit Deposited(amount, costBasis, highWaterMark);
    }

    /// @notice Withdraw USDT at any time. Non-USDT inventory is sold first if needed.
    function withdraw(uint256 amount) external onlyFollower nonReentrant {
        if (amount == 0) revert ZeroAmount();
        _ensureUsdt(amount);
        (uint256 feeCaller, uint256 feeProtocol) = _chargeFeesOnWithdraw(amount);
        uint256 available = usdt.balanceOf(address(this));
        if (amount > available) revert InsufficientUsdt();
        _reduceBasis(amount);
        usdt.safeTransfer(follower, amount);
        emit Withdrawn(amount, feeCaller, feeProtocol);
    }

    function setMaxLossBps(uint16 bps) external onlyFollower {
        if (bps == 0 || bps > BPS) revert BadSignal();
        maxLossBps = bps;
    }

    function setMinLiquidity(uint128 minLiq) external onlyFollower {
        minLiquidity = minLiq;
    }

    /// @notice Permissionless copy. Relayer pays gas. Valid caller ML-DSA signature is required.
    function execute(TradeSignal calldata signal, bytes calldata publicKey, bytes calldata signature)
        external
        nonReentrant
    {
        if (!copying) revert NotCopying();
        _verifySignal(signal, publicKey, signature);

        lastNonce = signal.nonce;

        uint256 nav = navUsdt();
        uint256 floor = (costBasis * (BPS - maxLossBps)) / BPS;
        if (costBasis > 0 && nav <= floor) {
            copying = false;
            _exitToUsdt();
            emit LossLimitHit(navUsdt(), floor);
            return;
        }

        if (signal.tokenIn == signal.tokenOut) revert BadSignal();
        bool isBuy = signal.tokenIn == address(usdt);
        bool isSell = signal.tokenOut == address(usdt) && signal.tokenIn != address(usdt);
        if (signal.sizeBps == 0) revert TradeTooLarge();
        if (isBuy && signal.sizeBps > MAX_TRADE_BPS) revert TradeTooLarge();
        if (!isBuy && !isSell && signal.sizeBps > MAX_TRADE_BPS) revert TradeTooLarge();
        if (isSell && signal.sizeBps > BPS) revert TradeTooLarge();

        // Liquidity threshold applies to buys only. Sells must be able to exit.
        if (isBuy) {
            address risky = signal.tokenOut;
            if (risky != address(usdt) && adapter.liquidity(risky) < minLiquidity) {
                emit Skipped(signal.nonce, "liquidity");
                return;
            }
        }

        uint256 amountIn = _tradeAmount(signal.tokenIn, signal.sizeBps, nav, isSell);
        if (amountIn == 0) {
            emit Skipped(signal.nonce, "size");
            return;
        }

        if (isBuy) {
            uint256 tradeValue = amountIn;
            if (tradeValue > (nav * MAX_TRADE_BPS) / BPS) revert TradeTooLarge();
        }
        (uint256 quoted,) = adapter.quote(signal.tokenIn, signal.tokenOut, amountIn);
        if (quoted == 0) {
            emit Skipped(signal.nonce, "quote");
            return;
        }
        uint256 minOut = (quoted * (BPS - MAX_SLIPPAGE_BPS)) / BPS;
        if (minOut == 0) minOut = 1;

        IERC20(signal.tokenIn).forceApprove(address(adapter), amountIn);
        uint256 amountOut = adapter.swap(signal.tokenIn, signal.tokenOut, amountIn, minOut, address(this));
        if (amountOut < minOut) revert Slippage();

        _touch(signal.tokenIn);
        _touch(signal.tokenOut);
        emit Copied(signal.nonce, signal.tokenIn, signal.tokenOut, amountIn, amountOut);
    }

    /// @notice Crystallize fees, pay bond if the follower is net down, keep following.
    function settle() external onlyFollower nonReentrant {
        _exitToUsdt();
        uint256 nav = usdt.balanceOf(address(this));
        (uint256 feeCaller, uint256 feeProtocol) = _chargeFeesOnNav(nav);
        nav = usdt.balanceOf(address(this));

        uint256 lossPaid;
        if (nav < costBasis) {
            lossPaid = registry.coverLoss(caller, follower, costBasis - nav);
            nav = usdt.balanceOf(address(this));
        }
        lossPaid += registry.claimLoss(caller, follower);
        nav = usdt.balanceOf(address(this));
        costBasis = nav;
        highWaterMark = nav;
        emit Settled(nav, lossPaid, feeCaller, feeProtocol);
    }

    /// @notice Stop following, exit to USDT, take fees, claim bond cover if net down, withdraw all.
    function unfollow() external onlyFollower nonReentrant {
        _exitToUsdt();
        uint256 nav = usdt.balanceOf(address(this));
        (uint256 feeCaller, uint256 feeProtocol) = _chargeFeesOnNav(nav);
        nav = usdt.balanceOf(address(this));

        uint256 lossPaid;
        if (nav < costBasis) {
            registry.coverLoss(caller, follower, costBasis - nav);
        }

        copying = false;
        costBasis = 0;
        highWaterMark = 0;
        TailFactory(factory).onUnfollow(follower, caller);
        // Last follower exit closes the bond round and pays recorded losses pro rata.
        registry.distribute(caller);
        lossPaid = registry.claimLoss(caller, follower);
        nav = usdt.balanceOf(address(this));
        if (nav > 0) usdt.safeTransfer(follower, nav);
        emit Unfollowed(nav, lossPaid, feeCaller, feeProtocol);
    }

    function navUsdt() public returns (uint256 nav) {
        nav = usdt.balanceOf(address(this));
        uint256 n = heldTokens.length;
        for (uint256 i = 0; i < n; i++) {
            address token = heldTokens[i];
            if (token == address(usdt)) continue;
            uint256 bal = IERC20(token).balanceOf(address(this));
            if (bal == 0) continue;
            (uint256 quoted,) = adapter.quote(token, address(usdt), bal);
            nav += quoted;
        }
    }

    function signalDigest(TradeSignal calldata signal) public pure returns (bytes32) {
        return keccak256(
            abi.encode(
                SIGNAL_TYPEHASH,
                signal.caller,
                signal.nonce,
                signal.tokenIn,
                signal.tokenOut,
                signal.sizeBps,
                signal.deadline,
                signal.chainId
            )
        );
    }

    function heldTokenCount() external view returns (uint256) {
        return heldTokens.length;
    }

    function _verifySignal(TradeSignal calldata signal, bytes calldata publicKey, bytes calldata signature)
        private
        view
    {
        if (signal.caller != caller) revert BadSignal();
        if (signal.chainId != block.chainid) revert BadSignal();
        if (block.timestamp > signal.deadline) revert Expired();
        if (signal.nonce == 0 || signal.nonce <= lastNonce) revert BadNonce();
        if (MlDsa.hashPublicKey(publicKey) != registry.publicKeyHash(caller)) revert BadSignal();
        MlDsa.verify(publicKey, signature, signalDigest(signal));
    }

    function _tradeAmount(address tokenIn, uint16 sizeBps, uint256 nav, bool isSell)
        private
        returns (uint256 amountIn)
    {
        uint256 bal = IERC20(tokenIn).balanceOf(address(this));
        if (isSell) {
            // sizeBps is the share of the token balance to sell. 10000 closes the position.
            amountIn = (bal * sizeBps) / BPS;
            if (sizeBps == BPS) amountIn = bal;
            return amountIn;
        }
        uint256 targetValue = (nav * sizeBps) / BPS;
        if (tokenIn == address(usdt)) {
            amountIn = targetValue > bal ? bal : targetValue;
        } else if (bal > 0) {
            (uint256 fullValue,) = adapter.quote(tokenIn, address(usdt), bal);
            if (fullValue == 0) return 0;
            amountIn = (bal * targetValue) / fullValue;
            if (amountIn > bal) amountIn = bal;
        }
    }

    function _ensureUsdt(uint256 amount) private {
        uint256 bal = usdt.balanceOf(address(this));
        if (bal >= amount) return;
        _exitToUsdt();
    }

    function _exitToUsdt() private {
        uint256 n = heldTokens.length;
        for (uint256 i = 0; i < n; i++) {
            address token = heldTokens[i];
            if (token == address(usdt)) continue;
            uint256 bal = IERC20(token).balanceOf(address(this));
            if (bal == 0) continue;
            (uint256 quoted,) = adapter.quote(token, address(usdt), bal);
            if (quoted == 0) continue;
            uint256 minOut = (quoted * (BPS - MAX_SLIPPAGE_BPS)) / BPS;
            IERC20(token).forceApprove(address(adapter), bal);
            try adapter.swap(token, address(usdt), bal, minOut, address(this)) {} catch {}
        }
    }

    function _chargeFeesOnWithdraw(uint256 amount) private returns (uint256 feeCaller, uint256 feeProtocol) {
        uint256 nav = navUsdt();
        if (nav <= highWaterMark || nav == 0) return (0, 0);
        uint256 profit = nav - highWaterMark;
        uint256 profitPortion = (profit * amount) / nav;
        (feeCaller, feeProtocol) = _payFees(profitPortion);
        highWaterMark = navUsdt();
    }

    function _chargeFeesOnNav(uint256 nav) private returns (uint256 feeCaller, uint256 feeProtocol) {
        if (nav <= highWaterMark) {
            highWaterMark = nav;
            return (0, 0);
        }
        uint256 profit = nav - highWaterMark;
        (feeCaller, feeProtocol) = _payFees(profit);
        highWaterMark = usdt.balanceOf(address(this));
    }

    function _payFees(uint256 profitPortion) private returns (uint256 feeCaller, uint256 feeProtocol) {
        if (profitPortion == 0) return (0, 0);
        feeCaller = (profitPortion * CALLER_FEE_BPS) / BPS;
        feeProtocol = (profitPortion * PROTOCOL_FEE_BPS) / BPS;
        uint256 bal = usdt.balanceOf(address(this));
        if (feeCaller + feeProtocol > bal) {
            // Keep the vault solvent; scale fees down.
            uint256 total = feeCaller + feeProtocol;
            feeCaller = (bal * feeCaller) / total;
            feeProtocol = bal - feeCaller;
        }
        if (feeCaller > 0) usdt.safeTransfer(caller, feeCaller);
        if (feeProtocol > 0) usdt.safeTransfer(treasury, feeProtocol);
    }

    function _reduceBasis(uint256 amount) private {
        if (amount >= costBasis) costBasis = 0;
        else costBasis -= amount;
        uint256 nav = usdt.balanceOf(address(this));
        if (highWaterMark > nav) highWaterMark = nav;
    }

    function _touch(address token) private {
        if (token == address(usdt) || token == address(0)) return;
        if (!isHeld[token]) {
            isHeld[token] = true;
            heldTokens.push(token);
        }
    }
}
