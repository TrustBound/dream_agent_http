//// Resolve checked content only after validating the task address and state.

import dream_agent/a2a.{type TaskState}
import dream_agent_http/internal/a2a/history.{validate_history}
import dream_agent_http/internal/a2a/projection.{task_to_json}
import dream_agent_http/internal/a2a/reply.{
  type Fault, CannotCancel, InvalidParameters, TaskMissing,
}
import dream_agent_http/routes.{type Refusal, Closed, InvalidInput}
import dream_agent_http/task.{
  type Commands, type Task, NoClientLimit, NoHistory, Recent,
}
import gleam/option.{None, Some}
import gleam/result.{map, map_error, try}

/// A refused task and an absent task share the same protocol response.
pub fn get_fault(reason: Refusal) -> Fault {
  case reason {
    InvalidInput -> InvalidParameters
    Closed -> CannotCancel
    _ -> TaskMissing
  }
}

/// Fetch only the requested fields, after a fresh audience check.
pub fn build_output(
  task: Task,
  person,
  commands: Commands,
  state: TaskState,
  history,
  include,
) {
  use entries <- try(load_entries(commands, person, task.id, history))
  use artifacts <- try(load_artifacts(commands, person, task.id, include))
  Ok(task_to_json(task.id, task.session, state, artifacts, entries))
}

fn load_entries(commands: Commands, person, id, history) {
  case history {
    NoHistory -> Ok([])
    NoClientLimit ->
      commands.history(person, id, history) |> map_error(get_fault)
    Recent(count) -> load_history(commands, person, id, count)
  }
}

fn load_history(commands: Commands, person, id, count) {
  use rows <- try(
    commands.history(person, id, Recent(count)) |> map_error(get_fault),
  )
  validate_history(rows, count)
}

fn load_artifacts(commands: Commands, person, id, include) {
  case include {
    False -> Ok(None)
    True -> commands.artifacts(person, id) |> map_error(get_fault) |> map(Some)
  }
}
