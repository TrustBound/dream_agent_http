//// Authenticated operator view of the current runtime node.

import dream/http/request.{Get}
import dream/http/response.{create_json_response}
import dream/http/status.{internal_server_error, ok}
import dream/router.{type Router, route}
import dream_agent/authorization.{AccessDenied, Applied, ReviewRequired}
import dream_agent/identity.{RunId}
import dream_agent/outcome.{
  ProviderTurn, WaitingForAgent, WaitingForDecision, WaitingForTask,
  WaitingForTimer,
}
import dream_agent/runtime.{
  type LiveAccess, type LiveRun, type Runtime, ApplyingFunction, CallingModel,
  Idle, RunningTool, WaitingFor, get_live_runs,
}
import dream_agent_http/routes.{
  type Access, Hidden, create_error_response, get_principal,
}
import dream_json/json_encoders.{timestamp_to_string}
import dream_uuid.{to_string}
import gleam/json.{array, int, object, string, to_string as encode}

/// Bind the current node's runtime and an operator audit transaction.
pub type Monitor(services, transaction) {
  /// Resolve the current principal in the store and commit the audit before
  /// releasing any response bytes to the client.
  Monitor(runtime: Runtime(services), access: LiveAccess(transaction))
}

/// Mount the current organization's live worker view under the agent scope.
///
/// ### Mount the local worker view <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/live_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/live.{type Monitor, add_live_route}
/// import dream_agent_http/routes.{type Access}
///
/// pub fn endpoints() -> Router(Access, Monitor(services, transaction)) {
///   router() |> add_live_route()
/// }
/// ```
pub fn add_live_route(
  router: Router(Access, Monitor(services, transaction)),
) -> Router(Access, Monitor(services, transaction)) {
  router
  |> route(method: Get, path: "/live", controller: show_live, middleware: [])
}

fn show_live(_request, access, monitor: Monitor(services, transaction)) {
  let result =
    get_live_runs(monitor.runtime, monitor.access, by: get_principal(access))
  respond(access, result)
}

fn respond(access, result) {
  case result {
    Ok(Applied(rows)) ->
      create_json_response(ok, encode(array(rows, worker_to_json)))
    Ok(AccessDenied(_)) | Ok(ReviewRequired(_)) ->
      create_error_response(access, Hidden)
    Error(_reason) ->
      create_json_response(
        internal_server_error,
        "{\"error\":\"live_read_failed\"}",
      )
  }
}

fn worker_to_json(row: LiveRun) {
  let RunId(id) = row.run_id
  object([
    #("run_id", string(to_string(id))),
    #("agent_path", string(row.agent_path)),
    #("node", string(row.node)),
    #("doing", string(activity_to_string(row.doing))),
    #("since", string(timestamp_to_string(row.since))),
    #("memory_bytes", int(row.memory_bytes)),
    #("waiting_messages", int(row.waiting_messages)),
    #("work_done", int(row.work_done)),
  ])
}

fn activity_to_string(activity) {
  case activity {
    CallingModel(_, _) -> "calling_model"
    RunningTool(_, _) -> "running_tool"
    ApplyingFunction(_) -> "applying_function"
    WaitingFor(reason) -> wait_to_string(reason)
    Idle -> "idle"
  }
}

fn wait_to_string(reason) {
  case reason {
    WaitingForDecision(_) -> "waiting_for_decision"
    WaitingForAgent(_) -> "waiting_for_agent"
    WaitingForTask(_, _) -> "waiting_for_task"
    WaitingForTimer(_) -> "waiting_for_timer"
    ProviderTurn -> "waiting_for_provider"
  }
}
