import dream/router.{type Router, router}
import dream_access.{type Principal}
import dream_agent_http/routes.{
  type Access, type Visibility, add_agent_routes, route_settings,
}
import gleam/option.{type Option}

pub fn mount(
  inner: Router(Access, services),
  visibility: Visibility,
) -> Router(Option(Principal), services) {
  router()
  |> add_agent_routes(
    path: "/agents",
    settings: route_settings(person: current_person, visibility: visibility),
    routes: inner,
  )
}

fn current_person(person: Option(Principal)) -> Option(Principal) {
  person
}
