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
      ("properties", Json.obj([("pay_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger canister principal for the pay token (e.g., 53nhb-haaaa-aaaar-qbn5q-cai).")), ("pattern", Json.str("^[a-z0-9-]{5,64}$"))])), ("receive_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger canister principal for the receive token (e.g., ryjl3-tyaaa-aaaaa-aaaba-cai for ICP).")), ("pattern", Json.str("^[a-z0-9-]{5,64}$"))])), ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("Amount in base units (string nat).")), ("pattern", Json.str("^[0-9]+$"))])), ("max_slippage_bps", Json.obj([("type", Json.str("string")), ("description", Json.str("Max slippage in basis points (e.g., 2.0 = 2%).")), ("pattern", Json.str("^[0-9]+$"))]))])),
      ("required", Json.arr([Json.str("pay_token_canister_id"), Json.str("receive_token_canister_id"), Json.str("pay_amount"), Json.str("max_slippage_bps")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("request_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The unique ID for this swap request."))])), ("tx_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The transaction ID on the DEX for this swap."))])), ("status", Json.obj([("type", Json.str("string")), ("description", Json.str("The current status of the swap (e.g., 'pending', 'completed')."))])), ("received_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The final amount of the received token in base units (string nat)."))])), ("receive_symbol", Json.obj([("type", Json.str("string")), ("description", Json.str("The symbol of the token received."))])), ("claim_ids", Json.obj([("type", Json.str("array")), ("items", Json.obj([("type", Json.str("string"))])), ("description", Json.str("A list of claim IDs, if any, required for settlement."))]))])),
      ("required", Json.arr([Json.str("request_id"), Json.str("tx_id"), Json.str("status"), Json.str("received_amount"), Json.str("receive_symbol"), Json.str("claim_ids")])),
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

      let pay_token = switch (Json.getAsText(_args, "pay_token_canister_id")) {
        case (#ok t) t;
        case _ return makeError("Missing 'pay_token_canister_id'");
      };
      let receive_token = switch (Json.getAsText(_args, "receive_token_canister_id")) {
        case (#ok t) t;
        case _ return makeError("Missing 'receive_token_canister_id'");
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
      let ledger = actor (pay_token) : ICRC2.Service;

      try {
        // STEP 1: Check current balance and only pull if needed
        let fee = await ledger.icrc1_fee();

        // Check our current balance of the pay token
        let currentBalance = await ledger.icrc1_balance_of({
          owner = thisCanisterPrincipal;
          subaccount = null;
        });

        // We need enough to cover the pay_amount + 2 fees (one to approve dex, one for dex transfer)
        let totalAmountRequired = pay_amount + fee + fee;

        // Only pull funds if we don't have enough
        if (currentBalance < totalAmountRequired) {
          let amountToPull = totalAmountRequired - currentBalance : Nat;

          let allowanceReply = await ledger.icrc2_allowance({
            account = { owner = userWalletPrincipal; subaccount = null };
            spender = { owner = thisCanisterPrincipal; subaccount = null };
          });

          if (allowanceReply.allowance < amountToPull) {
            return makeError("Insufficient allowance on user wallet. Required: " # Nat.toText(amountToPull) # ", Available: " # Nat.toText(allowanceReply.allowance));
          };

          let pullArgs : ICRC2.TransferFromArgs = {
            spender_subaccount = null;
            from = { owner = userWalletPrincipal; subaccount = null };
            to = { owner = thisCanisterPrincipal; subaccount = null }; // To myself
            amount = amountToPull; // Pull only what's needed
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

        let quoteRes = await dex.swap_amounts(pay_token, pay_amount, receive_token);
        let quote = switch (quoteRes) {
          case (#Ok q) q;
          case (#Err e) { return makeError("Failed to get swap quote: " # e) };
        };

        // STEP 3: EXECUTE the swap using the approval flow (pay_tx_id = null)
        let slippage_f : Float = Float.fromInt(Int.abs(max_slippage_bps));
        let swapArgs : KongSwap.SwapArgs = {
          pay_token = pay_token;
          receive_token = receive_token;
          pay_amount = pay_amount;
          max_slippage = ?slippage_f;
          receive_amount = ?quote.receive_amount;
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
        let claim_ids_json : [Json.Json] = Array.map<Nat64, Json.Json>(
          reply.claim_ids,
          func(id : Nat64) {
            Json.str(Nat.toText(Nat64.toNat(id)));
          },
        );

        // Success!
        let out = Json.obj([
          ("request_id", Json.str(Nat.toText(Nat64.toNat(reply.request_id)))),
          ("tx_id", Json.str(Nat.toText(Nat64.toNat(reply.tx_id)))),
          ("status", Json.str(reply.status)),
          ("received_amount", Json.str(Nat.toText(reply.receive_amount))),
          ("receive_symbol", Json.str(reply.receive_symbol)),
          ("claim_ids", Json.arr(claim_ids_json)),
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
