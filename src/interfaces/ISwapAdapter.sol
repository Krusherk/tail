// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice DEX adapter used by follower vaults. SwapRouter details stay behind this interface.
interface ISwapAdapter {
    function quoteToken() external view returns (address);

    /// @notice Best available pool liquidity for `token` versus the quote token or WOKB.
    function liquidity(address token) external view returns (uint128);

    /// @notice Spot/quoter output for an exact-in swap. Returns 0 if no route.
    function quote(address tokenIn, address tokenOut, uint256 amountIn) external returns (uint256 amountOut, uint24 fee);

    /// @notice Swap exact `amountIn` and send output to `recipient`. Enforces `minOut`.
    function swap(address tokenIn, address tokenOut, uint256 amountIn, uint256 minOut, address recipient)
        external
        returns (uint256 amountOut);
}
