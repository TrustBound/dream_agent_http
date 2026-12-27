//// Publicly checked task observations and refusals at the operation boundary.

import dream/http/request.{Bytes, Http1, Https, Post, Request, Text, set_params}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream_access.{Principal}
import dream_agent/a2a.{ReturnOnAdmission, WaitForResult}
import dream_agent/agent.{agent}
import dream_agent/event.{CheckedText, create_checked_text}
import dream_agent/identity.{DecisionId, RunId, SessionId}
import dream_agent/outcome.{
  Cancelled, Completed, Finished, OutputInvalid, ProviderTurn, Ready, Refused,
  Running, TextOutput, Waiting, WaitingForDecision,
}
import dream_agent/question.{OpenUrlQuestion}
import dream_agent_http/routes.{Closed, Conceal, Forbidden, InvalidInput}
import dream_agent_http/task.{
  type Commands, type Message, type Query, AgentMessage, Commands, Context,
  Follow, NewSession, NoClientLimit, Page, Recent, Task, UserMessage,
}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_url}
import gleam/option.{None, Some}
import snippets/mount.{mount}
import snippets/task_routes.{endpoints}

pub fn tests() -> TestSuite {
  describe("A2A operations", [
    it("mount an authenticated task read", fn() {
      // Arrange
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to mount an authenticated task read")
    }),
    it("reject unauthenticated task requests", fn() {
      // Arrange
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual = mounted(body, None)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with("Expected to reject unauthenticated task requests")
    }),
    it("refuse malformed JSON without echoing the body", fn() {
      // Arrange
      let body = Text("{")
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32700,\"message\":\"Parse error\"}}",
      ))
      |> or_fail_with(
        "Expected to refuse malformed JSON without echoing the body",
      )
    }),
    it("refuse a non UTF-8 document", fn() {
      // Arrange
      let body = Bytes(<<255>>)
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32700,\"message\":\"Parse error\"}}",
      ))
      |> or_fail_with("Expected to refuse a non UTF-8 document")
    }),
    it("reject duplicate method names before dispatch", fn() {
      // Arrange
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"method\":\"CancelTask\"}",
        )
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32600,\"message\":\"Invalid Request\"}}",
      ))
      |> or_fail_with(
        "Expected to reject duplicate method names before dispatch",
      )
    }),
    it("refuse a notification on a correlated route", fn() {
      // Arrange
      let body = Text("{\"jsonrpc\":\"2.0\",\"method\":\"ListTasks\"}")
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":null,\"error\":{\"code\":-32600,\"message\":\"Invalid Request\"}}",
      ))
      |> or_fail_with("Expected to refuse a notification on a correlated route")
    }),
    it("list tasks with omitted params", fn() {
      // Arrange
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"method\":\"ListTasks\"}",
        )
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"result\":{\"tasks\":[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"}}],\"nextPageToken\":\"next\",\"pageSize\":1,\"totalSize\":2}}",
      ))
      |> or_fail_with("Expected to list tasks with omitted params")
    }),
    it("reject a different ID before projecting output", fn() {
      // Arrange
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual = mounted(body, Some(Principal("member", "org", [])))
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":\"request\",\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with(
        "Expected to reject a different ID before projecting output",
      )
    }),
    it("reject an invalid page policy before mounting", fn() {
      // Arrange
      let size = 51
      // Act
      let actual = endpoints(size)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidInput))
      |> or_fail_with("Expected no mounted route")
    }),

    it("reject an unknown method", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"Unknown\",\"params\":{}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32601,\"message\":\"Method not found\"}}",
      ))
      |> or_fail_with("Expected to reject an unknown method")
    }),
    it("read an identified task", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to read an identified task")
    }),
    it("reject a malformed task identifier", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"other\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject a malformed task identifier")
    }),
    it("reject a negative history length", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"historyLength\":-1}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject a negative history length")
    }),
    it("skip all history reads when zero is requested", fn() {
      // Arrange
      let commands = Commands(..fixture(), history: fn(_, _, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"historyLength\":0}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with(
        "Expected to skip all history reads when zero is requested",
      )
    }),
    it("return checked messages in order", fn() {
      // Arrange
      let commands = Commands(..fixture(), history: history)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"historyLength\":2}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"history\":[{\"messageId\":\"0\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"checked\"}]},{\"messageId\":\"1\",\"role\":\"ROLE_AGENT\",\"parts\":[{\"text\":\"checked\"}]}],\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to return checked messages in order")
    }),
    it("refuse excess history without truncation", fn() {
      // Arrange
      let commands = Commands(..fixture(), history: history)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"historyLength\":1}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to refuse excess history without truncation")
    }),
    it("conceal a denied read", fn() {
      // Arrange
      let commands = Commands(..fixture(), read: fn(_, _) { Error(Forbidden) })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to conceal a denied read")
    }),
    it("reject a different task from storage", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to reject a different task from storage")
    }),
    it("cancel the addressed task", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"CancelTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_CANCELED\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to cancel the addressed task")
    }),
    it("refuse a terminal cancellation", fn() {
      // Arrange
      let commands = Commands(..fixture(), cancel: fn(_, _) { Error(Closed) })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"CancelTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32002,\"message\":\"Task not cancelable\"}}",
      ))
      |> or_fail_with("Expected to refuse a terminal cancellation")
    }),
    it("never report pending work as cancelled", fn() {
      // Arrange
      let commands = Commands(..fixture(), cancel: read)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"CancelTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32002,\"message\":\"Task not cancelable\"}}",
      ))
      |> or_fail_with("Expected to never report pending work as cancelled")
    }),
    it("map invalid application input safely", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), read: fn(_, _) { Error(InvalidInput) })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to map invalid application input safely")
    }),
    it("omit unrequested artifacts without reading them", fn() {
      // Arrange
      let commands = Commands(..fixture(), artifacts: fn(_, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"tasks\":[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"}}],\"nextPageToken\":\"next\",\"pageSize\":1,\"totalSize\":2}}",
      ))
      |> or_fail_with(
        "Expected to omit unrequested artifacts without reading them",
      )
    }),
    it("include requested authorized artifacts", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"includeArtifacts\":true,\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":\"TASK_STATE_WORKING\",\"pageSize\":1}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"tasks\":[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}],\"nextPageToken\":\"next\",\"pageSize\":1,\"totalSize\":2}}",
      ))
      |> or_fail_with("Expected to include requested authorized artifacts")
    }),
    it("refuse a foreign context in a list", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"contextId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with("Expected to refuse a foreign context in a list")
    }),
    it("reject an unknown status filter", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"status\":\"unknown\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject an unknown status filter")
    }),
    it("refuse a page with unrelated states", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"status\":\"TASK_STATE_FAILED\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to refuse a page with unrelated states")
    }),
    it("reject a page exceeding the requested size", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), list: fn(_, _) {
          Ok(Page([task(Running), task(Running)], 2, None))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to reject a page exceeding the requested size")
    }),
    it("reject a page exceeding the reported total", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), list: fn(_, _) {
          Ok(Page([task(Running)], 0, None))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to reject a page exceeding the reported total")
    }),
    it("refuse a spoofed agent role", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_AGENT\",\"parts\":[{\"text\":\"hello\"}]}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to refuse a spoofed agent role")
    }),
    it("refuse missing message fields", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to refuse missing message fields")
    }),
    it("refuse an invalid field type", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":1}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to refuse an invalid field type")
    }),
    it("wait for a completed task when configuration is omitted", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}]}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"artifacts\":[]}}}",
      ))
      |> or_fail_with(
        "Expected to wait for a completed task when configuration is omitted",
      )
    }),
    it("keep the same session when the client supplies a context", fn() {
      // Arrange
      let commands = Commands(..fixture(), send: continuation)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}],\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"artifacts\":[]}}}",
      ))
      |> or_fail_with(
        "Expected to keep the same session when the client supplies a context",
      )
    }),
    it("reject a mismatched follow up before sending", fn() {
      // Arrange
      let commands = Commands(..fixture(), send: fn(_, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}],\"contextId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
      ))
      |> or_fail_with(
        "Expected to reject a mismatched follow up before sending",
      )
    }),
    it("bind a follow up without an explicit context", fn() {
      // Arrange
      let commands = Commands(..fixture(), send: follow)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}],\"taskId\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_INPUT_REQUIRED\"},\"artifacts\":[]}}}",
      ))
      |> or_fail_with(
        "Expected to bind a follow up without an explicit context",
      )
    }),
    it("allow the admitted task to be working", fn() {
      // Arrange
      let commands = Commands(..fixture(), send: immediate)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}]},\"configuration\":{\"returnImmediately\":true}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"task\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}}",
      ))
      |> or_fail_with("Expected to allow the admitted task to be working")
    }),
    it("refuse a provider pause as a waiting reply", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), send: fn(_, _) {
          Ok(task(Waiting([ProviderTurn])))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"SendMessage\",\"params\":{\"message\":{\"messageId\":\"one\",\"role\":\"ROLE_USER\",\"parts\":[{\"text\":\"hello\"}]},\"configuration\":{\"returnImmediately\":false}}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to refuse a provider pause as a waiting reply")
    }),
    it("project ready without raw content", fn() {
      // Arrange
      let commands = Commands(..fixture(), read: fn(_, _) { Ok(task(Ready)) })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_SUBMITTED\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to project ready without raw content")
    }),
    it("project refused without raw content", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), read: fn(_, _) {
          Ok(task(Finished(Refused("private"))))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_REJECTED\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to project refused without raw content")
    }),
    it("project invalid without raw content", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), read: fn(_, _) {
          Ok(task(Finished(OutputInvalid(1))))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_FAILED\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to project invalid without raw content")
    }),
    it("project provider wait without raw content", fn() {
      // Arrange
      let commands =
        Commands(..fixture(), read: fn(_, _) {
          Ok(task(Waiting([ProviderTurn])))
        })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with("Expected to project provider wait without raw content")
    }),
    it("publish an authorization wait without the private URL", fn() {
      // Arrange
      let commands = Commands(..fixture(), read: authorization)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_AUTH_REQUIRED\"},\"artifacts\":[]}}",
      ))
      |> or_fail_with(
        "Expected to publish an authorization wait without the private URL",
      )
    }),
    it("serialize released artifact content", fn() {
      // Arrange
      let commands = Commands(..fixture(), artifacts: artifacts)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"},\"artifacts\":[{\"artifactId\":\"receipt\",\"parts\":[{\"text\":\"checked\"}]}]}}",
      ))
      |> or_fail_with("Expected to serialize released artifact content")
    }),
    it("reject page size 0", fn() {
      // Arrange
      let commands = Commands(..fixture(), list: fn(_, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"pageSize\":0}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject page size 0")
    }),
    it("reject page size 101", fn() {
      // Arrange
      let commands = Commands(..fixture(), list: fn(_, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"pageSize\":101}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject page size 101")
    }),
    it("reject page size None", fn() {
      // Arrange
      let commands = Commands(..fixture(), list: fn(_, _) { panic })
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"pageSize\":null}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32602,\"message\":\"Invalid params\"}}",
      ))
      |> or_fail_with("Expected to reject page size None")
    }),
    it("allow a page size of 50", fn() {
      // Arrange
      let commands = Commands(..fixture(), list: large_page)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 50)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"tasks\":[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"}}],\"nextPageToken\":\"next\",\"pageSize\":50,\"totalSize\":2}}",
      ))
      |> or_fail_with("Expected to allow a page size of 50")
    }),
    it("allow a page size of 100", fn() {
      // Arrange
      let commands = Commands(..fixture(), list: large_page)
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"pageSize\":100,\"pageToken\":\"opaque\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"result\":{\"tasks\":[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_WORKING\"}}],\"nextPageToken\":\"next\",\"pageSize\":100,\"totalSize\":2}}",
      ))
      |> or_fail_with("Expected to allow a page size of 100")
    }),
    it("recognize the unspecified state filter", fn() {
      // Arrange
      let commands = fixture()
      let body =
        Text(
          "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"ListTasks\",\"params\":{\"status\":\"TASK_STATE_UNSPECIFIED\"}}",
        )
      // Act
      let actual =
        dispatch(body, Some(Principal("member", "org", [])), commands, 1)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"jsonrpc\":\"2.0\",\"id\":0,\"error\":{\"code\":-32603,\"message\":\"Internal error\"}}",
      ))
      |> or_fail_with("Expected to recognize the unspecified state filter")
    }),
  ])
}

fn fixture() {
  Commands(send, read, load_page, cancel, fn(_, _, _) { Ok([]) }, fn(_, _) {
    Ok([])
  })
}

fn task(status) {
  Task(RunId(namespace_dns), SessionId(namespace_url), status, fn(_, _) { None })
}

fn send(person, message: Message) {
  let assert Principal("member", "org", []) = person
  let assert NewSession = message.address
  let assert WaitForResult = message.mode
  let assert NoClientLimit = message.history
  Ok(task(Finished(Completed(TextOutput("unreviewed")))))
}

fn continuation(_, message: Message) {
  let assert Context(id) = message.address
  let assert True = id == SessionId(namespace_url)
  Ok(task(Finished(Completed(TextOutput("private")))))
}

fn follow(_, message: Message) {
  let assert Follow(_, None) = message.address
  Ok(task(Waiting([WaitingForDecision(DecisionId(namespace_url))])))
}

fn immediate(_, message: Message) {
  let assert ReturnOnAdmission = message.mode
  Ok(task(Running))
}

fn read(_, _) {
  Ok(task(Running))
}

fn load_page(_, query: Query) {
  let assert 1 = query.size
  Ok(Page([task(Running)], 2, Some("next")))
}

fn cancel(_, _) {
  Ok(task(Finished(Cancelled("private", "private"))))
}

fn history(_, _, policy) {
  let assert Recent(_) = policy
  let assert Ok(CheckedText(text)) =
    create_checked_text(agent(name: "author"), "checked")
  Ok([UserMessage("0", text), AgentMessage("1", text)])
}

fn mounted(body, person) {
  dispatch(body, person, fixture(), 1)
}

fn dispatch(body, person, commands: Commands, size) {
  let assert Ok(inner) = endpoints(size)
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
      body,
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
    person,
    commands,
  )
}

fn authorization(_, _) {
  Ok(
    Task(
      ..task(Waiting([WaitingForDecision(DecisionId(namespace_url))])),
      question: fn(_, _) {
        Some(OpenUrlQuestion("private", "https://secret.invalid"))
      },
    ),
  )
}

fn artifacts(_, _) {
  let assert Ok(CheckedText(text)) =
    create_checked_text(agent(name: "author"), "checked")
  Ok([#("receipt", text)])
}

fn large_page(_, query: Query) {
  case query.size, query.token {
    100, Some("opaque") | 50, None -> Ok(Page([task(Running)], 2, Some("next")))
    _, _ -> panic
  }
}
