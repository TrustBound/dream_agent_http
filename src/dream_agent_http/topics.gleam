//// Explicit typed topic publication and audience-checked message reads.

import dream/http/request.{Get, Post, get_body_as_string, get_string_param}
import dream/http/response.{create_json_response}
import dream/http/status.{ok}
import dream/router.{type Router, route}
import dream_access.{type Principal}
import dream_agent/error.{type AgentError}
import dream_agent/execution.{type Publisher, save_publication}
import dream_agent/replay.{Available, Removed}
import dream_agent/schema.{parse_input}
import dream_agent/topic.{
  type MessageEvent, type MessageId, type MessageStore, type Topic, Completion,
  MessageId, Named, get_source, load_message,
}
import dream_agent_http/routes.{
  type Access, type Refusal, Hidden, InvalidInput, Missing,
  create_error_response, get_principal,
}
import dream_errors.{type Error}
import dream_json/json_encoders.{timestamp_to_string}
import dream_uuid.{from_string, to_string}
import gleam/json.{
  type Json, bool, object, preprocessed_array, string, to_string as encode,
}
import gleam/list.{filter}
import gleam/option.{None, Some}
import gleam/result.{map_error, replace_error, try}

/// Select only public channels. A resolver can derive this set per caller.
pub type Directory(value) {
  /// A fixed selection of named topics for this scope.
  Registered(topics: List(Topic(value)))
  /// Resolve a named target against trusted application registrations.
  Resolve(find: fn(Principal, String) -> Result(Topic(value), Refusal))
}

/// Resolve each submission and historical read for the current principal.
pub type Messages(connection, value) {
  /// The publisher checks current publish authority in its transaction.
  /// Resolve the original topic version and project authorized delivery
  /// details under the same read snapshot as the message.
  Messages(
    directory: Directory(value),
    publisher: fn(Principal, Topic(value)) ->
      Result(Publisher(connection), Refusal),
    history: fn(Principal, MessageId) -> Result(Topic(value), Refusal),
    store: MessageStore(connection, value),
    deliveries: fn(Principal, MessageId) -> Result(List(Json), Refusal),
    failure: fn(Error(AgentError)) -> Refusal,
  )
}

/// Mount typed message publication and scoped retrieval.
///
/// ### Mount scoped topic routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/topic_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/routes.{type Access}
/// import dream_agent_http/topics.{type Messages, add_topic_routes}
///
/// pub fn endpoints() -> Router(Access, Messages(connection, value)) {
///   router() |> add_topic_routes()
/// }
/// ```
pub fn add_topic_routes(
  router: Router(Access, Messages(connection, value)),
) -> Router(Access, Messages(connection, value)) {
  router
  |> route(
    method: Post,
    path: "/topics/:name/messages",
    controller: publish,
    middleware: [],
  )
  |> route(
    method: Get,
    path: "/messages/:message_id",
    controller: show,
    middleware: [],
  )
}

fn publish(request, access, messages) {
  respond(access, submit(request, get_principal(access), messages))
}

fn submit(request, person, messages: Messages(connection, value)) {
  use name <- try(
    get_string_param(request, "name") |> replace_error(InvalidInput),
  )
  use target <- try(resolve(messages.directory, person, name))
  use codec <- try(check_name(target, name))
  use publisher <- try(messages.publisher(person, target))
  use text <- try(get_body_as_string(request) |> replace_error(InvalidInput))
  use body <- try(
    parse_input(text, using: codec.schema) |> replace_error(InvalidInput),
  )
  use MessageId(id) <- try(
    save_publication(body, publisher, by: person, to: target)
    |> map_error(messages.failure),
  )
  Ok(object([#("message_id", string(to_string(id)))]))
}

fn resolve(directory, person, name) {
  case directory {
    Registered(topics) -> select_topic(filter(topics, is_named(_, name)))
    Resolve(find) -> find(person, name)
  }
}

fn select_topic(items) {
  case items {
    [target] -> Ok(target)
    _ -> Error(Hidden)
  }
}

fn is_named(target, name) -> Bool {
  case get_source(target) {
    Named(codec) -> codec.name == name
    Completion(_) -> False
  }
}

fn check_name(target, name) {
  case get_source(target) {
    Named(codec) if codec.name == name -> Ok(codec)
    _ -> Error(Hidden)
  }
}

fn show(request, access, messages) {
  respond(access, read_message(request, get_principal(access), messages))
}

fn read_message(request, person, messages: Messages(connection, value)) {
  use raw <- try(
    get_string_param(request, "message_id") |> replace_error(InvalidInput),
  )
  use uuid <- try(from_string(raw) |> replace_error(InvalidInput))
  let id = MessageId(uuid)
  use channel <- try(messages.history(person, id))
  use codec <- try(get_codec(channel))
  use found <- try(
    load_message(id, messages.store, by: person, from: channel)
    |> map_error(messages.failure),
  )
  use event <- try(require_message(found))
  use deliveries <- try(messages.deliveries(person, id))
  Ok(message_to_json(event, codec.write, deliveries))
}

fn get_codec(channel) {
  case get_source(channel) {
    Named(codec) -> Ok(codec)
    Completion(_) -> Error(Hidden)
  }
}

fn require_message(found) {
  case found {
    Some(event) -> Ok(event)
    None -> Error(Missing)
  }
}

fn message_to_json(event: MessageEvent(value), write, deliveries) {
  let MessageId(id) = event.id
  object([
    #("message_id", string(to_string(id))),
    #("accepted_at", string(timestamp_to_string(event.at))),
    #("content", content_to_json(event.content, write)),
    #("deliveries", preprocessed_array(deliveries)),
  ])
}

fn content_to_json(content, write) {
  case content {
    Available(value) -> object([#("body", write(value))])
    Removed -> object([#("removed", bool(True))])
  }
}

fn respond(access, result) {
  case result {
    Ok(body) -> create_json_response(ok, encode(body))
    Error(refusal) -> create_error_response(access, refusal)
  }
}
