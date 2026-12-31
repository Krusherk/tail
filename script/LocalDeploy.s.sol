// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailExecutor} from "../src/TailExecutor.sol";
import {MockERC20} from "../test/mocks/MockERC20.sol";
import {MockSwapAdapter} from "../test/mocks/MockSwapAdapter.sol";

/// @notice Local Anvil deploy for backend tests. Not for mainnet.
contract LocalDeploy is Script {
    function run() external {
        uint256 pk = vm.envUint("DEPLOYER_PRIVATE_KEY");
        vm.startBroadcast(pk);

        MockERC20 usdt = new MockERC20("Tether", "USDT", 6);
        MockERC20 wokb = new MockERC20("Wrapped OKB", "WOKB", 6);
        MockSwapAdapter adapter = new MockSwapAdapter(address(usdt));
        adapter.setPrice(address(wokb), 1e18);
        adapter.setLiquidity(address(wokb), 1e18);

        CallerRegistry registry = new CallerRegistry(address(usdt), 10e6);
        TailFactory factory = new TailFactory(address(registry), address(usdt), address(adapter), vm.addr(pk));
        registry.setFactory(address(factory));
        TailExecutor executor = new TailExecutor();

        usdt.mint(vm.addr(pk), 1_000_000e6);

        vm.stopBroadcast();

        console2.log("USDT", address(usdt));
        console2.log("WOKB", address(wokb));
        console2.log("ADAPTER", address(adapter));
        console2.log("REGISTRY", address(registry));
        console2.log("FACTORY", address(factory));
        console2.log("EXECUTOR", address(executor));
    }
}
