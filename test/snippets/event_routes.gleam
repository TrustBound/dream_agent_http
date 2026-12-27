import dream/router.{type Router, router}
import dream_agent_http/events.{type Streams, add_event_route}
import dream_agent_http/routes.{type Access}

pub fn endpoints() -> Router(Access, Streams) {
  router() |> add_event_route()
}
