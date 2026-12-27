//// Exercise the installed router with a caller supplied by the application.

import dream/http/request.{Get, Http1, Https, Request, Text}
import dream/http/response.{create_text_response}
import dream/router.{find_route, route, router, run_controller_chain}
import dream_access.{Principal}
import dream_agent_http/routes.{
  Conceal, add_agent_routes, get_principal, route_settings,
}
import dream_agent_http/webhook.{InvalidLength, create_signing_key}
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
  let assert Error(InvalidLength) = create_signing_key("whsec_AA==")
}

fn show(_incoming, access, _services) {
  create_text_response(200, get_principal(access).id)
}
