//// A2A services for an authenticated endpoint. Store credentials separately
//// from public configuration views and recheck authority on each operation.

import dream_access.{type Principal}
import dream_agent/event.{
  type Cursor, type Entry, type ReleasedText, type Update,
}
import dream_agent/identity.{type RunId}
import dream_agent_http/events.{type Streams}
import dream_agent_http/routes.{type Refusal}
import dream_agent_http/task.{type Commands, type Task}
import gleam/option.{type Option}

/// Select supported services independently and advertise the same capabilities.
pub type Peer {
  /// Ordinary task commands remain available on the combined route.
  Peer(tasks: Commands, streaming: Option(Streaming), push: Option(Push))
}

/// Capture a current task and the last included feed position together.
pub type Snapshot {
  /// A new subscription starts immediately after the captured cursor.
  Snapshot(task: Task, through: Cursor)
}

/// Translate a committed public entry without exposing private task state.
pub type Change {
  /// Report the task status at the position of this update.
  Status(task: Task)
  /// Supply checked content with the original artifact identity.
  Artifact(id: String, text: ReleasedText, append: Bool, last: Bool)
  /// A visible entry with no corresponding A2A update.
  Unchanged
}

/// Read the same authorized feed as public event subscriptions.
pub type Streaming {
  /// Bind the snapshot and cursor under current access in the store.
  Streaming(
    streams: Streams,
    snapshot: fn(Principal, RunId) -> Result(Snapshot, Refusal),
    project: fn(Principal, Entry(Update)) -> Result(Change, Refusal),
  )
}

/// A configuration intended for the authenticated caller. Return a safe
/// display URL only. Never include endpoint credentials or secret query data.
pub type Registration {
  /// The server assigns an ID scoped to the indicated task.
  Registration(task: RunId, id: String, url: String)
}

/// Untrusted registration data passed only to the application writer.
pub type Proposed {
  /// Validate the destination against the current network policy before
  /// saving, and again when sending. Never log this request.
  Proposed(
    task: RunId,
    id: Option(String),
    url: String,
    token: Option(String),
    authentication: Option(Authentication),
  )
}

/// Authentication material accepted only during configuration creation.
pub type Authentication {
  /// Keep credentials in the harness secret store.
  Authentication(scheme: String, credentials: Option(String))
}

/// A page scoped to one task and the current caller.
pub type Registrations {
  /// Return a continuation only when there are more authorized records.
  Registrations(items: List(Registration), next: Option(String))
}

/// Resolve and recheck the task and configuration together under lock.
/// Size selects the page size from the caller's optional maximum.
pub type Push {
  /// Each callback requires fresh authority, including configuration reads.
  Push(
    save: fn(Principal, Proposed) -> Result(Registration, Refusal),
    read: fn(Principal, RunId, String) -> Result(Registration, Refusal),
    remove: fn(Principal, RunId, String) -> Result(Nil, Refusal),
    size: fn(Principal, RunId, Option(Int)) -> Result(Int, Refusal),
    list: fn(Principal, RunId, Int, Option(String)) ->
      Result(Registrations, Refusal),
  )
}
