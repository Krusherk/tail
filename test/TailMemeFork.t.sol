// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {RouteAdapter} from "../src/RouteAdapter.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailVault, TradeSignal} from "../src/TailVault.sol";
import {IERC20} from "../src/interfaces/IERC20.sol";
import {MockMlDsaPrecompile} from "./mocks/MockMlDsaPrecompile.sol";

/// @notice Buy and fully sell live X Layer meme coins on a mainnet fork.
contract TailMemeForkTest is Test {
    RouteAdapter adapter;
    TailVault vault;
    address follower = address(0xF01);
    address caller = address(0xCA11);
    bytes publicKey;
    bool forkReady;

    address constant VECT = 0xB415e2B53BC2AD3623BbbdB1384D70572Da1698b;
    address constant XENO = 0x69D144E18322B8e128C881F0947c76D4001fC9E9;
    address constant XDOG = 0x0cc24c51BF89c00c5afFBfCf5E856C25ecBdb48e;
    address constant XLAUNCH = 0xBE3e9B9718d9A82Dc557e6A34371d0e93791c0De;
    address constant XXX = 0x515BBFD2CCd315d16e1663487a02D49CcDFF0AD4;

    function setUp() public {
        try vm.createSelectFork("xlayer") {
            forkReady = true;
        } catch {
            return;
        }

        adapter = new RouteAdapter(Addresses.USDT, Addresses.WOKB);
        CallerRegistry registry = new CallerRegistry(Addresses.USDT, 150_000);
        TailFactory factory = new TailFactory(address(registry), Addresses.USDT, address(adapter), address(0x7EA));
        registry.setFactory(address(factory));

        MockMlDsaPrecompile impl = new MockMlDsaPrecompile();
        vm.etch(Addresses.ML_DSA_65, address(impl).code);

        publicKey = new bytes(1952);
        deal(Addresses.USDT, caller, 1e6);
        deal(Addresses.USDT, follower, 5e6);

        vm.startPrank(caller);
        IERC20(Addresses.USDT).approve(address(registry), type(uint256).max);
        registry.register(publicKey, 150_000);
        vm.stopPrank();

        vm.startPrank(follower);
        vault = TailVault(factory.createVault(caller, 2000, 1));
        IERC20(Addresses.USDT).approve(address(vault), type(uint256).max);
        vault.deposit(1e6);
        vm.stopPrank();
    }

    function testFork_vectBuySell() public {
        _cycle(VECT, 1);
    }

    function testFork_xenoBuySell() public {
        _cycle(XENO, 1);
    }

    function testFork_xdogBuySell() public {
        _cycle(XDOG, 1);
    }

    function testFork_xlaunchBuySell() public {
        _cycle(XLAUNCH, 1);
    }

    function testFork_xxxBuySell() public {
        _cycle(XXX, 1);
    }

    function _cycle(address token, uint256 nonce) internal {
        if (!forkReady) return;

        (uint256 quoted,) = adapter.quote(Addresses.USDT, token, 100_000);
        assertGt(quoted, 0, "no buy route");

        _exec(nonce, Addresses.USDT, token, 1000);
        uint256 bought = IERC20(token).balanceOf(address(vault));
        assertGt(bought, 0, "buy failed");

        _exec(nonce + 1, token, Addresses.USDT, 10_000);
        assertEq(IERC20(token).balanceOf(address(vault)), 0, "sell did not close");
        assertGt(IERC20(Addresses.USDT).balanceOf(address(vault)), 0, "no USDT after sell");
    }

    function _exec(uint256 nonce, address tokenIn, address tokenOut, uint16 sizeBps) internal {
        bytes memory sig = new bytes(3309);
        sig[0] = 0x01;
        vault.execute(
            TradeSignal({
                caller: caller,
                nonce: nonce,
                tokenIn: tokenIn,
                tokenOut: tokenOut,
                sizeBps: sizeBps,
                deadline: uint64(block.timestamp + 1 hours),
                chainId: 196
            }),
            publicKey,
            sig
        );
    }
}
