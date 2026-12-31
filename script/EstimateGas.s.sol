// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console2} from "forge-std/Script.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {RouteAdapter} from "../src/RouteAdapter.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailExecutor} from "../src/TailExecutor.sol";

/// @notice Estimate deploy gas on an X Layer fork. Does not broadcast.
contract EstimateGas is Script {
    function run() external {
        uint256 start = gasleft();
        RouteAdapter adapter = new RouteAdapter(Addresses.USDT, Addresses.WOKB);
        uint256 afterAdapter = gasleft();
        CallerRegistry registry = new CallerRegistry(Addresses.USDT, 150_000);
        uint256 afterRegistry = gasleft();
        TailFactory factory = new TailFactory(address(registry), Addresses.USDT, address(adapter), address(0x7EA));
        uint256 afterFactory = gasleft();
        registry.setFactory(address(factory));
        uint256 afterSet = gasleft();
        TailExecutor executor = new TailExecutor();
        uint256 afterExecutor = gasleft();

        console2.log("adapter gas", start - afterAdapter);
        console2.log("registry gas", afterAdapter - afterRegistry);
        console2.log("factory+implementation gas", afterRegistry - afterFactory);
        console2.log("setFactory gas", afterFactory - afterSet);
        console2.log("executor gas", afterSet - afterExecutor);
        console2.log("total deploy gas (approx)", start - afterExecutor);
        console2.log("adapter", address(adapter));
        console2.log("executor", address(executor));
    }
}
