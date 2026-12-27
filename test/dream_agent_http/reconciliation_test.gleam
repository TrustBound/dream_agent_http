//// Compare the mounted reconciliation route with actual SSE payloads.

import dream/http/request.{Get, Http1, Https, Request, Text, set_params}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream_access.{Principal}
import dream_agent/event.{
  type Cursor, type Entry, Cursor, Entry, EventId, FeedId, RunFinished,
  RunWaiting,
}
import dream_agent/identity.{RunId}
import dream_agent/outcome.{ExecutionCompleted}
import dream_agent_http/events.{Streams}
import dream_agent_http/events_test.{connect}
import dream_agent_http/reconciliation.{Feed}
import dream_agent_http/routes.{Conceal, Hidden}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{
  namespace_dns, namespace_oid, namespace_url, namespace_x500, to_string,
}
import gleam/option.{None, Some}
import gleam/string.{split_once}
import snippets/mount.{mount}
import snippets/reconciliation_routes.{endpoints}

pub fn tests() -> TestSuite {
  describe("Event reconciliation", [
    it(
      "return the same two authorized events as SSE across a removed position",
      fn() {
        // Arrange
        let expected = streamed()
        // Act
        let actual = pull(query(), source())
        // Assert
        actual
        |> should
        |> be_equal(create_json_response(200, expected))
        |> or_fail_with("Match both serialized SSE envelopes in order")
      },
    ),
    it("omit an entry whose source has been removed", fn() {
      // Arrange
      let feed = Feed(..source(), read: fn(_, _) { Ok([last()]) })
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"events\":[{\"event_id\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\",\"run_id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"update\":{\"type\":\"run.finished\",\"status\":\"completed\"}}]}",
      ))
      |> or_fail_with("Preserve the later public event")
    }),
    it("withhold the entire response on a late revocation", fn() {
      // Arrange
      let feed = Feed(..source(), check: revoked)
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Conceal revocation without leaking entries")
    }),
    it("reject an anchor outside the authorized feed before reading", fn() {
      // Arrange
      let feed =
        Feed(
          ..source(),
          locate: fn(_, _, _) { Ok(Cursor(FeedId(namespace_url), 3)) },
          read: fn(_, _) { panic },
        )
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Keep the anchor in scope")
    }),
    it("reject a foreign feed in the returned rows", fn() {
      // Arrange
      let row = Entry(..last(), cursor: Cursor(FeedId(namespace_url), 9))
      let feed = Feed(..source(), read: fn(_, _) { Ok([row]) })
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Refuse foreign rows")
    }),
    it("reject reversed positions", fn() {
      // Arrange
      let feed = Feed(..source(), read: fn(_, _) { Ok([last(), first()]) })
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Refuse reversed history")
    }),
    it("reject the anchor event even if a store changed its position", fn() {
      // Arrange
      let row = Entry(..first(), id: EventId(namespace_dns))
      let feed = Feed(..source(), read: fn(_, _) { Ok([row]) })
      // Act
      let actual = pull(query(), feed)
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Preserve event identity")
    }),
    it("reject a missing anchor", fn() {
      // Act
      let actual = pull("", source())
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Require a webhook ID")
    }),
    it("reject a stream position supplied as an event ID", fn() {
      // Act
      let actual = pull(query() <> ":4", source())
      // Assert
      actual
      |> should
      |> be_equal(invalid())
      |> or_fail_with("Separate event IDs from stream positions")
    }),
  ])
}

fn invalid() {
  create_json_response(422, "{\"error\":\"invalid_input\"}")
}

fn query() {
  "after=" <> to_string(namespace_dns)
}

fn feed() {
  FeedId(namespace_dns)
}

fn first() {
  Entry(
    Cursor(feed(), 4),
    EventId(namespace_oid),
    RunId(namespace_oid),
    RunWaiting,
  )
}

fn last() {
  Entry(
    Cursor(feed(), 9),
    EventId(namespace_x500),
    RunId(namespace_url),
    RunFinished(ExecutionCompleted),
  )
}

fn source() {
  Feed(fn(_) { Ok(feed()) }, locate, read, fn(_, _) { Ok(Nil) })
}

fn locate(actor, scope, id) {
  let assert True =
    #(actor, scope, id)
    == #(Principal("reader", "org", []), feed(), EventId(namespace_dns))
  Ok(Cursor(scope, 3))
}

fn read(actor, cursor: Cursor) {
  let assert True =
    #(actor, cursor) == #(Principal("reader", "org", []), Cursor(feed(), 3))
  Ok([first(), last()])
}

fn revoked(_, entry: Entry(update)) {
  case entry.id == last().id {
    True -> Error(Hidden)
    False -> Ok(Nil)
  }
}

fn stream(_, _, after) {
  case after {
    Some(3) -> Ok(Some(first()))
    Some(4) -> Ok(Some(last()))
    _ -> Ok(None)
  }
}

fn streamed() {
  let source =
    Streams(fn(_, _) { Ok(feed()) }, fn(_, _, _) { Ok(Nil) }, stream, fn(_, _) {
      Ok(Nil)
    })
  let bytes =
    connect(
      source,
      "Last-Event-ID: " <> to_string(namespace_dns) <> ":3\r\n",
      Some(2),
    )
  let assert Ok(#(_, before)) = split_once(bytes, "data: ")
  let assert Ok(#(one, rest)) = split_once(before, "\n\n")
  let assert Ok(#(_, after)) = split_once(rest, "data: ")
  let assert Ok(#(two, "")) = split_once(after, "\n\n")
  "{\"events\":[" <> one <> "," <> two <> "]}"
}

fn pull(query, source) {
  let request =
    Request(
      Get,
      Https,
      Http1,
      "/agents/events",
      query,
      [],
      None,
      None,
      None,
      Text(""),
      [],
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
    Some(Principal("reader", "org", [])),
    source,
  )
}
