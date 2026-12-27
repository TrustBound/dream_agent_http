import dream/router.{type Router, router}
import dream_access.{type Principal}
import dream_agent/agent.{type AgentBinding}
import dream_agent_http/discovery.{
  type Discovery, type Exposure, Skill, Tags, add_card_route, create_exposure,
}
import dream_agent_http/routes.{
  type Visibility, add_agent_routes, route_settings,
}
import gleam/option.{type Option}

pub fn routes(visibility: Visibility) -> Router(Option(Principal), Discovery) {
  router()
  |> add_agent_routes(
    path: "/",
    settings: route_settings(person: current_person, visibility: visibility),
    routes: router() |> add_card_route(),
  )
}

pub fn public_skill(
  binding: AgentBinding(services, input, output),
) -> Exposure {
  create_exposure(
    binding,
    metadata: Skill(
      "billing",
      "Billing",
      "Check invoices",
      Tags("accounts", ["invoices"]),
    ),
  )
}

fn current_person(person: Option(Principal)) -> Option(Principal) {
  person
}
