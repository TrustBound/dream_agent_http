import dream_agent_http/delivery.{type Failure}
import dream_agent_http/webhook_worker.{
  type Lifecycle, type Queue, type Signal, build_webhook_child,
}
import gleam/erlang/process.{type Subject}
import gleam/otp/supervision.{type ChildSpecification}

pub fn child(
  queue: Queue,
  lifecycle: Lifecycle,
) -> Result(ChildSpecification(Subject(Signal)), Failure) {
  build_webhook_child(queue, lifecycle:)
}
