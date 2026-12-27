//// Optional OTP child for the same delivery driver used by manual harnesses.
//// A signal carries no destination, secret or unverified event payload.

import dream_agent/runtime.{
  type RegistryShutdown, NoShutdownGrace, ShutdownGrace,
}
import dream_agent_http/delivery.{
  type Dispatch, type Endpoint, type Failure, type Progress, type Store,
  InvalidLifecycle, run_delivery,
}
import gleam/erlang/process.{type Name, type Subject, send}
import gleam/otp/actor.{
  continue, initialised, named, new_with_initialiser, on_message, returning,
  start, stop,
}
import gleam/otp/supervision.{
  type ChildSpecification, type Restart, ChildSpecification, Worker,
}
import gleam/result.{replace_error, try}

/// Send a wake after a commit, timer, store reconnect or capacity change.
pub type Signal {
  /// Re-read the durable queue before attempting any send.
  ReadDue
  /// End normally under the selected supervisor restart policy.
  Finish
}

/// Keep the recovery and scheduling policy in the host.
pub type Next {
  /// The host has more due work. Schedule a fresh read after queued signals.
  ReadNext
  /// Wait for the next durable wake.
  Park
  /// End this worker normally.
  Done
}

/// Bind a stable endpoint to its durable store and current transport.
/// Resolve the current runtime and credentials through the callbacks.
/// Register before the startup read and monitor the listener owner for cleanup.
/// The observer decides what to do after every result, including errors.
pub type Queue {
  /// The host maintains the durable subscriptions and scheduling policy.
  Queue(
    endpoint: Endpoint,
    store: Store,
    dispatch: Dispatch,
    listen: fn(Subject(Signal)) -> Result(Nil, Failure),
    observe: fn(Result(Progress, Failure)) -> Next,
  )
}

/// Allocate the name once at boot and reuse it after restarts.
pub type Lifecycle {
  /// Supply positive startup milliseconds and a separate shutdown choice.
  Lifecycle(
    name: Name(Signal),
    startup_milliseconds: Int,
    restart: Restart,
    significant: Bool,
    shutdown: RegistryShutdown,
  )
}

type State {
  State(queue: Queue, subject: Subject(Signal))
}

/// Build a child specification without starting a delivery process.
/// The supervisor owns restarts. Each new worker registers before scanning.
///
/// ### Build a supervised webhook child <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/webhook_child.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/delivery.{type Failure}
/// import dream_agent_http/webhook_worker.{
///   type Lifecycle, type Queue, type Signal, build_webhook_child,
/// }
/// import gleam/erlang/process.{type Subject}
/// import gleam/otp/supervision.{type ChildSpecification}
///
/// pub fn child(
///   queue: Queue,
///   lifecycle: Lifecycle,
/// ) -> Result(ChildSpecification(Subject(Signal)), Failure) {
///   build_webhook_child(queue, lifecycle:)
/// }
/// ```
pub fn build_webhook_child(
  queue: Queue,
  lifecycle lifecycle: Lifecycle,
) -> Result(ChildSpecification(Subject(Signal)), Failure) {
  use timeout <- try(validate_milliseconds(lifecycle.startup_milliseconds))
  use grace <- try(get_grace(lifecycle.shutdown))
  // OTP stores the start callback for subsequent restarts.
  Ok(ChildSpecification(
    start: fn() { start_worker(queue, lifecycle.name, timeout) },
    restart: lifecycle.restart,
    significant: lifecycle.significant,
    child_type: Worker(grace),
  ))
}

fn get_grace(shutdown) {
  case shutdown {
    NoShutdownGrace -> Ok(0)
    ShutdownGrace(milliseconds) -> validate_milliseconds(milliseconds)
  }
}

fn validate_milliseconds(milliseconds) {
  case milliseconds {
    value if value > 0 && value <= 4_294_967_295 -> Ok(value)
    _ -> Error(InvalidLifecycle)
  }
}

fn start_worker(queue: Queue, name: Name(Signal), timeout: Int) {
  new_with_initialiser(timeout, fn(subject) { initialize(subject, queue) })
  |> named(name)
  |> on_message(handle_signal)
  |> start
}

fn initialize(subject, queue: Queue) {
  use Nil <- try(
    queue.listen(subject) |> replace_error("Webhook registration failed"),
  )
  send(subject, ReadDue)
  Ok(initialised(State(queue, subject)) |> returning(subject))
}

fn handle_signal(state: State, signal) {
  case signal {
    Finish -> stop()
    ReadDue -> run_queue(state, state.queue)
  }
}

fn run_queue(state, queue: Queue) {
  let outcome =
    run_delivery(queue.endpoint, store: queue.store, dispatch: queue.dispatch)
  handle_result(state, queue.observe(outcome))
}

fn handle_result(state: State, next) {
  case next {
    ReadNext -> restore(state)
    Park -> continue(state)
    Done -> stop()
  }
}

fn restore(state: State) {
  send(state.subject, ReadDue)
  continue(state)
}
