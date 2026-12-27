import dream/router.{type Router, router}
import dream_agent_http/decisions.{type Commands, add_decision_routes}
import dream_agent_http/routes.{type Access}

pub fn endpoints() -> Router(Access, Commands(arguments, answer)) {
  router() |> add_decision_routes()
}
