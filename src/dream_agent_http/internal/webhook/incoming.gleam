//// Verify the original UTF-8 payload once before interpreting it as JSON.

import dream/http/header.{type Header}
import dream/http/request.{type Request, get_body_as_string}
import dream_agent_http/webhook.{type SigningKey, Signature, is_signature_valid}
import gleam/bit_array.{from_string}
import gleam/list.{filter}
import gleam/result.{replace_error, try}
import gleam/string.{lowercase}
import gleam/time/timestamp.{type Timestamp}

/// Require an unambiguous set of signed fields before consuming the body.
pub fn get_verified_body(
  request: Request,
  key: SigningKey,
  accept: fn(String, Timestamp) -> Bool,
) -> Result(String, Nil) {
  use id <- try(find_header(request.headers, "webhook-id"))
  use time <- try(find_header(request.headers, "webhook-timestamp"))
  use value <- try(find_header(request.headers, "webhook-signature"))
  use text <- try(get_body_as_string(request) |> replace_error(Nil))
  let signature = Signature(id, time, value)
  case is_signature_valid(signature, body: from_string(text), key:, accept:) {
    True -> Ok(text)
    False -> Error(Nil)
  }
}

fn find_header(headers, name) {
  case filter(headers, matches(_, name)) {
    [header] if header.value != "" -> Ok(header.value)
    _ -> Error(Nil)
  }
}

fn matches(header: Header, name) -> Bool {
  lowercase(header.name) == name
}
