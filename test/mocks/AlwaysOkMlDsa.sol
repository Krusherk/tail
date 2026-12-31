// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @dev Local Anvil only. Real X Layer verification uses the ML-DSA precompile.
contract AlwaysOkMlDsa {
    fallback() external {
        uint256 word = msg.data.length >= 5261 ? 1 : 0;
        assembly {
            mstore(0x00, word)
            return(0x00, 0x20)
        }
    }
}
