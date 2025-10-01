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
      ("properties", Json.obj([("ledger_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger principal for the pay token (e.g., USDC)."))])), ("pay_token", Json.obj([("type", Json.str("string"))])), ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("Amount in base units (as string nat)."))])), ("receive_token", Json.obj([("type", Json.str("string"))])), ("max_slippage_bps", Json.obj([("type", Json.str("string")), ("description", Json.str("Max slippage in basis points (e.g., 50 = 0.50%)."))]))])),
      ("required", Json.arr([Json.str("ledger_canister_id"), Json.str("pay_token"), Json.str("pay_amount"), Json.str("receive_token"), Json.str("max_slippage_bps")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("request_id", Json.obj([("type", Json.str("string"))])), ("status", Json.obj([("type", Json.str("string"))])), ("pay_address", Json.obj([("type", Json.str("string"))])), ("block_index", Json.obj([("type", Json.str("string"))])), ("receive_symbol", Json.obj([("type", Json.str("string"))])), ("claim_ids", Json.obj([("type", Json.str("array")), ("items", Json.obj([("type", Json.str("string"))]))]))])),
      ("required", Json.arr([Json.str("request_id"), Json.str("status"), Json.str("pay_address"), Json.str("block_index")])),
    ]);
  };

  public func handle(context : ToolContext.ToolContext) : (_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) -> async () {

    func(_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) : async () {
      // Utility error/success
      func makeError(message : Text) {
        cb(#ok({ content = [#text({ text = message })]; isError = true; structuredContent = null }));
      };
      func ok(structured : Json.Json) {
        cb(#ok({ content = [#text({ text = Json.stringify(structured, null) })]; isError = false; structuredContent = ?structured }));
      };

      // Check authorization first
      // STEP 0: Get Principals and Authorize
      let userWalletPrincipal = switch (_auth) {
        case (?authInfo) authInfo.principal;
        case null { return makeError("Authentication required.") };
      };
      let thisCanisterPrincipal = context.canisterPrincipal;

      if (userWalletPrincipal != context.owner) {
        return makeError("Unauthorized: The caller is not the owner of this ArcSwap canister.");
      };

      // Parse inputs
      let dex_canister_id = context.dexCanisterId;

      let ledger_canister_id = switch (Json.getAsText(_args, "ledger_canister_id")) {
        case (#ok t) { Principal.fromText(t) };
        case _ { return makeError("Missing 'ledger_canister_id'") };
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

      let dex = actor (Principal.toText(dex_canister_id)) : KongSwap.Self;
      let ledger = actor (Principal.toText(ledger_canister_id)) : ICRC2.Service;

      try {
        // STEP 1: PULL funds from the user's wallet INTO this canister
        let fee = await ledger.icrc1_fee();
        let allowanceReply = await ledger.icrc2_allowance({
          account = { owner = userWalletPrincipal; subaccount = null };
          spender = { owner = thisCanisterPrincipal; subaccount = null };
        });

        // We need to pull enough to cover the pay_amount + 2 fees (one to approve dex, one for dex transfer)
        let totalAmountToPull = pay_amount + fee + fee;

        if (allowanceReply.allowance < totalAmountToPull) {
          return makeError("Insufficient allowance on user wallet. Required: " # Nat.toText(totalAmountToPull));
        };

        let pullArgs : ICRC2.TransferFromArgs = {
          spender_subaccount = null;
          from = { owner = userWalletPrincipal; subaccount = null };
          to = { owner = thisCanisterPrincipal; subaccount = null }; // To myself
          amount = totalAmountToPull; // Pull enough to cover everything
          fee = ?fee; // This is Fee #1, paid by the user's wallet
          memo = null;
          created_at_time = ?Nat64.fromNat(Int.abs(Time.now()));
        };

        switch (await ledger.icrc2_transfer_from(pullArgs)) {
          case (#Ok(_)) {}; // Success
          case (#Err(err)) {
            return makeError("Failed to pull funds from user wallet: " # debug_show (err));
          };
        };

        // --- START OF NEW LOGIC ---

        // STEP 2: APPROVE the DEX canister to spend the funds we just pulled
        let approveArgs : ICRC2.ApproveArgs = {
          from_subaccount = null;
          spender = { owner = dex_canister_id; subaccount = null };
          amount = pay_amount + fee; // Approve enough to cover the swap + fee
          expected_allowance = null;
          expires_at = null;
          fee = ?fee;
          memo = null;
          created_at_time = ?Nat64.fromNat(Int.abs(Time.now()));
        };

        switch (await ledger.icrc2_approve(approveArgs)) {
          case (#Ok(_)) {}; // Success
          case (#Err(err)) {
            return makeError("Failed to approve DEX as spender: " # debug_show (err));
          };
        };

        // STEP 3: EXECUTE the swap using the approval flow (pay_tx_id = null)
        let slippage_f : Float = Float.fromInt(Int.abs(max_slippage_bps)) / 10000.0;
        let swapArgs : KongSwap.SwapArgs = {
          pay_token = pay_token;
          receive_token = receive_token;
          pay_amount = pay_amount;
          max_slippage = ?slippage_f;
          receive_amount = null;
          receive_address = ?Principal.toText(userWalletPrincipal); // Send proceeds directly to the user
          referred_by = null;
          pay_tx_id = null; // CRITICAL: Use the approval flow
        };

        let swapRes = await dex.swap(swapArgs);
        let reply = switch (swapRes) {
          case (#Ok r) r;
          case (#Err e) { return makeError("swap() failed: " # e) };
        };

        // --- END OF NEW LOGIC ---

        // Success!
        let out = Json.obj([
          ("request_id", Json.str(Nat.toText(Nat64.toNat(reply.request_id)))),
          ("status", Json.str(reply.status)),
          ("received_amount", Json.str(Nat.toText(reply.receive_amount))),
          ("receive_symbol", Json.str(reply.receive_symbol)),
        ]);
        ok(out);

      } catch (e) {
        // If any step failed, funds are either in the user's wallet or safely
        // inside this provisioned canister, ready to be withdrawn.
        makeError("Swap failed: " # Error.message(e));
      };
    };
  };
};
