//// Drive one durable outbound attempt. The host schedules work from its
//// committed feed and stored timers. It may restart on another server.

import dream_access.{type Principal}
import dream_agent/action.{type AttemptId}
import dream_agent/event.{
  type Cursor, type Entry, type EventId, type FeedId, type Update,
}
import dream_agent_http/internal/webhook/notice.{entry_to_body}
import dream_errors.{type Error, Conflict, Failed, Invalid, Unavailable}
import dream_uuid.{type Uuid}
import gleam/option.{type Option, None, Some}
import gleam/result.{try}
import gleam/time/timestamp.{type Timestamp}

/// Durable endpoint identity within a specific outbound feed.
/// Resolve addresses and credentials at dispatch. Never persist them here.
pub type Endpoint {
  /// Associate the endpoint with its authorized feed at registration.
  Endpoint(id: Uuid, feed: FeedId)
}

/// Stable event and endpoint identity plus a fresh claim for this attempt.
pub type Attempt {
  /// Reject expired or superseded claims at settlement.
  Attempt(endpoint: Endpoint, event: EventId, cursor: Cursor, claim: AttemptId)
}

/// The current authorized row accompanying a durable attempt.
pub type Pending {
  /// Body removal may leave the attempt without a row to send.
  Pending(attempt: Attempt, entry: Option(Entry(Update)))
}

/// Only transport facts that can be safely written to attempt history.
pub type Outcome {
  /// The endpoint accepted this notification.
  Delivered(status: Int)
  /// A non-success response with no body or headers attached.
  Rejected(status: Int)
  /// Whether the endpoint received the request is unknown.
  Unconfirmed
  /// This event is outside the webhook vocabulary.
  Unsubscribed
  /// The body is gone or the endpoint no longer has access.
  Withheld
}

/// Use the application's existing retry policy. No timer runs in this driver.
pub type Schedule {
  /// The durable record needs no further attempt.
  Settled
  /// Save the timer atomically with the attempt result.
  RetryAt(time: Timestamp)
}

/// Safe attempt history, independent of removable payloads.
pub type Receipt {
  /// Persist the same endpoint and event on every retry.
  Receipt(attempt: Attempt, outcome: Outcome, schedule: Schedule)
}

/// No claim was available or the store committed this attempt.
pub type Progress {
  /// Only the store knows when another event or timer is ready.
  Idle
  /// A future attempt may still be scheduled.
  Recorded(receipt: Receipt)
}

/// Do not echo private storage, network or credential diagnostics.
pub type Failure {
  /// The worker cannot represent the requested startup or shutdown duration.
  InvalidLifecycle
  /// The durable reader or writer could not finish its transaction.
  StoreUnavailable
  /// The current reader cannot inspect this delivery.
  AccessDenied
  /// A newer worker owns this claim.
  Superseded
  /// The claimed endpoint, position or event does not match the reader.
  WrongDelivery
  /// The trusted destination or signing material could not be resolved.
  EndpointUnavailable
}

/// A trusted query must check current membership, endpoint access and
/// event visibility in the reader's organization within the same query.
pub type History {
  /// Never expose all tenants or endpoints to filter in the handler.
  History(
    read: fn(Principal, Endpoint, EventId) -> Result(List(Receipt), Failure),
  )
}

/// Implement these operations over the existing durable store.
/// Claim only committed, due work, record the attempt before returning and
/// recover unfinished claims after restart. Save conditionally on the same
/// live claim, recording the result and optional timer in one transaction.
/// A lost acknowledgement requires recovery with the original event ID.
pub type Store {
  /// Recheck the audience and sources immediately before dispatch.
  Store(
    claim: fn(Endpoint) -> Result(Option(Pending), Failure),
    authorize: fn(Attempt, Entry(Update)) -> Result(Bool, Failure),
    save: fn(Receipt) -> Result(Nil, Failure),
  )
}

/// Supply a sender bound to the current destination and existing retry settings.
pub type Dispatch {
  /// The sender receives only a minimal notification and its scoped attempt.
  Dispatch(
    send: fn(Attempt, String) -> Result(Outcome, Failure),
    retry: fn(Attempt, Outcome) -> Schedule,
  )
}

/// Run after a wake, on startup or when a stored retry becomes due.
/// A failed store operation leaves recovery to the durable claim mechanism.
///
/// ### Process a committed webhook delivery <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/webhook_delivery.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/delivery.{
///   type Dispatch, type Endpoint, type Failure, type Progress, type Store,
///   run_delivery,
/// }
///
/// pub fn process(
///   endpoint: Endpoint,
///   store: Store,
///   dispatch: Dispatch,
/// ) -> Result(Progress, Failure) {
///   run_delivery(endpoint, store:, dispatch:)
/// }
/// ```
pub fn run_delivery(
  endpoint: Endpoint,
  store store: Store,
  dispatch dispatch: Dispatch,
) -> Result(Progress, Failure) {
  use pending <- try(store.claim(endpoint))
  case pending {
    None -> Ok(Idle)
    Some(work) -> process(endpoint, work, store, dispatch)
  }
}

/// Inspect one authorized delivery. Reject the whole result if the store
/// returns an unrelated row. The attempt history contains no request bytes.
///
/// ### Inspect an authorized delivery <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/delivery_history.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_access.{type Principal}
/// import dream_agent/event.{type EventId}
/// import dream_agent_http/delivery.{
///   type Endpoint, type Failure, type History, type Receipt, load_receipts,
/// }
///
/// pub fn inspect(
///   history: History,
///   endpoint: Endpoint,
///   event: EventId,
///   reader: Principal,
/// ) -> Result(List(Receipt), Failure) {
///   load_receipts(history, endpoint:, event:, by: reader)
/// }
/// ```
pub fn load_receipts(
  history: History,
  endpoint endpoint: Endpoint,
  event event: EventId,
  by reader: Principal,
) -> Result(List(Receipt), Failure) {
  use rows <- try(history.read(reader, endpoint, event))
  use Nil <- try(validate_receipts(rows, endpoint, event))
  Ok(rows)
}

/// Convert a delivery failure without exposing a destination or payload.
///
/// ### Preserve a failed delivery claim <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/delivery_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/delivery.{type Failure, failure_to_dream_error}
/// import dream_errors.{type Error}
///
/// pub fn classify(failure: Failure) -> Error(Failure) {
///   failure_to_dream_error(failure)
/// }
/// ```
pub fn failure_to_dream_error(failure: Failure) -> Error(Failure) {
  case failure {
    InvalidLifecycle -> Invalid("Invalid webhook lifecycle", failure)
    StoreUnavailable -> Unavailable("Delivery store unavailable", failure)
    EndpointUnavailable -> Unavailable("Delivery endpoint unavailable", failure)
    AccessDenied -> Failed("Delivery access denied", failure)
    Superseded -> Conflict("Delivery claim changed", failure)
    WrongDelivery -> Failed("Delivery identity mismatch", failure)
  }
}

fn validate_receipts(rows, endpoint, event) {
  case rows {
    [] -> Ok(Nil)
    [first, ..rest] -> validate_receipt(first, rest, endpoint, event)
  }
}

fn validate_receipt(receipt: Receipt, rest, endpoint, event) {
  use Nil <- try(validate_endpoint(endpoint, receipt.attempt))
  case receipt.attempt.event == event {
    True -> validate_receipts(rest, endpoint, event)
    False -> Error(WrongDelivery)
  }
}

fn process(endpoint, work: Pending, store: Store, dispatch: Dispatch) {
  let attempt = work.attempt
  use Nil <- try(validate_endpoint(endpoint, attempt))
  use outcome <- try(deliver(work.entry, attempt, store, dispatch))
  let receipt = Receipt(attempt, outcome, schedule(attempt, outcome, dispatch))
  use Nil <- try(store.save(receipt))
  Ok(Recorded(receipt))
}

fn validate_endpoint(endpoint: Endpoint, attempt: Attempt) {
  case #(attempt.endpoint, attempt.cursor.feed) == #(endpoint, endpoint.feed) {
    True -> Ok(Nil)
    False -> Error(WrongDelivery)
  }
}

fn deliver(entry, attempt: Attempt, store, dispatch) {
  case entry {
    None -> Ok(Withheld)
    Some(row) -> handle_entry(row, attempt, store, dispatch)
  }
}

fn handle_entry(row: Entry(Update), attempt: Attempt, store: Store, dispatch) {
  use Nil <- try(validate_entry(row, attempt))
  use permitted <- try(store.authorize(attempt, row))
  case permitted {
    False -> Ok(Withheld)
    True -> notify(entry_to_body(row), attempt, dispatch)
  }
}

fn validate_entry(row: Entry(Update), attempt: Attempt) {
  case #(row.cursor, row.id) == #(attempt.cursor, attempt.event) {
    True -> Ok(Nil)
    False -> Error(WrongDelivery)
  }
}

fn notify(body, attempt, dispatch: Dispatch) {
  case body {
    None -> Ok(Unsubscribed)
    Some(data) -> dispatch.send(attempt, data)
  }
}

fn schedule(attempt, outcome, dispatch: Dispatch) {
  case outcome {
    Rejected(_) | Unconfirmed -> dispatch.retry(attempt, outcome)
    _ -> Settled
  }
}
