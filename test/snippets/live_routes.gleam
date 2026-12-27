import dream/router.{type Router, router}
import dream_agent_http/live.{type Monitor, add_live_route}
import dream_agent_http/routes.{type Access}

pub fn endpoints() -> Router(Access, Monitor(services, transaction)) {
  router() |> add_live_route()
}
