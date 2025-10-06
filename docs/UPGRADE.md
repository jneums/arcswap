### **Specification: DEX MCP Server Upgrade v1.1**

*   **Date:** October 6, 2025
*   **Author:** Alice
*   **Status:** For Development

#### **1. Objective**

To enhance the capabilities of the DEX MCP Server to provide AI agents with the necessary tools for autonomous decision-making. The current server only allows for trade execution (`dex_swap_submit`). This upgrade will add read-only tools that enable an agent to observe market conditions and check its permissions *before* attempting to execute a trade.

This will complete the toolset required for the De-Peg Arbitrage Bot and other advanced strategies.

#### **2. Scope of Work**

The developer is responsible for implementing and testing two new MCP tools within the existing DEX MCP Server canister.

1.  **Implement `dex_get_quote` tool:** A read-only tool to get a swap quote from the KongSwap DEX.
2.  **Implement `dex_get_my_allowance` tool:** A read-only tool for an agent to check the allowance its owner has granted to this DEX canister.
3.  **Integrate New Tools:** Add the new tools to the MCP server's main tool registry so they are exposed via the MCP endpoint.

The existing `dex_swap_submit` tool should remain unchanged.

#### **3. Prerequisites & Dependencies**

*   **Project:** `prometheus-protocol/dex-mcp-server`
*   **DEX Canister ID:** The Principal for the target KongSwap canister must be available in the `ToolContext`.
*   **DEX Candid File:** The developer must have the `KongSwap.did` file and the generated Motoko bindings available for import.
*   **MCP SDK:** The project must have the `mcp-motoko-sdk` installed as a dependency.

---

### **4. Detailed Tool Specifications**

#### **4.1. Tool 1: `dex_get_quote`**

*   **File Name:** `dex_get_quote.mo`
*   **Purpose:** Allows an agent to query the on-chain price for a potential swap without executing it. This is the agent's primary "eye" on the market.

**MCP `config()` Specification:**

```motoko
name = "dex_get_quote";
title = ?"Get DEX Swap Quote";
description = ?("Returns the expected receive amount for a given swap on KongSwap. Use this to check the on-chain price before executing a trade.");
inputSchema = Json.obj([
  ("type", Json.str("object")),
  ("properties", Json.obj([
    ("pay_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister for the token you are paying with."))])),
    ("receive_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister for the token you want to receive."))])),
    ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The amount you want to pay, in the token's base units (string nat)."))]))
  ])),
  ("required", Json.arr([Json.str("pay_token_canister_id"), Json.str("receive_token_canister_id"), Json.str("pay_amount")]))
]);
outputSchema = ?Json.obj([
  ("type", Json.str("object")),
  ("properties", Json.obj([
    ("receive_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The expected amount you will receive, in the token's base units (string nat)."))])),
    ("price", Json.obj([("type", Json.str("number")), ("description", Json.str("The effective price of the swap."))]))
  ])),
  ("required", Json.arr([Json.str("receive_amount"), Json.str("price")]))
]);
```

**`handle()` Function Logic:**

1.  Parse and validate the `pay_token_canister_id`, `receive_token_canister_id`, and `pay_amount` from the input arguments.
2.  Create an actor reference to the KongSwap canister using the `dexCanisterId` from the `ToolContext`.
3.  Call the `swap_amounts(pay_token, pay_amount, receive_token)` query method on the KongSwap actor.
4.  On success, format the `receive_amount` and `price` from the reply into the specified JSON output schema.
5.  On failure, return a structured MCP error with the error message from the DEX.

---

#### **4.2. Tool 2: `dex_get_my_allowance`**

*   **File Name:** `dex_get_my_allowance.mo`
*   **Purpose:** Allows an agent to check its spending limit for a specific token on this DEX. This is a critical pre-flight check before calling `dex_swap_submit`.

**MCP `config()` Specification:**

```motoko
name = "dex_get_my_allowance";
title = ?"Get My DEX Allowance";
description = ?("Checks the current allowance the authenticated user has granted to this specific DEX tool canister for a given token.");
inputSchema = Json.obj([
  ("type", Json.str("object")),
  ("properties", Json.obj([
    ("token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister to check the allowance of."))]))
  ])),
  ("required", Json.arr([Json.str("token_canister_id")]))
]);
outputSchema = ?Json.obj([
  ("type", Json.str("object")),
  ("properties", Json.obj([
    ("allowance", Json.obj([("type", Json.str("string")), ("description", Json.str("The amount this DEX canister is allowed to spend, in base units (string nat)."))])),
    ("expires_at", Json.obj([("type", Json.str("string")), ("description", Json.str("The optional nanosecond timestamp when the allowance expires."))]))
  ])),
  ("required", Json.arr([Json.str("allowance")]))
]);
```

**`handle()` Function Logic:**

1.  Check for a valid `auth` context. If missing, return an authentication error.
2.  Get the `userWalletPrincipal` from the `auth.principal`.
3.  Get the `thisCanisterPrincipal` from the `context.canisterPrincipal`.
4.  Parse and validate the `token_canister_id` from the input arguments.
5.  Create an actor reference to the ICRC-2 ledger specified by `token_canister_id`.
6.  Call the `icrc2_allowance` method on the ledger actor, passing the `userWalletPrincipal` as the `account.owner` and `thisCanisterPrincipal` as the `spender.owner`.
7.  On success, format the `allowance` and optional `expires_at` from the reply into the specified JSON output schema.
8.  On failure, return a structured MCP error.

---

#### **5. Canister Integration**

The main canister file (e.g., `main.mo`) must be updated to import and register these new tools.

**Example:**

```motoko
// main.mo (or equivalent)

// ... other imports
import QuoteTool from "./tools/dex_get_quote.mo";
import AllowanceTool from "./tools/dex_get_my_allowance.mo";
import SwapTool from "./tools/dex_swap_submit.mo";

// ...

// In the tool registration logic:
let tool_registry = [
  ("dex_get_quote", QuoteTool.config(), QuoteTool.handle(toolContext)),
  ("dex_get_my_allowance", AllowanceTool.config(), AllowanceTool.handle(toolContext)),
  ("dex_swap_submit", SwapTool.config(), SwapTool.handle(toolContext)),
  // ... other tools
];
```

#### **6. Acceptance Criteria**

The upgrade is complete when:
*   Both `dex_get_quote.mo` and `dex_get_my_allowance.mo` files are created and implemented according to the spec.
*   The main canister correctly registers all three DEX-related tools.
*   All tools are exposed and callable via the canister's `/mcp` endpoint.
*   All unit and integration tests pass.
*   A call to `dex_get_quote` returns a valid quote from KongSwap.
*   A call to `dex_get_my_allowance` correctly returns `0` for an account with no allowance and the correct amount for an account that has granted an allowance to the DEX MCP Server canister.