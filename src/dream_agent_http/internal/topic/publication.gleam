//// Keep the typed write identical for direct and signed requests.

import dream_agent/execution.{save_publication}
import dream_agent/schema.{parse_input}
import dream_agent/topic.{
  type PayloadCodec, Completion, MessageId, Named, get_source,
}
import dream_uuid.{to_string}
import gleam/json.{object, string}
import gleam/result.{map_error, replace_error, try}

/// Parse with the selected topic version and commit as the trusted principal.
pub fn submit_message(
  text,
  codec: PayloadCodec(value),
  publisher,
  person,
  target,
  invalid,
  failure,
) {
  use body <- try(
    parse_input(text, using: codec.schema) |> replace_error(invalid),
  )
  use MessageId(id) <- try(
    save_publication(body, publisher, by: person, to: target)
    |> map_error(failure),
  )
  Ok(object([#("message_id", string(to_string(id)))]))
}

/// Only a named topic has a codec that external callers can use.
pub fn get_named_codec(topic, hidden) {
  case get_source(topic) {
    Named(codec) -> Ok(codec)
    Completion(_) -> Error(hidden)
  }
}
