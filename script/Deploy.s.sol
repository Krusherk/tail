// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {RouteAdapter} from "../src/RouteAdapter.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailExecutor} from "../src/TailExecutor.sol";

/// @notice Deploy Tail to X Layer mainnet. Reads DEPLOYER_PRIVATE_KEY.
/// Does not run unless the operator broadcasts. Default MIN_BOND is 0.15 USD₮0.
contract Deploy is Script {
    function run() external {
        uint256 pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(pk);
        address treasury = vm.envOr("TREASURY_ADDRESS", deployer);
        uint256 minBond = vm.envOr("MIN_BOND", uint256(150_000));

        require(block.chainid == Addresses.CHAIN_ID, "chain");

        vm.startBroadcast(pk);

        RouteAdapter adapter = new RouteAdapter(Addresses.USDT, Addresses.WOKB);
        CallerRegistry registry = new CallerRegistry(Addresses.USDT, minBond);
        TailFactory factory = new TailFactory(address(registry), Addresses.USDT, address(adapter), treasury);
        registry.setFactory(address(factory));
        TailExecutor executor = new TailExecutor();

        vm.stopBroadcast();

        console2.log("adapter", address(adapter));
        console2.log("registry", address(registry));
        console2.log("factory", address(factory));
        console2.log("implementation", factory.implementation());
        console2.log("executor", address(executor));
        console2.log("treasury", treasury);
        console2.log("usdt", Addresses.USDT);
    }
}
