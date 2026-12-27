//// Start from an authorized task snapshot and advance only through
//// committed entries. Reconnects obtain a fresh snapshot under current grants.

import dream/servers/mist/sse.{
  create_continuation, event, handle_event, set_event_id, stop_connection,
  upgrade_to_sse,
}
import dream_access.{type Principal}
import dream_agent/a2a.{Cancelled, Completed, Failed, Rejected, StreamUpdates}
import dream_agent/event.{
  type Entry, type FeedId, type Update, Cursor, FeedId, get_text,
}
import dream_agent/identity.{type RpcId, RunId, SessionId}
import dream_agent_http/events.{type Signal, Disconnect, ReadCommitted}
import dream_agent_http/internal/a2a/operations.{
  load_authorized_task, submit_message,
}
import dream_agent_http/internal/a2a/output.{build_output, get_fault}
import dream_agent_http/internal/a2a/parameters.{parse_lookup, parse_message}
import dream_agent_http/internal/a2a/projection.{get_task_state, state_to_string}
import dream_agent_http/internal/a2a/reply.{
  Internal, TaskMissing, UnsupportedStream, create_fault, serialize_result,
}
import dream_agent_http/internal/streaming/replay.{
  validate_feed, validate_position,
}
import dream_agent_http/peer.{
  type Peer, type Streaming, Artifact, Status, Unchanged,
}
import dream_agent_http/routes.{type Refusal}
import dream_agent_http/task.{
  type Commands, type History, type Task, Message, NoHistory,
}
import dream_uuid.{to_string}
import gleam/erlang/process.{type Subject, send}
import gleam/int.{to_string as decimal}
import gleam/json.{bool, object, preprocessed_array, string}
import gleam/option.{None, Some}
import gleam/result.{map_error, replace_error, try}

pub type Mode {
  Subscribe
  Begin
}

type Connection {
  Connection(
    id: RpcId,
    person: Principal,
    origin: Task,
    history: History,
    feed: FeedId,
    source: Streaming,
    commands: Commands,
  )
}

type State {
  Refused(reason: Refusal)
  Opening(subject: Subject(Signal))
  Following(subject: Subject(Signal), position: Int)
}

type Step {
  End
  Idle
  Advance(position: Int)
}

/// Never upgrade before verifying task identity and current audience.
pub fn start_stream(request, mode, id, params, person, peer) {
  case prepare(mode, id, params, person, peer) {
    Error(reason) -> create_fault(Some(id), reason)
    Ok(connection) ->
      upgrade_to_sse(
        request,
        dependencies: connection,
        on_init: initialize,
        on_message: handle_signal,
      )
  }
}

fn prepare(mode, id, params, person, peer: Peer) {
  use source <- try(require_source(peer.streaming))
  use #(task, history) <- try(resolve_task(mode, params, person, peer.tasks))
  let streams = source.streams
  use feed <- try(streams.open(person, task.id) |> map_error(get_fault))
  Ok(Connection(id, person, task, history, feed, source, peer.tasks))
}

fn require_source(streaming) {
  case streaming {
    None -> Error(UnsupportedStream)
    Some(source) -> Ok(source)
  }
}

fn resolve_task(mode, params, person, commands) {
  case mode {
    Begin -> start_message(params, person, commands)
    Subscribe -> load_task(params, person, commands)
  }
}

fn start_message(params, person, commands) {
  use input <- try(parse_message(params))
  use task <- try(submit_message(
    Message(..input, mode: StreamUpdates),
    person,
    commands,
  ))
  Ok(#(task, input.history))
}

fn load_task(params, person, commands) {
  use #(id, _) <- try(parse_lookup(params))
  use task <- try(load_authorized_task(id, person, commands))
  case is_terminal(get_task_state(task.status, task.question)) {
    True -> Error(UnsupportedStream)
    False -> Ok(#(task, NoHistory))
  }
}

fn initialize(subject, connection: Connection) {
  let streams = connection.source.streams
  let state = case streams.listen(connection.person, connection.feed, subject) {
    Ok(Nil) -> Opening(subject)
    Error(reason) -> Refused(reason)
  }
  send(subject, ReadCommitted)
  #(state, None)
}

fn handle_signal(state, signal, socket, connection) {
  case state, signal {
    Refused(_), _ | _, Disconnect -> stop_connection()
    Opening(subject), ReadCommitted ->
      advance(start_snapshot(socket, connection), subject, state)
    Following(subject, position), ReadCommitted ->
      advance(load_next(position, socket, connection), subject, state)
  }
}

fn advance(result, subject, state) {
  case result {
    Error(_reason) | Ok(End) -> stop_connection()
    Ok(Idle) -> create_continuation(state)
    Ok(Advance(position)) -> schedule(subject, position)
  }
}

fn schedule(subject, position) {
  send(subject, ReadCommitted)
  create_continuation(Following(subject, position))
}

fn start_snapshot(socket, connection: Connection) {
  let source = connection.source
  let person = connection.person
  use snapshot <- try(
    source.snapshot(person, connection.origin.id) |> map_error(get_fault),
  )
  let Cursor(feed, position) = snapshot.through
  use Nil <- try(
    validate_feed(connection.feed, feed) |> replace_error(TaskMissing),
  )
  let task = snapshot.task
  use Nil <- try(validate_identity(task, connection.origin))
  let state = get_task_state(task.status, task.question)
  use payload <- try(build_output(
    task,
    person,
    connection.commands,
    state,
    connection.history,
    True,
  ))
  use current <- try(load_authorized_task(task.id, person, connection.commands))
  use Nil <- try(validate_identity(current, task))
  use Nil <- try(write(
    socket,
    position,
    object([#("task", payload)]),
    connection,
  ))
  Ok(get_step(state, position))
}

fn validate_identity(task: Task, origin: Task) {
  case #(task.id, task.session) == #(origin.id, origin.session) {
    True -> Ok(Nil)
    False -> Error(TaskMissing)
  }
}

fn load_next(position, socket, connection: Connection) {
  let streams = connection.source.streams
  use next <- try(
    streams.read(connection.person, connection.feed, Some(position))
    |> map_error(get_fault),
  )
  case next {
    None -> Ok(Idle)
    Some(entry) -> deliver(entry, position, socket, connection)
  }
}

fn deliver(entry: Entry(Update), last, socket, connection: Connection) {
  let Cursor(feed, position) = entry.cursor
  use Nil <- try(
    validate_feed(connection.feed, feed) |> replace_error(TaskMissing),
  )
  use Nil <- try(
    validate_position(Some(last), position) |> replace_error(Internal),
  )
  case entry.run_id == connection.origin.id {
    False -> Ok(Advance(position))
    True -> handle_entry(entry, position, socket, connection)
  }
}

fn handle_entry(entry, position, socket, connection: Connection) {
  let source = connection.source
  use change <- try(
    source.project(connection.person, entry) |> map_error(get_fault),
  )
  let streams = source.streams
  use Nil <- try(
    streams.check(connection.person, entry) |> map_error(get_fault),
  )
  use #(payload, step) <- try(build_change(change, connection.origin, position))
  use Nil <- try(write_change(socket, position, payload, connection))
  Ok(step)
}

fn write_change(socket, position, payload, connection) {
  case payload {
    None -> Ok(Nil)
    Some(value) -> write(socket, position, value, connection)
  }
}

fn build_change(change, task, position) {
  case change {
    Unchanged -> Ok(#(None, Advance(position)))
    Status(current) -> build_status(current, task, position)
    Artifact(id, text, append, last) ->
      Ok(#(
        Some(build_artifact(task, id, text, append, last)),
        Advance(position),
      ))
  }
}

fn build_status(current: Task, task, position) {
  use Nil <- try(validate_identity(current, task))
  let state = get_task_state(current.status, current.question)
  let status = object([#("state", string(state_to_string(state)))])
  let payload =
    object([
      #("statusUpdate", object([#("status", status), ..get_fields(task)])),
    ])
  Ok(#(Some(payload), get_step(state, position)))
}

fn build_artifact(task, id, text, append, last) {
  let part = object([#("text", string(get_text(text)))])
  let artifact =
    object([#("artifactId", string(id)), #("parts", preprocessed_array([part]))])
  object([
    #(
      "artifactUpdate",
      object([
        #("artifact", artifact),
        #("append", bool(append)),
        #("lastChunk", bool(last)),
        ..get_fields(task)
      ]),
    ),
  ])
}

fn get_fields(task: Task) {
  let RunId(id) = task.id
  let SessionId(context) = task.session
  [
    #("taskId", string(to_string(id))),
    #("contextId", string(to_string(context))),
  ]
}

fn write(socket, position, payload, connection: Connection) {
  let FeedId(feed) = connection.feed
  let cursor = to_string(feed) <> ":" <> decimal(position)
  let frame =
    event(serialize_result(connection.id, payload)) |> set_event_id(cursor)
  handle_event(socket, frame) |> replace_error(Internal)
}

fn get_step(state, position) {
  case is_terminal(state) {
    True -> End
    False -> Advance(position)
  }
}

fn is_terminal(state) -> Bool {
  case state {
    Completed | Failed | Cancelled | Rejected -> True
    _ -> False
  }
}
