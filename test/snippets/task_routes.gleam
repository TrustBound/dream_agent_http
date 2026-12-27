import dream/router.{type Router, router}
import dream_agent_http/a2a.{add_task_route}
import dream_agent_http/routes.{type Access, type Refusal}
import dream_agent_http/task.{type Commands}

pub fn endpoints(size: Int) -> Result(Router(Access, Commands), Refusal) {
  router() |> add_task_route(page_size: size)
}
