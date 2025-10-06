import McpTypes "mo:mcp-motoko-sdk/mcp/Types";
import AuthTypes "mo:mcp-motoko-sdk/auth/Types";
import Result "mo:base/Result";
import Principal "mo:base/Principal";
import ICRC2 "mo:icrc2-types";
import Json "mo:json";
import Nat "mo:base/Nat";
import Nat64 "mo:base/Nat64";
import Debug "mo:base/Debug";
import Error "mo:base/Error";

import ToolContext "ToolContext";

module {

  // Tool schema
  public func config() : McpTypes.Tool = {
    name = "dex_get_my_allowance";
    title = ?"Get My DEX Allowance";
    description = ?(
      "Checks the current allowance the authenticated user has granted to " #
      "this specific DEX tool canister for a given token."
    );
    payment = null;
    inputSchema = Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("token_canister_id", Json.obj([("type", Json.str("string")), ("description", Json.str("The ICRC ledger canister to check the allowance of."))]))])),
      ("required", Json.arr([Json.str("token_canister_id")])),
    ]);
    outputSchema = ?Json.obj([
      ("type", Json.str("object")),
      ("properties", Json.obj([("allowance", Json.obj([("type", Json.str("string")), ("description", Json.str("The amount this DEX canister is allowed to spend, in base units (string nat)."))])), ("expires_at", Json.obj([("type", Json.str("string")), ("description", Json.str("The optional nanosecond timestamp when the allowance expires."))]))])),
      ("required", Json.arr([Json.str("allowance")])),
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

      // Check for valid auth context
      let userWalletPrincipal = switch (_auth) {
        case (?authInfo) authInfo.principal;
        case null { return makeError("Authentication required.") };
      };

      // Get this canister's principal
      let thisCanisterPrincipal = context.canisterPrincipal;

      // Parse input
      let token_canister_id = switch (Json.getAsText(_args, "token_canister_id")) {
        case (#ok t) {
          Principal.fromText(t);
        };
        case _ { return makeError("Missing 'token_canister_id'") };
      };

      // Create actor reference to ICRC-2 ledger
      let ledger = actor (Principal.toText(token_canister_id)) : ICRC2.Service;

      try {
        // Call icrc2_allowance method
        let allowanceReply = await ledger.icrc2_allowance({
          account = { owner = userWalletPrincipal; subaccount = null };
          spender = { owner = thisCanisterPrincipal; subaccount = null };
        });

        // Format output
        let expiresAtStr = switch (allowanceReply.expires_at) {
          case (?timestamp) Nat64.toText(timestamp);
          case (null) "null";
        };

        let output = Json.obj([
          ("allowance", Json.str(Nat.toText(allowanceReply.allowance))),
          ("expires_at", Json.str(expiresAtStr)),
        ]);

        ok(output);
      } catch (e) {
        makeError("Failed to check allowance: " # Error.message(e));
      };
    };
  };
};
