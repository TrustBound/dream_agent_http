//// Exercise A2A through the authenticated route and actual SSE sockets.

import dream/http/request.{Http1, Https, Post, Request, Text, set_params}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream/servers/mist/server.{
  bind, context, server, services, start_with_handle, stop,
}
import dream_access.{Principal}
import dream_agent/a2a.{StreamUpdates}
import dream_agent/agent.{agent}
import dream_agent/event.{
  type Entry, CheckedText, Cursor, Entry, EventId, FeedId, StepFinished,
  create_checked_text,
}
import dream_agent/identity.{RunId, SessionId}
import dream_agent/outcome.{
  Completed, Finished, Running, TextOutput, ToolCallStep,
}
import dream_agent_http/events.{Disconnect, ReadCommitted, Streams}
import dream_agent_http/peer.{
  Artifact, Authentication, Peer, Proposed, Push, Registration, Registrations,
  Snapshot, Status, Streaming, Unchanged,
}
import dream_agent_http/routes.{Conceal, Hidden}
import dream_agent_http/task.{type Message, Commands, Task}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url}
import gleam/bit_array.{byte_size, from_string}
import gleam/erlang/process.{send}
import gleam/int.{to_string}
import gleam/option.{type Option, None, Some}
import snippets/mount.{mount}
import snippets/peer_routes.{endpoints}

pub fn tests() -> TestSuite {
  describe("Authenticated A2A peer", [
    it("save credentials without reflecting them", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"CreateTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\",\"token\":\"private\",\"authentication\":{\"scheme\":\"Bearer\",\"credentials\":\"secret\"}}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\"}}",
      ))
      |> or_fail_with("Expected to save credentials without reflecting them")
    }),
    it("read the scoped configuration", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"GetTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\"}}",
      ))
      |> or_fail_with("Expected to read the scoped configuration")
    }),
    it("delete the scoped configuration", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"DeleteTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{}}",
      ))
      |> or_fail_with("Expected to delete the scoped configuration")
    }),
    it("apply the harness size on omission", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"configs\":[{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\"}],\"nextPageToken\":\"more\"}}",
      ))
      |> or_fail_with("Expected to apply the harness size on omission")
    }),
    it("forward a smaller selection and continuation", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"pageSize\":3,\"pageToken\":\"more\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"configs\":[]}}",
      ))
      |> or_fail_with(
        "Expected to forward a smaller selection and continuation",
      )
    }),
    it("reject a nonpositive request", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"pageSize\":0}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject a nonpositive request")
    }),
    it("reject a request above the wire range before policy", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"pageSize\":2147483648}}"
      let service =
        Peer(..peer(), push: Some(Push(..push(), size: fn(_, _, _) { panic })))
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with(
        "Expected to reject a request above the wire range before policy",
      )
    }),
    it("pass the largest valid size to policy", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"pageSize\":2147483647}}"
      let service =
        Peer(
          ..peer(),
          push: Some(
            Push(..push(), size: fn(_, _, size) {
              let assert Some(2_147_483_647) = size
              Ok(2)
            }),
          ),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"configs\":[{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\"}],\"nextPageToken\":\"more\"}}",
      ))
      |> or_fail_with("Expected to pass the largest valid size to policy")
    }),
    it("reject a nonpositive selection", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(..peer(), push: Some(Push(..push(), size: fn(_, _, _) { Ok(0) })))
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to reject a nonpositive selection")
    }),
    it("respect the requested maximum", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"pageSize\":1}}"
      let service =
        Peer(..peer(), push: Some(Push(..push(), size: fn(_, _, _) { Ok(2) })))
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to respect the requested maximum")
    }),
    it("reject oversized store responses", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          push: Some(
            Push(..push(), list: fn(_, _, _, _) {
              Ok(Registrations([record(), record(), record()], None))
            }),
          ),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to reject oversized store responses")
    }),
    it("reject a mixed task page", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ListTaskPushNotificationConfigs\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          push: Some(
            Push(..push(), list: fn(_, _, _, _) {
              Ok(Registrations(
                [record(), Registration(..record(), task: RunId(namespace_url))],
                None,
              ))
            }),
          ),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to reject a mixed task page")
    }),
    it("refuse foreign deletion before removal", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"DeleteTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service =
        Peer(
          ..peer(),
          push: Some(
            Push(
              ..push(),
              read: fn(_, _, _) {
                Ok(Registration(..record(), task: RunId(namespace_url)))
              },
              remove: fn(_, _, _) { panic },
            ),
          ),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to refuse foreign deletion before removal")
    }),
    it("reject a mismatched configuration", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"GetTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service =
        Peer(
          ..peer(),
          push: Some(
            Push(..push(), read: fn(_, _, _) {
              Ok(Registration(..record(), id: "other"))
            }),
          ),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to reject a mismatched configuration")
    }),
    it("require current delete authority", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"DeleteTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service =
        Peer(
          ..peer(),
          push: Some(Push(..push(), remove: fn(_, _, _) { Error(Hidden) })),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to require current delete authority")
    }),
    it("authorize before creating", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"CreateTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\",\"url\":\"https://example.org\"}}"
      let service =
        Peer(
          ..peer(),
          tasks: Commands(..commands(), read: fn(_, _) { Error(Hidden) }),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to authorize before creating")
    }),
    it("reject an invalid task reference", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"GetTaskPushNotificationConfig\",\"params\":{\"taskId\":\"invalid\",\"id\":\"one\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject an invalid task reference")
    }),
    it("reject absent push support", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"GetTaskPushNotificationConfig\",\"params\":{\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"id\":\"one\"}}"
      let service = Peer(..peer(), push: None)
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32003,\"message\":\"Push notifications not supported\"}}",
      ))
      |> or_fail_with("Expected to reject absent push support")
    }),
    it("reject absent stream support", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SendStreamingMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"héllo\"}]}}}"
      let service = Peer(..peer(), streaming: None)
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32004,\"message\":\"Unsupported operation\"}}",
      ))
      |> or_fail_with("Expected to reject absent stream support")
    }),
    it("reject a completed subscription", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          tasks: Commands(..commands(), read: fn(_, _) { Ok(done()) }),
        )
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"error\":{\"code\":-32004,\"message\":\"Unsupported operation\"}}",
      ))
      |> or_fail_with("Expected to reject a completed subscription")
    }),
    it("retain basic task reads", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service = peer()
      // Act
      let actual = dispatch(body, service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to retain basic task reads")
    }),
    it("stream checked results through completion", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SendStreamingMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"héllo\"}]}}}"
      let service = peer()
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\nid: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:4\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"artifactUpdate\":{\"artifact\":{\"artifactId\":\"report\",\"parts\":[{\"text\":\"safe\"}]},\"append\":false,\"lastChunk\":true,\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}}\n\nid: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:5\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"statusUpdate\":{\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}}\n\n",
      )
      |> or_fail_with("Expected to stream checked results through completion")
    }),
    it("skip siblings and unchanged updates after a snapshot", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service = peer()
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\nid: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:4\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"artifactUpdate\":{\"artifact\":{\"artifactId\":\"report\",\"parts\":[{\"text\":\"safe\"}]},\"append\":false,\"lastChunk\":true,\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}}\n\nid: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:5\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"statusUpdate\":{\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}}\n\n",
      )
      |> or_fail_with(
        "Expected to skip siblings and unchanged updates after a snapshot",
      )
    }),
    it("stop after a terminal snapshot", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(..source(), snapshot: fn(_, _) {
              Ok(Snapshot(done(), Cursor(FeedId(namespace_oid), 1)))
            }),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"artifacts\":[]}}}\n\n",
      )
      |> or_fail_with("Expected to stop after a terminal snapshot")
    }),
    it("close when listener enrollment fails", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(
              ..source(),
              streams: Streams(..streams(), listen: fn(_, _, _) {
                Error(Hidden)
              }),
            ),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Expected to close when listener enrollment fails")
    }),
    it("reject a foreign snapshot", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(..source(), snapshot: fn(_, _) {
              Ok(Snapshot(
                Task(..task(Running), session: SessionId(namespace_dns)),
                Cursor(FeedId(namespace_oid), 1),
              ))
            }),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Expected to reject a foreign snapshot")
    }),
    it("refresh artifacts after interrupted access and removal", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let before =
        Peer(..peer(), tasks: Commands(..commands(), artifacts: visible))
      let after =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(..source(), snapshot: fn(_, _) {
              Ok(Snapshot(done(), Cursor(FeedId(namespace_oid), 6)))
            }),
          ),
        )
      // Act
      let actual = reconnect(body, before, after)
      // Assert
      actual
      |> should
      |> be_equal(#(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[{\"artifactId\":\"report\",\"parts\":[{\"text\":\"formerly visible\"}]}]}}}\n\n",
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:6\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"artifacts\":[]}}}\n\n",
      ))
      |> or_fail_with(
        "Rebuild from the current authorized task without a removed artifact",
      )
    }),
    it("close without leaking a revoked update", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(
              ..source(),
              streams: Streams(..streams(), check: fn(_, _) { Error(Hidden) }),
            ),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\n",
      )
      |> or_fail_with("Expected to close without leaking a revoked update")
    }),
    it("avoid resending a snapshot on duplicate wakes", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(
              ..source(),
              streams: Streams(..streams(), listen: wake, read: fn(_, _, _) {
                Ok(None)
              }),
            ),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\n",
      )
      |> or_fail_with(
        "Expected to avoid resending a snapshot on duplicate wakes",
      )
    }),
    it("reject a repeated position", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(
              ..source(),
              streams: Streams(..streams(), read: fn(actor, feed, _) {
                next(actor, feed, Some(0))
              }),
            ),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\n",
      )
      |> or_fail_with("Expected to reject a repeated position")
    }),
    it("reject a foreign feed", fn() {
      // Arrange
      let body =
        "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"SubscribeToTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      let service =
        Peer(
          ..peer(),
          streaming: Some(
            Streaming(
              ..source(),
              streams: Streams(..streams(), read: fn(actor, _, after) {
                next(actor, FeedId(namespace_url), after)
              }),
            ),
          ),
        )
      // Act
      let actual = connect(body, service)
      // Assert
      actual
      |> should
      |> be_equal(
        "id: 6ba7b812-9dad-11d1-80b4-00c04fd430c8:1\ndata: {\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}\n\n",
      )
      |> or_fail_with("Expected to reject a foreign feed")
    }),
  ])
}

fn person() {
  Principal("member", "org", [])
}

fn task(status) {
  Task(RunId(namespace_dns), SessionId(namespace_url), status, fn(_, _) { None })
}

fn done() {
  task(Finished(Completed(TextOutput("private"))))
}

fn commands() {
  Commands(
    submit,
    fn(_, _) { Ok(task(Running)) },
    fn(_, _) { Error(Hidden) },
    fn(_, _) { Error(Hidden) },
    fn(_, _, _) { Ok([]) },
    fn(_, _) { Ok([]) },
  )
}

fn submit(_, input: Message) {
  let assert StreamUpdates = input.mode
  Ok(task(Running))
}

fn peer() {
  Peer(commands(), Some(source()), Some(push()))
}

fn push() {
  Push(save, read, remove, size, page)
}

fn record() {
  Registration(RunId(namespace_dns), "one", "https://example.org")
}

fn save(actor, proposal) {
  let assert True = actor == person()
  let assert Proposed(
    id,
    Some("one"),
    "https://example.org",
    Some("private"),
    Some(Authentication("Bearer", Some("secret"))),
  ) = proposal
  let assert True = id == RunId(namespace_dns)
  Ok(record())
}

fn read(actor, task, id) {
  let assert True =
    #(actor, task, id) == #(person(), RunId(namespace_dns), "one")
  Ok(record())
}

fn remove(actor, task, id) {
  let assert True =
    #(actor, task, id) == #(person(), RunId(namespace_dns), "one")
  Ok(Nil)
}

fn size(actor, task, requested) {
  let assert True = #(actor, task) == #(person(), RunId(namespace_dns))
  select_size(requested)
}

fn select_size(requested) {
  case requested {
    None -> Ok(2)
    Some(3) -> Ok(1)
    _ -> Error(Hidden)
  }
}

fn page(actor, task, size, token) {
  let assert True = #(actor, task) == #(person(), RunId(namespace_dns))
  select_page(size, token)
}

fn select_page(size, token) {
  case size, token {
    2, None -> Ok(Registrations([record()], Some("more")))
    1, Some("more") -> Ok(Registrations([], None))
    _, _ -> Error(Hidden)
  }
}

fn dispatch(body, service) {
  let assert Ok(inner) = endpoints(1)
  let request =
    Request(
      Post,
      Https,
      Http1,
      "/agents/a2a",
      "",
      [],
      None,
      None,
      None,
      Text(body),
      [],
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount(inner, Conceal), request)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    Some(person()),
    service,
  )
}

fn source() {
  Streaming(streams(), snapshot, project)
}

fn streams() {
  Streams(open, fn(_, _, _) { Ok(Nil) }, next, fn(_, _) { Ok(Nil) })
}

fn open(actor, task) {
  let assert True = #(actor, task) == #(person(), RunId(namespace_dns))
  Ok(FeedId(namespace_oid))
}

fn snapshot(_, _) {
  Ok(Snapshot(task(Running), Cursor(FeedId(namespace_oid), 1)))
}

fn next(_, feed, after) {
  let assert Some(position) = after
  let origin = case position {
    1 -> namespace_url
    _ -> namespace_dns
  }
  Ok(
    Some(Entry(
      Cursor(feed, position + 1),
      EventId(namespace_dns),
      RunId(origin),
      StepFinished(position, ToolCallStep),
    )),
  )
}

fn project(_, entry: Entry(update)) {
  let assert True = entry.run_id == RunId(namespace_dns)
  select_change(entry.cursor)
}

fn select_change(cursor) {
  case cursor {
    Cursor(_, 3) -> Ok(Unchanged)
    Cursor(_, 4) -> checked()
    Cursor(_, 5) -> Ok(Status(done()))
    _ -> Error(Hidden)
  }
}

fn checked() {
  let assert Ok(CheckedText(text)) =
    create_checked_text(agent(name: "writer"), "safe")
  Ok(Artifact("report", text, False, True))
}

fn wake(_, _, subject) {
  send(subject, ReadCommitted)
  send(subject, ReadCommitted)
  send(subject, Disconnect)
  Ok(Nil)
}

fn visible(_, _) {
  let assert Ok(CheckedText(text)) =
    create_checked_text(agent(name: "writer"), "formerly visible")
  Ok([#("report", text)])
}

fn reconnect(body, before, after) {
  let initial = receive_frames(body, before, Some(1))
  #(initial, connect(body, after))
}

fn connect(body, service) {
  receive_frames(body, service, None)
}

fn receive_frames(body, service, count) {
  let port = free_port()
  let assert Ok(inner) = endpoints(1)
  let assert Ok(handle) =
    server()
    |> bind("127.0.0.1")
    |> context(Some(person()))
    |> services(service)
    |> server.router(mount(inner, Conceal))
    |> start_with_handle(port)
  let request =
    "POST /agents/a2a HTTP/1.1\r\nhost: 127.0.0.1\r\ncontent-type: application/json\r\ncontent-length: "
    <> to_string(byte_size(from_string(body)))
    <> "\r\n\r\n"
    <> body
  let bytes = receive_events(port, request, count)
  stop(handle)
  bytes
}

@external(erlang, "dream_agent_http_sse_fixture", "free_port")
fn free_port() -> Int

@external(erlang, "dream_agent_http_sse_fixture", "receive_events")
fn receive_events(port: Int, request: String, count: Option(Int)) -> String
