//// An attempt is fenced by endpoint and event. Keep secrets outside receipts.

import dream_access.{Principal}
import dream_agent/action.{AttemptId}
import dream_agent/event.{
  Cursor, DecisionClosed, DecisionEscalated, DecisionOpened, Entry, EventId,
  FeedId, RunFinished, RunWaiting, ToolStarted,
}
import dream_agent/identity.{DecisionId, RunId}
import dream_agent/outcome.{DecisionDenied, ExecutionFailed}
import dream_agent_http/delivery.{
  AccessDenied, Attempt, Delivered, Dispatch, Endpoint, EndpointUnavailable,
  History, Idle, Pending, Receipt, Recorded, Rejected, RetryAt, Settled, Store,
  StoreUnavailable, Superseded, Unconfirmed, Unsubscribed, Withheld,
  WrongDelivery, load_receipts,
}
import dream_errors.{Conflict, Failed, Unavailable}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{
  namespace_dns, namespace_oid, namespace_url, namespace_x500, to_string,
}
import gleam/erlang/process.{new_subject, receive_forever, send, spawn}
import gleam/option.{None, Some}
import gleam/time/timestamp.{from_unix_seconds}
import snippets/delivery_error.{classify}
import snippets/webhook_delivery.{process}

pub fn tests() -> TestSuite {
  describe("Durable webhook attempts", [
    it("preserve EndpointUnavailable without exposing private details", fn() {
      // Act
      let actual = classify(EndpointUnavailable)
      // Assert
      actual
      |> should
      |> be_equal(Unavailable(
        "Delivery endpoint unavailable",
        EndpointUnavailable,
      ))
      |> or_fail_with("Preserve the typed delivery cause")
    }),
    it("preserve StoreUnavailable without exposing private details", fn() {
      // Act
      let actual = classify(StoreUnavailable)
      // Assert
      actual
      |> should
      |> be_equal(Unavailable("Delivery store unavailable", StoreUnavailable))
      |> or_fail_with("Preserve the typed delivery cause")
    }),
    it("preserve Superseded without exposing private details", fn() {
      // Act
      let actual = classify(Superseded)
      // Assert
      actual
      |> should
      |> be_equal(Conflict("Delivery claim changed", Superseded))
      |> or_fail_with("Preserve the typed delivery cause")
    }),
    it("preserve AccessDenied without exposing private details", fn() {
      // Act
      let actual = classify(AccessDenied)
      // Assert
      actual
      |> should
      |> be_equal(Failed("Delivery access denied", AccessDenied))
      |> or_fail_with("Preserve the typed delivery cause")
    }),
    it("preserve WrongDelivery without exposing private details", fn() {
      // Act
      let actual = classify(WrongDelivery)
      // Assert
      actual
      |> should
      |> be_equal(Failed("Delivery identity mismatch", WrongDelivery))
      |> or_fail_with("Preserve the typed delivery cause")
    }),

    it("inspect the intended endpoint and event under current authority", fn() {
      // Arrange
      let rows = [Receipt(attempt(), Unconfirmed, due())]
      let history =
        History(fn(person, endpoint_id, event) {
          let assert True =
            #(person, endpoint_id, event)
            == #(reader(), endpoint(), EventId(namespace_oid))
          Ok(rows)
        })
      // Act
      let actual = inspect(history)
      // Assert
      actual
      |> should
      |> be_equal(Ok(rows))
      |> or_fail_with("Read only the requested delivery")
    }),
    it("respect withdrawn access to attempt history", fn() {
      // Arrange
      let history = History(fn(_, _, _) { Error(AccessDenied) })
      // Act
      let actual = inspect(history)
      // Assert
      actual
      |> should
      |> be_equal(Error(AccessDenied))
      |> or_fail_with("Preserve the scoped refusal")
    }),
    it("refuse a mixed history with a foreign endpoint", fn() {
      // Arrange
      let other =
        Attempt(..attempt(), endpoint: Endpoint(namespace_url, feed()))
      let history = mixed(other)
      // Act
      let actual = inspect(history)
      // Assert
      actual
      |> should
      |> be_equal(Error(WrongDelivery))
      |> or_fail_with("Reject the foreign endpoint")
    }),
    it("refuse a mixed history with an unrelated event", fn() {
      // Arrange
      let other = Attempt(..attempt(), event: EventId(namespace_url))
      let history = mixed(other)
      // Act
      let actual = inspect(history)
      // Assert
      actual
      |> should
      |> be_equal(Error(WrongDelivery))
      |> or_fail_with("Reject the foreign event")
    }),

    notification(RunWaiting, "run.waiting", namespace_url),
    notification(RunFinished(ExecutionFailed), "run.finished", namespace_url),
    notification(
      DecisionOpened(DecisionId(namespace_x500), "private"),
      "decision.opened",
      namespace_x500,
    ),
    notification(
      DecisionEscalated(DecisionId(namespace_x500), "private"),
      "decision.escalated",
      namespace_x500,
    ),
    notification(
      DecisionClosed(DecisionId(namespace_x500), DecisionDenied),
      "decision.closed",
      namespace_x500,
    ),
    it("leave a worker idle without pending work", fn() {
      // Arrange
      let source = Store(..store(work()), claim: fn(_) { Ok(None) })
      // Act
      let actual = process(endpoint(), source, unused())
      // Assert
      actual
      |> should
      |> be_equal(Ok(Idle))
      |> or_fail_with("Do not dispatch on an idle wake")
    }),
    it("refuse another endpoint before sending", fn() {
      // Arrange
      let other = Endpoint(namespace_url, feed())
      // Act
      let actual = process(other, store(work()), unused())
      // Assert
      actual
      |> should
      |> be_equal(Error(WrongDelivery))
      |> or_fail_with("Isolate endpoint claims")
    }),
    it("reject the wrong event on a valid claim", fn() {
      // Arrange
      let row = Entry(..entry(RunWaiting), id: EventId(namespace_dns))
      let pending = Pending(attempt(), Some(row))
      // Act
      let actual = process(endpoint(), store(pending), unused())
      // Assert
      actual
      |> should
      |> be_equal(Error(WrongDelivery))
      |> or_fail_with("Isolate event identity")
    }),
    it("withhold an event removed during recovery", fn() {
      // Arrange
      let pending = Pending(attempt(), None)
      // Act
      let actual = process(endpoint(), store(pending), unused())
      // Assert
      actual
      |> should
      |> be_equal(record(Withheld))
      |> or_fail_with("Preserve the audit reference")
    }),
    it("withhold an event after revocation", fn() {
      // Arrange
      let source = Store(..store(work()), authorize: fn(_, _) { Ok(False) })
      // Act
      let actual = process(endpoint(), source, unused())
      // Assert
      actual
      |> should
      |> be_equal(record(Withheld))
      |> or_fail_with("Recheck the grant")
    }),
    it("skip tool activity without sending it", fn() {
      // Arrange
      let pending = Pending(attempt(), Some(entry(ToolStarted)))
      // Act
      let actual = process(endpoint(), store(pending), unused())
      // Assert
      actual
      |> should
      |> be_equal(record(Unsubscribed))
      |> or_fail_with("Keep tool activity out of webhooks")
    }),
    it("record a rejected response with the scheduled retry", fn() {
      // Arrange
      let dispatch = Dispatch(fn(_, _) { Ok(Rejected(503)) }, retry)
      // Act
      let actual = process(endpoint(), store(work()), dispatch)
      // Assert
      actual
      |> should
      |> be_equal(Ok(Recorded(Receipt(attempt(), Rejected(503), due()))))
      |> or_fail_with("Use the harness schedule")
    }),
    it(
      "refuse a stale settlement even when a receiver accepted the event",
      fn() {
        // Arrange
        let source = Store(..store(work()), save: fn(_) { Error(Superseded) })
        let dispatch = Dispatch(fn(_, _) { Ok(Delivered(204)) }, never)
        // Act
        let actual = process(endpoint(), source, dispatch)
        // Assert
        actual
        |> should
        |> be_equal(Error(Superseded))
        |> or_fail_with("Protect the new owner")
      },
    ),
    it(
      "recover a stored retry in another worker with the same delivery identity",
      fn() {
        // Arrange
        let next = Attempt(..attempt(), claim: AttemptId(namespace_x500))
        // Act
        let actual = recover(next)
        // Assert
        actual
        |> should
        |> be_equal(#(
          Receipt(attempt(), Unconfirmed, due()),
          Receipt(next, Delivered(204), Settled),
        ))
        |> or_fail_with(
          "Retain the endpoint and event while replacing the claim",
        )
      },
    ),
  ])
}

fn notification(update, kind, object) {
  it("deliver only public identifiers for " <> kind, fn() {
    // Arrange
    let expected =
      "{\"id\":\""
      <> to_string(namespace_oid)
      <> "\",\"type\":\""
      <> kind
      <> "\",\"object_id\":\""
      <> to_string(object)
      <> "\"}"
    let pending = Pending(attempt(), Some(entry(update)))
    let sender =
      Dispatch(
        fn(claim, body) {
          let assert True = #(claim, body) == #(attempt(), expected)
          Ok(Delivered(204))
        },
        never,
      )
    // Act
    let actual = process(endpoint(), store(pending), sender)
    // Assert
    actual
    |> should
    |> be_equal(record(Delivered(204)))
    |> or_fail_with("Send only the minimal notice")
  })
}

fn feed() {
  FeedId(namespace_dns)
}

fn endpoint() {
  Endpoint(namespace_x500, feed())
}

fn attempt() {
  Attempt(
    endpoint(),
    EventId(namespace_oid),
    Cursor(feed(), 7),
    AttemptId(namespace_url),
  )
}

fn entry(update) {
  Entry(Cursor(feed(), 7), EventId(namespace_oid), RunId(namespace_url), update)
}

fn work() {
  Pending(attempt(), Some(entry(RunWaiting)))
}

fn record(outcome) {
  Ok(Recorded(Receipt(attempt(), outcome, Settled)))
}

fn store(pending) {
  Store(fn(_) { Ok(Some(pending)) }, fn(_, _) { Ok(True) }, fn(_) { Ok(Nil) })
}

fn unused() {
  Dispatch(fn(_, _) { panic }, never)
}

fn never(_, _) {
  panic
}

fn due() {
  RetryAt(from_unix_seconds(1_700_000_000))
}

fn retry(_, _) {
  due()
}

fn recover(next) {
  let first = worker(work(), Unconfirmed)
  let assert RetryAt(_) = first.schedule
  let resumed =
    Attempt(
      ..next,
      event: first.attempt.event,
      endpoint: first.attempt.endpoint,
      cursor: first.attempt.cursor,
    )
  let second = worker(Pending(resumed, Some(entry(RunWaiting))), Delivered(204))
  #(first, second)
}

fn worker(pending, outcome) {
  let saved = new_subject()
  let source =
    Store(..store(pending), save: fn(receipt) {
      send(saved, receipt)
      Ok(Nil)
    })
  let sender = Dispatch(fn(_, _) { Ok(outcome) }, retry)
  let _pid =
    spawn(fn() {
      let assert Ok(Recorded(_)) = process(endpoint(), source, sender)
      Nil
    })
  receive_forever(saved)
}

fn reader() {
  Principal("member", "org", [])
}

fn inspect(history) {
  load_receipts(
    history,
    endpoint: endpoint(),
    event: EventId(namespace_oid),
    by: reader(),
  )
}

fn mixed(other) {
  History(fn(_, _, _) {
    Ok([
      Receipt(attempt(), Unconfirmed, due()),
      Receipt(other, Delivered(204), Settled),
    ])
  })
}
