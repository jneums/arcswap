# ArcSwap

An MCP server that lets AI agents quote, route, and execute token swaps on the Internet Computer—without taking custody. ArcSwap coordinates with your wallet (e.g., Synapse Fund) and a DEX canister to perform safe, allowance-capped trades.

[![Build Status](https://img.shields.io/badge/build-passing-brightgreen)](https://github.com/your-repo/arcswap)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)
[![Version](https://img.shields.io/badge/version-0.1.0-blue.svg)](https://github.com/your-repo/arcswap)

What ArcSwap is
- A Global MCP server (deployment_type: global).
- Custodyless: it never holds your funds. It spends via allowance (ICRC‑2) you grant to ArcSwap.
- Purpose-built tools for quotes, swap submission, status, and claims.

Why allowance
- You cap ArcSwap’s spending (e.g., 100 USDC).
- ArcSwap pulls only what it needs per trade via icrc2_transfer_from.
- You can revoke or change the allowance at any time.

How it works (v0)
1) Quote via the DEX: ArcSwap asks the DEX canister for a swap quote and funding address.
2) Spend via allowance: ArcSwap pulls the exact pay_amount from your wallet to the DEX pay address (using transfer_from).
3) Submit the swap: ArcSwap calls the DEX with pay_tx_id referencing the funding transfer. Proceeds are sent directly to your wallet.

Quick Start (Local)

Prerequisites
- DFX (Canister SDK)
- Node.js 18+ and npm
- MOPS (Motoko Package Manager)

1) Install dependencies
- Clone and install:
  - git clone https://github.com/your-repo/arcswap.git
  - cd arcswap
  - npm install
  - npm run mops:install

2) Start replica and deploy
- Start local IC:
  - npm run start
- Deploy ArcSwap (sets your current dfx identity as the admin for API keys):
  - npm run deploy
- Save the ArcSwap canister ID:
  - dfx canister id arcswap

3) Create an API key (for MCP auth)
- Generate a key you’ll use in MCP requests:
  - dfx canister call $(dfx canister id arcswap) create_my_api_key '("Local Test Key", vec {})'
- Copy the returned API key. This is shown only once.

4) Grant ArcSwap an allowance from your wallet (Synapse Fund)
- In your Synapse Fund, approve ArcSwap as a spender on the pay token’s ledger (e.g., USDC):
  - Using MCP Inspector against Synapse Fund, call icrc2_approve with:
    - ledger_canister_id: <USDC_LEDGER_ID>
    - spender: <ARCSWAP_CANISTER_ID>
    - amount: allowance in base units (e.g., 100 USDC = 100_000_000 if 6 decimals)
    - expires_at: optional
- You can also revoke later by approving amount 0.

5) Test with the MCP Inspector
- Launch:
  - npm run inspector
- Connect to ArcSwap:
  - URL: http://localhost:4943/mcp?canister=<ARCSWAP_CANISTER_ID>
- Authenticate:
  - Add header x-api-key with your API key (enable the toggle).
- Tools to try:
  - dex_quote_swap
  - dex_swap_submit
  - dex_swap_status
  - dex_claim

Basic Flow in the Inspector

A) Quote
- Tool: dex_quote_swap
- Input:
  - dex_canister_id: the DEX router canister you’re integrating
  - pay_token: e.g., "USDC"
  - pay_amount: base units (e.g., 10 USDC = 10_000_000 if 6 decimals)
  - receive_token: e.g., "ckBTC"
  - max_slippage_bps: e.g., 50 (0.50%)
- Output includes:
  - session_id
  - pay_address (where funds should go)
  - mid_price, price, receive_estimate
  - expires_at_ns

B) Submit the swap (allowance/pull)
- Ensure your Synapse Fund approved ArcSwap for at least pay_amount + fee.
- Tool: dex_swap_submit
- Input:
  - session_id: from the quote
  - dex_canister_id
  - pay_token, pay_amount, receive_token
  - max_slippage_bps (same or tighter than quote)
  - ledger_canister_id: the ICRC ledger for pay_token (e.g., USDC)
  - wallet_principal: your wallet principal (e.g., Synapse Fund canister principal)
  - receive_address: your wallet address to receive proceeds (often your wallet principal text; ArcSwap will adapt if account-id is required)
- ArcSwap will:
  - Fetch current fee from the ledger
  - Do icrc2_transfer_from from your wallet to the DEX pay address
  - Call DEX swap with pay_tx_id = BlockIndex from the transfer
- Output includes:
  - request_id
  - status
  - receive_symbol
  - claim_ids (if any)

C) Track status
- Tool: dex_swap_status
- Input: dex_canister_id, request_id
- Output: full SwapReply from the DEX (txs, status, etc.)

D) Claim (if needed)
- Tool: dex_claim
- Input: dex_canister_id, claim_id
- Output: ClaimReply (transfers for settlement)

MCP Tool Reference (v0)

- dex_quote_swap
  - Input:
    - dex_canister_id (string principal)
    - pay_token (string)
    - pay_amount (string nat, base units)
    - receive_token (string)
    - max_slippage_bps (string nat)
  - Output:
    - session_id (string)
    - pay_address (string)
    - pay_symbol, receive_symbol (string)
    - receive_estimate (string nat)
    - mid_price, price (number)
    - expires_at_ns (string nat)

- dex_swap_submit (auth required: x-api-key)
  - Input:
    - session_id
    - dex_canister_id
    - pay_token, pay_amount, receive_token
    - max_slippage_bps
    - ledger_canister_id
    - wallet_principal
    - receive_address
  - Behavior:
    - Validates session, slippage, allowlists, per-trade caps
    - Calls icrc2_transfer_from (ArcSwap is spender) to DEX pay_address
    - Submits swap(pay_tx_id = BlockIndex)
  - Output:
    - request_id (string)
    - status (string)
    - receive_symbol (string)
    - claim_ids (array of strings)

- dex_swap_status
  - Input:
    - dex_canister_id
    - request_id
  - Output:
    - SwapReply (status, txs, amounts, fees, claim_ids)

- dex_claim (auth required)
  - Input:
    - dex_canister_id
    - claim_id
  - Output:
    - ClaimReply (settlement details)

Security and Safety

- Custodyless: ArcSwap never holds balances.
- Allowance caps: Trades are bounded by your ICRC‑2 allowance to ArcSwap.
- Guardrails (configurable in code for v0):
  - Allowed token/pool lists
  - Per-trade maximum and daily notional cap
  - Required max_slippage_bps
- Revoke anytime: Approve 0 amount or set expiry. Consider using short-lived approvals for tighter control.
- Authentication: Protected methods require x-api-key. For production, enable OAuth alongside API keys.

Notes and Compatibility

- Address formats: Some DEX routes return principal owners for ICRC ledgers; others may use account identifiers. ArcSwap detects and converts where possible.
- Push mode (no allowance): If you prefer not to approve ArcSwap, you can fund the DEX pay address from your wallet first, then call dex_swap_submit with pay_tx_id. This is an alternate flow we can enable as a separate tool.
- Decimals: Always pass amounts in base units (respect token decimals).
