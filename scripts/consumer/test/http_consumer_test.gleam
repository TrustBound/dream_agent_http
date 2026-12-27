//// Exercise the installed router with a caller supplied by the application.

import dream/http/request.{type Request, Get, Http1, Https, Post, Request, Text}
import dream/http/response.{create_json_response, create_text_response}
import dream/router.{find_route, route, router, run_controller_chain}
import dream_access.{Principal}
import dream_agent/identity.{RunId, SessionId}
import dream_agent/outcome.{Completed, Finished, TextOutput}
import dream_agent_http/a2a.{add_peer_route}
import dream_agent_http/peer.{Peer}
import dream_agent_http/routes.{
  Conceal, Hidden, add_agent_routes, get_principal, route_settings,
}
import dream_agent_http/task.{Commands, Task}
import dream_agent_http/webhook.{InvalidLength, create_signing_key}
import dream_uuid.{namespace_dns, namespace_url}
import gleam/function.{identity}
import gleam/option.{None, Some}

pub fn main() {
  let inner =
    router()
    |> route(method: Get, path: "/runs", controller: show, middleware: [])
  let routes =
    router()
    |> add_agent_routes(
      path: "/agents",
      settings: route_settings(person: Some, visibility: Conceal),
      routes: inner,
    )
  let incoming =
    Request(
      Get,
      Https,
      Http1,
      "/agents/runs",
      "",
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
  let assert Some(#(found, _)) = find_route(routes, incoming)
  let person = Principal("caller", "org", [])
  let response =
    run_controller_chain(
      found.middleware,
      found.controller,
      incoming,
      person,
      Nil,
    )
  let assert 200 = response.status
  check_task(incoming)
  let assert Error(InvalidLength) = create_signing_key("whsec_AA==")
}

fn show(_incoming, access, _services) {
  create_text_response(200, get_principal(access).id)
}

fn check_task(incoming: Request) {
  let assert Ok(inner) = router() |> add_peer_route(page_size: 1)
  let routes =
    router()
    |> add_agent_routes(
      path: "/agents",
      settings: route_settings(person: identity, visibility: Conceal),
      routes: inner,
    )
  let body =
    Text(
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"GetTask\",\"params\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}",
    )
  let request =
    Request(..incoming, method: Post, path: "/agents/a2a", body: body)
  let assert Some(#(found, _)) = find_route(routes, request)
  let commands =
    Commands(
      fn(_, _) { panic },
      read,
      fn(_, _) { panic },
      fn(_, _) { panic },
      fn(_, _, _) { Ok([]) },
      fn(_, _) { Ok([]) },
    )
  let service = Peer(commands, None, None)
  let caller = Some(Principal("reader", "org", []))
  let outsider = Some(Principal("reader", "other", []))
  let visible =
    run_controller_chain(
      found.middleware,
      found.controller,
      request,
      caller,
      service,
    )
  let denied =
    run_controller_chain(
      found.middleware,
      found.controller,
      request,
      outsider,
      service,
    )
  let anonymous =
    run_controller_chain(
      found.middleware,
      found.controller,
      request,
      None,
      service,
    )
  let assert True =
    visible
    == create_json_response(
      200,
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"contextId\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"status\":{\"state\":\"TASK_STATE_COMPLETED\"},\"artifacts\":[]}}",
    )
  let assert True =
    denied
    == create_json_response(
      200,
      "{\"jsonrpc\":\"2.0\",\"id\":1,\"error\":{\"code\":-32001,\"message\":\"Task not found\"}}",
    )
  let assert 401 = anonymous.status
}

fn read(person, id) {
  case
    #(person, id) == #(Principal("reader", "org", []), RunId(namespace_dns))
  {
    True ->
      Ok(
        Task(
          id,
          SessionId(namespace_url),
          Finished(Completed(TextOutput("private draft"))),
          fn(_, _) { None },
        ),
      )
    False -> Error(Hidden)
  }
}
