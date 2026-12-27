//// Keep the durable state in the host while replacing the worker process.

import dream_agent/action.{AttemptId}
import dream_agent/event.{Cursor, Entry, EventId, FeedId, RunWaiting}
import dream_agent/identity.{RunId}
import dream_agent/runtime.{NoShutdownGrace, ShutdownGrace}
import dream_agent_http/delivery.{
  type Attempt, Attempt, Delivered, Dispatch, Endpoint, Idle, InvalidLifecycle,
  Pending, Receipt, Recorded, RetryAt, Settled, Store, StoreUnavailable,
  Unconfirmed, failure_to_dream_error,
}
import dream_agent_http/webhook_worker.{
  Done, Finish, Lifecycle, Park, Queue, ReadDue, ReadNext, build_webhook_child,
}
import dream_errors.{Invalid}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url, namespace_x500}
import gleam/erlang/process.{
  monitor, new_name, new_selector, new_subject, receive_forever,
  select_specific_monitor, selector_receive_forever, send,
}
import gleam/option.{None, Some}
import gleam/otp/actor.{InitFailed}
import gleam/otp/supervision.{Temporary, Worker}
import gleam/time/timestamp.{from_unix_seconds}

pub fn tests() -> TestSuite {
  describe("Webhook child", [
    it("recover the same event under a fresh claim after worker exit", fn() {
      // Arrange
      let name = new_name("webhook_recovery")
      // Act
      let actual = recover(name)
      // Assert
      actual
      |> should
      |> be_equal(#(
        Receipt(claim(namespace_oid), Unconfirmed, due()),
        Receipt(claim(namespace_x500), Delivered(204), Settled),
      ))
      |> or_fail_with("Retain delivery identity across startup scans")
    }),
    it("read after registration and on a later wake", fn() {
      // Arrange
      let events = new_subject()
      let queue =
        Queue(
          ..empty(),
          listen: fn(_) {
            send(events, "registered")
            Ok(Nil)
          },
          observe: fn(result) {
            let assert Ok(Idle) = result
            send(events, "idle")
            Park
          },
        )
      // Act
      let actual = wake(queue, events)
      // Assert
      actual
      |> should
      |> be_equal(#("registered", "idle", "idle"))
      |> or_fail_with("Register before reading, then revisit pending work")
    }),
    it("read again on a host request without another external wake", fn() {
      // Arrange
      let policy = new_subject()
      let queue =
        Queue(..empty(), observe: fn(_) {
          let reply = new_subject()
          send(policy, reply)
          receive_forever(reply)
        })
      // Act
      let actual = revisit(queue, policy)
      // Assert
      actual
      |> should
      |> be_equal(True)
      |> or_fail_with("Handle another turn on the same worker")
    }),
    it("report failed registration before reading the queue", fn() {
      // Arrange
      let queue = Queue(..empty(), listen: fn(_) { Error(StoreUnavailable) })
      // Act
      let actual = build(queue, new_name("registration")).start()
      // Assert
      actual
      |> should
      |> be_equal(Error(InitFailed("Webhook registration failed")))
      |> or_fail_with(
        "Expected to report failed registration before reading the queue",
      )
    }),
    it("preserve the requested shutdown grace", fn() {
      // Arrange
      let policy =
        Lifecycle(..settings(new_name("grace")), shutdown: ShutdownGrace(1))
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Ok(Worker(1)))
      |> or_fail_with("Expected to preserve the requested shutdown grace")
    }),
    it("explicitly allow no shutdown grace", fn() {
      // Arrange
      let policy = settings(new_name("immediate"))
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Ok(Worker(0)))
      |> or_fail_with("Expected to explicitly allow no shutdown grace")
    }),
    it("classify an invalid lifecycle", fn() {
      // Arrange
      let reason = InvalidLifecycle
      // Act
      let actual = failure_to_dream_error(reason)
      // Assert
      actual
      |> should
      |> be_equal(Invalid("Invalid webhook lifecycle", reason))
      |> or_fail_with("Expected to classify an invalid lifecycle")
    }),
    it("reject startup_milliseconds of 0", fn() {
      // Arrange
      let policy =
        Lifecycle(..settings(new_name("invalid")), startup_milliseconds: 0)
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with("Expected to reject startup_milliseconds of 0")
    }),
    it("reject startup_milliseconds of -1", fn() {
      // Arrange
      let policy =
        Lifecycle(..settings(new_name("invalid")), startup_milliseconds: -1)
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with("Expected to reject startup_milliseconds of -1")
    }),
    it("reject startup_milliseconds of 4_294_967_296", fn() {
      // Arrange
      let policy =
        Lifecycle(
          ..settings(new_name("invalid")),
          startup_milliseconds: 4_294_967_296,
        )
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with(
        "Expected to reject startup_milliseconds of 4_294_967_296",
      )
    }),
    it("reject shutdown of ShutdownGrace(0)", fn() {
      // Arrange
      let policy =
        Lifecycle(..settings(new_name("invalid")), shutdown: ShutdownGrace(0))
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with("Expected to reject shutdown of ShutdownGrace(0)")
    }),
    it("reject shutdown of ShutdownGrace(-1)", fn() {
      // Arrange
      let policy =
        Lifecycle(..settings(new_name("invalid")), shutdown: ShutdownGrace(-1))
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with("Expected to reject shutdown of ShutdownGrace(-1)")
    }),
    it("reject shutdown of ShutdownGrace(4_294_967_296)", fn() {
      // Arrange
      let policy =
        Lifecycle(
          ..settings(new_name("invalid")),
          shutdown: ShutdownGrace(4_294_967_296),
        )
      // Act
      let actual = child_type(policy)
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLifecycle))
      |> or_fail_with(
        "Expected to reject shutdown of ShutdownGrace(4_294_967_296)",
      )
    }),
  ])
}

fn wait_for_exit(pid) {
  let watched = monitor(pid)
  new_selector()
  |> select_specific_monitor(watched, fn(_) { Nil })
  |> selector_receive_forever
}

fn wake(queue, events) {
  let assert Ok(child) = build(queue, new_name("webhook_wake")).start()
  let registered = receive_forever(events)
  let initial = receive_forever(events)
  send(child.data, ReadDue)
  let later = receive_forever(events)
  send(child.data, Finish)
  wait_for_exit(child.pid)
  #(registered, initial, later)
}

fn revisit(queue, policy) {
  let assert Ok(child) = build(queue, new_name("webhook_revisit")).start()
  let first = receive_forever(policy)
  send(first, ReadNext)
  let second = receive_forever(policy)
  send(second, Done)
  wait_for_exit(child.pid)
  first != second
}

fn endpoint() {
  Endpoint(namespace_url, FeedId(namespace_dns))
}

fn claim(id) {
  Attempt(
    endpoint(),
    EventId(namespace_dns),
    Cursor(endpoint().feed, 7),
    AttemptId(id),
  )
}

fn due() {
  RetryAt(from_unix_seconds(1_700_000_000))
}

fn empty() {
  Queue(
    endpoint(),
    Store(fn(_) { Ok(None) }, fn(_, _) { panic }, fn(_) { panic }),
    Dispatch(fn(_, _) { panic }, fn(_, _) { panic }),
    fn(_) { Ok(Nil) },
    fn(_) { Done },
  )
}

fn recover(name) {
  let first = run_worker(name, claim(namespace_oid), Unconfirmed)
  let assert RetryAt(_) = first.schedule
  let next = Attempt(..first.attempt, claim: AttemptId(namespace_x500))
  let second = run_worker(name, next, Delivered(204))
  #(first, second)
}

fn run_worker(name, attempt: Attempt, outcome) {
  let saved = new_subject()
  let row =
    Entry(attempt.cursor, attempt.event, RunId(namespace_url), RunWaiting)
  let store =
    Store(
      fn(_) { Ok(Some(Pending(attempt, Some(row)))) },
      fn(_, _) { Ok(True) },
      fn(receipt) {
        send(saved, receipt)
        Ok(Nil)
      },
    )
  let dispatch = Dispatch(fn(_, _) { Ok(outcome) }, fn(_, _) { due() })
  let queue =
    Queue(..empty(), store:, dispatch:, observe: fn(result) {
      let assert Ok(Recorded(_)) = result
      Done
    })
  let assert Ok(child) = build(queue, name).start()
  wait_for_exit(child.pid)
  receive_forever(saved)
}

fn settings(name) {
  Lifecycle(name, 4_294_967_295, Temporary, False, NoShutdownGrace)
}

fn build(queue, name) {
  let assert Ok(spec) = build_webhook_child(queue, lifecycle: settings(name))
  spec
}

fn child_type(policy) {
  case build_webhook_child(empty(), lifecycle: policy) {
    Ok(spec) -> Ok(spec.child_type)
    Error(reason) -> Error(reason)
  }
}
