// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @notice Etched at the ML-DSA precompile address in unit tests.
/// A signature is valid when its first byte is 0x01. Input layout matches mainnet:
/// pk(1952) || sig(3309) || msg.
contract MockMlDsaPrecompile {
    fallback() external {
        bool valid = msg.data.length >= 5261 && uint8(msg.data[1952]) == 1;
        uint256 word = valid ? 1 : 0;
        assembly {
            mstore(0x00, word)
            return(0x00, 0x20)
        }
    }
}
