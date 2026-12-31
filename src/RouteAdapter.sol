// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISwapAdapter} from "./interfaces/ISwapAdapter.sol";
import {IERC20} from "./interfaces/IERC20.sol";
import {SafeTransfer} from "./libraries/SafeTransfer.sol";
import {Addresses} from "./libraries/Addresses.sol";

interface IV2Factory {
    function getPair(address tokenA, address tokenB) external view returns (address pair);
}

interface IV2Pair {
    function token0() external view returns (address);
    function getReserves() external view returns (uint112 reserve0, uint112 reserve1, uint32 blockTimestampLast);
    function swap(uint256 amount0Out, uint256 amount1Out, address to, bytes calldata data) external;
}

interface IV3Factory {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address pool);
}

interface IV3Pool {
    function liquidity() external view returns (uint128);
}

interface ISwapRouter02 {
    struct ExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint24 fee;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
        uint160 sqrtPriceLimitX96;
    }

    struct ExactInputParams {
        bytes path;
        address recipient;
        uint256 amountIn;
        uint256 amountOutMinimum;
    }

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
    function exactInput(ExactInputParams calldata params) external payable returns (uint256 amountOut);
}

interface IQuoterV2 {
    struct QuoteExactInputSingleParams {
        address tokenIn;
        address tokenOut;
        uint256 amountIn;
        uint24 fee;
        uint160 sqrtPriceLimitX96;
    }

    function quoteExactInputSingle(QuoteExactInputSingleParams memory params)
        external
        returns (uint256 amountOut, uint160 sqrtPriceX96After, uint32 initializedTicksCrossed, uint256 gasEstimate);

    function quoteExactInput(bytes memory path, uint256 amountIn)
        external
        returns (uint256 amountOut, uint160[] memory, uint32[] memory, uint256);
}

interface IStateView {
    function getLiquidity(bytes32 poolId) external view returns (uint128);
}

struct PoolKey {
    address currency0;
    address currency1;
    uint24 fee;
    int24 tickSpacing;
    address hooks;
}

interface IV4Quoter {
    struct QuoteExactSingleParams {
        PoolKey poolKey;
        bool zeroForOne;
        uint128 exactAmount;
        bytes hookData;
    }

    function quoteExactInputSingle(QuoteExactSingleParams memory params)
        external
        returns (uint256 amountOut, uint256 gasEstimate);
}

interface IPoolManager {
    struct SwapParams {
        bool zeroForOne;
        int256 amountSpecified;
        uint160 sqrtPriceLimitX96;
    }

    function unlock(bytes calldata data) external returns (bytes memory);
    function swap(PoolKey memory key, SwapParams memory params, bytes calldata hookData) external returns (int256);
    function sync(address currency) external;
    function settle() external payable returns (uint256);
    function take(address currency, address to, uint256 amount) external;
}

/// @notice Routes USD₮0 <-> token across Uniswap v2/v3/v4, PotatoSwap v2/v3, and DYORSwap v2.
/// Direct pools are preferred when they quote better. Otherwise the hop is USD₮0 <-> WOKB <-> token.
contract RouteAdapter is ISwapAdapter {
    using SafeTransfer for IERC20;

    uint8 internal constant KIND_V2 = 2;
    uint8 internal constant KIND_V3 = 3;
    uint8 internal constant KIND_V4 = 4;
    uint8 internal constant KIND_HOP = 5;

    address public immutable override quoteToken;
    address public immutable wokb;

    uint24[4] private _v3Fees = [uint24(100), uint24(500), uint24(3000), uint24(10000)];
    uint24[8] private _v4Fees = [
        uint24(100),
        uint24(500),
        uint24(2500),
        uint24(3000),
        uint24(10000),
        uint24(30000),
        uint24(50000),
        uint24(100000)
    ];
    int24[8] private _v4Spacings = [int24(1), int24(10), int24(50), int24(60), int24(200), int24(300), int24(500), int24(1000)];

    error NoRoute();
    error SwapFailed();
    error BadCallback();

    constructor(address quoteToken_, address wokb_) {
        quoteToken = quoteToken_;
        wokb = wokb_;
    }

    function liquidity(address token) public view override returns (uint128 best) {
        if (token == quoteToken) return type(uint128).max;
        best = _pairLiquidity(Addresses.UNI_V2_FACTORY, token, quoteToken);
        best = _max128(best, _pairLiquidity(Addresses.UNI_V2_FACTORY, token, wokb));
        best = _max128(best, _pairLiquidity(Addresses.POTATO_V2_FACTORY, token, wokb));
        best = _max128(best, _pairLiquidity(Addresses.DYOR_V2_FACTORY, token, wokb));
        best = _max128(best, _v3Liquidity(Addresses.UNI_V3_FACTORY, token, quoteToken));
        best = _max128(best, _v3Liquidity(Addresses.UNI_V3_FACTORY, token, wokb));
        best = _max128(best, _v3Liquidity(Addresses.POTATO_V3_FACTORY, token, wokb));
        best = _max128(best, _v4Liquidity(token, quoteToken));
        best = _max128(best, _v4Liquidity(token, wokb));
    }

    function quote(address tokenIn, address tokenOut, uint256 amountIn)
        public
        override
        returns (uint256 amountOut, uint24 fee)
    {
        (amountOut,,) = _best(tokenIn, tokenOut, amountIn);
        fee = amountOut == 0 ? 0 : 1;
    }

    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 minOut, address recipient)
        external
        override
        returns (uint256 amountOut)
    {
        (uint256 quoted, uint8 kind, bytes memory data) = _best(tokenIn, tokenOut, amountIn);
        if (quoted == 0) revert NoRoute();

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        uint256 beforeBal = IERC20(tokenOut).balanceOf(recipient);

        if (kind == KIND_V2) {
            _swapV2(tokenIn, tokenOut, amountIn, recipient, data);
        } else if (kind == KIND_V3) {
            _swapV3(tokenIn, amountIn, minOut, recipient, data);
        } else if (kind == KIND_V4) {
            _swapV4(tokenIn, tokenOut, amountIn, recipient, data);
        } else if (kind == KIND_HOP) {
            _swapHop(tokenIn, tokenOut, amountIn, recipient, data);
        } else {
            revert NoRoute();
        }

        amountOut = IERC20(tokenOut).balanceOf(recipient) - beforeBal;
        if (amountOut < minOut) revert SwapFailed();
    }

    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != Addresses.UNI_V4_POOL_MANAGER) revert BadCallback();
        (address tokenIn, address tokenOut, uint256 amountIn, address recipient, PoolKey memory key) =
            abi.decode(data, (address, address, uint256, address, PoolKey));

        bool zeroForOne = tokenIn == key.currency0;
        int256 delta = IPoolManager(Addresses.UNI_V4_POOL_MANAGER).swap(
            key,
            IPoolManager.SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(amountIn),
                sqrtPriceLimitX96: zeroForOne
                    ? 4295128740
                    : 1461446703485210103287273052203988822378723970341
            }),
            ""
        );

        int128 amount0;
        int128 amount1;
        assembly {
            amount0 := sar(128, delta)
            amount1 := signextend(15, delta)
        }
        int128 outDelta = zeroForOne ? amount1 : amount0;
        if (outDelta <= 0) revert SwapFailed();
        uint256 amountOut = uint256(uint128(outDelta));

        IPoolManager(Addresses.UNI_V4_POOL_MANAGER).sync(tokenIn);
        IERC20(tokenIn).safeTransfer(Addresses.UNI_V4_POOL_MANAGER, amountIn);
        IPoolManager(Addresses.UNI_V4_POOL_MANAGER).settle();
        IPoolManager(Addresses.UNI_V4_POOL_MANAGER).take(tokenOut, recipient, amountOut);
        return abi.encode(amountOut);
    }

    function _best(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 bestOut, uint8 bestKind, bytes memory bestData)
    {
        if (amountIn == 0 || tokenIn == tokenOut) return (0, 0, "");

        (bestOut, bestKind, bestData) = _bestDirect(tokenIn, tokenOut, amountIn);

        // Hop through WOKB when either side is the quote token or WOKB itself is not both ends.
        if (tokenIn != wokb && tokenOut != wokb) {
            (uint256 hopOut, bytes memory hopData) = _quoteHop(tokenIn, tokenOut, amountIn);
            if (hopOut > bestOut) {
                bestOut = hopOut;
                bestKind = KIND_HOP;
                bestData = hopData;
            }
        }
    }

    function _bestDirect(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 bestOut, uint8 bestKind, bytes memory bestData)
    {
        (uint256 v2Out, address pair) = _bestV2(tokenIn, tokenOut, amountIn);
        if (v2Out > bestOut) {
            bestOut = v2Out;
            bestKind = KIND_V2;
            bestData = abi.encode(pair);
        }

        (uint256 v3Out, address router, bytes memory path) = _bestV3(tokenIn, tokenOut, amountIn);
        if (v3Out > bestOut) {
            bestOut = v3Out;
            bestKind = KIND_V3;
            bestData = abi.encode(router, path);
        }

        (uint256 v4Out, PoolKey memory key) = _bestV4(tokenIn, tokenOut, amountIn);
        if (v4Out > bestOut) {
            bestOut = v4Out;
            bestKind = KIND_V4;
            bestData = abi.encode(key);
        }
    }

    function _quoteHop(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 amountOut, bytes memory data)
    {
        address mid = wokb;
        (uint256 midOut, uint8 kind1, bytes memory data1) = _bestDirect(tokenIn, mid, amountIn);
        if (midOut == 0) return (0, "");
        (uint256 out2, uint8 kind2, bytes memory data2) = _bestDirect(mid, tokenOut, midOut);
        if (out2 == 0) return (0, "");
        amountOut = out2;
        data = abi.encode(kind1, data1, kind2, data2);
    }

    function _bestV2(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        view
        returns (uint256 bestOut, address bestPair)
    {
        address[3] memory factories =
            [Addresses.UNI_V2_FACTORY, Addresses.POTATO_V2_FACTORY, Addresses.DYOR_V2_FACTORY];
        for (uint256 i = 0; i < factories.length; i++) {
            address pair = IV2Factory(factories[i]).getPair(tokenIn, tokenOut);
            if (pair == address(0)) continue;
            uint256 out = _v2AmountOut(pair, tokenIn, amountIn);
            if (out > bestOut) {
                bestOut = out;
                bestPair = pair;
            }
        }
    }

    function _bestV3(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 bestOut, address bestRouter, bytes memory bestPath)
    {
        (uint256 uniOut, uint24 uniFee) = _bestV3Fee(Addresses.UNI_V3_FACTORY, Addresses.UNI_QUOTER_V2, tokenIn, tokenOut, amountIn);
        if (uniOut > bestOut) {
            bestOut = uniOut;
            bestRouter = Addresses.UNI_SWAP_ROUTER_02;
            bestPath = abi.encodePacked(tokenIn, uniFee, tokenOut);
        }
        (uint256 potOut, uint24 potFee) =
            _bestV3Fee(Addresses.POTATO_V3_FACTORY, Addresses.POTATO_QUOTER_V2, tokenIn, tokenOut, amountIn);
        if (potOut > bestOut) {
            bestOut = potOut;
            bestRouter = Addresses.POTATO_SWAP_ROUTER_02;
            bestPath = abi.encodePacked(tokenIn, potFee, tokenOut);
        }
    }

    function _bestV3Fee(address factory, address quoter, address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 bestOut, uint24 bestFee)
    {
        for (uint256 i = 0; i < 4; i++) {
            uint24 fee = _v3Fees[i];
            address pool = IV3Factory(factory).getPool(tokenIn, tokenOut, fee);
            if (pool == address(0) || IV3Pool(pool).liquidity() == 0) continue;
            try IQuoterV2(quoter).quoteExactInputSingle(
                IQuoterV2.QuoteExactInputSingleParams({
                    tokenIn: tokenIn,
                    tokenOut: tokenOut,
                    amountIn: amountIn,
                    fee: fee,
                    sqrtPriceLimitX96: 0
                })
            ) returns (uint256 amountOut, uint160, uint32, uint256) {
                if (amountOut > bestOut) {
                    bestOut = amountOut;
                    bestFee = fee;
                }
            } catch {}
        }
    }

    function _bestV4(address tokenIn, address tokenOut, uint256 amountIn)
        internal
        returns (uint256 bestOut, PoolKey memory bestKey)
    {
        if (amountIn > type(uint128).max) return (0, bestKey);
        (address c0, address c1) = tokenIn < tokenOut ? (tokenIn, tokenOut) : (tokenOut, tokenIn);
        bool zeroForOne = tokenIn == c0;
        for (uint256 i = 0; i < _v4Fees.length; i++) {
            PoolKey memory key = PoolKey({
                currency0: c0,
                currency1: c1,
                fee: _v4Fees[i],
                tickSpacing: _v4Spacings[i],
                hooks: address(0)
            });
            if (IStateView(Addresses.UNI_V4_STATE_VIEW).getLiquidity(_poolId(key)) == 0) continue;
            try IV4Quoter(Addresses.UNI_V4_QUOTER).quoteExactInputSingle(
                IV4Quoter.QuoteExactSingleParams({
                    poolKey: key,
                    zeroForOne: zeroForOne,
                    exactAmount: uint128(amountIn),
                    hookData: ""
                })
            ) returns (uint256 amountOut, uint256) {
                if (amountOut > bestOut) {
                    bestOut = amountOut;
                    bestKey = key;
                }
            } catch {}
        }
    }

    function _swapV2(address tokenIn, address tokenOut, uint256 amountIn, address recipient, bytes memory data) internal {
        address pair = abi.decode(data, (address));
        IERC20(tokenIn).safeTransfer(pair, amountIn);
        uint256 amountOut = _v2AmountOut(pair, tokenIn, amountIn);
        (uint256 out0, uint256 out1) =
            IV2Pair(pair).token0() == tokenOut ? (amountOut, uint256(0)) : (uint256(0), amountOut);
        IV2Pair(pair).swap(out0, out1, recipient, "");
        tokenOut;
    }

    function _swapV3(address, uint256 amountIn, uint256 minOut, address recipient, bytes memory data) internal {
        (address router, bytes memory path) = abi.decode(data, (address, bytes));
        address tokenIn = _pathTokenIn(path);
        IERC20(tokenIn).forceApprove(router, amountIn);
        if (_pathHops(path) == 1) {
            address tokenOut = _pathTokenOut(path);
            uint24 fee = _pathFee(path);
            ISwapRouter02(router).exactInputSingle(
                ISwapRouter02.ExactInputSingleParams({
                    tokenIn: tokenIn,
                    tokenOut: tokenOut,
                    fee: fee,
                    recipient: recipient,
                    amountIn: amountIn,
                    amountOutMinimum: minOut,
                    sqrtPriceLimitX96: 0
                })
            );
        } else {
            ISwapRouter02(router).exactInput(
                ISwapRouter02.ExactInputParams({
                    path: path,
                    recipient: recipient,
                    amountIn: amountIn,
                    amountOutMinimum: minOut
                })
            );
        }
    }

    function _swapV4(address tokenIn, address tokenOut, uint256 amountIn, address recipient, bytes memory data) internal {
        PoolKey memory key = abi.decode(data, (PoolKey));
        IPoolManager(Addresses.UNI_V4_POOL_MANAGER).unlock(abi.encode(tokenIn, tokenOut, amountIn, recipient, key));
    }

    function _swapHop(address tokenIn, address tokenOut, uint256 amountIn, address recipient, bytes memory data) internal {
        (uint8 kind1, bytes memory data1, uint8 kind2, bytes memory data2) =
            abi.decode(data, (uint8, bytes, uint8, bytes));
        uint256 beforeMid = IERC20(wokb).balanceOf(address(this));
        if (kind1 == KIND_V2) _swapV2(tokenIn, wokb, amountIn, address(this), data1);
        else if (kind1 == KIND_V3) _swapV3(tokenIn, amountIn, 0, address(this), data1);
        else if (kind1 == KIND_V4) _swapV4(tokenIn, wokb, amountIn, address(this), data1);
        else revert NoRoute();
        uint256 midAmt = IERC20(wokb).balanceOf(address(this)) - beforeMid;
        if (midAmt == 0) revert SwapFailed();
        if (kind2 == KIND_V2) _swapV2(wokb, tokenOut, midAmt, recipient, data2);
        else if (kind2 == KIND_V3) _swapV3(wokb, midAmt, 0, recipient, data2);
        else if (kind2 == KIND_V4) _swapV4(wokb, tokenOut, midAmt, recipient, data2);
        else revert NoRoute();
    }

    function _v2AmountOut(address pair, address tokenIn, uint256 amountIn) internal view returns (uint256) {
        (uint112 r0, uint112 r1,) = IV2Pair(pair).getReserves();
        (uint256 reserveIn, uint256 reserveOut) =
            IV2Pair(pair).token0() == tokenIn ? (uint256(r0), uint256(r1)) : (uint256(r1), uint256(r0));
        if (reserveIn == 0 || reserveOut == 0 || amountIn == 0) return 0;
        uint256 amountInWithFee = amountIn * 997;
        return (amountInWithFee * reserveOut) / (reserveIn * 1000 + amountInWithFee);
    }

    function _pairLiquidity(address factory, address a, address b) internal view returns (uint128) {
        address pair = IV2Factory(factory).getPair(a, b);
        if (pair == address(0)) return 0;
        (uint112 r0, uint112 r1,) = IV2Pair(pair).getReserves();
        uint256 liq = uint256(r0) < uint256(r1) ? uint256(r0) : uint256(r1);
        return liq > type(uint128).max ? type(uint128).max : uint128(liq);
    }

    function _v3Liquidity(address factory, address a, address b) internal view returns (uint128 best) {
        for (uint256 i = 0; i < 4; i++) {
            address pool = IV3Factory(factory).getPool(a, b, _v3Fees[i]);
            if (pool == address(0)) continue;
            uint128 liq = IV3Pool(pool).liquidity();
            if (liq > best) best = liq;
        }
    }

    function _v4Liquidity(address a, address b) internal view returns (uint128 best) {
        (address c0, address c1) = a < b ? (a, b) : (b, a);
        for (uint256 i = 0; i < _v4Fees.length; i++) {
            PoolKey memory key = PoolKey(c0, c1, _v4Fees[i], _v4Spacings[i], address(0));
            uint128 liq = IStateView(Addresses.UNI_V4_STATE_VIEW).getLiquidity(_poolId(key));
            if (liq > best) best = liq;
        }
    }

    function _poolId(PoolKey memory key) internal pure returns (bytes32) {
        return keccak256(abi.encode(key.currency0, key.currency1, key.fee, key.tickSpacing, key.hooks));
    }

    function _max128(uint128 a, uint128 b) internal pure returns (uint128) {
        return a > b ? a : b;
    }

    function _pathHops(bytes memory path) internal pure returns (uint256) {
        return (path.length - 20) / 23;
    }

    function _pathTokenIn(bytes memory path) internal pure returns (address token) {
        assembly {
            token := shr(96, mload(add(path, 32)))
        }
    }

    function _pathTokenOut(bytes memory path) internal pure returns (address token) {
        uint256 offset = path.length - 20;
        assembly {
            token := shr(96, mload(add(add(path, 32), offset)))
        }
    }

    function _pathFee(bytes memory path) internal pure returns (uint24 fee) {
        assembly {
            fee := shr(232, mload(add(path, 52)))
        }
    }
}
