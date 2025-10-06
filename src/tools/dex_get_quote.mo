import McpTypes "mo:mcp-motoko-sdk/mcp/Types";
import AuthTypes "mo:mcp-motoko-sdk/auth/Types";
import Result "mo:base/Result";
import Principal "mo:base/Principal";
import Json "mo:json";
import Nat "mo:base/Nat";
import Float "mo:base/Float";
import Debug "mo:base/Debug";
import Error "mo:base/Error";

import ToolContext "ToolContext";
import KongSwap "../KongSwap";

module {

  // Tool schema
  public func config() : McpTypes.Tool = {
    name = "dex_get_quote";
    title = ?"Get DEX Swap Quote";
    description = ?(
      "Returns the expected receive amount for a given swap on KongSwap. " #
      "Use this to check the on-chain price before executing a trade."
    );
    payment = null;
    inputSchema = Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("pay_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister for the token you are paying with."))])), ("receive_token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister for the token you want to receive."))])), ("pay_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The amount you want to pay, in the token's base units (string nat)."))]))])),
      ("required", Json.arr([Json.str("pay_token_canister_id"), Json.str("receive_token_canister_id"), Json.str("pay_amount")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("receive_amount", Json.obj([("type", Json.str("string")), ("description", Json.str("The expected amount you will receive, in the token's base units (string nat)."))])), ("price", Json.obj([("type", Json.str("string")), ("description", Json.str("The effective price of the swap as a string-formatted float."))]))])),
      ("required", Json.arr([Json.str("receive_amount"), Json.str("price")])),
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

      // Parse inputs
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

      // Create actor reference to KongSwap
      let dex_canister_id = context.dexCanisterId;
      let dex = actor (Principal.toText(dex_canister_id)) : KongSwap.Self;

      try {
        // Call swap_amounts query method
        let quoteRes = await dex.swap_amounts(pay_token, pay_amount, receive_token);

        switch (quoteRes) {
          case (#Ok(quote)) {
            // Format output
            let output = Json.obj([
              ("receive_amount", Json.str(Nat.toText(quote.receive_amount))),
              ("price", Json.str(Float.toText(quote.price))),
            ]);
            ok(output);
          };
          case (#Err(err)) {
            makeError("DEX quote failed: " # err);
          };
        };
      } catch (e) {
        makeError("Failed to get quote: " # Error.message(e));
      };
    };
  };
};
