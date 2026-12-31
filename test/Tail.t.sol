// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Addresses} from "../src/libraries/Addresses.sol";
import {CallerRegistry} from "../src/CallerRegistry.sol";
import {TailFactory} from "../src/TailFactory.sol";
import {TailVault, TradeSignal} from "../src/TailVault.sol";
import {TailExecutor} from "../src/TailExecutor.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {MockSwapAdapter} from "./mocks/MockSwapAdapter.sol";
import {MockMlDsaPrecompile} from "./mocks/MockMlDsaPrecompile.sol";

contract TailTest is Test {
    MockERC20 usdt;
    MockERC20 wokb;
    MockSwapAdapter adapter;
    CallerRegistry registry;
    TailFactory factory;
    TailExecutor executor;
    TailVault vault;

    address follower = address(0xF01);
    address caller = address(0xCA11);
    address treasury = address(0x7EA);
    address relayer = address(0xBEEF);

    bytes publicKey;
    uint256 constant MIN_BOND = 100e6;
    uint256 constant DEPOSIT = 1_000e6;

    function setUp() public {
        usdt = new MockERC20("Tether", "USDT", 6);
        wokb = new MockERC20("Wrapped OKB", "WOKB", 6);
        adapter = new MockSwapAdapter(address(usdt));
        adapter.setPrice(address(wokb), 1e18);
        adapter.setLiquidity(address(wokb), 1e18);

        registry = new CallerRegistry(address(usdt), MIN_BOND);
        factory = new TailFactory(address(registry), address(usdt), address(adapter), treasury);
        registry.setFactory(address(factory));
        executor = new TailExecutor();

        MockMlDsaPrecompile impl = new MockMlDsaPrecompile();
        vm.etch(Addresses.ML_DSA_65, address(impl).code);

        publicKey = new bytes(1952);
        publicKey[0] = 0x11;

        usdt.mint(caller, 1_000e6);
        usdt.mint(follower, 10_000e6);

        vm.startPrank(caller);
        usdt.approve(address(registry), type(uint256).max);
        registry.register(publicKey, MIN_BOND);
        vm.stopPrank();

        vm.startPrank(follower);
        vault = TailVault(factory.createVault(caller, 2000, 1));
        usdt.approve(address(vault), type(uint256).max);
        vault.deposit(DEPOSIT);
        vm.stopPrank();
    }

    function test_validSignatureCopiesTrade() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 1000);
        bytes memory sig = _sig(true);

        vm.prank(relayer);
        executor.execute(address(vault), signal, publicKey, sig);

        assertEq(vault.lastNonce(), 1);
        assertEq(wokb.balanceOf(address(vault)), 100e6);
        assertEq(usdt.balanceOf(address(vault)), 900e6);
    }

    function test_invalidSignatureReverts() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 1000);
        bytes memory sig = _sig(false);

        vm.prank(relayer);
        vm.expectRevert();
        executor.execute(address(vault), signal, publicKey, sig);
        assertEq(vault.lastNonce(), 0);
        assertEq(usdt.balanceOf(address(vault)), DEPOSIT);
    }

    function test_wrongPublicKeyReverts() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 500);
        bytes memory otherPk = new bytes(1952);
        otherPk[0] = 0x22;
        vm.expectRevert();
        vault.execute(signal, otherPk, _sig(true));
    }

    function test_replayReverts() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 500);
        bytes memory sig = _sig(true);
        vault.execute(signal, publicKey, sig);

        vm.expectRevert(TailVault.BadNonce.selector);
        vault.execute(signal, publicKey, sig);
    }

    function test_perTradeCap() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 1001);
        vm.expectRevert(TailVault.TradeTooLarge.selector);
        vault.execute(signal, publicKey, _sig(true));

        TradeSignal memory ok = _signal(1, address(usdt), address(wokb), 1000);
        vault.execute(ok, publicKey, _sig(true));
        assertEq(usdt.balanceOf(address(vault)), 900e6);
    }

    function test_slippageReverts() public {
        adapter.setFillBps(9600); // 4% worse than quote; vault minOut is 3%
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 1000);
        vm.expectRevert();
        vault.execute(signal, publicKey, _sig(true));
        assertEq(usdt.balanceOf(address(vault)), DEPOSIT);
    }

    function test_slippageWithinThreePercentSucceeds() public {
        adapter.setFillBps(9800); // 2% worse
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 1000);
        vault.execute(signal, publicKey, _sig(true));
        assertEq(wokb.balanceOf(address(vault)), 98e6);
    }

    function test_liquiditySkip() public {
        adapter.setLiquidity(address(wokb), 0);
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 500);
        vault.execute(signal, publicKey, _sig(true));
        assertEq(vault.lastNonce(), 1);
        assertEq(usdt.balanceOf(address(vault)), DEPOSIT);
        assertEq(wokb.balanceOf(address(vault)), 0);
    }

    function test_lossLimitStopsCopyingAndExits() public {
        vault.execute(_signal(1, address(usdt), address(wokb), 1000), publicKey, _sig(true));
        vault.execute(_signal(2, address(usdt), address(wokb), 1000), publicKey, _sig(true));
        vault.execute(_signal(3, address(usdt), address(wokb), 1000), publicKey, _sig(true));
        // 700 USDT + 300 WOKB. Crash WOKB so NAV falls through the -20% floor (800).
        adapter.setPrice(address(wokb), 1e15); // 300 WOKB ~= 0.3 USDT
        assertLt(vault.navUsdt(), 800e6);

        vault.execute(_signal(4, address(usdt), address(wokb), 500), publicKey, _sig(true));
        assertFalse(vault.copying());
        assertEq(wokb.balanceOf(address(vault)), 0);
        assertGt(usdt.balanceOf(address(vault)), 0);

        vm.expectRevert(TailVault.NotCopying.selector);
        vault.execute(_signal(5, address(usdt), address(wokb), 500), publicKey, _sig(true));
    }

    function test_highWaterMarkFeesOnProfit() public {
        // Donate profit to the vault by minting USDT, lifting NAV above HWM.
        usdt.mint(address(vault), 100e6);
        assertEq(vault.navUsdt(), 1_100e6);

        uint256 callerBefore = usdt.balanceOf(caller);
        uint256 treasuryBefore = usdt.balanceOf(treasury);

        vm.prank(follower);
        vault.withdraw(100e6);

        // Profit above HWM is 100. Withdraw 100 of 1100 NAV => profit portion = 100 * 100/1100.
        uint256 profitPortion = (uint256(100e6) * uint256(100e6)) / uint256(1_100e6);
        uint256 feeCaller = (profitPortion * 1000) / 10_000;
        uint256 feeProtocol = (profitPortion * 200) / 10_000;

        assertEq(usdt.balanceOf(caller) - callerBefore, feeCaller);
        assertEq(usdt.balanceOf(treasury) - treasuryBefore, feeProtocol);
        assertEq(usdt.balanceOf(follower), 10_000e6 - DEPOSIT + 100e6);
    }

    function test_noFeesBelowHighWaterMark() public {
        uint256 callerBefore = usdt.balanceOf(caller);
        uint256 treasuryBefore = usdt.balanceOf(treasury);
        vm.prank(follower);
        vault.withdraw(50e6);
        assertEq(usdt.balanceOf(caller), callerBefore);
        assertEq(usdt.balanceOf(treasury), treasuryBefore);
    }

    function test_bondPaysLossOnUnfollow() public {
        // Lose 200 USDT by swapping into WOKB and crashing the price, then exit.
        TradeSignal memory buy = _signal(1, address(usdt), address(wokb), 1000);
        vault.execute(buy, publicKey, _sig(true));
        adapter.setPrice(address(wokb), 0.1e18); // 100 WOKB -> 10 USDT; NAV ~= 910

        uint256 followerBefore = usdt.balanceOf(follower);
        vm.prank(follower);
        vault.unfollow();

        uint256 received = usdt.balanceOf(follower) - followerBefore;
        // NAV after exit ~910, cost basis 1000, loss ~90 paid from the 100 bond.
        assertGt(received, 990e6);
        assertLe(received, 1_000e6 + MIN_BOND);
        (, uint128 bond,,) = registry.callers(caller);
        assertLt(bond, MIN_BOND);
        assertEq(factory.vaultOf(follower), address(0));
    }

    function test_callerWithoutBondCannotTakeFollowers() public {
        address poor = address(0xBAD);
        vm.prank(poor);
        vm.expectRevert(CallerRegistry.BondTooSmall.selector);
        registry.register(publicKey, MIN_BOND - 1);

        address other = address(0xF02);
        vm.prank(other);
        vm.expectRevert(TailFactory.CallerInactive.selector);
        factory.createVault(poor, 2000, 1);
    }

    function test_withdrawAnytime() public {
        vm.prank(follower);
        vault.withdraw(250e6);
        assertEq(usdt.balanceOf(follower), 10_000e6 - DEPOSIT + 250e6);
        assertEq(vault.costBasis(), DEPOSIT - 250e6);
    }

    function test_expiredSignalReverts() public {
        TradeSignal memory signal = _signal(1, address(usdt), address(wokb), 500);
        signal.deadline = uint64(block.timestamp - 1);
        vm.expectRevert(TailVault.Expired.selector);
        vault.execute(signal, publicKey, _sig(true));
    }

    function _signal(uint256 nonce, address tokenIn, address tokenOut, uint16 sizeBps)
        internal
        view
        returns (TradeSignal memory)
    {
        return TradeSignal({
            caller: caller,
            nonce: nonce,
            tokenIn: tokenIn,
            tokenOut: tokenOut,
            sizeBps: sizeBps,
            deadline: uint64(block.timestamp + 1 hours),
            chainId: block.chainid
        });
    }

    function _sig(bool valid) internal pure returns (bytes memory sig) {
        sig = new bytes(3309);
        sig[0] = valid ? bytes1(0x01) : bytes1(0x00);
    }
}
