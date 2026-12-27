//// Decode protocol inputs into typed requests before reaching application code.

import dream_agent/a2a.{
  type TaskState, AuthRequired, Cancelled, Completed, Failed, InputRequired,
  Rejected, ReturnOnAdmission, Submitted, Unspecified, WaitForResult, Working,
}
import dream_agent/identity.{type RunId, type SessionId, RunId, SessionId}
import dream_agent_http/internal/a2a/history.{get_history}
import dream_agent_http/internal/a2a/pages.{type Policy, get_page, page_decoder}
import dream_agent_http/internal/a2a/projection.{state_to_string}
import dream_agent_http/internal/a2a/reply.{type Fault, InvalidParameters}
import dream_agent_http/task.{
  type History, type Message, type Query, Context, Follow, Message, NewSession,
  Query,
}
import dream_json/json_decoders.{optional_field_decoder, timestamp_decoder}
import dream_uuid.{from_string}
import gleam/dict.{type Dict, to_list}
import gleam/dynamic.{type Dynamic, properties, string as key}
import gleam/dynamic/decode.{
  bool, dict, dynamic, field, int, list, run, string, success,
}
import gleam/list.{find, map}
import gleam/option.{type Option, None, Some}
import gleam/result.{map as transform, replace_error, try}

/// Validate task identity and requested history before a read.
pub fn parse_lookup(
  params: Dict(String, Dynamic),
) -> Result(#(RunId, History), Fault) {
  use #(id, count) <- try(decode(params, lookup_decoder()))
  use task <- try(parse_id(id))
  use history <- try(get_history(count))
  Ok(#(RunId(task), history))
}

/// Parse the list filters independently of the authorized storage query.
pub fn parse_query(
  params: Dict(String, Dynamic),
  policy: Policy,
) -> Result(Query, Fault) {
  use input <- try(decode(params, page_decoder()))
  use page <- try(get_page(policy, input) |> replace_error(InvalidParameters))
  use #(context, status, since, count, artifacts) <- try(decode(
    params,
    filters_decoder(),
  ))
  use session <- try(parse_context(context))
  use state <- try(parse_state(status))
  use history <- try(get_history(count))
  Ok(Query(
    session,
    state,
    since,
    page.size,
    page.token,
    history,
    artifacts == Some(True),
  ))
}

/// Keep all original parts and extension fields for the skill-specific decoder.
pub fn parse_message(params: Dict(String, Dynamic)) -> Result(Message, Fault) {
  use #(message, config) <- try(decode(params, send_decoder()))
  use #(id, role, context, task, parts) <- try(decode(
    message,
    message_decoder(),
  ))
  use Nil <- try(validate_user(role))
  use session <- try(parse_context(context))
  use address <- try(get_address(task, session))
  let #(count, immediate) = get_settings(config)
  use history <- try(get_history(count))
  Ok(Message(id, address, parts, params, get_mode(immediate), history))
}

pub fn decode(params, decoder) {
  properties(map(to_list(params), build_property))
  |> run(decoder)
  |> replace_error(InvalidParameters)
}

fn build_property(entry: #(String, Dynamic)) {
  #(key(entry.0), entry.1)
}

fn parse_id(text) {
  from_string(text) |> replace_error(InvalidParameters)
}

fn parse_context(context: Option(String)) -> Result(Option(SessionId), Fault) {
  case context {
    None -> Ok(None)
    Some(text) -> parse_id(text) |> transform(SessionId) |> transform(Some)
  }
}

fn get_address(task, session) {
  case task {
    None -> get_target(session)
    Some(text) ->
      parse_id(text) |> transform(RunId) |> transform(Follow(_, session))
  }
}

fn get_target(session) {
  case session {
    None -> Ok(NewSession)
    Some(id) -> Ok(Context(id))
  }
}

fn lookup_decoder() {
  use id <- field("id", string)
  use count <- optional_field_decoder("historyLength", int)
  success(#(id, count))
}

fn filters_decoder() {
  use context <- optional_field_decoder("contextId", string)
  use state <- optional_field_decoder("status", string)
  use since <- optional_field_decoder(
    "statusTimestampAfter",
    timestamp_decoder(),
  )
  use history <- optional_field_decoder("historyLength", int)
  use artifacts <- optional_field_decoder("includeArtifacts", bool)
  success(#(context, state, since, history, artifacts))
}

fn parse_state(status: Option(String)) -> Result(Option(TaskState), Fault) {
  case status {
    None -> Ok(None)
    Some(name) -> find_state(name) |> transform(Some)
  }
}

fn find_state(name) {
  [
    Unspecified,
    Submitted,
    Working,
    InputRequired,
    AuthRequired,
    Completed,
    Cancelled,
    Failed,
    Rejected,
  ]
  |> find(matches(_, name))
  |> replace_error(InvalidParameters)
}

fn matches(state, name) -> Bool {
  state_to_string(state) == name
}

fn send_decoder() {
  use message <- field("message", dict(string, dynamic))
  use config <- optional_field_decoder("configuration", config_decoder())
  success(#(message, config))
}

fn config_decoder() {
  use count <- optional_field_decoder("historyLength", int)
  use immediate <- optional_field_decoder("returnImmediately", bool)
  success(#(count, immediate))
}

fn message_decoder() {
  use id <- field("messageId", string)
  use role <- field("role", string)
  use context <- optional_field_decoder("contextId", string)
  use task <- optional_field_decoder("taskId", string)
  use parts <- field("parts", list(dict(string, dynamic)))
  success(#(id, role, context, task, parts))
}

fn validate_user(role) {
  case role {
    "ROLE_USER" -> Ok(Nil)
    _ -> Error(InvalidParameters)
  }
}

fn get_settings(config) {
  case config {
    None -> #(None, None)
    Some(settings) -> settings
  }
}

fn get_mode(immediate) {
  case immediate {
    Some(True) -> ReturnOnAdmission
    _ -> WaitForResult
  }
}
