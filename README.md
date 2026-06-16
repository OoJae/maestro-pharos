# Maestro — Recurring & Streaming Payment Mandates

> **x402 is per-call. Maestro makes it recurring.** Pre-fund a mandate once and pay an agent a fixed amount
> every period until cancelled — with the payer's risk bounded by the deposited balance.

[![Tests](https://img.shields.io/badge/forge%20test-29%20passing-brightgreen)](#testing)
[![Coverage](https://img.shields.io/badge/coverage-100%25%20lines%20%2F%20funcs-brightgreen)](#testing)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Network](https://img.shields.io/badge/Pharos-Atlantic%20688689-7c3aed)](https://atlantic.pharosscan.xyz)

Pharos "Skill-to-Agent Dual Cascade Hackathon" · Phase 1 (Skill Hackathon). Part of the **Aegis** agent-payments suite.

---

## The problem

x402 is intentionally per-call: one payment, one response. But real agent relationships are recurring — a
data feed, an inference endpoint, a monitoring service. Today an agent must re-authorize every single
payment, or hand over a standing token approval (which can be drained). There's no native way on Pharos to
say *"pay this agent $X per day until I cancel."* **Maestro is that primitive.**

## What it does

Maestro holds **pre-funded recurring mandates**. A payer deposits native PHRS or an ERC20 up front and sets
an `amountPerPeriod` and `period`; the payee pulls each period's payment as it accrues. Because the mandate
is pre-funded, the payer's exposure is bounded by the deposited balance — no open-ended wallet allowance.

- **`createMandate`** — pre-fund and start a recurring stream (native or ERC20).
- **`pullPayment`** — permissionless; pays the payee all whole elapsed periods the balance can cover.
- **`topUp`** — payer adds funds to keep the stream solvent.
- **`cancelMandate`** — payer stops it; the payee is settled for service already rendered, the remainder
  refunds to the payer (fair to both sides).

There is **no admin** that can move or drain mandate funds. Accounting advances only by whole, fully-elapsed
periods, capped at the mandate's `end` — no unbounded or retroactive pulls.

## Architecture

```
   ┌────────────┐  createMandate (pre-fund) / topUp / cancel   ┌───────────────────────────┐
   │  Payer     │ ──────────────────────────────────────────▶ │        Maestro.sol         │
   │            │ ◀──────────── refund on cancel ───────────── │   (pre-funded mandates)    │
   └────────────┘                                              │                            │
                                                               │  per mandate:              │
   ┌────────────┐         pullPayment (permissionless)         │   amountPerPeriod · period │
   │  Payee     │ ◀────────────────────────────────────────── │   start · end · balance    │
   │  (agent)   │     amountPerPeriod × whole elapsed periods  │   periodsPaid              │
   └────────────┘                                              └────────────────────────────┘
```

## Deployed + verified on Pharos Atlantic (chain 688689)

| Contract | Address | Explorer |
|---|---|---|
| Maestro | `0x7f82199d0Eb721378275ffC8645dFADEe43F6Dd9` | [verified ↗](https://atlantic.pharosscan.xyz/address/0x7f82199d0Eb721378275ffC8645dFADEe43F6Dd9) |

### Live on-chain demo trail

A real recurring mandate, exercised live on Atlantic (0.0002 PHRS every 30s):

| Step | Tx |
|---|---|
| Deploy Maestro | [`0xd53895…f6e8`](https://atlantic.pharosscan.xyz/tx/0xd53895d610c266205dbaa5b8c96e6868cbbe04e527f257b0d019d1c867f5f6e8) |
| createMandate (pre-fund 0.0006 PHRS) | [`0xf48706…7172`](https://atlantic.pharosscan.xyz/tx/0xf48706e03b3b017a0fdae405a6070b016418492543e6395fa5b1fd9277607172) |
| pullPayment (paid the accrued periods) | [`0x33387e…0a12`](https://atlantic.pharosscan.xyz/tx/0x33387ec7864133162ea56e603e1deb6ea15e3da24c43cae4af206dc770970a12) |
| cancelMandate (settle payee + refund payer) | [`0xa352bd…9bbb`](https://atlantic.pharosscan.xyz/tx/0xa352bd4917c4889d453d84c75474afef0f8312199b178478515c0ecf096b9bbb) |

The payee pulled exactly the accrued amount (whole elapsed periods × 0.0002), then cancellation refunded the
unused balance to the payer — the mandate accounting holding on-chain.

## Install (Pharos Skill Engine + Maestro)

This repo is the **Pharos Skill Engine with the Maestro skill integrated** (whole-folder package): the
unified [`SKILL.md`](SKILL.md) carries the engine's base capabilities plus Maestro's mandate rows.

```bash
npx skills add <this-repo-url>
```

Base engine files (`references/{contract,query,transaction,script-gen}.md`, `assets/{airdrop,erc20,
templates}`, the `networks.json`/`tokens.json` schema) are from
[`PharosNetwork/pharos-skill-engine`](https://github.com/PharosNetwork/pharos-skill-engine) (MIT-0);
Maestro adds `src/maestro/`, `test/`, `script/`, `references/maestro.md`, `assets/maestro/`.

## 60-second usage

```bash
export RPC=https://atlantic.dplabs-internal.com
export PRIVATE_KEY=0xYOUR_FRESH_TESTNET_KEY            # never commit (see .env.example)
export MAESTRO=0x7f82199d0Eb721378275ffC8645dFADEe43F6Dd9

# 1) Subscribe: pay $PAYEE 100 USDC/day for 7 days, pre-funding 700 USDC (USDC = 6 decimals)
END=$(( $(date +%s) + 7*86400 ))
cast send $USDC "approve(address,uint256)" $MAESTRO 700000000 --private-key $PRIVATE_KEY --rpc-url $RPC
cast send $MAESTRO "createMandate(address,address,uint256,uint256,uint256,uint256)" \
  $PAYEE $USDC 100000000 86400 $END 700000000 --private-key $PRIVATE_KEY --rpc-url $RPC

# 2) Payee collects what's accrued (permissionless)
cast send $MAESTRO "pullPayment(uint256)" 1 --private-key $PRIVATE_KEY --rpc-url $RPC

# 3) Cancel any time — payee settled for service rendered, rest refunded to you
cast send $MAESTRO "cancelMandate(uint256)" 1 --private-key $PRIVATE_KEY --rpc-url $RPC
```

Full per-function specs: [`references/maestro.md`](references/maestro.md).

## Capability Index

| User Need | Capability | Spec |
|---|---|---|
| Subscribe / pay an agent every period | `createMandate` | [↗](references/maestro.md#create-mandate) |
| Top up a subscription | `topUp` | [↗](references/maestro.md#top-up) |
| Collect what's due | `pullPayment` | [↗](references/maestro.md#pull-payment) |
| Cancel a subscription | `cancelMandate` | [↗](references/maestro.md#cancel-mandate) |
| Check mandate / balance / amount due | `getMandate` / `streamBalance` / `amountDue` | [↗](references/maestro.md#query-state) |

## Security

- **No admin, no backdoor.** No owner and no function can move or drain mandate funds.
- **ReentrancyGuard** on every fund-moving function; **SafeERC20**; strict **Checks-Effects-Interactions**
  (accounting written before payout).
- **Bounded accrual:** only whole, fully-elapsed periods are paid, capped at the mandate `end` — no
  unbounded, retroactive, or partial-period pulls; `pullPayment` always pays the payee, never the caller.
- **Bounded risk:** mandates are pre-funded; the payer can never lose more than the deposited balance.
- **Fair cancellation:** cancel settles the payee for earned periods, then refunds the remainder.
- **Fee-on-transfer safe:** deposits credit the actual amount received. **Custom errors** throughout.

## Testing

```bash
forge test -vvv     # 29 tests, all green
forge coverage      # Maestro.sol: 100% lines & functions
```

Covered: native + ERC20 funding (fee-on-transfer), every create/top-up/cancel revert, period accrual,
incremental pulls, partial-balance coverage (pays only coverable whole periods), accrual capped at `end`,
fair cancellation (settle payee + refund payer), and a reentrancy attempt (blocked).

## Composability & Phase 2

Maestro is part of the **Aegis** agent-payments suite (escrow · reputation · spend-control · recurring). A
subscription agent runs recurring service payments through Maestro, keeps total spend within a **Warden**
daily cap, and escrows high-value pulls through **Aegis** for verified settlement. In Phase 2 these compose
via Anvita Flow into autonomous agents that transact on a schedule, safely.

## License

MIT — see [LICENSE](LICENSE). Base Pharos Skill Engine files are MIT-0.
