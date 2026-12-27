//// Decision views and commands for an authenticated Dream scope.
//// Authorize again in the write transaction using the original reviewed version.

import dream/http/request.{Get, Post, get_body_as_string, get_string_param}
import dream/http/response.{create_json_response}
import dream/http/status.{ok}
import dream/router.{type Router, route}
import dream_access.{type Principal}
import dream_agent/action.{ActionRef, ActionRevision}
import dream_agent/decision.{
  type Decision, type DecisionVersion, type Person, type ReviewedAction,
  DecisionVersion, ReviewedAction, to_person,
}
import dream_agent/identity.{type DecisionId, DecisionId}
import dream_agent_http/routes.{
  type Access, type Refusal, Hidden, InvalidInput, create_error_response,
  get_principal,
}
import dream_json/json_decoders.{nullable_field_decoder, optional_field_decoder}
import dream_uuid.{
  InvalidCharacter, MissingUrnPrefix, WrongLength, from_string, nil, to_string,
}
import gleam/dict.{keys}
import gleam/dynamic/decode.{
  type Decoder, dict, dynamic, failure, field, string, success, then,
}
import gleam/json.{
  type Json, array, bool, nullable, object, parse, string as json_string,
  to_string as encode,
}
import gleam/list.{all, contains}
import gleam/option.{type Option, None, Some}
import gleam/result.{replace_error, try}

/// A response supplied by the reviewer. Edits propose a new revision.
/// They never authorize execution under the earlier approval.
pub type Reply(arguments, answer) {
  /// Keep the original action unchanged.
  Approve(reason: Option(String))
  /// Submit replacement arguments for validation and a fresh revision.
  Edit(arguments: arguments, reason: Option(String))
  /// Refuse the reviewed proposal.
  Deny(message: String)
  /// Supply an answer checked by the harness against the stored question.
  Answer(value: answer)
  /// Ask the trusted writer to verify the new recipient.
  Reassign(recipient: Person, reason: String)
}

/// Client evidence of what was displayed. This conveys no authority.
pub type Reviewed {
  /// Compare with the authorized history under lock before committing.
  Reviewed(
    id: DecisionId,
    version: DecisionVersion,
    action: Option(ReviewedAction),
  )
}

/// Bind these operations to a trusted store and the active request.
pub type Commands(arguments, answer) {
  /// Select authorized public details only. Save must lock the record, recheck
  /// membership, assignment, policy, version and action and audit the outcome.
  Commands(
    list_open: fn(Principal) -> Result(List(Decision(Json)), Refusal),
    read: fn(Principal, DecisionId) -> Result(Decision(Json), Refusal),
    arguments: Decoder(arguments),
    answer: Decoder(answer),
    save: fn(Principal, Reviewed, Reply(arguments, answer)) ->
      Result(Nil, Refusal),
  )
}

/// Mount the decision queue and answer routes inside an authenticated scope.
///
/// ### Mount decision routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/decision_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/decisions.{type Commands, add_decision_routes}
/// import dream_agent_http/routes.{type Access}
///
/// pub fn endpoints() -> Router(Access, Commands(arguments, answer)) {
///   router() |> add_decision_routes()
/// }
/// ```
pub fn add_decision_routes(
  router: Router(Access, Commands(arguments, answer)),
) -> Router(Access, Commands(arguments, answer)) {
  router
  |> route(
    method: Get,
    path: "/decisions",
    controller: list_open,
    middleware: [],
  )
  |> route(
    method: Get,
    path: "/decisions/:decision_id",
    controller: show,
    middleware: [],
  )
  |> route(
    method: Post,
    path: "/decisions/:decision_id/approve",
    controller: approve,
    middleware: [],
  )
  |> route(
    method: Post,
    path: "/decisions/:decision_id/deny",
    controller: deny,
    middleware: [],
  )
  |> route(
    method: Post,
    path: "/decisions/:decision_id/answer",
    controller: answer,
    middleware: [],
  )
  |> route(
    method: Post,
    path: "/decisions/:decision_id/reassign",
    controller: reassign,
    middleware: [],
  )
}

fn list_open(_request, access, commands: Commands(arguments, answer)) {
  respond(access, load_views(get_principal(access), commands))
}

fn load_views(person: Principal, commands: Commands(arguments, answer)) {
  use views <- try(commands.list_open(person))
  case all(views, is_in_organization(_, person)) {
    True -> Ok(array(views, decision_to_json))
    False -> Error(Hidden)
  }
}

fn is_in_organization(view: Decision(Json), person: Principal) -> Bool {
  view.organization == person.organization
}

fn show(request, access, commands) {
  respond(access, load_view(request, get_principal(access), commands))
}

fn load_view(request, person, commands: Commands(arguments, answer)) {
  use id <- try(parse_id(request))
  use view <- try(commands.read(person, id))
  validate_view(view, id, person)
}

fn validate_view(view: Decision(Json), id, person) {
  case view.id == id, is_in_organization(view, person) {
    True, True -> Ok(decision_to_json(view))
    _, _ -> Error(Hidden)
  }
}

fn parse_id(request) {
  use text <- try(
    get_string_param(request, "decision_id") |> replace_error(InvalidInput),
  )
  use id <- try(from_string(text) |> replace_error(InvalidInput))
  Ok(DecisionId(id))
}

fn decision_to_json(view: Decision(Json)) {
  let DecisionId(id) = view.id
  let DecisionVersion(version) = view.version
  object([
    #("id", json_string(to_string(id))),
    #("version", json_string(to_string(version))),
    #("action", nullable(view.action, action_to_json)),
    #("details", view.details),
  ])
}

fn action_to_json(action: ReviewedAction) {
  let ActionRef(reference) = action.reference
  let ActionRevision(revision) = action.revision
  object([
    #("reference", json_string(to_string(reference))),
    #("revision", json_string(to_string(revision))),
  ])
}

fn respond(access, result) {
  case result {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(body) -> create_json_response(ok, encode(body))
  }
}

fn approve(request, access, commands: Commands(arguments, answer)) {
  respond(
    access,
    submit(
      request,
      get_principal(access),
      commands,
      ["arguments", "reason"],
      approval_decoder(commands.arguments),
    ),
  )
}

fn deny(request, access, commands) {
  respond(
    access,
    submit(
      request,
      get_principal(access),
      commands,
      ["message"],
      denial_decoder(),
    ),
  )
}

fn answer(request, access, commands: Commands(arguments, answer)) {
  respond(
    access,
    submit(
      request,
      get_principal(access),
      commands,
      ["answer"],
      answer_decoder(commands.answer),
    ),
  )
}

fn reassign(request, access, commands) {
  respond(
    access,
    submit(
      request,
      get_principal(access),
      commands,
      ["recipient", "reason"],
      reassignment_decoder(),
    ),
  )
}

fn submit(
  request,
  person,
  commands: Commands(arguments, answer),
  names,
  decoder,
) {
  use id <- try(parse_id(request))
  use body <- try(get_body_as_string(request) |> replace_error(InvalidInput))
  use #(reviewed, reply) <- try(
    parse(body, reviewed_decoder(id, names, decoder))
    |> replace_error(InvalidInput),
  )
  use Nil <- try(commands.save(person, reviewed, reply))
  Ok(object([#("saved", bool(True))]))
}

fn reviewed_decoder(id, names, decoder) {
  use fields <- then(dict(string, dynamic))
  use version <- field("version", uuid_decoder())
  use action <- nullable_field_decoder("action", action_decoder())
  use reply <- then(decoder)
  let result = #(Reviewed(id, DecisionVersion(version), action), reply)
  let allowed = ["version", "action", ..names]
  case all(keys(fields), contains(allowed, _)) {
    True -> success(result)
    False -> failure(result, expected: "reviewed decision fields only")
  }
}

fn uuid_decoder() {
  use text <- then(string)
  decode_uuid(from_string(text))
}

fn decode_uuid(parsed) {
  case parsed {
    Ok(id) -> success(id)
    // Required decoder placeholder, discarded on error.
    Error(WrongLength(_)) -> failure(nil, expected: "UUID length")
    Error(InvalidCharacter(_, _)) | Error(MissingUrnPrefix) ->
      failure(nil, expected: "UUID syntax")
  }
}

fn action_decoder() {
  use fields <- then(dict(string, dynamic))
  use reference <- field("reference", uuid_decoder())
  use revision <- field("revision", uuid_decoder())
  let action = ReviewedAction(ActionRef(reference), ActionRevision(revision))
  case all(keys(fields), contains(["reference", "revision"], _)) {
    True -> success(action)
    False -> failure(action, expected: "action identity only")
  }
}

fn approval_decoder(decoder) {
  use arguments <- optional_field_decoder("arguments", decoder)
  use reason <- optional_field_decoder("reason", string)
  case arguments {
    None -> success(Approve(reason))
    Some(value) -> success(Edit(value, reason))
  }
}

fn denial_decoder() {
  use message <- field("message", string)
  success(Deny(message))
}

fn answer_decoder(decoder) {
  use value <- field("answer", decoder)
  success(Answer(value))
}

fn reassignment_decoder() {
  use recipient <- field("recipient", string)
  use reason <- field("reason", string)
  success(Reassign(to_person(recipient), reason))
}
