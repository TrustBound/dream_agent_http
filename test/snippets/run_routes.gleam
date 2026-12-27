import dream/router.{type Router, router}
import dream_agent_http/routes.{type Access}
import dream_agent_http/runs.{type Commands, add_run_routes}

pub fn endpoints() -> Router(Access, Commands(services, input, output, policy)) {
  router() |> add_run_routes()
}
