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
import KongSwap "../KongSwap";

module {

  // --- CONFIG (No changes needed) ---
  public func config() : McpTypes.Tool = {
    name = "dex_swap_submit";
    title = ?"Execute Swap (via Allowance)";
    description = ?("Executes a swap by pulling funds from the user's wallet via ICRC-2 allowance and submitting to the DEX.");
    inputSchema = Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("pay_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger for the pay token.")), ("pattern", Json.str("^[a-z0-9-]{5,64}$"))])), ("receive_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("ICRC ledger for the receive token.")), ("pattern", Json.str("^[a-z0-9-]{5,64}$"))])), ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("Amount in base units (string nat).")), ("pattern", Json.str("^[0-9]+$"))])), ("max_slippage_bps", Json.obj([("type", Json.str("string")), ("description", Json.str("Maximum slippage in basis points (1 bps = 0.01%). Provide an integer. E.g., 50 for 0.5% slippage.")), ("pattern", Json.str("^[0-9]+$"))]))])),
      ("required", Json.arr([Json.str("pay_token_canister_id"), Json.str("receive_token_canister_id"), Json.str("pay_amount"), Json.str("max_slippage_bps")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("request_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The unique ID for this swap request."))])), ("tx_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The transaction ID on the DEX for this swap."))])), ("status", Json.obj([("type", Json.str("string")), ("description", Json.str("The current status of the swap."))])), ("received_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The final amount of the received token in base units."))]))])),
      ("required", Json.arr([Json.str("request_id"), Json.str("tx_id"), Json.str("status"), Json.str("received_amount")])),
    ]);
    payment = null;
  };

  public func handle(context : ToolContext.ToolContext) : (_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) -> async () {

    func(_args : McpTypes.JsonValue, _auth : ?AuthTypes.AuthInfo, cb : (Result.Result<McpTypes.CallToolResult, McpTypes.HandlerError>) -> ()) : async () {
      func makeError(message : Text) {
        cb(#ok({ content = [#text({ text = message })]; isError = true; structuredContent = null }));
      };
      func ok(structured : Json.Json) {
        cb(#ok({ content = [#text({ text = Json.stringify(structured, null) })]; isError = false; structuredContent = ?structured }));
      };

      let MAX_ALLOWABLE_BPS : Nat = 2000;

      let userWalletPrincipal = switch (_auth) {
        case (?authInfo) authInfo.principal;
        case null { return makeError("Authentication required.") };
      };
      let thisCanisterPrincipal = context.canisterPrincipal;
      if (userWalletPrincipal != context.owner) {
        return makeError("Unauthorized: The caller is not the owner of this canister.");
      };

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

      if (max_slippage_bps > MAX_ALLOWABLE_BPS) {
        return makeError("Error: Slippage cannot exceed " # Nat.toText(MAX_ALLOWABLE_BPS) # " bps (20%).");
      };

      let dex = actor (Principal.toText(dex_canister_id)) : KongSwap.Self;
      let ledger = actor (pay_token) : ICRC2.Service;

      try {
        // --- FIX: Fetch the fee once at the beginning (fast query call) ---
        let fee = await ledger.icrc1_fee();

        // --- FIX: Calculate the total amount we need to pull ---
        // This is the swap amount PLUS the fee for our own `approve` transaction,
        // AND a fee for the transfer out of KongSwap back to the user.
        let totalAmountToPull = pay_amount + fee + fee;

        // STEP 1: PULL the total required funds from the user's wallet.
        let pullArgs : ICRC2.TransferFromArgs = {
          spender_subaccount = null;
          from = { owner = userWalletPrincipal; subaccount = null };
          to = { owner = thisCanisterPrincipal; subaccount = null };
          amount = totalAmountToPull; // Pull the corrected total amount
          fee = null;
          memo = null;
          created_at_time = null;
        };
        switch (await ledger.icrc2_transfer_from(pullArgs)) {
          case (#Ok(_)) {};
          case (#Err(err)) {
            return makeError("Failed to pull funds from user wallet: " # debug_show (err));
          };
        };

        // STEP 2: APPROVE the DEX canister to spend ONLY the pay_amount.
        // Our canister pays the `fee` for this transaction from the extra we pulled.
        let approveArgs : ICRC2.ApproveArgs = {
          from_subaccount = null;
          spender = { owner = dex_canister_id; subaccount = null };
          amount = pay_amount + fee; // Approve the DEX for the swap amount and transfer out fee
          expected_allowance = null;
          expires_at = null;
          fee = null;
          memo = null;
          created_at_time = null;
        };
        switch (await ledger.icrc2_approve(approveArgs)) {
          case (#Ok(_)) {};
          case (#Err(err)) {
            return makeError("Failed to approve DEX as spender: " # debug_show (err));
          };
        };

        // STEP 3: EXECUTE the swap on the DEX.
        let slippage_percentage : Float = Float.fromInt(max_slippage_bps) / 100.0;
        let swapArgs : KongSwap.SwapArgs = {
          pay_token = pay_token;
          receive_token = receive_token;
          pay_amount = pay_amount;
          max_slippage = ?slippage_percentage;
          receive_amount = null;
          receive_address = ?Principal.toText(userWalletPrincipal);
          referred_by = null;
          pay_tx_id = null;
        };
        let swapRes = await dex.swap(swapArgs);
        let reply = switch (swapRes) {
          case (#Ok r) r;
          case (#Err e) { return makeError("DEX swap() failed: " # e) };
        };

        // STEP 4: Format and return the successful response.
        let out = Json.obj([("request_id", Json.str(Nat.toText(Nat64.toNat(reply.request_id)))), ("tx_id", Json.str(Nat.toText(Nat64.toNat(reply.tx_id)))), ("status", Json.str(reply.status)), ("received_amount", Json.str(Nat.toText(reply.receive_amount)))]);
        ok(out);

      } catch (e) {
        makeError("Swap failed with an unexpected error: " # Error.message(e));
      };
    };
  };
};
