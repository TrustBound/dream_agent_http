import dream_agent_http/routes.{type Access, get_principal}

pub fn caller(access: Access) -> String {
  get_principal(access).id
}
