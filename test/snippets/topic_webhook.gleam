import dream/router.{type Router, router}
import dream_agent_http/routes.{type Webhook, add_topic_webhook}

pub fn mount(
  settings: Webhook(services, connection, value),
) -> Router(context, services) {
  router()
  |> add_topic_webhook(path: "/hooks/billing", settings:)
}
