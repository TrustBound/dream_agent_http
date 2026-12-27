//// Verify the exact public wire vocabulary and the replay trust boundary.

import dream_agent/action.{ActionRef}
import dream_agent/agent.{agent}
import dream_agent/event.{
  AgentReported, AgentSpawned, ContextCompacted, Cursor, DecisionClosed,
  DecisionEscalated, DecisionOpened, DecisionReminder, Entry, EventId,
  EvidenceRecorded, FeedId, GoalAssessed, RunFinished, RunStarted, RunWaiting,
  StepFinished, ToolFinished, ToolStarted, create_checked_text,
}
import dream_agent/goal.{GoalRef}
import dream_agent/identity.{DecisionId, RunId}
import dream_agent/outcome.{
  AgentReportStep, AgentSpawnedStep, CancelStep, CompactionStep,
  DecisionAnswered, DecisionApproved, DecisionApprovedEdited, DecisionCancelled,
  DecisionDefaulted, DecisionDenied, DecisionStep, DecisionTimedOut,
  ExecutionCancelled, ExecutionCompleted, ExecutionFailed,
  ExecutionOutputInvalid, ExecutionRefused, ExecutionStoppedAtLimit,
  ExecutionTrippedGuardrail, ModelCallStep, NoticeStep, RunFinishedStep,
  TimerStep, ToolCallStep, UserMessageStep, WorkflowStep,
}
import dream_agent_http/events.{Streams}
import dream_agent_http/events_test.{connect}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url, to_string}
import gleam/option.{None, Some}

pub fn tests() -> TestSuite {
  describe("Public update projection", [
    wire(
      RunStarted("helper"),
      "{\"type\":\"run.started\",\"agent\":\"helper\"}",
    ),
    wire(
      checked(),
      "{\"type\":\"text.checked\",\"text\":\"line\\nid: forged\"}",
    ),
    wire(ToolStarted, "{\"type\":\"tool.started\"}"),
    wire(ToolFinished, "{\"type\":\"tool.finished\"}"),
    wire(
      DecisionOpened(DecisionId(namespace_dns), "lead"),
      "{\"type\":\"decision.opened\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"asked_by\":\"lead\"}",
    ),
    wire(
      DecisionReminder(DecisionId(namespace_dns)),
      "{\"type\":\"decision.reminder\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
    ),
    wire(
      DecisionEscalated(DecisionId(namespace_dns), "reviewer"),
      "{\"type\":\"decision.escalated\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"to_role\":\"reviewer\"}",
    ),
    wire(
      AgentSpawned(RunId(namespace_dns), "child"),
      "{\"type\":\"agent.spawned\",\"child_run_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"agent_path\":\"child\"}",
    ),
    wire(
      AgentReported(RunId(namespace_dns)),
      "{\"type\":\"agent.reported\",\"child_run_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
    ),
    wire(ContextCompacted(4), "{\"type\":\"context.compacted\",\"sequence\":4}"),
    wire(RunWaiting, "{\"type\":\"run.waiting\"}"),
    wire(
      EvidenceRecorded(ActionRef(namespace_dns)),
      "{\"type\":\"evidence.recorded\",\"action_ref\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
    ),
    wire(
      GoalAssessed(GoalRef(namespace_dns)),
      "{\"type\":\"goal.assessed\",\"goal_ref\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
    ),
    wire(
      StepFinished(1, UserMessageStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"user_message\"}",
    ),
    wire(
      StepFinished(1, ModelCallStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"model_call\"}",
    ),
    wire(
      StepFinished(1, ToolCallStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"tool_call\"}",
    ),
    wire(
      StepFinished(1, DecisionStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"decision\"}",
    ),
    wire(
      StepFinished(1, AgentSpawnedStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"agent_spawned\"}",
    ),
    wire(
      StepFinished(1, AgentReportStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"agent_report\"}",
    ),
    wire(
      StepFinished(1, NoticeStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"notice\"}",
    ),
    wire(
      StepFinished(1, CompactionStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"compaction\"}",
    ),
    wire(
      StepFinished(1, WorkflowStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"workflow_step\"}",
    ),
    wire(
      StepFinished(1, TimerStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"timer\"}",
    ),
    wire(
      StepFinished(1, CancelStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"cancel\"}",
    ),
    wire(
      StepFinished(1, RunFinishedStep),
      "{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"run_finished\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionApproved),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"approved\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionApprovedEdited),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"approved_edited\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionDenied),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"denied\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionAnswered),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"answered\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionDefaulted),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"defaulted\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionTimedOut),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"timed_out\"}",
    ),
    wire(
      DecisionClosed(DecisionId(namespace_dns), DecisionCancelled),
      "{\"type\":\"decision.closed\",\"decision_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"outcome\":\"cancelled\"}",
    ),
    wire(
      RunFinished(ExecutionCompleted),
      "{\"type\":\"run.finished\",\"status\":\"completed\"}",
    ),
    wire(
      RunFinished(ExecutionRefused),
      "{\"type\":\"run.finished\",\"status\":\"refused\"}",
    ),
    wire(
      RunFinished(ExecutionStoppedAtLimit),
      "{\"type\":\"run.finished\",\"status\":\"stopped_at_limit\"}",
    ),
    wire(
      RunFinished(ExecutionOutputInvalid),
      "{\"type\":\"run.finished\",\"status\":\"output_invalid\"}",
    ),
    wire(
      RunFinished(ExecutionTrippedGuardrail),
      "{\"type\":\"run.finished\",\"status\":\"tripped_guardrail\"}",
    ),
    wire(
      RunFinished(ExecutionCancelled),
      "{\"type\":\"run.finished\",\"status\":\"cancelled\"}",
    ),
    wire(
      RunFinished(ExecutionFailed),
      "{\"type\":\"run.finished\",\"status\":\"failed\"}",
    ),

    it("close on a foreign event", fn() {
      // Arrange
      let source = fixture(FeedId(namespace_url), ToolStarted)
      // Act
      let actual = connect(source, "", None)
      // Assert
      actual |> should |> be_equal("") |> or_fail_with("Keep the feed fixed")
    }),
    it("close on an event at the last delivered position", fn() {
      // Arrange
      let source = fixture(feed(), ToolStarted)
      // Act
      let actual =
        connect(
          source,
          "Last-Event-ID: " <> to_string(namespace_dns) <> ":6\r\n",
          None,
        )
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Never repeat a position")
    }),
  ])
}

fn wire(update, expected) {
  it("encode only " <> expected, fn() {
    // Arrange
    let source = fixture(feed(), update)
    let body =
      "{\"event_id\":\""
      <> to_string(namespace_oid)
      <> "\",\"run_id\":\""
      <> to_string(namespace_url)
      <> "\",\"update\":"
      <> expected
      <> "}"
    // Act
    let actual = connect(source, "", Some(1))
    // Assert
    actual
    |> should
    |> be_equal(
      "id: " <> to_string(namespace_dns) <> ":6\ndata: " <> body <> "\n\n",
    )
    |> or_fail_with("Use the durable position and approved fields")
  })
}

fn checked() {
  let assert Ok(update) =
    create_checked_text(agent(name: "helper"), "line\nid: forged")
  update
}

fn fixture(origin, update) {
  Streams(
    fn(_, _) { Ok(feed()) },
    fn(_, _, _) { Ok(Nil) },
    fn(_, _, _) { row(origin, 6, update) },
    fn(_, _) { Ok(Nil) },
  )
}

fn feed() {
  FeedId(namespace_dns)
}

fn row(feed, position, update) {
  Ok(
    Some(Entry(
      Cursor(feed, position),
      EventId(namespace_oid),
      RunId(namespace_url),
      update,
    )),
  )
}
