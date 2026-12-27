import dream/router.{type Router, router}
import dream_agent_http/authority.{type Authority, add_authority_routes}
import dream_agent_http/routes.{type Access}

pub fn endpoints() -> Router(
  Access,
  Authority(services, input, output, transaction),
) {
  router() |> add_authority_routes()
}
