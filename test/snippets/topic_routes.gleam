import dream/router.{type Router, router}
import dream_agent_http/routes.{type Access}
import dream_agent_http/topics.{type Messages, add_topic_routes}

pub fn endpoints() -> Router(Access, Messages(connection, value)) {
  router() |> add_topic_routes()
}
