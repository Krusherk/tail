// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailVault, TradeSignal} from "../src/TailVault.sol";
import {UniswapV3Adapter} from "../src/UniswapV3Adapter.sol";
import {IERC20} from "../src/interfaces/IERC20.sol";
import {MockMlDsaPrecompile} from "./mocks/MockMlDsaPrecompile.sol";

/// @notice Mainnet fork tests. Anvil cannot execute the X Layer PQ precompile
/// (eth_call returns empty), so the precompile is mocked here. Real signature
/// verification is covered by scripts/verify-mldsa.mjs against live RPC.
contract TailForkTest is Test {
    UniswapV3Adapter adapter;
    CallerRegistry registry;
    TailFactory factory;
    TailVault vault;

    address follower = address(0xF01);
    address caller = address(0xCA11);
    address treasury = address(0x7EA);

    bytes publicKey;
    bool forkReady;

    function setUp() public {
        try vm.createSelectFork("xlayer") {
            forkReady = true;
        } catch {
            forkReady = false;
            return;
        }

        adapter = new UniswapV3Adapter(
            Addresses.USDT, Addresses.WOKB, Addresses.UNI_V3_FACTORY, Addresses.UNI_SWAP_ROUTER_02, Addresses.UNI_QUOTER_V2
        );
        registry = new CallerRegistry(Addresses.USDT, 10e6);
        factory = new TailFactory(address(registry), Addresses.USDT, address(adapter), treasury);
        registry.setFactory(address(factory));

        MockMlDsaPrecompile impl = new MockMlDsaPrecompile();
        vm.etch(Addresses.ML_DSA_65, address(impl).code);

        publicKey = new bytes(1952);
        deal(Addresses.USDT, caller, 100e6);
        deal(Addresses.USDT, follower, 1_000e6);

        vm.startPrank(caller);
        IERC20(Addresses.USDT).approve(address(registry), type(uint256).max);
        registry.register(publicKey, 10e6);
        vm.stopPrank();

        vm.startPrank(follower);
        vault = TailVault(factory.createVault(caller, 2000, 1e12));
        IERC20(Addresses.USDT).approve(address(vault), type(uint256).max);
        vault.deposit(100e6);
        vm.stopPrank();
    }

    function testFork_precompileMissingOnAnvil() public {
        if (!forkReady) return;
        // Re-select fork state without the mock etch by calling the live precompile
        // through a fresh fork id.
        uint256 live = vm.createFork("xlayer");
        vm.selectFork(live);
        (bool ok, bytes memory out) = Addresses.ML_DSA_65.staticcall(hex"");
        // Foundry/Anvil forks of X Layer do not implement the PQ precompile.
        assertTrue(!ok || out.length == 0 || (out.length == 32 && abi.decode(out, (uint256)) == 0));
    }

    function testFork_copySwapUsdtToWokb() public {
        if (!forkReady) return;

        uint128 liq = adapter.liquidity(Addresses.WOKB);
        assertGt(liq, 0);

        (uint256 quoted,) = adapter.quote(Addresses.USDT, Addresses.WOKB, 10e6);
        assertGt(quoted, 0);

        TradeSignal memory signal = TradeSignal({
            caller: caller,
            nonce: 1,
            tokenIn: Addresses.USDT,
            tokenOut: Addresses.WOKB,
            sizeBps: 1000,
            deadline: uint64(block.timestamp + 1 hours),
            chainId: 196
        });
        bytes memory sig = new bytes(3309);
        sig[0] = 0x01;

        vault.execute(signal, publicKey, sig);

        assertEq(vault.lastNonce(), 1);
        assertGt(IERC20(Addresses.WOKB).balanceOf(address(vault)), 0);
        assertLt(IERC20(Addresses.USDT).balanceOf(address(vault)), 100e6);
    }

    function testFork_uniswapAddressesHaveCode() public view {
        if (!forkReady) return;
        assertGt(Addresses.UNI_SWAP_ROUTER_02.code.length, 0);
        assertGt(Addresses.UNI_V3_FACTORY.code.length, 0);
        assertGt(Addresses.USDT.code.length, 0);
        assertGt(Addresses.WOKB.code.length, 0);
    }
}
