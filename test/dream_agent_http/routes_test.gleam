//// Observe the request and response through the public router.

import dream/http/request.{type Request, Get, Http1, Https, Request, Text}
import dream/http/response.{type Response, create_text_response}
import dream/router.{find_route, route, router, run_controller_chain}
import dream_access.{type Principal, Principal}
import dream_agent_http/routes.{
  type Access, type Visibility, Closed, Conceal, Disclose, Forbidden,
  InvalidInput, Missing, create_error_response,
}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import gleam/option.{type Option, None, Some}
import snippets/caller.{caller}
import snippets/mount.{mount}
import snippets/refuse.{refuse}

pub fn tests() -> TestSuite {
  describe("Authenticated routes", [
    it("withhold an unmounted path", fn() {
      // Arrange
      let routes = mount(inner(), Conceal)
      // Act
      let found = find_route(routes, request("/runs"))
      // Assert
      found
      |> should
      |> be_equal(None)
      |> or_fail_with("Only mount under the requested prefix")
    }),
    it("stop before the inner controller without a caller", fn() {
      // Arrange
      let person = None
      // Act
      let result = dispatch(Conceal, person, "visible")
      // Assert
      result.status
      |> should
      |> be_equal(401)
      |> or_fail_with("Require a signed-in person")
    }),
    it("read the principal supplied by trusted middleware", fn() {
      // Arrange
      let person = Some(Principal("current", "org", []))
      // Act
      let result = dispatch(Conceal, person, "visible")
      // Assert
      result
      |> should
      |> be_equal(create_text_response(200, "current"))
      |> or_fail_with("Use this request's identity")
    }),
    it("conceal hidden resources with the exact missing response", fn() {
      // Arrange
      let person = Some(Principal("current", "org", []))
      // Act
      let hidden = dispatch(Conceal, person, "hidden")
      let missing = dispatch(Conceal, person, "missing")
      // Assert
      #(hidden, missing.status)
      |> should
      |> be_equal(#(missing, 404))
      |> or_fail_with("Keep status, body and headers identical")
    }),
    it("disclose existence only under the selected policy", fn() {
      // Arrange
      let person = Some(Principal("current", "org", []))
      // Act
      let hidden = dispatch(Disclose, person, "hidden")
      let missing = dispatch(Disclose, person, "missing")
      // Assert
      #(hidden.status, missing.status)
      |> should
      |> be_equal(#(403, 404))
      |> or_fail_with("Distinguish hidden and missing")
    }),
    it("distinguish denial, decision conflict and schema failure", fn() {
      // Arrange
      let person = Some(Principal("current", "org", []))
      // Act
      let denied = dispatch(Conceal, person, "denied")
      let closed = dispatch(Conceal, person, "closed")
      let invalid = dispatch(Disclose, person, "invalid")
      // Assert
      #(denied.status, closed.status, invalid.status)
      |> should
      |> be_equal(#(403, 409, 422))
      |> or_fail_with("Keep refusal categories separate")
    }),
  ])
}

fn inner() {
  router()
  |> route(method: Get, path: "/runs", controller: show, middleware: [])
}

fn request(path: String) -> Request {
  Request(
    Get,
    Https,
    Http1,
    path,
    "",
    [],
    None,
    None,
    None,
    Text(""),
    [],
    [],
    None,
    None,
  )
}

fn dispatch(
  visibility: Visibility,
  person: Option(Principal),
  selection: String,
) -> Response {
  let incoming = request("/agents/runs")
  let assert Some(#(endpoint, _)) =
    find_route(mount(inner(), visibility), incoming)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    incoming,
    person,
    selection,
  )
}

fn show(_request: Request, access: Access, selection: String) -> Response {
  case selection {
    "hidden" -> refuse(access)
    "missing" -> create_error_response(access, Missing)
    "denied" -> create_error_response(access, Forbidden)
    "closed" -> create_error_response(access, Closed)
    "invalid" -> create_error_response(access, InvalidInput)
    _ -> create_text_response(200, caller(access))
  }
}
