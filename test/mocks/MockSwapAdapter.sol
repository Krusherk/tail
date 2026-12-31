// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ISwapAdapter} from "../../src/interfaces/ISwapAdapter.sol";
import {MockERC20} from "./MockERC20.sol";

/// @notice Deterministic adapter. Price of `token` in quote units is `price[token]` (1e18 = 1:1).
contract MockSwapAdapter is ISwapAdapter {
    address public immutable override quoteToken;
    mapping(address => uint256) public price;
    mapping(address => uint128) public poolLiquidity;
    uint256 public fillBps = 10_000; // 100% of quote; lower to simulate slippage

    constructor(address quoteToken_) {
        quoteToken = quoteToken_;
        price[quoteToken_] = 1e18;
        poolLiquidity[quoteToken_] = type(uint128).max;
    }

    function setPrice(address token, uint256 price_) external {
        price[token] = price_;
    }

    function setLiquidity(address token, uint128 liq) external {
        poolLiquidity[token] = liq;
    }

    function setFillBps(uint256 fillBps_) external {
        fillBps = fillBps_;
    }

    function liquidity(address token) external view override returns (uint128) {
        uint128 liq = poolLiquidity[token];
        return liq == 0 ? 0 : liq;
    }

    function quote(address tokenIn, address tokenOut, uint256 amountIn)
        public
        view
        override
        returns (uint256 amountOut, uint24 fee)
    {
        uint256 inPx = price[tokenIn];
        uint256 outPx = price[tokenOut];
        if (inPx == 0 || outPx == 0 || amountIn == 0) return (0, 0);
        amountOut = (amountIn * inPx) / outPx;
        fee = 3000;
    }

    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 minOut, address recipient)
        external
        override
        returns (uint256 amountOut)
    {
        (uint256 quoted,) = quote(tokenIn, tokenOut, amountIn);
        amountOut = (quoted * fillBps) / 10_000;
        require(amountOut >= minOut, "slippage");
        MockERC20(tokenIn).transferFrom(msg.sender, address(this), amountIn);
        MockERC20(tokenOut).mint(recipient, amountOut);
    }
}
