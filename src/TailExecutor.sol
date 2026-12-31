// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TailVault, TradeSignal} from "./TailVault.sol";

/// @title TailExecutor
/// @notice Permissionless relayer entrypoint. Anyone can submit a signed caller signal.
/// The executor pays gas only. It cannot move vault funds without a valid ML-DSA signature.
contract TailExecutor {
    event Executed(address indexed vault, address indexed caller, uint256 nonce, bool ok);

    function execute(address vault, TradeSignal calldata signal, bytes calldata publicKey, bytes calldata signature)
        external
    {
        TailVault(vault).execute(signal, publicKey, signature);
        emit Executed(vault, signal.caller, signal.nonce, true);
    }

    function executeMany(
        address[] calldata vaults,
        TradeSignal[] calldata signals,
        bytes calldata publicKey,
        bytes[] calldata signatures
    ) external {
        uint256 n = vaults.length;
        require(n == signals.length && n == signatures.length, "len");
        for (uint256 i = 0; i < n; i++) {
            try TailVault(vaults[i]).execute(signals[i], publicKey, signatures[i]) {
                emit Executed(vaults[i], signals[i].caller, signals[i].nonce, true);
            } catch {
                emit Executed(vaults[i], signals[i].caller, signals[i].nonce, false);
            }
        }
    }
}
