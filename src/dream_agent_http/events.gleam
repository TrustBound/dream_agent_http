//// Authenticated, resumable updates on Dream's dedicated SSE actor.
//// The listener supplies wake-ups only. Re-read authorized history on each wake.

import dream/http/header.{get_header}
import dream/http/request.{type Request, Get, get_string_param}
import dream/router.{type Router, route}
import dream/servers/mist/sse.{
  create_continuation, event, handle_event, set_event_id, stop_connection,
  upgrade_to_sse,
}
import dream_access.{type Principal}
import dream_agent/event.{type Entry, type FeedId, type Update}
import dream_agent/identity.{type RunId, RunId}
import dream_agent_http/internal/streaming/replay.{
  type Frame, type Reader, History, create_reader, load_frame,
}
import dream_agent_http/routes.{
  type Access, type Refusal, Closed, InvalidInput, create_error_response,
  get_principal,
}
import dream_uuid.{from_string}
import gleam/erlang/process.{type Subject, send}
import gleam/option.{type Option, None, Some}
import gleam/result.{replace_error, try}

/// Hints cannot inject content or advance the committed position.
pub type Signal {
  /// Read from the last successfully delivered cursor.
  ReadCommitted
  /// End this subscription, including after loss of authority.
  Disconnect
}

/// Resolve the authorized combined feed for the requested run.
/// The listener must monitor the subject owner and remove the registration
/// on exit. Signal ReadCommitted after commits and on store reconnect.
/// Read under current grants, preserving gaps in positions. Recheck the
/// exact update, its origin and sources at delivery, including on replay.
pub type Streams {
  /// Supply callbacks safe for the connection lifetime, beyond the request.
  Streams(
    open: fn(Principal, RunId) -> Result(FeedId, Refusal),
    listen: fn(Principal, FeedId, Subject(Signal)) -> Result(Nil, Refusal),
    read: fn(Principal, FeedId, Option(Int)) ->
      Result(Option(Entry(Update)), Refusal),
    check: fn(Principal, Entry(Update)) -> Result(Nil, Refusal),
  )
}

type Connection {
  Connection(reader: Reader, person: Principal, feed: FeedId, streams: Streams)
}

type State {
  Refused
  State(reader: Reader, subject: Subject(Signal))
}

/// Mount the public event feed under the authenticated agent scope.
/// Send Last-Event-ID from a previous event to resume on any server.
///
/// ### Mount the authorized event feed <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/event_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/events.{type Streams, add_event_route}
/// import dream_agent_http/routes.{type Access}
///
/// pub fn endpoints() -> Router(Access, Streams) {
///   router() |> add_event_route()
/// }
/// ```
pub fn add_event_route(
  router: Router(Access, Streams),
) -> Router(Access, Streams) {
  router
  |> route(
    method: Get,
    path: "/runs/:run_id/events",
    controller: subscribe,
    middleware: [],
  )
}

fn subscribe(request, access, streams) {
  case create_connection(request, get_principal(access), streams) {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(connection) ->
      upgrade_to_sse(
        request,
        dependencies: connection,
        on_init: initialize,
        on_message: handle_signal,
      )
  }
}

fn create_connection(request: Request, person, streams: Streams) {
  use raw <- try(
    get_string_param(request, "run_id") |> replace_error(InvalidInput),
  )
  use id <- try(from_string(raw) |> replace_error(InvalidInput))
  use feed <- try(streams.open(person, RunId(id)))
  let last = get_header(request.headers, "last-event-id")
  use reader <- try(create_reader(person, feed, last))
  Ok(Connection(reader, person, feed, streams))
}

fn initialize(subject, connection: Connection) {
  let listening =
    connection.streams.listen(connection.person, connection.feed, subject)
  let state = create_state(listening, connection.reader, subject)
  send(subject, ReadCommitted)
  #(state, None)
}

fn create_state(listening, reader, subject) {
  case listening {
    Ok(Nil) -> State(reader, subject)
    Error(_refusal) -> Refused
  }
}

fn handle_signal(state, signal, socket, connection: Connection) {
  case state, signal {
    Refused, _ | _, Disconnect -> stop_connection()
    State(reader, subject), ReadCommitted ->
      deliver(reader, subject, socket, connection.streams)
  }
}

fn deliver(reader, subject, socket, streams: Streams) {
  let history = History(streams.read, streams.check)
  let outcome = send_next(load_frame(reader, history), socket)
  handle_delivery(outcome, reader, subject)
}

fn send_next(result, socket) {
  use found <- try(result)
  case found {
    None -> Ok(None)
    Some(frame) -> write(socket, frame)
  }
}

fn write(socket, frame: Frame) {
  let message = event(frame.data) |> set_event_id(frame.id)
  use Nil <- try(handle_event(socket, message) |> replace_error(Closed))
  Ok(Some(frame.next))
}

fn handle_delivery(outcome, reader, subject) {
  case outcome {
    Error(_refusal) -> stop_connection()
    Ok(None) -> create_continuation(State(reader, subject))
    Ok(Some(next)) -> advance(subject, next)
  }
}

fn advance(subject, reader) {
  send(subject, ReadCommitted)
  create_continuation(State(reader, subject))
}
