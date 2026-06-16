---
name: pharos-skill-engine
description: >
  REQUIRED for any Pharos blockchain task. This skill contains the RPC endpoints, chain IDs, explorer URLs, and token addresses needed to run cast/forge commands on Pharos — without reading it you will use wrong network config. Invoke whenever the user mentions "pharos", "PHRS", "PROS", "atlantic-testnet", or wants to do anything on the Pharos network: check balances, query transactions, call contracts, send transfers, deploy or verify Solidity contracts, run batch airdrops, or generate Web3 scripts targeting Pharos Chain / Pharos Network. Also includes the Maestro extension — recurring / streaming payment mandates for x402 (pre-fund a mandate, pay an agent a fixed amount per period until cancelled, top up or cancel any time). Do not attempt Pharos on-chain operations without this skill.
version: 0.1.0
requires:
  anyBins:
  - cast
  - forge
---

# Pharos Chain Skills

Developer toolkit for the Pharos blockchain. Perform on-chain queries, send transactions, deploy and verify contracts via Foundry (`cast` / `forge`) CLI commands.

> **Extended with Maestro** — recurring / streaming payment mandates on top of the base engine: pre-fund a
> mandate and pay an agent a fixed amount per period until cancelled (x402 is natively per-call). See the
> [Maestro Skill](#maestro--recurring--streaming-payment-mandates) section and
> [`references/maestro.md`](references/maestro.md).

## Prerequisites

1. **Install Foundry** (MANDATORY — MUST be done before ANY other action):
   - The Agent MUST first run `which cast` to check if Foundry is installed.
   - If `cast` is NOT found, the Agent MUST immediately run the following installation commands. **Do NOT skip installation. Do NOT fall back to curl/JSON-RPC as a workaround. Do NOT proceed with any other task until Foundry is installed.**
     ```bash
     curl -L https://foundry.paradigm.xyz | bash
     ```
     Then run:
     ```bash
     source ~/.zshenv && foundryup
     ```
     Then verify with:
     ```bash
     cast --version
     ```
   - If installation fails, inform the user and STOP. Do not attempt alternative approaches.
2. **Configure Private Key**: Write operations (sending transactions, deploying contracts) require a private key, provided via one of the following:
   - Command argument: `--private-key <your_private_key>`
   - Environment variable: `$PRIVATE_KEY`

## Network Configuration

Network information is stored in `assets/networks.json`, containing both the Atlantic testnet and mainnet chains.

- **Default Network**: Atlantic testnet (`atlantic-testnet`). Used when the user does not specify a network.
- **Switching Networks**: When the user specifies `mainnet`, read the corresponding entry's `rpcUrl` from `assets/networks.json`.
- **Usage**: Read `assets/networks.json` and fill the target network's `rpcUrl` into each command's `--rpc-url` parameter. Contract verification also requires `chainId` and `explorerApiUrl`.

```bash
# Example: reading network configuration
RPC_URL=$(jq -r '.networks[] | select(.name=="atlantic-testnet") | .rpcUrl' assets/networks.json)
```

## Capability Index

Load the corresponding reference file based on user needs to get full command templates.

| User Need | Capability | Detailed Instructions |
|-----------|------------|----------------------|
| View wallet portfolio / asset overview | `cast balance` + `cast call` (batch query all known tokens) | → `references/query.md#address-portfolio-wallet-asset-overview` |
| Query address balance | `cast balance` / `cast call` | → `references/query.md#balance-query` |
| Query transaction status | `cast tx` / `cast receipt` | → `references/query.md#transaction-query` |
| Call contract read-only method | `cast call` | → `references/query.md#contract-read-only-call` |
| Send transaction (native transfer) | `cast send` | → `references/transaction.md#native-token-transfer` |
| Call contract write method | `cast send` | → `references/transaction.md#contract-write-call` |
| Estimate Gas | `cast estimate` | → `references/transaction.md#gas-estimation` |
| Deploy contract | `forge script` (auto-generate deploy script) | → `references/contract.md#deploy-contract-forge-script` |
| Verify contract | `forge verify-contract` | → `references/contract.md#verify-contract` |
| One-click ERC20 deploy | `forge script` + built-in ERC20 template | → `references/contract.md#erc20-one-click-deploy-built-in-template` |
| Batch transfer / Airdrop | `forge script` (auto-generate airdrop script, three-tier auto mode, hardened Distributor contract) | → `references/transaction.md#batch-transfer--airdrop` |
| Generate contract interaction scripts (read/write methods, JS/TS/Python) | Script_Generator (Agent auto-generates) | → `references/script-gen.md` |
| Subscribe / pay an agent every period / recurring payment | `cast send createMandate(...)` | → `references/maestro.md#create-mandate` |
| Top up a subscription / add funds to a mandate | `cast send topUp(...)` | → `references/maestro.md#top-up` |
| Collect / pull what's due on a mandate | `cast send pullPayment(...)` | → `references/maestro.md#pull-payment` |
| Cancel a subscription / stop recurring payments | `cast send cancelMandate(...)` | → `references/maestro.md#cancel-mandate` |
| Check a mandate / remaining balance / amount due | `cast call getMandate(...)` | → `references/maestro.md#query-state` |

## Maestro — Recurring & Streaming Payment Mandates

**x402 is per-call; Maestro makes it recurring.** A payer pre-funds a mandate (native PHRS or ERC20) and
sets an amount-per-period; the payee can pull each period's payment as it accrues. The payer can top up or
cancel any time — cancel first settles what the payee has earned, then refunds the rest. Because mandates
are pre-funded, the payer's risk is bounded by the deposited balance (no standing wallet allowance).

Deployed + verified on Pharos Atlantic (`atlantic-testnet`, chain `688689`):

| Contract | Address |
|---|---|
| Maestro | `0x7f82199d0Eb721378275ffC8645dFADEe43F6Dd9` |

Address + ABI: [`assets/maestro/`](assets/maestro/). Per-function command specs:
[`references/maestro.md`](references/maestro.md).

### Maestro usage examples

```text
# 1. Create a recurring subscription
On Pharos atlantic-testnet, pay data-agent {payee_addr} {amount} USDC every day for {n} days — pre-fund it now.

# 2. Pull what's due
Collect the payments due so far on mandate {mandateId} on Pharos atlantic-testnet.

# 3. Top up
Add {amount} USDC to mandate {mandateId} so it doesn't run dry.

# 4. Cancel
Cancel mandate {mandateId} on Pharos atlantic-testnet and refund my unused balance.

# 5. Check status
How much is due and how much funding is left on mandate {mandateId}?
```

Maestro composes with the **Warden** spend-guardrail (keep recurring spend within a daily cap) and the
**Aegis** escrow Skill (escrow high-value pulls for verified settlement).

## General Error Handling

| Error Scenario | CLI Error Signature | Handling |
|---------------|--------------------|---------| 
| Invalid address format | `invalid address` | Prompt to check address format (0x + 40 hex characters) |
| Transaction hash not found | `transaction not found` | Prompt that transaction was not found, suggest checking the hash |
| No contract code at address | Empty return value | Prompt that target address has no contract code |
| Call revert | `execution reverted` | Extract and display revert reason |
| Private key not configured | Command missing `--private-key` | Prompt user to configure private key (argument or environment variable) |
| Insufficient balance | `insufficient funds` | Prompt insufficient balance, show current balance |
| Nonce conflict | `nonce too low` | Suggest waiting or manually specifying nonce |
| Missing network config | `assets/networks.json` unreadable | Prompt that config file is missing or has invalid format |
| Unsupported network | Network name not in config list | Prompt that only `atlantic-testnet` and `mainnet` are supported |

Maestro revert reasons are custom errors (e.g. `NothingDue`, `NotPayer`, `MandateInactive`) documented in
[`references/maestro.md`](references/maestro.md).

## Security Reminders

- **Private Key Protection**: Never expose private keys in logs, chat history, or version control. Store the private key in the `$PRIVATE_KEY` environment variable and reference it explicitly in commands via `--private-key $PRIVATE_KEY`. Note: `forge` / `cast` do not automatically read environment variables; they must be explicitly passed as command arguments.
- **Network Confirmation**: Before executing write operations, the Agent must clearly inform the user of the target network (testnet or mainnet). Mainnet operations require a prominent warning and user re-confirmation to prevent accidental operations.

## Write Operation Pre-checks (Required for All Write Operations)

For all operations requiring a private key, the Agent must automatically complete the following before execution:

### 1. Private Key Check

```bash
[ -n "$PRIVATE_KEY" ] && echo "PRIVATE_KEY is set" || echo "PRIVATE_KEY is not set"
```

- If **not set**: Prompt the user to configure via `export PRIVATE_KEY=<your_private_key>`, do not proceed.
- If **set**: Continue.

### 2. Derive Public Address and Confirm with User

```bash
cast wallet address --private-key $PRIVATE_KEY
```

### 3. Network Confirmation (Must Clearly Inform User)

Read the target network from `assets/networks.json`; default is `atlantic-testnet`. For `mainnet`, prominently warn and require re-confirmation.

### 4. Automatic Balance Check

After confirming account and network, query the balance before proceeding.
