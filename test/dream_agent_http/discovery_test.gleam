//// Check the authenticated discovery surface using private binding fixtures.

import dream/http/request.{Get, Http1, Https, Request, Text}
import dream/http/response
import dream/router.{find_route, run_controller_chain}
import dream_access.{type Principal, Principal, create_agent_ref}
import dream_agent/agent.{add_tool, agent, create_binding, instructions}
import dream_agent/schema.{string_schema}
import dream_agent/tool.{text_output, tool}
import dream_agent_http/discovery.{Card, Discovery, Modes}
import dream_agent_http/routes.{Conceal, Disclose, Forbidden}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_url}
import gleam/option.{None, Some}
import snippets/agent_card.{public_skill, routes}

pub fn tests() -> TestSuite {
  describe("A2A discovery", [
    it("show only approved metadata for the visible skill", fn() {
      // Arrange
      let person = Some(Principal("viewer", "org", ["cached"]))
      // Act
      let actual = fetch_card(person, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(#(
        200,
        response.Text(
          "{\"name\":\"Office\",\"description\":\"Public service\",\"version\":\"one\",\"supportedInterfaces\":[{\"url\":\"https://example.org/agents/a2a\",\"protocolBinding\":\"JSONRPC\",\"protocolVersion\":\"1.0\"}],\"capabilities\":{\"streaming\":true,\"pushNotifications\":false},\"defaultInputModes\":[\"text/plain\",\"application/json\"],\"defaultOutputModes\":[\"text/plain\"],\"skills\":[{\"id\":\"billing\",\"name\":\"Billing\",\"description\":\"Check invoices\",\"tags\":[\"accounts\",\"invoices\"]}]}",
        ),
      ))
      |> or_fail_with(
        "Expected to show only approved metadata for the visible skill",
      )
    }),
    it("conceal the card after access loss", fn() {
      // Arrange
      let person = Some(Principal("revoked", "org", ["cached"]))
      // Act
      let actual = status(fetch_card(person, Conceal))
      // Assert
      actual
      |> should
      |> be_equal(404)
      |> or_fail_with("Expected to conceal the card after access loss")
    }),
    it("disclose a hidden card when configured", fn() {
      // Arrange
      let person = Some(Principal("revoked", "org", ["cached"]))
      // Act
      let actual = status(fetch_card(person, Disclose))
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to disclose a hidden card when configured")
    }),
    it("honor the harness refusal", fn() {
      // Arrange
      let person = Some(Principal("refused", "org", ["cached"]))
      // Act
      let actual = status(fetch_card(person, Conceal))
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to honor the harness refusal")
    }),
    it("reject duplicate public identifiers", fn() {
      // Arrange
      let person = Some(Principal("duplicate", "org", ["cached"]))
      // Act
      let actual = status(fetch_card(person, Conceal))
      // Assert
      actual
      |> should
      |> be_equal(500)
      |> or_fail_with("Expected to reject duplicate public identifiers")
    }),
    it("require authentication for discovery", fn() {
      // Arrange
      let person = None
      // Act
      let actual = status(fetch_card(person, Conceal))
      // Assert
      actual
      |> should
      |> be_equal(401)
      |> or_fail_with("Expected to require authentication for discovery")
    }),
  ])
}

fn status(answer) {
  let #(code, _) = answer
  code
}

fn fetch_card(person, visibility) {
  let request =
    Request(
      Get,
      Https,
      Http1,
      "/.well-known/agent-card.json",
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
  let assert Some(#(endpoint, _)) = find_route(routes(visibility), request)
  let card =
    Card(
      "Office",
      "Public service",
      "one",
      "https://example.org/agents/a2a",
      Modes("text/plain", ["application/json"]),
      Modes("text/plain", []),
      True,
      False,
    )
  let services = Discovery(card, resolve, visible)
  let answer =
    run_controller_chain(
      endpoint.middleware,
      endpoint.controller,
      request,
      person,
      services,
    )
  #(answer.status, answer.body)
}

fn resolve(person: Principal) {
  case person.id {
    "refused" -> Error(Forbidden)
    _ ->
      Ok([
        public_skill(binding(namespace_url)),
        public_skill(binding(namespace_dns)),
      ])
  }
}

fn visible(person: Principal, reference) -> Bool {
  case person.id {
    "duplicate" -> True
    "viewer" -> reference == create_agent_ref(namespace_dns)
    _ -> False
  }
}

fn binding(id) {
  let private_tool =
    tool(
      name: "internal_lookup",
      description: "internal only",
      input: string_schema(),
      run: fn(_, _, _) { Ok(text_output("private")) },
    )
  agent(name: "private_name")
  |> instructions("private instructions with synthetic credential")
  |> add_tool(private_tool)
  |> create_binding(reference: create_agent_ref(id))
}
