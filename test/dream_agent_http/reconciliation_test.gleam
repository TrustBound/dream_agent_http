//// Compare the mounted reconciliation route with actual SSE payloads.

import dream/http/request.{Get, Http1, Https, Request, Text, set_params}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream_access.{Principal}
import dream_agent/action.{AttemptId}
import dream_agent/agent.{agent}
import dream_agent/event.{
  type Cursor, type Entry, type Update, Cursor, Entry, EventId, FeedId,
  RunFinished, RunWaiting, create_checked_text,
}
import dream_agent/identity.{RunId}
import dream_agent/outcome.{ExecutionCompleted}
import dream_agent_http/delivery.{
  type Attempt, Attempt, Delivered, Dispatch, Endpoint, Pending, Receipt,
  Recorded, RetryAt, Settled, Store, Unconfirmed, Withheld,
}
import dream_agent_http/events.{Streams}
import dream_agent_http/events_test.{connect}
import dream_agent_http/reconciliation.{Feed}
import dream_agent_http/routes.{Conceal, Hidden}
import dream_agent_http/webhook.{
  create_headers, create_signing_key, is_signature_valid,
}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{
  namespace_dns, namespace_oid, namespace_url, namespace_x500, to_string,
}
import gleam/bit_array.{from_string}
import gleam/erlang/process.{new_subject, receive_forever, send}
import gleam/int.{to_string as decimal}
import gleam/list.{contains}
import gleam/option.{None, Some}
import gleam/string.{split_once}
import gleam/time/timestamp.{from_unix_seconds}
import snippets/mount.{mount}
import snippets/reconciliation_routes.{endpoints}
import snippets/webhook_delivery.{process}

pub fn tests() -> TestSuite {
  describe("Event reconciliation", [
    it(
      "drop withdrawn checked content on reconnect and retain later positions",
      fn() {
        // Arrange
        let before =
          Streams(
            fn(_, _) { Ok(feed()) },
            fn(_, _, _) { Ok(Nil) },
            stream,
            fn(_, _) { Ok(Nil) },
          )
        let after = Streams(..before, read: removed)
        // Act
        let actual = reconnect(before, after)
        // Assert
        actual
        |> should
        |> be_equal(#(
          "id: 6ba7b810-9dad-11d1-80b4-00c04fd430c8:4\ndata: {\"event_id\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"run_id\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"update\":{\"type\":\"run.waiting\"}}\n\n",
          "id: 6ba7b810-9dad-11d1-80b4-00c04fd430c8:9\ndata: {\"event_id\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\",\"run_id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"update\":{\"type\":\"run.finished\",\"status\":\"completed\"}}\n\n",
        ))
        |> or_fail_with("Keep positions across removed content")
      },
    ),
    it("stop replay before emitting a formerly visible body", fn() {
      // Arrange
      let source =
        Streams(
          fn(_, _) { Ok(feed()) },
          fn(_, _, _) { Ok(Nil) },
          stale,
          fn(_, _) { Error(Hidden) },
        )
      // Act
      let actual =
        connect(
          source,
          "Last-Event-ID: " <> to_string(namespace_dns) <> ":4\r\n",
          None,
        )
      // Assert
      actual
      |> should
      |> be_equal("")
      |> or_fail_with("Recheck stale checked content")
    }),
    it("withhold previously checked text on pull after revocation", fn() {
      // Arrange
      let service =
        Feed(
          ..source(),
          read: fn(_, _) { Ok([first(), withdrawn(), last()]) },
          check: fn(_, entry: Entry(Update)) {
            case entry.id == withdrawn().id {
              True -> Error(Hidden)
              False -> Ok(Nil)
            }
          },
        )
      // Act
      let actual = pull(query(), service)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Skip the entire revoked response")
    }),
    it(
      "match a signed receipt to the resumed event and apply its effect once",
      fn() {
        // Arrange
        let service =
          Feed(..source(), locate: locate_notice, read: after_notice)
        // Act
        let actual = observe_delivery(service)
        // Assert
        actual
        |> should
        |> be_equal(#(
          [to_string(namespace_oid)],
          create_json_response(
            200,
            "{\"events\":[{\"event_id\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\",\"run_id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"update\":{\"type\":\"run.finished\",\"status\":\"completed\"}}]}",
          ),
          "id: 6ba7b810-9dad-11d1-80b4-00c04fd430c8:9\ndata: {\"event_id\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\",\"run_id\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"update\":{\"type\":\"run.finished\",\"status\":\"completed\"}}\n\n",
        ))
        |> or_fail_with(
          "Use the receipt as the pull anchor and resume from its feed position",
        )
      },
    ),
    it("withhold removed content when recovering a delivery", fn() {
      // Arrange
      let claim =
        Attempt(
          Endpoint(namespace_x500, feed()),
          withdrawn().id,
          withdrawn().cursor,
          AttemptId(namespace_oid),
        )
      let store =
        Store(
          fn(_) { Ok(Some(Pending(claim, None))) },
          fn(_, _) { panic },
          fn(_) { Ok(Nil) },
        )
      let sender = Dispatch(fn(_, _) { panic }, fn(_, _) { panic })
      // Act
      let actual = process(claim.endpoint, store, sender)
      // Assert
      actual
      |> should
      |> be_equal(Ok(Recorded(Receipt(claim, Withheld, Settled))))
      |> or_fail_with("Do not sign or send removed content")
    }),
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

fn reconnect(before, after) {
  let one =
    connect(
      before,
      "Last-Event-ID: " <> to_string(namespace_dns) <> ":3\r\n",
      Some(1),
    )
  let assert Ok(#(_, raw)) = split_once(one, "id: ")
  let assert Ok(#(cursor, _)) = split_once(raw, "\n")
  #(one, connect(after, "Last-Event-ID: " <> cursor <> "\r\n", Some(1)))
}

fn withdrawn() {
  let assert Ok(text) =
    create_checked_text(agent(name: "writer"), "formerly checked")
  Entry(Cursor(feed(), 6), EventId(namespace_url), RunId(namespace_url), text)
}

fn stale(_, _, after) {
  let assert Some(4) = after
  Ok(Some(withdrawn()))
}

fn removed(_, _, after) {
  let assert Some(4) = after
  Ok(Some(last()))
}

fn locate_notice(actor, scope, id) {
  let assert True =
    #(actor, scope, id) == #(Principal("reader", "org", []), feed(), first().id)
  Ok(first().cursor)
}

fn after_notice(_, cursor) {
  let assert True = cursor == first().cursor
  Ok([last()])
}

fn observe_delivery(service) {
  let endpoint = Endpoint(namespace_x500, feed())
  let claim =
    Attempt(endpoint, first().id, first().cursor, AttemptId(namespace_dns))
  let #(receipt, id) = notify(claim, Unconfirmed)
  let assert RetryAt(_) = receipt.schedule
  let retry = Attempt(..claim, claim: AttemptId(namespace_url))
  let #(final, again) = notify(retry, Delivered(204))
  let assert Settled = final.schedule
  let effects = apply_once(again, apply_once(id, []))
  let page = pull("after=" <> id, service)
  let source =
    Streams(fn(_, _) { Ok(feed()) }, fn(_, _, _) { Ok(Nil) }, removed, fn(_, _) {
      Ok(Nil)
    })
  let Cursor(FeedId(scope), position) = final.attempt.cursor
  let header =
    "Last-Event-ID: " <> to_string(scope) <> ":" <> decimal(position) <> "\r\n"
  #(effects, page, connect(source, header, Some(1)))
}

fn apply_once(id, processed) {
  case contains(processed, id) {
    True -> processed
    False -> [id, ..processed]
  }
}

fn notify(claim: Attempt, outcome) {
  let pending = Pending(claim, Some(first()))
  let queue =
    Store(fn(_) { Ok(Some(pending)) }, fn(_, _) { Ok(True) }, fn(_) { Ok(Nil) })
  let inbox = new_subject()
  let sender =
    Dispatch(
      fn(attempt, body) {
        let bytes = from_string(body)
        let assert Ok(key) =
          create_signing_key(
            "whsec_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=",
          )
        let timestamp = from_unix_seconds(1_700_000_000)
        let headers = create_headers(attempt.event, timestamp, bytes, key)
        let assert True =
          is_signature_valid(
            headers,
            body: bytes,
            key: key,
            accept: fn(_, time) { time == timestamp },
          )
        let assert "{\"id\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"type\":\"run.waiting\",\"object_id\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\"}" =
          body
        send(inbox, headers.id)
        Ok(outcome)
      },
      fn(_, _) { RetryAt(from_unix_seconds(1_700_000_001)) },
    )
  let assert Ok(Recorded(receipt)) = process(claim.endpoint, queue, sender)
  #(receipt, receive_forever(inbox))
}
