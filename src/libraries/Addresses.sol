// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice X Layer mainnet addresses verified with eth_getCode / eth_call on 2026-12-31.
library Addresses {
    uint256 internal constant CHAIN_ID = 196;

    /// @dev USD₮0. OKLink labels this token USDT. This is the liquid dollar on X Layer.
    /// Bridged USDT (0x1E4a5963aBFD975d8c9021ce480b42188849D41d) has negligible Uniswap v3 depth.
    address internal constant USDT = 0x779Ded0c9e1022225f8E0630b35a9b54bE713736;

    address internal constant WOKB = 0xe538905cf8410324e03A5A23C1c177a474D59b2b;

    address internal constant UNI_V3_FACTORY = 0x4B2ab38DBF28D31D467aA8993f6c2585981D6804;
    address internal constant UNI_SWAP_ROUTER_02 = 0x4f0C28f5926AFDA16bf2506D5D9e57Ea190f9bcA;
    address internal constant UNI_QUOTER_V2 = 0xD1b797D92d87B688193A2B976eFc8D577D204343;

    address internal constant ML_DSA_65 = 0x786C617965720000000000000000000000000100;
}
