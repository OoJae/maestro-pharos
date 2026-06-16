// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/// @title  Maestro — recurring & streaming payment mandates for x402 agent payments on Pharos.
/// @author Aegis suite (Pharos Skill-to-Agent Dual Cascade Hackathon, Phase 1)
/// @notice x402 is natively per-call, with no built-in way to express "pay this agent X every period until
///         cancelled." Maestro adds **pre-funded recurring mandates**: a payer deposits native PHRS or an
///         ERC20 up front, sets an amount-per-period and a period, and the payee (or anyone, on their behalf)
///         can pull each period's payment as it accrues. The payer can top up or cancel at any time; cancel
///         first settles what the payee has already earned, then refunds the remainder. Because mandates are
///         pre-funded, the payer's risk is bounded by the deposited balance — no standing wallet allowance.
/// @dev    Security: ReentrancyGuard on every fund-moving function, SafeERC20, strict Checks-Effects-
///         Interactions (accounting before payout), bounded inputs, native(address(0))+ERC20 mutually
///         exclusive, fee-on-transfer-safe deposit accounting. No admin can move or drain mandate funds.
contract Maestro is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice A recurring payment mandate. Field order is part of the public ABI (`getMandate`).
    struct Mandate {
        address payer; // who funds the mandate and may top up / cancel
        address payee; // who receives the recurring payments
        address token; // ERC20 token, or address(0) for native PHRS
        uint256 amountPerPeriod; // amount released per fully-elapsed period
        uint256 period; // period length in seconds
        uint256 start; // unix timestamp the stream started (creation time)
        uint256 end; // unix timestamp after which no further periods accrue
        uint256 balance; // remaining pre-funded balance held for this mandate
        uint256 periodsPaid; // number of periods already paid out
        bool active; // false once cancelled
    }

    /// @notice Id assigned to the next created mandate. Ids start at 1.
    uint256 public nextMandateId = 1;
    /// @notice mandateId => Mandate.
    mapping(uint256 => Mandate) public mandates;

    // ---------------------------------------------------------------------
    // Events
    // ---------------------------------------------------------------------

    event MandateCreated(
        uint256 indexed mandateId,
        address indexed payer,
        address indexed payee,
        address token,
        uint256 amountPerPeriod,
        uint256 period,
        uint256 end,
        uint256 deposit
    );
    event ToppedUp(uint256 indexed mandateId, uint256 amount, uint256 newBalance);
    event PaymentPulled(uint256 indexed mandateId, address indexed payee, uint256 amount, uint256 periodsPaid);
    event MandateCancelled(uint256 indexed mandateId, uint256 settledToPayee, uint256 refundedToPayer);

    // ---------------------------------------------------------------------
    // Errors
    // ---------------------------------------------------------------------

    /// @notice Caller is not the mandate's payer.
    error NotPayer();
    /// @notice Payee is zero or equals the payer.
    error BadPayee();
    /// @notice Amount-per-period (or a deposit) is zero.
    error AmountZero();
    /// @notice Period is zero.
    error PeriodZero();
    /// @notice End is not strictly after the start.
    error BadDeadline();
    /// @notice The mandate is not active.
    error MandateInactive();
    /// @notice Nothing is currently due (no fully-elapsed unpaid period the balance can cover).
    error NothingDue();
    /// @notice Native value sent does not equal the declared deposit.
    error BadMsgValue();
    /// @notice Native value was sent with an ERC20 mandate.
    error NativeWithToken();
    /// @notice A native PHRS transfer failed.
    error NativeTransferFailed();

    // ---------------------------------------------------------------------
    // Mandate lifecycle
    // ---------------------------------------------------------------------

    /// @notice Create a pre-funded recurring mandate.
    /// @dev    Native path: `token == address(0)`, send `msg.value == deposit`. ERC20 path: non-zero `token`,
    ///         no native value, pre-approve this contract for `deposit` (the actual balance delta is credited,
    ///         so fee-on-transfer tokens are handled). Reentrancy-guarded.
    /// @param  payee           Recipient of the recurring payments (non-zero, not the payer).
    /// @param  token           ERC20 token, or address(0) for native PHRS.
    /// @param  amountPerPeriod Amount released per fully-elapsed period (> 0).
    /// @param  period          Period length in seconds (> 0).
    /// @param  end             Unix timestamp after which no further periods accrue (must be > now).
    /// @param  deposit         Initial funding amount (base units). For native, must equal msg.value.
    /// @return mandateId       The new mandate id.
    function createMandate(
        address payee,
        address token,
        uint256 amountPerPeriod,
        uint256 period,
        uint256 end,
        uint256 deposit
    ) external payable nonReentrant returns (uint256 mandateId) {
        if (payee == address(0) || payee == msg.sender) revert BadPayee();
        if (amountPerPeriod == 0 || deposit == 0) revert AmountZero();
        if (period == 0) revert PeriodZero();
        if (end <= block.timestamp) revert BadDeadline();

        uint256 funded = _pullFunds(token, deposit);

        mandateId = nextMandateId++;
        mandates[mandateId] = Mandate({
            payer: msg.sender,
            payee: payee,
            token: token,
            amountPerPeriod: amountPerPeriod,
            period: period,
            start: block.timestamp,
            end: end,
            balance: funded,
            periodsPaid: 0,
            active: true
        });
        emit MandateCreated(mandateId, msg.sender, payee, token, amountPerPeriod, period, end, funded);
    }

    /// @notice Add funds to keep a mandate solvent. Payer only.
    /// @param  mandateId The mandate to fund.
    /// @param  deposit   Amount to add (for native, must equal msg.value).
    function topUp(uint256 mandateId, uint256 deposit) external payable nonReentrant {
        Mandate storage m = mandates[mandateId];
        if (!m.active) revert MandateInactive();
        if (msg.sender != m.payer) revert NotPayer();
        if (deposit == 0) revert AmountZero();
        uint256 funded = _pullFunds(m.token, deposit);
        m.balance += funded;
        emit ToppedUp(mandateId, funded, m.balance);
    }

    /// @notice Pull all currently-due payments to the payee. Permissionless (always pays the payee).
    /// @dev    Pays only whole elapsed periods the balance can cover; accounting is updated before payout.
    /// @param  mandateId The mandate to pull from.
    function pullPayment(uint256 mandateId) external nonReentrant {
        Mandate storage m = mandates[mandateId];
        if (!m.active) revert MandateInactive();
        uint256 owed = _accrue(m);
        if (owed == 0) revert NothingDue();
        _payout(m.token, m.payee, owed);
        emit PaymentPulled(mandateId, m.payee, owed, m.periodsPaid);
    }

    /// @notice Cancel a mandate. Payer only. Settles any earned amount to the payee, refunds the rest to the payer.
    /// @param  mandateId The mandate to cancel.
    function cancelMandate(uint256 mandateId) external nonReentrant {
        Mandate storage m = mandates[mandateId];
        if (!m.active) revert MandateInactive();
        if (msg.sender != m.payer) revert NotPayer();

        uint256 owed = _accrue(m); // settle service already rendered
        uint256 refund = m.balance; // remainder after accrual
        m.balance = 0;
        m.active = false;

        if (owed > 0) _payout(m.token, m.payee, owed);
        if (refund > 0) _payout(m.token, m.payer, refund);
        emit MandateCancelled(mandateId, owed, refund);
    }

    // ---------------------------------------------------------------------
    // Views
    // ---------------------------------------------------------------------

    /// @notice Read a mandate's full state.
    function getMandate(uint256 mandateId) external view returns (Mandate memory) {
        return mandates[mandateId];
    }

    /// @notice Remaining pre-funded balance held for a mandate.
    function streamBalance(uint256 mandateId) external view returns (uint256) {
        return mandates[mandateId].balance;
    }

    /// @notice Amount currently claimable by the payee (whole elapsed periods the balance can cover).
    function amountDue(uint256 mandateId) external view returns (uint256) {
        Mandate storage m = mandates[mandateId];
        if (!m.active) return 0;
        (, uint256 owed) = _due(m);
        return owed;
    }

    /// @notice Timestamp at which the next period completes (0 if the stream has ended).
    function nextPullTime(uint256 mandateId) external view returns (uint256) {
        Mandate storage m = mandates[mandateId];
        uint256 total = (m.end - m.start) / m.period;
        if (m.periodsPaid >= total) return 0;
        return m.start + (m.periodsPaid + 1) * m.period;
    }

    // ---------------------------------------------------------------------
    // Internal
    // ---------------------------------------------------------------------

    /// @dev Compute (periods to pay, owed amount) for a mandate without mutating state.
    function _due(Mandate storage m) internal view returns (uint256 pay, uint256 owed) {
        uint256 total = (m.end - m.start) / m.period;
        uint256 elapsed = (block.timestamp - m.start) / m.period;
        if (elapsed > total) elapsed = total;
        uint256 due = elapsed - m.periodsPaid;
        if (due == 0) return (0, 0);
        uint256 coverable = m.balance / m.amountPerPeriod;
        pay = due < coverable ? due : coverable;
        owed = pay * m.amountPerPeriod;
    }

    /// @dev Accrue due periods: update periodsPaid + balance, return the owed amount (no transfer here).
    function _accrue(Mandate storage m) internal returns (uint256 owed) {
        uint256 pay;
        (pay, owed) = _due(m);
        if (pay == 0) return 0;
        m.periodsPaid += pay;
        m.balance -= owed;
    }

    /// @dev Pull `deposit` of `token` into the contract; returns the actual amount received.
    function _pullFunds(address token, uint256 deposit) internal returns (uint256 funded) {
        if (token == address(0)) {
            if (msg.value != deposit) revert BadMsgValue();
            funded = deposit;
        } else {
            if (msg.value != 0) revert NativeWithToken();
            uint256 balBefore = IERC20(token).balanceOf(address(this));
            IERC20(token).safeTransferFrom(msg.sender, address(this), deposit);
            funded = IERC20(token).balanceOf(address(this)) - balBefore;
            if (funded == 0) revert AmountZero();
        }
    }

    /// @dev Pay `amount` of `token` to `to`, handling native PHRS and ERC20.
    function _payout(address token, address to, uint256 amount) internal {
        if (token == address(0)) {
            (bool ok,) = payable(to).call{value: amount}("");
            if (!ok) revert NativeTransferFailed();
        } else {
            IERC20(token).safeTransfer(to, amount);
        }
    }
}
