//// Organization rule changes and owner-scoped stand-in consent.

import dream/http/request.{Delete, Put, get_body_as_string, get_string_param}
import dream/http/response.{create_json_response}
import dream/http/status.{internal_server_error, ok}
import dream/router.{type Router, route}
import dream_access.{type GrantId, type Principal, GrantId, deserialize_rules}
import dream_agent/agent.{type AgentBinding}
import dream_agent/authorization.{
  type StandInKey, AccessDenied, Applied, ReviewRequired,
}
import dream_agent/identity.{RuleId}
import dream_agent/rule.{
  type RuleCatalog, type RuleStore, Rule, delete_rule, organization_rules,
  save_rule,
}
import dream_agent/runtime.{
  type StandInWriter, save_stand_in_grant, save_stand_in_withdrawal,
}
import dream_agent_http/routes.{
  type Access, type Refusal, Hidden, InvalidInput, create_error_response,
  get_principal,
}
import dream_json/json_decoders.{timestamp_decoder}
import dream_uuid.{from_string}
import gleam/dict.{keys}
import gleam/dynamic/decode.{
  dict, dynamic, failure, field, string, success, then,
}
import gleam/json.{parse}
import gleam/result.{replace, replace_error, try}

/// Trusted request-scoped adapters. Authenticate and lock current membership
/// through commit. Never take the editor, policy or owner from request JSON.
pub type Authority(services, input, output, transaction) {
  /// Resolve the binding for issuance or the original grant for withdrawal
  /// in the owner's organization. The writer must recheck consent at commit.
  Authority(
    catalog: RuleCatalog,
    store: RuleStore(transaction),
    resolve: fn(Principal, GrantId) ->
      Result(AgentBinding(services, input, output), Refusal),
    original: fn(Principal, GrantId) -> Result(StandInKey, Refusal),
    writer: fn(Principal, GrantId) ->
      Result(StandInWriter(transaction), Refusal),
  )
}

/// Attach rule and stand-in writes under an authenticated scope.
///
/// ### Manage rules and stand-in consent <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/authority_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/authority.{type Authority, add_authority_routes}
/// import dream_agent_http/routes.{type Access}
///
/// pub fn endpoints() -> Router(
///   Access,
///   Authority(services, input, output, transaction),
/// ) {
///   router() |> add_authority_routes()
/// }
/// ```
pub fn add_authority_routes(
  router: Router(Access, Authority(services, input, output, transaction)),
) -> Router(Access, Authority(services, input, output, transaction)) {
  router
  |> route(
    method: Put,
    path: "/rules/:rule_id",
    controller: put_rule,
    middleware: [],
  )
  |> route(
    method: Delete,
    path: "/rules/:rule_id",
    controller: remove_rule,
    middleware: [],
  )
  |> route(
    method: Put,
    path: "/stand-ins/:grant_id",
    controller: issue,
    middleware: [],
  )
  |> route(
    method: Delete,
    path: "/stand-ins/:grant_id",
    controller: withdraw,
    middleware: [],
  )
}

fn put_rule(request, access, authority) {
  respond(access, replace_rule(request, get_principal(access), authority))
}

fn remove_rule(request, access, authority) {
  respond(access, remove_entries(request, get_principal(access), authority))
}

fn issue(request, access, authority) {
  respond(access, issue_grant(request, get_principal(access), authority))
}

fn withdraw(request, access, authority) {
  respond(access, withdraw_grant(request, get_principal(access), authority))
}

fn parse_rule_id(request) {
  use value <- try(
    get_string_param(request, "rule_id") |> replace_error(InvalidInput),
  )
  use id <- try(from_string(value) |> replace_error(InvalidInput))
  Ok(RuleId(id))
}

fn replace_rule(
  request,
  person,
  authority: Authority(services, input, output, transaction),
) {
  use id <- try(parse_rule_id(request))
  use body <- try(get_body_as_string(request) |> replace_error(InvalidInput))
  use entries <- try(
    deserialize_rules(body, using: authority.catalog.names)
    |> replace_error(InvalidInput),
  )
  let source = organization_rules(authority.catalog, stored_in: authority.store)
  check_edit(save_rule(Rule(id, entries), source, by: person))
}

fn remove_entries(
  request,
  person,
  authority: Authority(services, input, output, transaction),
) {
  use id <- try(parse_rule_id(request))
  let source = organization_rules(authority.catalog, stored_in: authority.store)
  check_edit(delete_rule(id, source, by: person))
}

fn check_edit(result) {
  case result {
    Ok(Applied(Nil)) -> Ok(Ok(Nil))
    Ok(AccessDenied(_)) | Ok(ReviewRequired(_)) -> Error(Hidden)
    Error(reason) -> Ok(Error(reason))
  }
}

fn issue_grant(
  request,
  person,
  authority: Authority(services, input, output, transaction),
) {
  use body <- try(get_body_as_string(request) |> replace_error(InvalidInput))
  use expiry <- try(
    parse(body, expiry_decoder()) |> replace_error(InvalidInput),
  )
  use writer <- try(resolve_writer(request, person, authority))
  use binding <- try(authority.resolve(person, writer.grant))
  Ok(
    save_stand_in_grant(binding, writer, by: person, until: expiry)
    |> replace(Nil),
  )
}

fn expiry_decoder() {
  use fields <- then(dict(string, dynamic))
  use expiry <- field("expires_at", timestamp_decoder())
  case keys(fields) {
    ["expires_at"] -> success(expiry)
    _ -> failure(expiry, expected: "only expires_at")
  }
}

fn resolve_writer(
  request,
  person,
  authority: Authority(services, input, output, transaction),
) {
  use value <- try(
    get_string_param(request, "grant_id") |> replace_error(InvalidInput),
  )
  let grant = GrantId(value)
  use writer <- try(authority.writer(person, grant))
  case writer.grant == grant {
    True -> Ok(writer)
    False -> Error(Hidden)
  }
}

fn withdraw_grant(
  request,
  person,
  authority: Authority(services, input, output, transaction),
) {
  use writer <- try(resolve_writer(request, person, authority))
  use original <- try(authority.original(person, writer.grant))
  Ok(save_stand_in_withdrawal(original, writer, by: person))
}

fn respond(access, result) {
  case result {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(Ok(Nil)) -> create_json_response(ok, "{\"applied\":true}")
    Ok(Error(_reason)) ->
      create_json_response(
        internal_server_error,
        "{\"error\":\"authority_change_failed\"}",
      )
  }
}
