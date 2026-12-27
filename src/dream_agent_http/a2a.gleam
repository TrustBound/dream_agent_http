//// Authenticated A2A 1.0 task requests over JSON-RPC 2.0.
//// Mount inside the same Dream Agent access scope as the discovery card.

import dream/http/request.{Post, get_body_as_string}
import dream/router.{type Router, route}
import dream_agent/a2a.{Incoming, parse_call}
import dream_agent/error.{AgentError}
import dream_agent/failure.{InvalidDocument, RemoteProtocolFailure}
import dream_agent/outcome.{RemoteAgentFailed}
import dream_agent_http/internal/a2a/callbacks.{
  Create, Delete, List, Read, handle_push,
}
import dream_agent_http/internal/a2a/operations.{handle_call}
import dream_agent_http/internal/a2a/pages.{create_policy}
import dream_agent_http/internal/a2a/reply.{
  InvalidCall, Malformed, create_fault, create_reply,
}
import dream_agent_http/internal/a2a/subscription.{
  Begin, Subscribe, start_stream,
}
import dream_agent_http/peer.{type Peer, Peer}
import dream_agent_http/routes.{
  type Access, type Refusal, InvalidInput, get_principal,
}
import dream_agent_http/task.{type Commands}
import dream_errors.{get_cause}
import gleam/dict.{new}
import gleam/function.{identity}
import gleam/option.{None, unwrap}
import gleam/result.{replace_error, try}

/// Supply the size for omitted pageSize values at mount time (1 through 50).
/// Explicit client requests may specify 1 through 100. Validate the harness
/// setting before any requests can be admitted.
///
/// ### Mount the A2A task route <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/task_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/a2a.{add_task_route}
/// import dream_agent_http/routes.{type Access, type Refusal}
/// import dream_agent_http/task.{type Commands}
///
/// pub fn endpoints(size: Int) -> Result(Router(Access, Commands), Refusal) {
///   router() |> add_task_route(page_size: size)
/// }
/// ```
pub fn add_task_route(
  router: Router(Access, Commands),
  page_size size: Int,
) -> Result(Router(Access, Commands), Refusal) {
  add_route(router, size, tasks_only)
}

/// Mount task methods with independently selectable streaming and push.
/// The route setting applies only to ListTasks. Push supplies its own policy.
///
/// ### Mount the A2A peer route <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/peer_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/a2a.{add_peer_route}
/// import dream_agent_http/peer.{type Peer}
/// import dream_agent_http/routes.{type Access, type Refusal}
///
/// pub fn endpoints(size: Int) -> Result(Router(Access, Peer), Refusal) {
///   router() |> add_peer_route(page_size: size)
/// }
/// ```
pub fn add_peer_route(
  router: Router(Access, Peer),
  page_size size: Int,
) -> Result(Router(Access, Peer), Refusal) {
  add_route(router, size, identity)
}

fn tasks_only(commands) {
  Peer(commands, None, None)
}

fn add_route(router, size, resolve) {
  use policy <- try(create_policy(size) |> replace_error(InvalidInput))
  // Dream retains this callback with its validated mount configuration.
  Ok(
    route(
      router,
      method: Post,
      path: "/a2a",
      controller: fn(request, access, commands) {
        handle_request(request, access, commands, resolve, policy)
      },
      middleware: [],
    ),
  )
}

fn handle_request(request, access, commands, resolve, policy) {
  case get_body_as_string(request) |> replace_error(Malformed) {
    Error(reason) -> create_fault(None, reason)
    Ok(text) ->
      handle_document(
        request,
        text,
        get_principal(access),
        resolve(commands),
        policy,
      )
  }
}

fn handle_document(request, text, person, commands, policy) {
  case parse_call(text) {
    Error(reason) -> create_fault(None, get_protocol_error(get_cause(reason)))
    Ok(Incoming(id, method, params)) ->
      route_call(
        request,
        id,
        method,
        unwrap(params, new()),
        person,
        commands,
        policy,
      )
  }
}

fn route_call(request, id, method, params, person, peer: Peer, policy) {
  case method {
    "SendStreamingMessage" ->
      start_stream(request, Begin, id, params, person, peer)
    "SubscribeToTask" ->
      start_stream(request, Subscribe, id, params, person, peer)
    "CreateTaskPushNotificationConfig" ->
      create_reply(id, handle_push(Create, params, person, peer))
    "GetTaskPushNotificationConfig" ->
      create_reply(id, handle_push(Read, params, person, peer))
    "DeleteTaskPushNotificationConfig" ->
      create_reply(id, handle_push(Delete, params, person, peer))
    "ListTaskPushNotificationConfigs" ->
      create_reply(id, handle_push(List, params, person, peer))
    _ ->
      create_reply(id, handle_call(method, params, person, peer.tasks, policy))
  }
}

fn get_protocol_error(error) {
  case error {
    AgentError(_, _, RemoteAgentFailed(RemoteProtocolFailure(InvalidDocument))) ->
      Malformed
    _ -> InvalidCall
  }
}
