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

    address internal constant UNI_V2_FACTORY = 0xDf38F24fE153761634Be942F9d859f3DBA857E95;
    address internal constant UNI_V2_ROUTER = 0x182a927119D56008d921126764bF884221b10f59;

    address internal constant UNI_V4_POOL_MANAGER = 0x360E68faCcca8cA495c1B759Fd9EEe466db9FB32;
    address internal constant UNI_V4_STATE_VIEW = 0x76Fd297e2D437cd7f76d50F01AfE6160f86e9990;
    address internal constant UNI_V4_QUOTER = 0x8928074CA1b241D8Ec02815881c1Af11E8bC5219;

    address internal constant POTATO_V2_FACTORY = 0x630DB8E822805c82Ca40a54daE02dd5aC31f7fcF;
    address internal constant POTATO_V3_FACTORY = 0xa1415fAe79c4B196d087F02b8aD5a622B8A827E5;
    address internal constant POTATO_SWAP_ROUTER_02 = 0xB45D0149249488333E3F3f9F359807F4b810C1FC;
    address internal constant POTATO_QUOTER_V2 = 0x5A6f3723346aF54a4D0693bfC1718D64d4915C3e;

    address internal constant DYOR_V2_FACTORY = 0x2CcaDb1e437AA9cDc741574bDa154686B1F04C09;

    address internal constant ML_DSA_65 = 0x786C617965720000000000000000000000000100;
}
