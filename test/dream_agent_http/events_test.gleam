//// Exercise authorization and replay on the actual mounted endpoint.

import dream/http/header.{Header}
import dream/http/request.{Get, Http1, Https, Request, Text, set_params}
import dream/router.{find_route, run_controller_chain}
import dream/servers/mist/server.{
  bind, context, server, services, start_with_handle, stop,
}
import dream_access.{Principal}
import dream_agent/event.{
  type Entry, Cursor, Entry, EventId, FeedId, StepFinished,
}
import dream_agent/identity.{RunId}
import dream_agent/outcome.{ToolCallStep}
import dream_agent_http/events.{Disconnect, ReadCommitted, Streams}
import dream_agent_http/routes.{Conceal, Hidden}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url, to_string}
import gleam/erlang/process.{send}
import gleam/option.{type Option, None, Some}
import gleam/string.{split_once}
import snippets/event_routes.{endpoints}
import snippets/mount.{mount}

pub fn tests() -> TestSuite {
  describe("Authenticated event feed", [
    it("recheck the second child after access changes between servers", fn() {
      // Arrange
      let first = Streams(..streams(), read: first_only)
      let second = Streams(..streams(), check: withdrawn)
      // Act
      let actual = resume(first, second)
      // Assert
      actual
      |> should
      |> be_equal(#(first_frame(), ""))
      |> or_fail_with("Never send the withdrawn sibling")
    }),

    it("resume between sibling updates on another server", fn() {
      // Arrange
      let first = Streams(..streams(), read: first_only)
      // Act
      let actual = resume(first, streams())
      // Assert
      actual
      |> should
      |> be_equal(#(first_frame(), second_frame()))
      |> or_fail_with("Deliver the next sibling once with its own origin")
    }),
    it("drain committed updates in feed order without another wake", fn() {
      // Act
      let actual = connect(streams(), "", Some(2))
      // Assert
      actual
      |> should
      |> be_equal(first_frame() <> second_frame())
      |> or_fail_with("Keep independent positions for the same local sequence")
    }),
    it("ignore an early wake when listener registration fails", fn() {
      // Arrange
      let source = Streams(..streams(), listen: refused)
      // Act
      let actual = connect(source, "", None)
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Never deliver from refused registrations")
    }),
    it("close without disclosing a revoked update", fn() {
      // Arrange
      let source = Streams(..streams(), check: fn(_, _) { Error(Hidden) })
      // Act
      let actual = connect(source, "", None)
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Check authority again at delivery")
    }),
    it("stay subscribed when caught up until disconnected", fn() {
      // Arrange
      let source = Streams(..streams(), listen: finish)
      // Act
      let actual =
        connect(
          source,
          "Last-Event-ID: " <> to_string(namespace_dns) <> ":8\r\n",
          None,
        )
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Do not replay a delivered event")
    }),
    it("require authentication before opening the stream", fn() {
      // Act
      let actual = status(None, to_string(namespace_url), [])
      // Assert
      actual
      |> should
      |> be_equal(401)
      |> or_fail_with("Require authentication")
    }),
    it("conceal inaccessible feeds", fn() {
      // Act
      let actual = status(Some(person()), to_string(namespace_oid), [])
      // Assert
      actual |> should |> be_equal(404) |> or_fail_with("Conceal the feed")
    }),
    it("reject malformed run identifiers", fn() {
      // Act
      let actual = status(Some(person()), "invalid", [])
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Reject malformed identifiers")
    }),
    it("reject a cursor from another feed before upgrading", fn() {
      // Arrange
      let headers = [Header("Last-Event-ID", to_string(namespace_url) <> ":4")]
      // Act
      let actual = status(Some(person()), to_string(namespace_url), headers)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Reject foreign cursors")
    }),
    it("reject malformed cursor positions", fn() {
      // Arrange
      let headers = [
        Header("Last-Event-ID", to_string(namespace_dns) <> ":broken"),
      ]
      // Act
      let actual = status(Some(person()), to_string(namespace_url), headers)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Reject a nonnumeric position")
    }),
  ])
}

pub fn connect(source, header, count) {
  let port = free_port()
  let assert Ok(handle) =
    server()
    |> bind("127.0.0.1")
    |> context(Some(person()))
    |> services(source)
    |> server.router(mount(endpoints(), Conceal))
    |> start_with_handle(port)
  let request =
    "GET /agents/runs/"
    <> to_string(namespace_url)
    <> "/events HTTP/1.1\r\nhost: 127.0.0.1\r\n"
    <> header
    <> "\r\n"
  let bytes = receive_events(port, request, count)
  stop(handle)
  bytes
}

fn person() {
  Principal("reader", "org", [])
}

fn streams() {
  Streams(resolve, fn(_, _, _) { Ok(Nil) }, read, check)
}

fn resolve(actor, run) {
  case #(actor, run) == #(person(), RunId(namespace_url)) {
    True -> Ok(FeedId(namespace_dns))
    False -> Error(Hidden)
  }
}

fn read(_actor, feed, after) {
  case after {
    None ->
      Ok(
        Some(Entry(
          Cursor(feed, 4),
          EventId(namespace_oid),
          RunId(namespace_dns),
          StepFinished(1, ToolCallStep),
        )),
      )
    Some(4) ->
      Ok(
        Some(Entry(
          Cursor(feed, 8),
          EventId(namespace_dns),
          RunId(namespace_oid),
          StepFinished(1, ToolCallStep),
        )),
      )
    _ -> Ok(None)
  }
}

fn check(actor, _entry) {
  case actor == person() {
    True -> Ok(Nil)
    False -> Error(Hidden)
  }
}

fn status(actor, id, headers) {
  let request =
    Request(
      Get,
      Https,
      Http1,
      "/agents/runs/" <> id <> "/events",
      "",
      [],
      None,
      None,
      None,
      Text(""),
      headers,
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount(endpoints(), Conceal), request)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    actor,
    streams(),
  ).status
}

fn first_only(actor, feed, after) {
  case after {
    None -> read(actor, feed, after)
    Some(_) -> Ok(None)
  }
}

fn refused(_, _, subject) {
  send(subject, ReadCommitted)
  Error(Hidden)
}

fn finish(_, _, subject) {
  send(subject, ReadCommitted)
  send(subject, Disconnect)
  Ok(Nil)
}

fn resume(first, second) {
  let bytes = connect(first, "", Some(1))
  let assert Ok(#(_, header)) = split_once(bytes, "id: ")
  let assert Ok(#(cursor, _)) = split_once(header, "\n")
  #(bytes, connect(second, "Last-Event-ID: " <> cursor <> "\r\n", Some(1)))
}

fn first_frame() {
  frame("4", namespace_oid, namespace_dns)
}

fn second_frame() {
  frame("8", namespace_dns, namespace_oid)
}

fn frame(position, event, origin) {
  "id: "
  <> to_string(namespace_dns)
  <> ":"
  <> position
  <> "\ndata: {\"event_id\":\""
  <> to_string(event)
  <> "\",\"run_id\":\""
  <> to_string(origin)
  <> "\",\"update\":{\"type\":\"step.finished\",\"sequence\":1,\"kind\":\"tool_call\"}}\n\n"
}

@external(erlang, "dream_agent_http_sse_fixture", "free_port")
fn free_port() -> Int

@external(erlang, "dream_agent_http_sse_fixture", "receive_events")
fn receive_events(port: Int, request: String, count: Option(Int)) -> String

fn withdrawn(actor, entry: Entry(update)) {
  let assert True = actor == person()
  case entry.run_id == RunId(namespace_oid) {
    True -> Error(Hidden)
    False -> Ok(Nil)
  }
}
