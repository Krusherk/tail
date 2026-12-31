// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {TailVault} from "./TailVault.sol";
import {CallerRegistry} from "./CallerRegistry.sol";

/// @title TailFactory
/// @notice Deploys one EIP-1167 vault per follower. Vaults are never a shared pool.
contract TailFactory {
    address public immutable implementation;
    CallerRegistry public immutable registry;
    address public immutable usdt;
    address public immutable adapter;
    address public treasury;

    mapping(address => address) public vaultOf;
    mapping(address => address[]) private _vaultsByCaller;

    event VaultCreated(address indexed follower, address indexed caller, address vault);
    event TreasuryUpdated(address treasury);

    error VaultExists();
    error NoVault();
    error CallerInactive();
    error NotVault();
    error ZeroAddress();

    constructor(address registry_, address usdt_, address adapter_, address treasury_) {
        if (treasury_ == address(0)) revert ZeroAddress();
        registry = CallerRegistry(registry_);
        usdt = usdt_;
        adapter = adapter_;
        treasury = treasury_;
        implementation = address(new TailVault());
    }

    function createVault(address caller, uint16 maxLossBps, uint128 minLiquidity) external returns (address vault) {
        if (vaultOf[msg.sender] != address(0)) revert VaultExists();
        if (!registry.canAcceptFollowers(caller)) revert CallerInactive();

        vault = _clone(implementation);
        vaultOf[msg.sender] = vault;
        TailVault(vault).initialize(
            address(this), msg.sender, caller, usdt, adapter, address(registry), treasury, maxLossBps, minLiquidity
        );
        _vaultsByCaller[caller].push(vault);
        registry.setVault(vault);
        registry.incrementFollowers(caller);
        emit VaultCreated(msg.sender, caller, vault);
    }

    function onUnfollow(address follower, address caller) external {
        address vault = vaultOf[follower];
        if (msg.sender != vault) revert NotVault();
        vaultOf[follower] = address(0);
        registry.decrementFollowers(caller);
    }

    function vaultsByCaller(address caller) external view returns (address[] memory) {
        return _vaultsByCaller[caller];
    }

    function _clone(address impl) private returns (address instance) {
        assembly {
            let ptr := mload(0x40)
            mstore(ptr, 0x3d602d80600a3d3981f3363d3d373d3d3d363d73000000000000000000000000)
            mstore(add(ptr, 0x14), shl(0x60, impl))
            mstore(add(ptr, 0x28), 0x5af43d82803e903d91602b57fd5bf30000000000000000000000000000000000)
            instance := create(0, ptr, 0x37)
        }
        if (instance == address(0)) revert ZeroAddress();
    }
}
