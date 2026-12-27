//// Project only the references a signed notification may disclose.
//// Authorization to fetch the object is separate from event delivery.

import dream_agent/event.{
  type Entry, type Update, DecisionClosed, DecisionEscalated, DecisionOpened,
  EventId, RunFinished, RunWaiting,
}
import dream_agent/identity.{DecisionId, RunId}
import dream_uuid.{to_string}
import gleam/json.{object, string, to_string as encode}
import gleam/option.{type Option, None, Some}

/// Build the exact bytes used for signing and sending. Every other
/// update is omitted, including text already checked for a reader.
pub fn entry_to_body(entry: Entry(Update)) -> Option(String) {
  let EventId(id) = entry.id
  let RunId(origin) = entry.run_id
  project(entry.payload, id, origin)
}

fn project(update, id, origin) {
  case update {
    RunWaiting -> notice(id, "run.waiting", origin)
    RunFinished(_) -> notice(id, "run.finished", origin)
    DecisionOpened(DecisionId(decision), _) ->
      notice(id, "decision.opened", decision)
    DecisionEscalated(DecisionId(decision), _) ->
      notice(id, "decision.escalated", decision)
    DecisionClosed(DecisionId(decision), _) ->
      notice(id, "decision.closed", decision)
    _ -> None
  }
}

fn notice(id, kind, target) {
  object([
    #("id", string(to_string(id))),
    #("type", string(kind)),
    #("object_id", string(to_string(target))),
  ])
  |> encode
  |> Some
}
