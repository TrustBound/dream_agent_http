//// Serialize only public, audience-checked updates. A diagnostic cannot be
//// passed to this encoder. Keep transport framing independent of JSON.

import dream_agent/action.{ActionRef}
import dream_agent/event.{
  type Entry, type Update, AgentReported, AgentSpawned, CheckedText,
  ContextCompacted, DecisionClosed, DecisionEscalated, DecisionOpened,
  DecisionReminder, EventId, EvidenceRecorded, GoalAssessed, RunFinished,
  RunStarted, RunWaiting, StepFinished, ToolFinished, ToolStarted, get_text,
}
import dream_agent/goal.{GoalRef}
import dream_agent/identity.{DecisionId, RunId}
import dream_agent/outcome.{
  type ExecutionSummary, AgentReportStep, AgentSpawnedStep, CancelStep,
  CompactionStep, DecisionAnswered, DecisionApproved, DecisionApprovedEdited,
  DecisionCancelled, DecisionDefaulted, DecisionDenied, DecisionStep,
  DecisionTimedOut, ExecutionCancelled, ExecutionCompleted, ExecutionFailed,
  ExecutionOutputInvalid, ExecutionRefused, ExecutionStoppedAtLimit,
  ExecutionTrippedGuardrail, ModelCallStep, NoticeStep, RunFinishedStep,
  TimerStep, ToolCallStep, UserMessageStep, WorkflowStep,
}
import dream_uuid.{to_string}
import gleam/json.{type Json, int, object, string}

/// Keep snapshots and event summaries on the same wire vocabulary.
pub fn summary_to_json(summary: ExecutionSummary) -> Json {
  case summary {
    ExecutionCompleted -> string("completed")
    ExecutionRefused -> string("refused")
    ExecutionStoppedAtLimit -> string("stopped_at_limit")
    ExecutionOutputInvalid -> string("output_invalid")
    ExecutionTrippedGuardrail -> string("tripped_guardrail")
    ExecutionCancelled -> string("cancelled")
    ExecutionFailed -> string("failed")
  }
}

/// The SSE id is the scoped feed cursor. These identifiers remain stable
/// when replaying a child event with its own local sequence number.
pub fn entry_to_json(entry: Entry(Update)) -> Json {
  let EventId(id) = entry.id
  let RunId(origin) = entry.run_id
  object([
    #("event_id", string(to_string(id))),
    #("run_id", string(to_string(origin))),
    #("update", update_to_json(entry.payload)),
  ])
}

fn update_to_json(update: Update) {
  case update {
    RunStarted(agent) -> payload("run.started", [#("agent", string(agent))])
    CheckedText(text) ->
      payload("text.checked", [#("text", string(get_text(text)))])
    StepFinished(sequence, kind) ->
      payload("step.finished", [
        #("sequence", int(sequence)),
        #("kind", step_to_json(kind)),
      ])
    ToolStarted -> payload("tool.started", [])
    ToolFinished -> payload("tool.finished", [])
    DecisionOpened(DecisionId(id), by) ->
      decision("decision.opened", id, [#("asked_by", string(by))])
    DecisionReminder(DecisionId(id)) -> decision("decision.reminder", id, [])
    DecisionEscalated(DecisionId(id), role) ->
      decision("decision.escalated", id, [#("to_role", string(role))])
    DecisionClosed(DecisionId(id), outcome) ->
      decision("decision.closed", id, [#("outcome", decision_to_json(outcome))])
    AgentSpawned(RunId(id), path) ->
      payload("agent.spawned", [
        #("child_run_id", string(to_string(id))),
        #("agent_path", string(path)),
      ])
    AgentReported(RunId(id)) ->
      payload("agent.reported", [#("child_run_id", string(to_string(id)))])
    ContextCompacted(sequence) ->
      payload("context.compacted", [#("sequence", int(sequence))])
    RunWaiting -> payload("run.waiting", [])
    RunFinished(status) ->
      payload("run.finished", [#("status", summary_to_json(status))])
    EvidenceRecorded(ActionRef(id)) ->
      payload("evidence.recorded", [#("action_ref", string(to_string(id)))])
    GoalAssessed(GoalRef(id)) ->
      payload("goal.assessed", [#("goal_ref", string(to_string(id)))])
  }
}

fn payload(kind, fields) {
  object([#("type", string(kind)), ..fields])
}

fn decision(kind, id, fields) {
  payload(kind, [#("decision_id", string(to_string(id))), ..fields])
}

fn step_to_json(kind) {
  case kind {
    UserMessageStep -> string("user_message")
    ModelCallStep -> string("model_call")
    ToolCallStep -> string("tool_call")
    DecisionStep -> string("decision")
    AgentSpawnedStep -> string("agent_spawned")
    AgentReportStep -> string("agent_report")
    NoticeStep -> string("notice")
    CompactionStep -> string("compaction")
    WorkflowStep -> string("workflow_step")
    TimerStep -> string("timer")
    CancelStep -> string("cancel")
    RunFinishedStep -> string("run_finished")
  }
}

fn decision_to_json(outcome) {
  case outcome {
    DecisionApproved -> string("approved")
    DecisionApprovedEdited -> string("approved_edited")
    DecisionDenied -> string("denied")
    DecisionAnswered -> string("answered")
    DecisionDefaulted -> string("defaulted")
    DecisionTimedOut -> string("timed_out")
    DecisionCancelled -> string("cancelled")
  }
}
