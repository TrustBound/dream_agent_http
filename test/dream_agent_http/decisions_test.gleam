//// Exercise each mounted command with a trusted decision writer.

import dream/http/request.{Get, Http1, Https, Post, Request, Text, set_params}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream_access.{type Principal, Principal}
import dream_agent/action.{ActionRef, ActionRevision}
import dream_agent/decision.{
  Decision, DecisionVersion, ReviewedAction, to_person,
}
import dream_agent/identity.{DecisionId}
import dream_agent_http/decisions.{
  type Reviewed, Answer, Approve, Commands, Deny, Edit, Reassign, Reviewed,
}
import dream_agent_http/routes.{Closed, Conceal, Disclose, Forbidden, Hidden}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url, namespace_x500}
import gleam/dynamic/decode.{int, string}
import gleam/json
import gleam/option.{None, Some}
import snippets/decision_routes.{endpoints}
import snippets/mount.{mount}

type CurrentReview {
  Withdrawn
  Reconfirm
  StillEligible
  Foreign
}

pub fn tests() -> TestSuite {
  describe("Scoped decisions", [
    it("reject an answer when escalation withdrew authority", fn() {
      // Arrange
      let policy = Withdrawn
      // Act
      let actual = submit(policy)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with(
        "Expected to reject an answer when escalation withdrew authority",
      )
    }),
    it(
      "require a fresh view after escalation under a reconfirmation policy",
      fn() {
        // Arrange
        let policy = Reconfirm
        // Act
        let actual = submit(policy)
        // Assert
        actual
        |> should
        |> be_equal(create_json_response(409, "{\"error\":\"decision_closed\"}"))
        |> or_fail_with(
          "Expected to require a fresh view after escalation under a reconfirmation policy",
        )
      },
    ),
    it(
      "allow the earlier view only under current authority and the same action",
      fn() {
        // Arrange
        let policy = StillEligible
        // Act
        let actual = submit(policy)
        // Assert
        actual
        |> should
        |> be_equal(create_json_response(200, "{\"saved\":true}"))
        |> or_fail_with(
          "Expected to allow the earlier view only under current authority and the same action",
        )
      },
    ),
    it("conceal an answer for a foreign identifier", fn() {
      // Arrange
      let policy = Foreign
      // Act
      let actual = submit(policy)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to conceal an answer for a foreign identifier")
    }),
    it("list authorized open views", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(Get, "/agents/decisions", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "[{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"details\":\"safe\"}]",
      ))
      |> or_fail_with("Expected to list authorized open views")
    }),
    it("read a safe view without private assignment data", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(
          Get,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"details\":\"safe\"}",
      ))
      |> or_fail_with(
        "Expected to read a safe view without private assignment data",
      )
    }),
    it("hide a foreign queue row", fn() {
      // Arrange
      let person = Some(Principal("foreign", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(Get, "/agents/decisions", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to hide a foreign queue row")
    }),
    it("hide a foreign view", fn() {
      // Arrange
      let person = Some(Principal("foreign", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(
          Get,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to hide a foreign view")
    }),
    it("hide mismatched decision identifiers", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(
          Get,
          "/agents/decisions/6ba7b812-9dad-11d1-80b4-00c04fd430c8",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to hide mismatched decision identifiers")
    }),
    it("reject a malformed identifier", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body = ""
      // Act
      let actual =
        call(Get, "/agents/decisions/invalid", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a malformed identifier")
    }),
    it("pass the displayed revision to the writer", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(Some(Approve(None)))
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(200, "{\"saved\":true}"))
      |> or_fail_with("Expected to pass the displayed revision to the writer")
    }),
    it("submit edits separately with their reason", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(Some(Edit(42, Some("partial"))))
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"arguments\":42,\"reason\":\"partial\"}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(200, "{\"saved\":true}"))
      |> or_fail_with("Expected to submit edits separately with their reason")
    }),
    it("forward an explicit denial", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(Some(Deny("refuse")))
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"message\":\"refuse\"}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/deny",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(200, "{\"saved\":true}"))
      |> or_fail_with("Expected to forward an explicit denial")
    }),
    it("submit a checked question answer", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(Some(Answer("yes")))
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":null,\"answer\":\"yes\"}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/answer",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(200, "{\"saved\":true}"))
      |> or_fail_with("Expected to submit a checked question answer")
    }),
    it("pass the recipient and reason to reassignment", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(Some(Reassign(to_person("other"), "away")))
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"recipient\":\"other\",\"reason\":\"away\"}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/reassign",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(200, "{\"saved\":true}"))
      |> or_fail_with(
        "Expected to pass the recipient and reason to reassignment",
      )
    }),
    it("reject client policy evidence", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"review_satisfied\":true}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject client policy evidence")
    }),
    it("reject a nested authorization claim", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\",\"allowed\":true}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a nested authorization claim")
    }),
    it("reject a malformed version", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"bad\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a malformed version")
    }),
    it("reject a version with invalid digits", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"zba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a version with invalid digits")
    }),
    it("reject a missing reviewed action field", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body = "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\"}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a missing reviewed action field")
    }),
    it("reject a null edit under an integer schema", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"},\"arguments\":null}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject a null edit under an integer schema")
    }),
    it("reject an incomplete reviewed action", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject an incomplete reviewed action")
    }),
    it("reject an out of date screen at the writer", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(409, "{\"error\":\"decision_closed\"}"))
      |> or_fail_with("Expected to reject an out of date screen at the writer")
    }),
    it("refuse a different action revision", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(409, "{\"error\":\"decision_closed\"}"))
      |> or_fail_with("Expected to refuse a different action revision")
    }),
    it("reject a revoked reviewer despite cached roles", fn() {
      // Arrange
      let person = Some(Principal("revoked", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with(
        "Expected to reject a revoked reviewer despite cached roles",
      )
    }),
    it("conceal an inaccessible decision on write", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b812-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to conceal an inaccessible decision on write")
    }),
    it("disclose forbidden access when configured", fn() {
      // Arrange
      let person = Some(Principal("member", "org", ["cached"]))
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b812-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Disclose,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with("Expected to disclose forbidden access when configured")
    }),
    it("require authentication for commands", fn() {
      // Arrange
      let person = None
      let commands = fixture(None)
      let body =
        "{\"version\":\"6ba7b811-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}"
      // Act
      let actual =
        call(
          Post,
          "/agents/decisions/6ba7b810-9dad-11d1-80b4-00c04fd430c8/approve",
          body,
          person,
          commands,
          Conceal,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with("Expected to require authentication for commands")
    }),
  ])
}

fn call(method, path, body, person, commands, visibility) {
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
    find_route(mount(endpoints(), visibility), request)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    person,
    commands,
  )
}

fn fixture(expected) {
  Commands(
    fn(person) { Ok([view(person)]) },
    fn(person, _) { Ok(view(person)) },
    int,
    string,
    fn(person, reviewed, reply) { commit(person, reviewed, reply, expected) },
  )
}

fn view(person: Principal) {
  let org = case person.id {
    "foreign" -> "different"
    _ -> person.organization
  }
  Decision(
    DecisionId(namespace_dns),
    DecisionVersion(namespace_url),
    org,
    Some(to_person("private")),
    Some(action()),
    json.string("safe"),
  )
}

fn action() {
  ReviewedAction(ActionRef(namespace_oid), ActionRevision(namespace_x500))
}

fn commit(person: Principal, reviewed: Reviewed, reply, expected) {
  case person.id, reviewed.id {
    "revoked", _ -> Error(Forbidden)
    _, DecisionId(value) if value != namespace_dns -> Error(Hidden)
    _, _ -> check_version(reviewed, reply, expected)
  }
}

fn check_version(reviewed, reply, expected) {
  let current =
    Reviewed(
      DecisionId(namespace_dns),
      DecisionVersion(namespace_url),
      target(reply),
    )
  case reviewed == current {
    False -> Error(Closed)
    True -> accept(reply, expected)
  }
}

fn target(reply) {
  case reply {
    Answer(_) -> None
    _ -> Some(action())
  }
}

fn accept(reply, expected) {
  let assert True = Some(reply) == expected
  Ok(Nil)
}

// The displayed version and cached role stay fixed while the writer sees
// the escalated assignment. A different action never qualifies for reuse.
fn submit(policy) {
  let person = Some(Principal("member", "org", ["cached"]))
  let commands =
    Commands(..fixture(None), save: fn(actor, reviewed, reply) {
      save_review(policy, actor, reviewed, reply)
    })
  let id = identifier(policy)
  let #(operation, body) = request(policy)
  call(
    Post,
    "/agents/decisions/" <> id <> operation,
    body,
    person,
    commands,
    Conceal,
  )
}

fn save_review(policy, actor, reviewed: Reviewed, reply) {
  let assert Principal("member", "org", ["cached"]) = actor
  let assert True = reviewed.version == DecisionVersion(namespace_dns)
  apply_policy(policy, actor, reviewed, reply)
}

fn apply_policy(policy, actor, reviewed, reply) {
  case policy {
    Withdrawn -> refuse(reviewed, reply)
    Foreign -> commit(actor, reviewed, reply, None)
    Reconfirm -> check_version(reviewed, reply, None)
    StillEligible -> approve(reviewed, reply)
  }
}

fn refuse(reviewed: Reviewed, reply) {
  let assert Answer("yes") = reply
  let assert True = reviewed.id == DecisionId(namespace_dns)
  Error(Forbidden)
}

fn approve(reviewed: Reviewed, reply) {
  let assert Approve(None) = reply
  let assert True =
    reviewed
    == Reviewed(
      DecisionId(namespace_dns),
      DecisionVersion(namespace_dns),
      Some(action()),
    )
  Ok(Nil)
}

fn identifier(policy) {
  case policy {
    Foreign -> "6ba7b812-9dad-11d1-80b4-00c04fd430c8"
    _ -> "6ba7b810-9dad-11d1-80b4-00c04fd430c8"
  }
}

fn request(policy) {
  case policy {
    StillEligible | Reconfirm -> #(
      "/approve",
      "{\"version\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"action\":{\"reference\":\"6ba7b812-9dad-11d1-80b4-00c04fd430c8\",\"revision\":\"6ba7b814-9dad-11d1-80b4-00c04fd430c8\"}}",
    )
    _ -> #(
      "/answer",
      "{\"version\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"action\":null,\"answer\":\"yes\"}",
    )
  }
}
