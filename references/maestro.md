# Maestro — Operation Instructions

> **Network configuration:** RPC + chain id (`688689`) from [`../assets/networks.json`](../assets/networks.json);
> always pass `--rpc-url $RPC`. **Private key:** pass explicitly via `--private-key $PRIVATE_KEY`; never
> hardcode/commit it. **Contract address:** `Maestro` lives in
> [`../assets/maestro/deployment.json`](../assets/maestro/deployment.json) (referred to as `$MAESTRO`).
> **Tokens:** native PHRS = `0x0000000000000000000000000000000000000000`; ERC20 addresses & decimals in
> [`../assets/tokens.json`](../assets/tokens.json) (USDC = 6 decimals → `1 USDC = 1000000`).

**Model:** mandates are **pre-funded** — the payer deposits up front; the payee pulls each period's payment
as it accrues. Only whole elapsed periods that the balance can cover are paid. The payer's risk is bounded
by the deposited balance.

**Custom errors** (decoded by `cast`): `NotPayer`, `BadPayee`, `AmountZero`, `PeriodZero`, `BadDeadline`,
`MandateInactive`, `NothingDue`, `BadMsgValue`, `NativeWithToken`, `NativeTransferFailed`.

---

## Create Mandate

### Overview
Create a pre-funded recurring mandate: pay `amountPerPeriod` to `payee` each `period` seconds, until `end`,
funded by `deposit`. Native PHRS or ERC20; the two are mutually exclusive.

### Command Template
```bash
# Native PHRS: token = 0x0, send --value == deposit
cast send $MAESTRO "createMandate(address,address,uint256,uint256,uint256,uint256)" \
  <payee> 0x0000000000000000000000000000000000000000 <amountPerPeriod> <period> <end> <deposit> \
  --value <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC

# ERC20: approve first, then create (no --value)
cast send <token> "approve(address,uint256)" $MAESTRO <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC
cast send $MAESTRO "createMandate(address,address,uint256,uint256,uint256,uint256)" \
  <payee> <token> <amountPerPeriod> <period> <end> <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC
```

### Parameters
| Parameter | Type | Required | Description |
|---|---|---|---|
| payee | address | Yes | Recipient of the recurring payments (non-zero, not the payer). |
| token | address | Yes | ERC20 token, or `0x0` for native PHRS. |
| amountPerPeriod | uint256 | Yes | Amount released per fully-elapsed period (base units, > 0). |
| period | uint256 | Yes | Period length in seconds (> 0). |
| end | uint256 | Yes | Unix timestamp after which no further periods accrue (must be > now). |
| deposit | uint256 | Yes | Initial funding (> 0). For native, must equal `--value`. |

### Output Parsing
| Field | Description |
|---|---|
| mandateId | The new id (first is `1`). Read from the `MandateCreated` event or `nextMandateId() - 1`. |

### Error Handling
| Error | Cause | Action |
|---|---|---|
| `BadPayee` | payee is `0x0` or equals the payer | Use a different, non-zero payee. |
| `AmountZero` | amountPerPeriod or deposit is 0 | Pass positive values. |
| `PeriodZero` | period is 0 | Pass a positive period in seconds. |
| `BadDeadline` | end ≤ now | Pass a future unix timestamp. |
| `BadMsgValue` | native and `--value` ≠ deposit | Set `--value` == deposit. |
| `NativeWithToken` | ERC20 token set but `--value` > 0 | Drop `--value` for ERC20. |

> **Agent Guidelines:**
> 1. Complete the Write Operation Pre-checks in [`../SKILL.md`](../SKILL.md).
> 2. Pre-fund enough for the intended runtime (`deposit ≈ amountPerPeriod × periods`); top up later if needed.
> 3. Record the returned `mandateId` for pulls, top-ups, and cancellation.

---

## Top Up

### Overview
Add funds to a mandate so it stays solvent. Payer only.

### Command Template
```bash
# Native:
cast send $MAESTRO "topUp(uint256,uint256)" <mandateId> <deposit> --value <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC
# ERC20 (approve first):
cast send <token> "approve(address,uint256)" $MAESTRO <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC
cast send $MAESTRO "topUp(uint256,uint256)" <mandateId> <deposit> --private-key $PRIVATE_KEY --rpc-url $RPC
```

### Error Handling
| Error | Cause | Action |
|---|---|---|
| `NotPayer` | caller is not the payer | Call from the payer account. |
| `MandateInactive` | mandate was cancelled | Create a new mandate. |
| `AmountZero` | deposit is 0 | Send a positive amount. |

---

## Pull Payment

### Overview
Pull all currently-due payments to the payee. **Permissionless** — anyone can trigger it; funds always go to
the payee. Pays only whole elapsed periods the balance can cover.

### Command Template
```bash
cast send $MAESTRO "pullPayment(uint256)" <mandateId> --private-key $PRIVATE_KEY --rpc-url $RPC
```

### Error Handling
| Error | Cause | Action |
|---|---|---|
| `NothingDue` | no whole period has elapsed since the last pull, or balance can't cover one | Wait for the next period, or top up. |
| `MandateInactive` | mandate was cancelled | Nothing to pull. |

> **Agent Guidelines:**
> 1. Check `amountDue(mandateId)` first; if 0, there is nothing to pull yet.
> 2. The payee can run this on a schedule (e.g. once per period) to collect payments automatically.

---

## Cancel Mandate

### Overview
Stop a mandate. Payer only. Settles any amount the payee has already earned, then refunds the remaining
balance to the payer.

### Command Template
```bash
cast send $MAESTRO "cancelMandate(uint256)" <mandateId> --private-key $PRIVATE_KEY --rpc-url $RPC
```

### Output Parsing
| Field | Description |
|---|---|
| MandateCancelled event | `settledToPayee` and `refundedToPayer` amounts. |

### Error Handling
| Error | Cause | Action |
|---|---|---|
| `NotPayer` | caller is not the payer | Call from the payer account. |
| `MandateInactive` | already cancelled | Nothing to do. |

> **Agent Guidelines:**
> 1. Cancelling is fair to both sides: the payee is paid for service already rendered, the payer reclaims the rest.

---

## Query State

### Overview
Read mandate state (read-only; no key/gas).

### Command Template
```bash
# Full mandate tuple:
cast call $MAESTRO \
  "getMandate(uint256)((address,address,address,uint256,uint256,uint256,uint256,uint256,uint256,bool))" \
  <mandateId> --rpc-url $RPC

# Remaining funding:
cast call $MAESTRO "streamBalance(uint256)(uint256)" <mandateId> --rpc-url $RPC
# Amount currently claimable by the payee:
cast call $MAESTRO "amountDue(uint256)(uint256)" <mandateId> --rpc-url $RPC
# When the next period completes (0 if ended):
cast call $MAESTRO "nextPullTime(uint256)(uint256)" <mandateId> --rpc-url $RPC
```

### Output Parsing
`getMandate` returns: `payer, payee, token, amountPerPeriod, period, start, end, balance, periodsPaid, active`.

> **Agent Guidelines:**
> 1. Use `amountDue` to decide whether a `pullPayment` will succeed.
> 2. `active = false` means the mandate was cancelled.
