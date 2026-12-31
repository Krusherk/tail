// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {UniswapV3Adapter} from "../src/UniswapV3Adapter.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailExecutor} from "../src/TailExecutor.sol";

/// @notice Deploy Tail to X Layer mainnet. Reads DEPLOYER_PRIVATE_KEY.
/// Does not run unless the operator broadcasts. Default MIN_BOND is 10 USDT (6 decimals).
contract Deploy is Script {
    function run() external {
        uint256 pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        address deployer = vm.addr(pk);
        address treasury = vm.envOr("TREASURY_ADDRESS", deployer);
        uint256 minBond = vm.envOr("MIN_BOND", uint256(10e6));

        require(block.chainid == Addresses.CHAIN_ID, "chain");

        vm.startBroadcast(pk);

        UniswapV3Adapter adapter = new UniswapV3Adapter(
            Addresses.USDT, Addresses.WOKB, Addresses.UNI_V3_FACTORY, Addresses.UNI_SWAP_ROUTER_02, Addresses.UNI_QUOTER_V2
        );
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
