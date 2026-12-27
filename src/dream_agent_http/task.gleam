//// The HTTP harness owns task storage, session binding, and current access.
//// Keep untrusted input separate from released output.

import dream_access.{type Principal}
import dream_agent/a2a.{type ExchangeMode, type TaskState}
import dream_agent/event.{type ReleasedText}
import dream_agent/identity.{type DecisionId, type RunId, type SessionId}
import dream_agent/outcome.{type RunStatus}
import dream_agent/question.{type Question}
import dream_agent_http/routes.{type Refusal}
import gleam/dict.{type Dict}
import gleam/dynamic.{type Dynamic}
import gleam/option.{type Option}
import gleam/time/timestamp.{type Timestamp}

/// A2A's historyLength field. Reauthorize every message before returning it.
pub type History {
  /// The client supplied no bound. The harness still owns retrieval policy.
  NoClientLimit
  /// Do not query or include message history.
  NoHistory
  /// Return at most this positive number of the latest permitted messages.
  Recent(count: Int)
}

/// A request may create a session, continue a context or address a task.
pub type Address {
  /// Start a new session.
  NewSession
  /// Continue an authorized session.
  Context(session: SessionId)
  /// Verify both references together before dispatch.
  Follow(task: RunId, context: Option(SessionId))
}

/// Untrusted wire fields, including extensions, remain available to the host.
pub type Message {
  /// Validate supported parts and modes against the exposed skill before admission.
  Message(
    id: String,
    address: Address,
    parts: List(Dict(String, Dynamic)),
    parameters: Dict(String, Dynamic),
    mode: ExchangeMode,
    history: History,
  )
}

/// Audience-checked task summary. Never serialize the raw outcome.
pub type Task {
  /// Resolve only a currently visible decision of this task.
  Task(
    id: RunId,
    session: SessionId,
    status: RunStatus,
    question: fn(DecisionId, List(DecisionId)) -> Option(Question),
  )
}

/// A released history entry bound to a specific task and context.
pub type Entry {
  /// Public input checked for this audience.
  UserMessage(id: String, text: ReleasedText)
  /// Public reply after output checks.
  AgentMessage(id: String, text: ReleasedText)
}

/// Apply filters and authorize in storage before counting or paging.
pub type Query {
  /// Scope the opaque page token to the caller and the same query.
  Query(
    session: Option(SessionId),
    state: Option(TaskState),
    since: Option(Timestamp),
    size: Int,
    token: Option(String),
    history: History,
    artifacts: Bool,
  )
}

/// Keep the count and continuation in the same authorized snapshot.
pub type Page {
  /// Use None for the last page.
  Page(tasks: List(Task), total: Int, next: Option(String))
}

/// An application adapter for authorized durable operations. Validate follow-up
/// identity inside the write transaction and retain session input ordering.
/// A waiting send returns only after interruption or terminal execution.
pub type Commands {
  /// Each operation checks fresh authority. Return only released content.
  Commands(
    send: fn(Principal, Message) -> Result(Task, Refusal),
    read: fn(Principal, RunId) -> Result(Task, Refusal),
    list: fn(Principal, Query) -> Result(Page, Refusal),
    cancel: fn(Principal, RunId) -> Result(Task, Refusal),
    history: fn(Principal, RunId, History) -> Result(List(Entry), Refusal),
    artifacts: fn(Principal, RunId) ->
      Result(List(#(String, ReleasedText)), Refusal),
  )
}
