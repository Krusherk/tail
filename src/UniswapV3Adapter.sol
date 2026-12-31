// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISwapAdapter} from "./interfaces/ISwapAdapter.sol";
import {IERC20} from "./interfaces/IERC20.sol";
import {SafeTransfer} from "./libraries/SafeTransfer.sol";

interface IUniswapV3Factory {
    function getPool(address tokenA, address tokenB, uint24 fee) external view returns (address pool);
}

interface IUniswapV3Pool {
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

    function exactInputSingle(ExactInputSingleParams calldata params) external payable returns (uint256 amountOut);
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
}

/// @notice Uniswap v3 adapter for X Layer. Picks the deepest standard fee-tier pool.
contract UniswapV3Adapter is ISwapAdapter {
    using SafeTransfer for IERC20;

    address public immutable override quoteToken;
    address public immutable wokb;
    IUniswapV3Factory public immutable factory;
    ISwapRouter02 public immutable router;
    IQuoterV2 public immutable quoter;

    uint24[4] private _fees = [uint24(100), uint24(500), uint24(3000), uint24(10000)];

    error NoRoute();
    error SwapFailed();

    constructor(address quoteToken_, address wokb_, address factory_, address router_, address quoter_) {
        quoteToken = quoteToken_;
        wokb = wokb_;
        factory = IUniswapV3Factory(factory_);
        router = ISwapRouter02(router_);
        quoter = IQuoterV2(quoter_);
    }

    function liquidity(address token) public view override returns (uint128 best) {
        if (token == quoteToken) return type(uint128).max;
        best = _bestLiquidity(token, quoteToken);
        uint128 viaWokb = _bestLiquidity(token, wokb);
        if (viaWokb > best) best = viaWokb;
    }

    function quote(address tokenIn, address tokenOut, uint256 amountIn)
        public
        override
        returns (uint256 amountOut, uint24 fee)
    {
        if (amountIn == 0 || tokenIn == tokenOut) return (0, 0);
        (fee, amountOut) = _bestQuote(tokenIn, tokenOut, amountIn);
    }

    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 minOut, address recipient)
        external
        override
        returns (uint256 amountOut)
    {
        (uint24 fee, uint256 quoted) = _bestQuote(tokenIn, tokenOut, amountIn);
        if (fee == 0 || quoted == 0) revert NoRoute();

        IERC20(tokenIn).safeTransferFrom(msg.sender, address(this), amountIn);
        IERC20(tokenIn).forceApprove(address(router), amountIn);

        amountOut = router.exactInputSingle(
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
        if (amountOut < minOut) revert SwapFailed();
    }

    function _bestLiquidity(address a, address b) private view returns (uint128 best) {
        if (a == b) return 0;
        for (uint256 i = 0; i < 4; i++) {
            address pool = factory.getPool(a, b, _fees[i]);
            if (pool == address(0)) continue;
            uint128 liq = IUniswapV3Pool(pool).liquidity();
            if (liq > best) best = liq;
        }
    }

    function _bestQuote(address tokenIn, address tokenOut, uint256 amountIn)
        private
        returns (uint24 bestFee, uint256 bestOut)
    {
        for (uint256 i = 0; i < 4; i++) {
            uint24 fee = _fees[i];
            address pool = factory.getPool(tokenIn, tokenOut, fee);
            if (pool == address(0) || IUniswapV3Pool(pool).liquidity() == 0) continue;
            try quoter.quoteExactInputSingle(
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
}
