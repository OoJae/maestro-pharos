// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Maestro} from "../src/maestro/Maestro.sol";
import {MockERC20} from "./mocks/MockERC20.sol";
import {FeeOnTransferToken} from "./mocks/FeeOnTransferToken.sol";
import {ReentrantPayee} from "./mocks/ReentrantPayee.sol";

contract MaestroTest is Test {
    Maestro internal maestro;
    MockERC20 internal usdc;

    address internal payer = makeAddr("payer");
    address internal payee = makeAddr("payee");
    address internal other = makeAddr("other");

    address internal constant NATIVE = address(0);
    uint256 internal constant PERIOD = 1 days;
    uint256 internal constant PER = 100_000_000; // 100 USDC / period
    uint256 internal end;

    function setUp() public {
        maestro = new Maestro();
        usdc = new MockERC20("USD Coin", "USDC", 6);
        usdc.mint(payer, 10_000_000_000);
        vm.deal(payer, 100 ether);
        end = block.timestamp + 365 days;
    }

    // ---- helpers ----

    function _createErc20(uint256 deposit) internal returns (uint256 id) {
        vm.startPrank(payer);
        usdc.approve(address(maestro), deposit);
        id = maestro.createMandate(payee, address(usdc), PER, PERIOD, end, deposit);
        vm.stopPrank();
    }

    function _createNative(uint256 amountPerPeriod, uint256 deposit) internal returns (uint256 id) {
        vm.prank(payer);
        id = maestro.createMandate{value: deposit}(payee, NATIVE, amountPerPeriod, PERIOD, end, deposit);
    }

    // ---- createMandate ----

    function test_CreateMandate_Erc20_LocksDeposit() public {
        uint256 id = _createErc20(10 * PER);
        assertEq(usdc.balanceOf(address(maestro)), 10 * PER);
        Maestro.Mandate memory m = maestro.getMandate(id);
        assertEq(m.payer, payer);
        assertEq(m.payee, payee);
        assertEq(m.amountPerPeriod, PER);
        assertEq(m.balance, 10 * PER);
        assertTrue(m.active);
        assertEq(id, 1);
    }

    function test_CreateMandate_Native_LocksDeposit() public {
        uint256 id = _createNative(0.1 ether, 1 ether);
        assertEq(address(maestro).balance, 1 ether);
        assertEq(maestro.streamBalance(id), 1 ether);
    }

    function test_CreateMandate_FeeOnTransfer_CreditsReceived() public {
        FeeOnTransferToken fee = new FeeOnTransferToken(100); // 1%
        fee.mint(payer, 10 * PER);
        vm.startPrank(payer);
        fee.approve(address(maestro), 10 * PER);
        uint256 id = maestro.createMandate(payee, address(fee), PER, PERIOD, end, 10 * PER);
        vm.stopPrank();
        uint256 expected = 10 * PER - (10 * PER * 100) / 10_000;
        assertEq(maestro.streamBalance(id), expected);
    }

    function test_CreateMandate_Reverts_BadPayee_Zero() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.BadPayee.selector);
        maestro.createMandate{value: 1 ether}(address(0), NATIVE, 0.1 ether, PERIOD, end, 1 ether);
    }

    function test_CreateMandate_Reverts_BadPayee_Self() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.BadPayee.selector);
        maestro.createMandate{value: 1 ether}(payer, NATIVE, 0.1 ether, PERIOD, end, 1 ether);
    }

    function test_CreateMandate_Reverts_AmountZero_PerPeriod() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.AmountZero.selector);
        maestro.createMandate{value: 1 ether}(payee, NATIVE, 0, PERIOD, end, 1 ether);
    }

    function test_CreateMandate_Reverts_AmountZero_Deposit() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.AmountZero.selector);
        maestro.createMandate{value: 0}(payee, NATIVE, 0.1 ether, PERIOD, end, 0);
    }

    function test_CreateMandate_Reverts_PeriodZero() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.PeriodZero.selector);
        maestro.createMandate{value: 1 ether}(payee, NATIVE, 0.1 ether, 0, end, 1 ether);
    }

    function test_CreateMandate_Reverts_BadDeadline() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.BadDeadline.selector);
        maestro.createMandate{value: 1 ether}(payee, NATIVE, 0.1 ether, PERIOD, block.timestamp, 1 ether);
    }

    function test_CreateMandate_Reverts_BadMsgValue() public {
        vm.prank(payer);
        vm.expectRevert(Maestro.BadMsgValue.selector);
        maestro.createMandate{value: 0.5 ether}(payee, NATIVE, 0.1 ether, PERIOD, end, 1 ether);
    }

    function test_CreateMandate_Reverts_NativeWithToken() public {
        vm.startPrank(payer);
        usdc.approve(address(maestro), PER);
        vm.expectRevert(Maestro.NativeWithToken.selector);
        maestro.createMandate{value: 1}(payee, address(usdc), PER, PERIOD, end, PER);
        vm.stopPrank();
    }

    // ---- pullPayment ----

    function test_PullPayment_PaysElapsedPeriods() public {
        uint256 id = _createErc20(10 * PER);
        vm.warp(block.timestamp + 3 * PERIOD);
        vm.prank(other); // permissionless
        maestro.pullPayment(id);
        assertEq(usdc.balanceOf(payee), 3 * PER);
        Maestro.Mandate memory m = maestro.getMandate(id);
        assertEq(m.periodsPaid, 3);
        assertEq(m.balance, 7 * PER);
    }

    function test_PullPayment_Native() public {
        uint256 id = _createNative(0.1 ether, 1 ether);
        vm.warp(block.timestamp + 2 * PERIOD);
        uint256 before = payee.balance;
        maestro.pullPayment(id);
        assertEq(payee.balance - before, 0.2 ether);
    }

    function test_PullPayment_Reverts_NothingDue_BeforePeriod() public {
        uint256 id = _createErc20(10 * PER);
        vm.warp(block.timestamp + PERIOD - 1);
        vm.expectRevert(Maestro.NothingDue.selector);
        maestro.pullPayment(id);
    }

    function test_PullPayment_Incremental() public {
        uint256 id = _createErc20(10 * PER);
        vm.warp(block.timestamp + PERIOD);
        maestro.pullPayment(id);
        assertEq(usdc.balanceOf(payee), PER);
        vm.warp(block.timestamp + 2 * PERIOD);
        maestro.pullPayment(id);
        assertEq(usdc.balanceOf(payee), 3 * PER);
        assertEq(maestro.getMandate(id).periodsPaid, 3);
    }

    function test_PullPayment_PartialCoverage_PaysWholeCoverablePeriods() public {
        // fund only 2.5 periods worth
        uint256 id = _createErc20((5 * PER) / 2);
        vm.warp(block.timestamp + 5 * PERIOD);
        maestro.pullPayment(id); // due 5, coverable 2 → pays 2
        assertEq(usdc.balanceOf(payee), 2 * PER);
        assertEq(maestro.getMandate(id).periodsPaid, 2);
        assertEq(maestro.streamBalance(id), PER / 2); // dust remains
        // nothing more coverable
        vm.expectRevert(Maestro.NothingDue.selector);
        maestro.pullPayment(id);
    }

    function test_PullPayment_CapsAtEnd() public {
        // end after 4 periods; warp far beyond → only 4 periods accrue
        uint256 shortEnd = block.timestamp + 4 * PERIOD;
        vm.startPrank(payer);
        usdc.approve(address(maestro), 10 * PER);
        uint256 id = maestro.createMandate(payee, address(usdc), PER, PERIOD, shortEnd, 10 * PER);
        vm.stopPrank();
        vm.warp(block.timestamp + 100 * PERIOD);
        maestro.pullPayment(id);
        assertEq(usdc.balanceOf(payee), 4 * PER); // capped at 4
        vm.expectRevert(Maestro.NothingDue.selector);
        maestro.pullPayment(id);
    }

    function test_PullPayment_Reverts_Inactive() public {
        uint256 id = _createErc20(10 * PER);
        vm.prank(payer);
        maestro.cancelMandate(id);
        vm.expectRevert(Maestro.MandateInactive.selector);
        maestro.pullPayment(id);
    }

    // ---- topUp ----

    function test_TopUp_AddsBalance() public {
        uint256 id = _createErc20(PER);
        vm.startPrank(payer);
        usdc.approve(address(maestro), 5 * PER);
        maestro.topUp(id, 5 * PER);
        vm.stopPrank();
        assertEq(maestro.streamBalance(id), 6 * PER);
    }

    function test_TopUp_Native() public {
        uint256 id = _createNative(0.1 ether, 0.5 ether);
        vm.prank(payer);
        maestro.topUp{value: 0.5 ether}(id, 0.5 ether);
        assertEq(maestro.streamBalance(id), 1 ether);
    }

    function test_TopUp_Reverts_NotPayer() public {
        uint256 id = _createErc20(PER);
        vm.prank(other);
        vm.expectRevert(Maestro.NotPayer.selector);
        maestro.topUp(id, PER);
    }

    function test_TopUp_Reverts_Inactive() public {
        uint256 id = _createErc20(PER);
        vm.prank(payer);
        maestro.cancelMandate(id);
        vm.prank(payer);
        vm.expectRevert(Maestro.MandateInactive.selector);
        maestro.topUp(id, PER);
    }

    // ---- cancel ----

    function test_Cancel_SettlesPayee_RefundsPayer() public {
        uint256 id = _createErc20(10 * PER);
        vm.warp(block.timestamp + 3 * PERIOD); // 3 periods earned
        uint256 payerBefore = usdc.balanceOf(payer);
        vm.prank(payer);
        maestro.cancelMandate(id);
        assertEq(usdc.balanceOf(payee), 3 * PER); // payee settled for service rendered
        assertEq(usdc.balanceOf(payer) - payerBefore, 7 * PER); // remainder refunded
        Maestro.Mandate memory m = maestro.getMandate(id);
        assertFalse(m.active);
        assertEq(m.balance, 0);
    }

    function test_Cancel_NoAccrual_FullRefund() public {
        uint256 id = _createErc20(10 * PER);
        uint256 payerBefore = usdc.balanceOf(payer);
        vm.prank(payer);
        maestro.cancelMandate(id);
        assertEq(usdc.balanceOf(payee), 0);
        assertEq(usdc.balanceOf(payer) - payerBefore, 10 * PER);
    }

    function test_Cancel_Reverts_NotPayer() public {
        uint256 id = _createErc20(PER);
        vm.prank(other);
        vm.expectRevert(Maestro.NotPayer.selector);
        maestro.cancelMandate(id);
    }

    function test_Cancel_Reverts_Inactive() public {
        uint256 id = _createErc20(PER);
        vm.prank(payer);
        maestro.cancelMandate(id);
        vm.prank(payer);
        vm.expectRevert(Maestro.MandateInactive.selector);
        maestro.cancelMandate(id);
    }

    // ---- views ----

    function test_AmountDue_And_NextPullTime() public {
        uint256 start = block.timestamp;
        uint256 id = _createErc20(10 * PER);
        assertEq(maestro.amountDue(id), 0);
        assertEq(maestro.nextPullTime(id), start + PERIOD);
        vm.warp(start + 2 * PERIOD);
        assertEq(maestro.amountDue(id), 2 * PER);
    }

    function test_AmountDue_InactiveZero() public {
        uint256 id = _createErc20(PER);
        vm.prank(payer);
        maestro.cancelMandate(id);
        assertEq(maestro.amountDue(id), 0);
    }

    // ---- reentrancy ----

    function test_Reentrancy_NativePull_Blocked() public {
        ReentrantPayee evil = new ReentrantPayee(maestro);
        vm.prank(payer);
        uint256 id = maestro.createMandate{value: 1 ether}(address(evil), NATIVE, 0.1 ether, PERIOD, end, 1 ether);
        vm.warp(block.timestamp + PERIOD);
        evil.arm(id);
        vm.expectRevert(); // ReentrancyGuardReentrantCall → NativeTransferFailed
        maestro.pullPayment(id);
        assertEq(maestro.streamBalance(id), 1 ether); // untouched
    }
}
