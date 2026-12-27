//// Exercise the Dream Access catalog and owner-scoped consent under authentication.

import dream/http/request.{Delete, Http1, Https, Put, Request, Text, set_params}
import dream/router.{find_route, run_controller_chain}
import dream_access.{
  type AuditRecord, type Principal, Actor, ForPerson, GrantId, Principal, allow,
  create_agent_ref, create_rule_names, permission, role, rules, serialize_rules,
}
import dream_agent/access.{type Operation, ChangeRules, Operate}
import dream_agent/agent.{agent, create_binding}
import dream_agent/authorization.{Current, StandInKey}
import dream_agent/identity.{RuleId}
import dream_agent/rule.{DeleteRule, RuleCatalog, RuleStore, SaveRule}
import dream_agent/runtime.{IssueStandIn, StandInWriter, WithdrawStandIn}
import dream_agent_http/authority.{Authority}
import dream_agent_http/routes.{Disclose, Hidden}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url, to_string}
import gleam/option.{None, Some}
import gleam/time/timestamp.{parse_rfc3339}
import snippets/authority_routes.{endpoints}
import snippets/mount.{mount}

pub fn tests() -> TestSuite {
  describe("Manage rules and consent", [
    it("save entries under current authority", fn() {
      // Arrange
      let services =
        fixture(
          Some(SaveRule(RuleId(namespace_dns), namespace_url, entries())),
          None,
        )
      let person = Principal("editor", "org", ["cached"])
      let body = entries()
      // Act
      let actual = dispatch(Put, rule_path(), body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to save entries under current authority")
    }),
    it("delete a rule under current authority", fn() {
      // Arrange
      let services = fixture(Some(DeleteRule(RuleId(namespace_dns))), None)
      let person = Principal("editor", "org", ["cached"])
      let body = ""
      // Act
      let actual = dispatch(Delete, rule_path(), body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to delete a rule under current authority")
    }),
    it("reject a revoked rule editor", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("revoked", "org", ["cached"])
      let body = entries()
      // Act
      let actual = dispatch(Put, rule_path(), body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to reject a revoked rule editor")
    }),
    it("refuse cross organization rule deletion", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("foreign", "org", ["cached"])
      let body = ""
      // Act
      let actual = dispatch(Delete, rule_path(), body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(500)
      |> or_fail_with("Expected to refuse cross organization rule deletion")
    }),
    it("reject malformed saved rules", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("editor", "org", ["cached"])
      let body = "{"
      // Act
      let actual = dispatch(Put, rule_path(), body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject malformed saved rules")
    }),
    it("reject malformed rule IDs", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("editor", "org", ["cached"])
      let body = ""
      // Act
      let actual =
        dispatch(Delete, "/agents/rules/invalid", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject malformed rule IDs")
    }),
    it("issue the exact owner grant with its expiry", fn() {
      // Arrange
      let services = fixture(None, Some(IssueStandIn(key("org"), instant())))
      let person = Principal("editor", "org", ["cached"])
      let body = expiry()
      // Act
      let actual =
        dispatch(Put, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to issue the exact owner grant with its expiry")
    }),
    it("withdraw the original grant", fn() {
      // Arrange
      let services = fixture(None, Some(WithdrawStandIn(key("org"))))
      let person = Principal("editor", "org", ["cached"])
      let body = ""
      // Act
      let actual =
        dispatch(Delete, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to withdraw the original grant")
    }),
    it("reject a foreign original grant", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("foreign", "org", ["cached"])
      let body = ""
      // Act
      let actual =
        dispatch(Delete, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(500)
      |> or_fail_with("Expected to reject a foreign original grant")
    }),
    it("reject a revoked owner at resolution", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("revoked", "org", ["cached"])
      let body = expiry()
      // Act
      let actual =
        dispatch(Put, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to reject a revoked owner at resolution")
    }),
    it("reject a mismatched grant writer", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("editor", "org", ["cached"])
      let body = expiry()
      // Act
      let actual =
        dispatch(Put, "/agents/stand-ins/other", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to reject a mismatched grant writer")
    }),
    it("reject an invalid grant timestamp", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("editor", "org", ["cached"])
      let body = "{\"expires_at\":\"invalid\"}"
      // Act
      let actual =
        dispatch(Put, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject an invalid grant timestamp")
    }),
    it("reject an asserted owner in the body", fn() {
      // Arrange
      let services = fixture(None, None)
      let person = Principal("editor", "org", ["cached"])
      let body = "{\"expires_at\":\"2030-01-01T00:00:00Z\",\"owner\":\"other\"}"
      // Act
      let actual =
        dispatch(Put, "/agents/stand-ins/grant", body, person, services)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject an asserted owner in the body")
    }),
  ])
}

fn rule_path() {
  "/agents/rules/" <> to_string(namespace_dns)
}

fn instant() {
  let assert Ok(value) = parse_rfc3339("2030-01-01T00:00:00.123Z")
  value
}

fn expiry() {
  "{\"expires_at\":\"2030-01-01T00:00:00.123Z\"}"
}

fn dispatch(method, path, body, person, services) {
  let request =
    Request(
      method,
      Https,
      Http1,
      path,
      "",
      [],
      None,
      None,
      None,
      Text(body),
      [],
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount(endpoints(), Disclose), request)
  let answer =
    run_controller_chain(
      endpoint.middleware,
      endpoint.controller,
      set_params(request, params),
      Some(person),
      services,
    )
  answer.status
}

fn catalog() {
  let assert Ok(names) =
    create_rule_names(operations: [#("operate", Operate)], matchers: [
      #("operator", role("operator")),
    ])
  RuleCatalog(namespace_url, names)
}

fn entries() {
  let entries = rules() |> allow(role("operator"), to: permission(Operate))
  let assert Ok(body) = serialize_rules(entries, using: catalog().names)
  body
}

fn key(org) {
  StandInKey(org, GrantId("grant"), "editor", create_agent_ref(namespace_oid))
}

fn fixture(expected, consent) {
  let transaction = #(expected, consent)
  let store =
    RuleStore(
      transaction,
      load_editor,
      fn(_, _) { Ok([]) },
      fn(_, _, _) { Ok(Nil) },
      apply_rule,
    )
  let writer = StandInWriter(transaction, GrantId("grant"), apply_consent)
  Authority(catalog(), store, resolve, original, fn(_, _) { Ok(writer) })
}

fn current_person(person: Principal) {
  case person.id {
    "revoked" -> Principal(person.id, "org", [])
    "foreign" -> Principal(person.id, "elsewhere", ["admin"])
    _ -> Principal(person.id, "org", ["admin"])
  }
}

fn load_editor(_, person: Principal) {
  let current = current_person(person)
  let policy = rules() |> allow(role("admin"), to: permission(ChangeRules))
  Ok(Current(Actor(ForPerson(current), []), current.organization, None, policy))
}

fn apply_rule(transaction, change, record: AuditRecord(Operation)) {
  let #(expected, _) = transaction
  let assert "org" = record.action.organization
  let assert True = expected == Some(change)
  Ok(Nil)
}

fn resolve(person: Principal, _) {
  case person.id {
    "revoked" -> Error(Hidden)
    _ ->
      Ok(create_binding(
        agent(name: "helper"),
        reference: create_agent_ref(namespace_oid),
      ))
  }
}

fn original(person: Principal, _) {
  case person.id {
    "foreign" -> Ok(key("elsewhere"))
    _ -> Ok(key("org"))
  }
}

fn apply_consent(transaction, person: Principal, change) {
  let #(_, expected) = transaction
  let assert "org" = person.organization
  let assert True = expected == Some(change)
  Ok(change)
}
