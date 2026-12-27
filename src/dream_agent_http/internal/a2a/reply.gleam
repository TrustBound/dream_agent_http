//// A2A 1.0 JSON-RPC 2.0 responses. Never echo an invalid document,
//// decoder errors, harness diagnostics or the contents of a hidden task.

import dream/http/response.{type Response, create_json_response}
import dream/http/status.{ok}
import dream_agent/identity.{type RpcId, IntegerId, TextId}
import gleam/json.{type Json, int, null, object, string, to_string}
import gleam/option.{type Option, None, Some}

pub type Fault {
  Malformed
  InvalidCall
  UnknownMethod
  InvalidParameters
  TaskMissing
  CannotCancel
  Internal
  UnsupportedPush
  UnsupportedStream
}

/// Echo the original ID with its original JSON type.
pub fn create_reply(id: RpcId, result: Result(Json, Fault)) -> Response {
  case result {
    Ok(payload) -> respond(Some(id), "result", payload)
    Error(reason) -> create_fault(Some(id), reason)
  }
}

/// Use null only when the request ID cannot be recovered reliably.
pub fn create_fault(id: Option(RpcId), reason: Fault) -> Response {
  let #(code, message) = get_details(reason)
  let info = object([#("code", int(code)), #("message", string(message))])
  respond(id, "error", info)
}

pub fn serialize_result(id, payload) {
  serialize_reply(Some(id), "result", payload)
}

fn respond(id, key, payload) {
  create_json_response(ok, serialize_reply(id, key, payload))
}

fn serialize_reply(id, key, payload) {
  let envelope =
    object([
      #("jsonrpc", string("2.0")),
      #("id", id_to_json(id)),
      #(key, payload),
    ])
  to_string(envelope)
}

fn id_to_json(id) {
  case id {
    None -> null()
    Some(IntegerId(number)) -> int(number)
    Some(TextId(text)) -> string(text)
  }
}

fn get_details(reason) {
  case reason {
    Malformed -> #(-32_700, "Parse error")
    InvalidCall -> #(-32_600, "Invalid Request")
    UnknownMethod -> #(-32_601, "Method not found")
    InvalidParameters -> #(-32_602, "Invalid params")
    TaskMissing -> #(-32_001, "Task not found")
    CannotCancel -> #(-32_002, "Task not cancelable")
    UnsupportedPush -> #(-32_003, "Push notifications not supported")
    UnsupportedStream -> #(-32_004, "Unsupported operation")
    Internal -> #(-32_603, "Internal error")
  }
}
