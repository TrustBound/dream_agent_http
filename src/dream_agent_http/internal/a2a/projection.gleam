//// Translate execution independently of goal achievement. Only checked
//// artifacts supplied for the current audience can cross this boundary.

import dream_agent/a2a.{
  type TaskState, AuthRequired, Cancelled, Completed, Failed, InputRequired,
  Rejected, Submitted, Unspecified, Working,
}
import dream_agent/event.{type ReleasedText, get_text}
import dream_agent/identity.{
  type DecisionId, type RunId, type SessionId, RunId, SessionId,
}
import dream_agent/outcome.{
  type ExecutionSummary, type RunStatus, type Wait, ExecutionCancelled,
  ExecutionCompleted, ExecutionRefused, Finished, Ready, Running, Waiting,
  WaitingForDecision, outcome_to_summary,
}
import dream_agent/question.{type Question, OpenUrlQuestion}
import dream_agent_http/task.{type Entry, AgentMessage, UserMessage}
import dream_uuid.{to_string}
import gleam/json.{type Json, array, object, string}
import gleam/list.{filter_map}
import gleam/option.{type Option, None, Some}

/// The harness identifies the outstanding public question among current
/// decision waits. It owns the current audience and authorization checks.
pub fn get_task_state(
  status: RunStatus,
  question: fn(DecisionId, List(DecisionId)) -> Option(Question),
) -> TaskState {
  case status {
    Ready -> Submitted
    Running -> Working
    Waiting(waits) -> get_wait_state(filter_map(waits, decision), question)
    Finished(outcome) -> get_terminal_state(outcome_to_summary(outcome))
  }
}

/// Serialize only public task identity and verified artifact parts.
pub fn task_to_json(
  id: RunId,
  context: SessionId,
  state: TaskState,
  artifacts: Option(List(#(String, ReleasedText))),
  entries: List(Entry),
) -> Json {
  let RunId(task) = id
  let SessionId(session) = context
  object([
    #("id", string(to_string(task))),
    #("contextId", string(to_string(session))),
    #("status", object([#("state", string(state_to_string(state)))])),
    ..get_fields(entries, get_artifact_fields(artifacts))
  ])
}

/// Use the same vocabulary as the Dream Agent A2A client.
pub fn state_to_string(state: TaskState) -> String {
  case state {
    Unspecified -> "TASK_STATE_UNSPECIFIED"
    Submitted -> "TASK_STATE_SUBMITTED"
    Working -> "TASK_STATE_WORKING"
    InputRequired -> "TASK_STATE_INPUT_REQUIRED"
    AuthRequired -> "TASK_STATE_AUTH_REQUIRED"
    Completed -> "TASK_STATE_COMPLETED"
    Cancelled -> "TASK_STATE_CANCELED"
    Failed -> "TASK_STATE_FAILED"
    Rejected -> "TASK_STATE_REJECTED"
  }
}

fn decision(wait: Wait) {
  case wait {
    WaitingForDecision(id) -> Ok(id)
    _ -> Error(Nil)
  }
}

fn get_wait_state(ids, question) {
  case ids {
    [] -> Working
    [first, ..rest] -> get_question_state(question(first, rest))
  }
}

fn get_question_state(question) {
  case question {
    Some(OpenUrlQuestion(_, _)) -> AuthRequired
    _ -> InputRequired
  }
}

fn get_terminal_state(status: ExecutionSummary) {
  case status {
    ExecutionCompleted -> Completed
    ExecutionCancelled -> Cancelled
    ExecutionRefused -> Rejected
    _ -> Failed
  }
}

fn get_artifact_fields(artifacts) {
  case artifacts {
    None -> []
    Some(items) -> [#("artifacts", array(from: items, of: artifact_to_json))]
  }
}

fn artifact_to_json(artifact) {
  let #(id, checked) = artifact
  object([
    #("artifactId", string(id)),
    #("parts", array(from: [get_text(checked)], of: text_to_json)),
  ])
}

fn text_to_json(text) {
  object([#("text", string(text))])
}

fn get_fields(entries, fields) {
  case entries {
    [] -> fields
    _ -> [#("history", array(from: entries, of: entry_to_json)), ..fields]
  }
}

fn entry_to_json(entry) {
  case entry {
    UserMessage(id, text) -> message_to_json(id, text, "ROLE_USER")
    AgentMessage(id, text) -> message_to_json(id, text, "ROLE_AGENT")
  }
}

fn message_to_json(id, text, role) {
  object([
    #("messageId", string(id)),
    #("role", string(role)),
    #("parts", array(from: [get_text(text)], of: text_to_json)),
  ])
}
