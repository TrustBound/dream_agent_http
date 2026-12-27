import dream/http/response.{type Response}
import dream_agent_http/routes.{type Access, Hidden, create_error_response}

pub fn refuse(access: Access) -> Response {
  create_error_response(access, Hidden)
}
