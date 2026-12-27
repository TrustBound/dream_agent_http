//// Authenticated A2A 1.0 task requests over JSON-RPC 2.0.
//// Mount inside the same Dream Agent access scope as the discovery card.

import dream/http/request.{Post, get_body_as_string}
import dream/router.{type Router, route}
import dream_agent/a2a.{Incoming, parse_call}
import dream_agent/error.{AgentError}
import dream_agent/failure.{InvalidDocument, RemoteProtocolFailure}
import dream_agent/outcome.{RemoteAgentFailed}
import dream_agent_http/internal/a2a/operations.{handle_call}
import dream_agent_http/internal/a2a/pages.{create_policy}
import dream_agent_http/internal/a2a/reply.{
  InvalidCall, Malformed, create_fault, create_reply,
}
import dream_agent_http/routes.{
  type Access, type Refusal, InvalidInput, get_principal,
}
import dream_agent_http/task.{type Commands}
import dream_errors.{get_cause}
import gleam/dict.{new}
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
  use policy <- try(create_policy(size) |> replace_error(InvalidInput))
  // Dream retains this callback with its validated mount configuration.
  Ok(
    route(
      router,
      method: Post,
      path: "/a2a",
      controller: fn(request, access, commands) {
        handle_request(request, access, commands, policy)
      },
      middleware: [],
    ),
  )
}

fn handle_request(request, access, commands, policy) {
  case get_body_as_string(request) |> replace_error(Malformed) {
    Error(reason) -> create_fault(None, reason)
    Ok(text) -> handle_document(text, get_principal(access), commands, policy)
  }
}

fn handle_document(text, person, commands, policy) {
  case parse_call(text) {
    Error(reason) -> create_fault(None, get_protocol_error(get_cause(reason)))
    Ok(Incoming(id, method, params)) ->
      create_reply(
        id,
        handle_call(method, unwrap(params, new()), person, commands, policy),
      )
  }
}

fn get_protocol_error(error) {
  case error {
    AgentError(_, _, RemoteAgentFailed(RemoteProtocolFailure(InvalidDocument))) ->
      Malformed
    _ -> InvalidCall
  }
}
