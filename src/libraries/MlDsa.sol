// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Addresses} from "./Addresses.sol";

/// @notice ML-DSA-65 verifier using the X Layer precompile.
/// Input: pk(1952) || sig(3309) || msg. Output: 32-byte 1 if valid.
library MlDsa {
    uint256 internal constant PK_LEN = 1952;
    uint256 internal constant SIG_LEN = 3309;

    error InvalidPublicKeyLength();
    error InvalidSignatureLength();
    error InvalidSignature();

    function verify(bytes calldata pk, bytes calldata sig, bytes32 digest) internal view {
        if (pk.length != PK_LEN) revert InvalidPublicKeyLength();
        if (sig.length != SIG_LEN) revert InvalidSignatureLength();

        bytes memory input = abi.encodePacked(pk, sig, digest);
        (bool ok, bytes memory out) = Addresses.ML_DSA_65.staticcall(input);
        if (!ok || out.length != 32 || abi.decode(out, (uint256)) != 1) revert InvalidSignature();
    }

    function hashPublicKey(bytes calldata pk) internal pure returns (bytes32) {
        if (pk.length != PK_LEN) revert InvalidPublicKeyLength();
        return keccak256(pk);
    }
}
