import dream/router.{type Router, router}
import dream_agent_http/a2a.{add_peer_route}
import dream_agent_http/peer.{type Peer}
import dream_agent_http/routes.{type Access, type Refusal}

pub fn endpoints(size: Int) -> Result(Router(Access, Peer), Refusal) {
  router() |> add_peer_route(page_size: size)
}
