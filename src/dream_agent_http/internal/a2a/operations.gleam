//// Validate every address against the authorized result, including on
//// follow-ups. The harness repeats these checks atomically at dispatch.

import dream_agent/a2a.{
  type TaskState, AuthRequired, Cancelled, Completed, Failed, InputRequired,
  Rejected, WaitForResult,
}
import dream_agent_http/internal/a2a/output.{build_output, get_fault}
import dream_agent_http/internal/a2a/pages.{type Policy}
import dream_agent_http/internal/a2a/parameters.{
  parse_lookup, parse_message, parse_query,
}
import dream_agent_http/internal/a2a/projection.{get_task_state}
import dream_agent_http/internal/a2a/reply.{
  type Fault, CannotCancel, Internal, TaskMissing, UnknownMethod,
}
import dream_agent_http/task.{
  type Commands, type Message, type Page, type Query, type Task, Context, Follow,
  NewSession, NoHistory,
}
import gleam/int.{min}
import gleam/json.{type Json, int, object, preprocessed_array, string}
import gleam/list.{length, try_map}
import gleam/option.{None, Some, unwrap}
import gleam/result.{map_error, try}

/// Dispatch only a correlated call from the authenticated route.
pub fn handle_call(
  method: String,
  params,
  person,
  commands: Commands,
  policy: Policy,
) -> Result(Json, Fault) {
  case method {
    "GetTask" -> load_task(params, person, commands)
    "CancelTask" -> handle_cancel(params, person, commands)
    "ListTasks" -> load_tasks(params, person, commands, policy)
    "SendMessage" -> handle_message(params, person, commands)
    _ -> Error(UnknownMethod)
  }
}

pub fn load_authorized_task(id, person, commands: Commands) {
  use task <- try(commands.read(person, id) |> map_error(get_fault))
  use Nil <- try(validate_id(task, id))
  Ok(task)
}

pub fn submit_message(message: Message, person, commands: Commands) {
  use expected <- try(resolve(message.address, person, commands))
  use task <- try(commands.send(person, message) |> map_error(get_fault))
  use Nil <- try(validate_context(task, expected))
  use Nil <- try(validate_target(task, message.address))
  Ok(task)
}

fn load_task(params, person, commands: Commands) {
  use #(id, history) <- try(parse_lookup(params))
  use task <- try(load_authorized_task(id, person, commands))
  build_output(task, person, commands, get_state(task), history, True)
}

fn validate_id(task: Task, id) {
  case task.id == id {
    True -> Ok(Nil)
    False -> Error(TaskMissing)
  }
}

fn handle_cancel(params, person, commands: Commands) {
  use #(id, _) <- try(parse_lookup(params))
  use task <- try(commands.cancel(person, id) |> map_error(get_fault))
  use Nil <- try(validate_id(task, id))
  case get_state(task) {
    Cancelled ->
      build_output(task, person, commands, Cancelled, NoHistory, True)
    _ -> Error(CannotCancel)
  }
}

fn handle_message(params, person, commands: Commands) {
  use message <- try(parse_message(params))
  use task <- try(submit_message(message, person, commands))
  let state = get_state(task)
  use Nil <- try(validate_return(message.mode, state))
  use payload <- try(build_output(
    task,
    person,
    commands,
    state,
    message.history,
    True,
  ))
  Ok(object([#("task", payload)]))
}

fn resolve(address, person, commands) {
  case address {
    NewSession -> Ok(None)
    Context(session) -> Ok(Some(session))
    Follow(id, session) -> load_follow_context(id, session, person, commands)
  }
}

fn load_follow_context(id, session, person, commands) {
  use existing <- try(load_authorized_task(id, person, commands))
  use Nil <- try(validate_context(existing, session))
  Ok(Some(existing.session))
}

fn validate_target(task, address) {
  case address {
    Follow(id, _) -> validate_id(task, id)
    _ -> Ok(Nil)
  }
}

fn validate_context(task: Task, context) {
  case context {
    Some(id) if id != task.session -> Error(TaskMissing)
    _ -> Ok(Nil)
  }
}

fn validate_return(mode, state) {
  case mode {
    WaitForResult -> validate_interrupt(state)
    _ -> Ok(Nil)
  }
}

fn validate_interrupt(state: TaskState) {
  case state {
    Completed | Failed | Cancelled | Rejected | InputRequired | AuthRequired ->
      Ok(Nil)
    _ -> Error(Internal)
  }
}

fn get_state(task: Task) {
  get_task_state(task.status, task.question)
}

fn load_tasks(params, person, commands: Commands, policy) {
  use query <- try(parse_query(params, policy))
  use page <- try(commands.list(person, query) |> map_error(get_fault))
  use Nil <- try(validate_page(page, query))
  use tasks <- try(try_map(page.tasks, build_row(_, person, commands, query)))
  Ok(
    object([
      #("tasks", preprocessed_array(tasks)),
      #("nextPageToken", string(unwrap(page.next, ""))),
      #("pageSize", int(query.size)),
      #("totalSize", int(page.total)),
    ]),
  )
}

fn validate_page(page: Page, query: Query) {
  validate_count(length(page.tasks), query.size, page.total)
}

fn validate_count(count, size, total) {
  case count <= min(size, total) {
    True -> Ok(Nil)
    False -> Error(Internal)
  }
}

fn build_row(row: Task, person, commands: Commands, query: Query) {
  use Nil <- try(validate_context(row, query.session))
  let state = get_state(row)
  case query.state {
    Some(expected) if expected != state -> Error(Internal)
    _ ->
      build_output(row, person, commands, state, query.history, query.artifacts)
  }
}
