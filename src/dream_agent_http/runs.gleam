//// Scoped run commands for an authenticated Dream router.
//// Mount with add_agent_routes and supply trusted services per request.

import dream/http/request.{type Request, Get, Post, get_string_param}
import dream/http/response.{create_json_response}
import dream/http/status.{ok}
import dream/router.{type Router, route}
import dream_access.{type Principal}
import dream_agent/execution.{
  type ReturnWhen, type RunRequest, type SessionOrder, PerSourceOrder,
  SharedOrder, set_budget, set_limits,
}
import dream_agent/goal.{
  type Assessment, type GoalResult, type RequirementResult, Achieved,
  NotAssessed, PartiallyAchieved, RequirementRef, Unknown, Unmet,
}
import dream_agent/identity.{type RunId, RunId}
import dream_agent/limit.{type Budget, type Limits}
import dream_agent/outcome.{
  type RunStatus, ExecutionCancelled, ExecutionCompleted, ExecutionFailed,
  ExecutionOutputInvalid, ExecutionRefused, ExecutionStoppedAtLimit,
  ExecutionTrippedGuardrail, Finished, Ready, Running, Waiting,
  outcome_to_summary,
}
import dream_agent_http/routes.{
  type Access, type Refusal, InvalidInput, create_error_response, get_principal,
}
import dream_uuid.{from_string, to_string}
import gleam/json.{type Json, array, bool, nullable, object, string}
import gleam/option.{type Option, None, Some}
import gleam/result.{replace_error, try}

/// The requested operation. A follow-up must bind the authorized run's session.
pub type Target {
  /// Resolve a trusted registered target under current authority.
  Start
  /// Resolve the existing session without changing its order.
  Continue(run: RunId)
}

/// An input decoded using a trusted binding and an explicit return choice.
pub type Submission(services, input, output) {
  /// Resolve the schema on the server. Never accept controls from the body.
  Submission(
    request: RunRequest(services, input, output),
    return_when: ReturnWhen,
  )
}

/// Server controls applied after decoding. Core inherited budgets still apply.
pub type Controls {
  /// Supply the server's own constraints for the resolved operation.
  Controls(limits: Limits, budget: Option(Budget))
}

/// A snapshot authorized for this caller. Select permitted requirements only.
pub type Snapshot {
  /// Private output, evidence and error details are never serialized.
  Snapshot(
    id: RunId,
    order: SessionOrder,
    status: RunStatus,
    assessment: Assessment,
  )
}

/// A separately authorized journal page. Keep the continuation opaque.
pub type Page {
  /// Only return steps checked for this audience.
  Page(steps: List(Step), continuation: Option(String))
}

/// An authorized audit event with independently removable content.
pub type Step {
  /// This content passed the current journal and source checks.
  Present(id: String, content: Json)
  /// Preserve the audit identity when the underlying content is gone.
  Removed(id: String)
}

/// Trusted adapters for the scoped endpoints.
pub type Commands(services, input, output, policy) {
  /// Resolve only exposed targets. Check authority again at dispatch. For
  /// continuation, bind the input to the authorized parent session under lock.
  /// Read and cancel require independent checks by the current principal.
  Commands(
    prepare: fn(Principal, Target, Request) ->
      Result(Submission(services, input, output), Refusal),
    controls: fn(Principal, Target) -> Result(Controls, Refusal),
    submit: fn(
      Principal,
      Target,
      RunRequest(services, input, output),
      ReturnWhen,
    ) -> Result(Snapshot, Refusal),
    read: fn(Principal, RunId) -> Result(Snapshot, Refusal),
    reason: fn(Request) -> Result(String, Refusal),
    cancel: fn(Principal, RunId, String) -> Result(Snapshot, Refusal),
    page_policy: fn(Principal, RunId, Request) -> Result(policy, Refusal),
    journal: fn(Principal, RunId, policy) -> Result(Page, Refusal),
  )
}

/// Mount start, snapshot, follow-up, cancellation and journal routes.
/// Require a harness page policy and authorize journal access independently.
///
/// ### Mount scoped run commands <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/run_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/routes.{type Access}
/// import dream_agent_http/runs.{type Commands, add_run_routes}
///
/// pub fn endpoints() -> Router(Access, Commands(services, input, output, policy)) {
///   router() |> add_run_routes()
/// }
/// ```
pub fn add_run_routes(
  router: Router(Access, Commands(services, input, output, policy)),
) -> Router(Access, Commands(services, input, output, policy)) {
  router
  |> route(method: Post, path: "/runs", controller: start, middleware: [])
  |> route(
    method: Get,
    path: "/runs/:run_id/steps",
    controller: journal,
    middleware: [],
  )
  |> route(method: Get, path: "/runs/:run_id", controller: show, middleware: [])
  |> route(
    method: Post,
    path: "/runs/:run_id/messages",
    controller: follow,
    middleware: [],
  )
  |> route(
    method: Post,
    path: "/runs/:run_id/cancel",
    controller: cancel,
    middleware: [],
  )
}

fn start(request, access, commands) {
  respond(access, submit(request, get_principal(access), commands, Start))
}

fn follow(request, access, commands) {
  respond(access, continue_run(request, get_principal(access), commands))
}

fn continue_run(request, person, commands) {
  use id <- try(parse_id(request))
  submit(request, person, commands, Continue(id))
}

fn submit(
  request,
  person,
  commands: Commands(services, input, output, policy),
  target,
) {
  use submission <- try(commands.prepare(person, target, request))
  use controls <- try(commands.controls(person, target))
  let ready =
    submission.request
    |> set_limits(controls.limits)
    |> apply_budget(controls.budget)
  commands.submit(person, target, ready, submission.return_when)
}

fn apply_budget(request, budget) {
  case budget {
    None -> request
    Some(value) -> set_budget(request, value)
  }
}

fn show(request, access, commands: Commands(services, input, output, policy)) {
  respond(access, read_snapshot(request, get_principal(access), commands))
}

fn read_snapshot(
  request,
  person,
  commands: Commands(services, input, output, policy),
) {
  use id <- try(parse_id(request))
  commands.read(person, id)
}

fn cancel(request, access, commands) {
  respond(access, cancel_run(request, get_principal(access), commands))
}

fn cancel_run(
  request,
  person,
  commands: Commands(services, input, output, policy),
) {
  use id <- try(parse_id(request))
  use reason <- try(commands.reason(request))
  commands.cancel(person, id, reason)
}

fn journal(request, access, commands) {
  case read_page(request, get_principal(access), commands) {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(page) -> create_json_response(ok, json.to_string(page_to_json(page)))
  }
}

fn read_page(
  request,
  person,
  commands: Commands(services, input, output, policy),
) {
  use id <- try(parse_id(request))
  use policy <- try(commands.page_policy(person, id, request))
  commands.journal(person, id, policy)
}

fn page_to_json(page: Page) {
  object([
    #("steps", array(from: page.steps, of: step_to_json)),
    #("continuation", nullable(from: page.continuation, of: string)),
  ])
}

fn step_to_json(step) {
  case step {
    Present(id, content) -> object([#("id", string(id)), #("content", content)])
    Removed(id) -> object([#("id", string(id)), #("removed", bool(True))])
  }
}

fn parse_id(request) {
  use value <- try(
    get_string_param(request, "run_id") |> replace_error(InvalidInput),
  )
  use id <- try(from_string(value) |> replace_error(InvalidInput))
  Ok(RunId(id))
}

fn respond(access, result) {
  case result {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(snapshot) ->
      create_json_response(ok, json.to_string(snapshot_to_json(snapshot)))
  }
}

fn snapshot_to_json(snapshot: Snapshot) -> Json {
  let RunId(id) = snapshot.id
  object([
    #("run_id", string(to_string(id))),
    #("order", order_to_json(snapshot.order)),
    #("execution", status_to_json(snapshot.status)),
    #(
      "assessment",
      object([
        #("overall", result_to_json(snapshot.assessment.overall)),
        #(
          "requirements",
          array(from: snapshot.assessment.requirements, of: requirement_to_json),
        ),
      ]),
    ),
  ])
}

fn requirement_to_json(item: RequirementResult) {
  let RequirementRef(id) = item.id
  object([
    #("id", string(to_string(id))),
    #("result", result_to_json(item.result)),
  ])
}

fn order_to_json(order) {
  case order {
    SharedOrder -> string("shared")
    PerSourceOrder -> string("per_source")
  }
}

fn result_to_json(result: GoalResult) {
  case result {
    Achieved -> string("achieved")
    PartiallyAchieved -> string("partially_achieved")
    Unknown -> string("unknown")
    Unmet -> string("unmet")
    NotAssessed -> string("not_assessed")
  }
}

fn status_to_json(status: RunStatus) {
  case status {
    Ready -> string("ready")
    Running -> string("running")
    Waiting(_) -> string("waiting")
    Finished(outcome) -> summary_to_json(outcome_to_summary(outcome))
  }
}

fn summary_to_json(summary) {
  case summary {
    ExecutionCompleted -> string("completed")
    ExecutionRefused -> string("refused")
    ExecutionStoppedAtLimit -> string("stopped_at_limit")
    ExecutionOutputInvalid -> string("output_invalid")
    ExecutionTrippedGuardrail -> string("tripped_guardrail")
    ExecutionCancelled -> string("cancelled")
    ExecutionFailed -> string("failed")
  }
}
