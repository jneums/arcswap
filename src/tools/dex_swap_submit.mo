import McpTypes "mo:mcp-motoko-sdk/mcp/Types";
import AuthTypes "mo:mcp-motoko-sdk/auth/Types";
import Result "mo:base/Result";
import Principal "mo:base/Principal";
import ICRC2 "mo:icrc2-types";
import Json "mo:json";
import Nat "mo:base/Nat";
import Nat64 "mo:base/Nat64";
import Int "mo:base/Int";
import Float "mo:base/Float";
import Time "mo:base/Time";
import Debug "mo:base/Debug";
import Error "mo:base/Error";
import Array "mo:base/Array";

import ToolContext "ToolContext";

// Replace with your actual import path for the generated DEX binding
import KongSwap "../KongSwap";

module {

  // Tool schema
  public func config() : McpTypes.Tool = {
    name = "dex_swap_submit";
    title = ?"Execute Swap (via Allowance)";
    description = ?(
      "Quotes, pulls funds via ICRC-2 transfer_from using the allowance granted to ArcSwap, " #
      "and submits the swap to the DEX. Proceeds are sent directly to the provided receive address."
    );
    payment = null;
    inputSchema = Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("dex_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("DEX/router canister principal."))])), ("ledger_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger principal for the pay token (e.g., USDC)."))])), ("wallet_principal", Json.obj([("type", Json.str("string")), ("description", Json.str("Wallet owner principal (e.g., Synapse Fund canister principal). ArcSwap must be approved as spender on this ledger."))])), ("pay_token", Json.obj([("type", Json.str("string"))])), ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("Amount in base units (as string nat)."))])), ("receive_token", Json.obj([("type", Json.str("string"))])), ("max_slippage_bps", Json.obj([("type", Json.str("string")), ("description", Json.str("Max slippage in basis points (e.g., 50 = 0.50%)."))])), ("receive_address", Json.obj([("type", Json.str("string")), ("description", Json.str("Optional receive address text; defaults to wallet_principal text."))]))])),
      ("required", Json.arr([Json.str("dex_canister_id"), Json.str("ledger_canister_id"), Json.str("wallet_principal"), Json.str("pay_token"), Json.str("pay_amount"), Json.str("receive_token"), Json.str("max_slippage_bps")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("request_id", Json.obj([("type", Json.str("string"))])), ("status", Json.obj([("type", Json.str("string"))])), ("pay_address", Json.obj([("type", Json.str("string"))])), ("block_index", Json.obj([("type", Json.str("string"))])), ("receive_symbol", Json.obj([("type", Json.str("string"))])), ("claim_ids", Json.obj([("type", Json.str("array")), ("items", Json.obj([("type", Json.str("string"))]))]))])),
      ("required", Json.arr([Json.str("request_id"), Json.str("status"), Json.str("pay_address"), Json.str("block_index")])),
    ]);
  };

  public func handle(context : ToolContext.ToolContext) : (_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) -> async () {

    func(_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) : async () {

      // Authorization (this spends allowance, so require authenticated owner)
      switch (ToolContext.checkOwnerAuth(context, _auth)) {
        case (#err(msg)) { return ToolContext.makeUnauthorizedError(msg, cb) };
        case (#ok(())) {};
      };

      // Utility error/success
      func makeError(message : Text) {
        cb(#ok({ content = [#text({ text = message })]; isError = true; structuredContent = null }));
      };
      func ok(structured : Json.Json) {
        cb(#ok({ content = [#text({ text = Json.stringify(structured, null) })]; isError = false; structuredContent = ?structured }));
      };

      // Parse inputs
      let dex_canister_id = switch (Json.getAsText(_args, "dex_canister_id")) {
        case (#ok t) { Principal.fromText(t) };
        case _ { return makeError("Missing 'dex_canister_id'") };
      };
      let ledger_canister_id = switch (Json.getAsText(_args, "ledger_canister_id")) {
        case (#ok t) { Principal.fromText(t) };
        case _ { return makeError("Missing 'ledger_canister_id'") };
      };
      let wallet_owner = switch (Json.getAsText(_args, "wallet_principal")) {
        case (#ok t) { Principal.fromText(t) };
        case _ { return makeError("Missing 'wallet_principal'") };
      };
      let pay_token = switch (Json.getAsText(_args, "pay_token")) {
        case (#ok t) t;
        case _ return makeError("Missing 'pay_token'");
      };
      let receive_token = switch (Json.getAsText(_args, "receive_token")) {
        case (#ok t) t;
        case _ return makeError("Missing 'receive_token'");
      };
      let pay_amount : Nat = switch (Json.getAsText(_args, "pay_amount")) {
        case (#ok s) {
          switch (Nat.fromText(s)) {
            case (?n) n;
            case null return makeError("Invalid 'pay_amount'");
          };
        };
        case _ return makeError("Missing 'pay_amount'");
      };
      let max_slippage_bps : Nat = switch (Json.getAsText(_args, "max_slippage_bps")) {
        case (#ok s) {
          switch (Nat.fromText(s)) {
            case (?n) n;
            case null return makeError("Invalid 'max_slippage_bps'");
          };
        };
        case _ return makeError("Missing 'max_slippage_bps'");
      };
      let receive_address_override : ?Text = switch (Json.getAsText(_args, "receive_address")) {
        case (#ok t) ?t;
        case _ null;
      };

      let dex = actor (Principal.toText(dex_canister_id)) : KongSwap.Self;
      let ledger = actor (Principal.toText(ledger_canister_id)) : ICRC2.Service;

      // 1) Quote to get pay_address (and sanity info)
      let quoteRes = await dex.swap_amounts(pay_token, pay_amount, receive_token);
      let quote = switch (quoteRes) {
        case (#Ok q) q;
        case (#Err e) { return makeError("Quote error: " # e) };
      };
      let pay_address_text = quote.pay_address;

      // 2) Fee and allowance checks
      let fee = await ledger.icrc1_fee();

      let allowanceReply = await ledger.icrc2_allowance({
        account = { owner = wallet_owner; subaccount = null };
        spender = {
          owner = context.canisterPrincipal;
          subaccount = null;
        };
      });

      if (allowanceReply.allowance < (pay_amount + fee)) {
        return makeError("Insufficient allowance for pay_amount + fee");
      };

      // 3) Pull funds via transfer_from to the DEX pay address
      // Assumes pay_address_text is a principal text. If not, add an account-id -> Account converter here.
      let pay_to_principal = Principal.fromText(pay_address_text);

      let tfArgs : ICRC2.TransferFromArgs = {
        spender_subaccount = null;
        from = { owner = wallet_owner; subaccount = null };
        to = { owner = pay_to_principal; subaccount = null };
        amount = pay_amount;
        fee = ?fee;
        memo = null;
        created_at_time = ?Nat64.fromNat(Int.abs(Time.now()));
      };

      let tfRes = await ledger.icrc2_transfer_from(tfArgs);
      let block_index = switch (tfRes) {
        case (#Ok idx) idx;
        case (#Err err) {
          let msg = "transfer_from failed: " # debug_show (err);
          Debug.print(msg);
          return makeError(msg);
        };
      };

      // 4) Submit the swap (reference payment)
      let receive_address_text : Text = switch (receive_address_override) {
        case (?t) t;
        case null Principal.toText(wallet_owner);
      };

      let slippage_f : Float = Float.fromInt(Int.abs(max_slippage_bps)) / 10000.0;

      let swapArgs : KongSwap.SwapArgs = {
        pay_token = pay_token;
        receive_token = receive_token;
        pay_amount = pay_amount;
        max_slippage = ?slippage_f;
        receive_amount = null;
        receive_address = ?receive_address_text;
        referred_by = null;
        pay_tx_id = ?#BlockIndex(block_index);
      };

      let swapRes = await dex.swap(swapArgs);
      switch (swapRes) {
        case (#Ok reply) {
          // Build claim_ids array
          let claim_ids_json : [Json.Json] = Array.tabulate<Json.Json>(
            reply.claim_ids.size(),
            func(i : Nat) {
              Json.str(Nat.toText(Nat64.toNat(reply.claim_ids[i])));
            },
          );
          let out = Json.obj([
            ("request_id", Json.str(Nat.toText(Nat64.toNat(reply.request_id)))),
            ("status", Json.str(reply.status)),
            ("pay_address", Json.str(pay_address_text)),
            ("block_index", Json.str(Nat.toText(block_index))),
            ("receive_symbol", Json.str(reply.receive_symbol)),
            ("claim_ids", Json.arr(claim_ids_json)),
          ]);
          ok(out);
        };
        case (#Err e) {
          return makeError("swap() failed: " # e);
        };
      };
    };
  };
};
