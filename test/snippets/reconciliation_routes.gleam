import dream/router.{type Router, router}
import dream_agent_http/reconciliation.{type Feed, add_reconciliation_route}
import dream_agent_http/routes.{type Access}

pub fn endpoints() -> Router(Access, Feed) {
  router() |> add_reconciliation_route()
}
