//// Check actual routing, current permission and the writer's tenant.

import dream/http/request.{
  Bytes, Delete, Http1, Https, Put, Request, Text, set_params,
}
import dream/router.{find_route, run_controller_chain}
import dream_access.{
  type AuditRecord, type Principal, Actor, ForPerson, Principal, add_approval,
  allow, ask, permission, role, rules,
}
import dream_agent/access.{type Operation, ChangeSchedule}
import dream_agent/authorization.{Current}
import dream_agent/config.{add_schedule, create_config}
import dream_agent/identity.{DefinitionVersion}
import dream_agent/migration.{schema_version}
import dream_agent/runtime.{
  DeleteTime, Isolated, NoShutdownGrace, ParkImmediately, RuntimeConfig,
  SaveTime, ScheduleWriter, StopOnFirstRestart, create_runtime_name,
}
import dream_agent/schedule.{
  DailyAt, Every, daily_at, one_organization, schedule,
}
import dream_agent/topic.{create_text_topic}
import dream_agent_http/routes.{Conceal, Disclose}
import dream_agent_http/schedules.{DailyUtc, ScheduleCommands}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import gleam/dynamic/decode.{field, int, success}
import gleam/option.{None, Some}
import gleam/time/calendar.{TimeOfDay}
import gleam/time/duration.{add, nanoseconds, seconds}
import snippets/mount.{mount}
import snippets/schedule_routes.{endpoints, standard_time}

pub fn tests() -> TestSuite {
  describe("Schedule time routes", [
    it("save the exact daily UTC override for the caller", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands =
        services(
          standard_time(),
          Some(SaveTime("digest", DailyAt(TimeOfDay(21, 0, 0, 0)))),
        )
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with(
        "Expected to save the exact daily UTC override for the caller",
      )
    }),
    it("preserve nanoseconds in the interval", fn() {
      // Arrange
      let body =
        Text("{\"kind\":\"interval\",\"seconds\":90,\"nanoseconds\":7}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands =
        services(
          standard_time(),
          Some(SaveTime("digest", Every(add(seconds(90), nanoseconds(7))))),
        )
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to preserve nanoseconds in the interval")
    }),
    it("restore only the caller override", fn() {
      // Arrange
      let body = Text("")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), Some(DeleteTime("digest")))
      // Act
      let actual = request(Delete, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to restore only the caller override")
    }),
    it("accept a harness time schema", fn() {
      // Arrange
      let body = Text("{\"at\":5}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands =
        services(
          custom_time(),
          Some(SaveTime("digest", DailyAt(TimeOfDay(5, 0, 0, 0)))),
        )
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(200)
      |> or_fail_with("Expected to accept a harness time schema")
    }),
    it("reject an organization even with a custom decoder", fn() {
      // Arrange
      let body = Text("{\"at\":5,\"organization\":\"other\"}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(custom_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with(
        "Expected to reject an organization even with a custom decoder",
      )
    }),
    it("reject an explicit null organization", fn() {
      // Arrange
      let body =
        Text(
          "{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0,\"organization\":null}",
        )
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject an explicit null organization")
    }),
    it("reject mixed time fields", fn() {
      // Arrange
      let body =
        Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0,\"seconds\":90}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject mixed time fields")
    }),
    it("reject a missing minute", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject a missing minute")
    }),
    it("reject a null minute", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":null}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject a null minute")
    }),
    it("reject a time outside the UTC day", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":24,\"minute\":0}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject a time outside the UTC day")
    }),
    it("reject a zero interval", fn() {
      // Arrange
      let body = Text("{\"kind\":\"interval\",\"seconds\":0,\"nanoseconds\":0}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject a zero interval")
    }),
    it("reject malformed input", fn() {
      // Arrange
      let body = Text("{")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject malformed input")
    }),
    it("reject invalid UTF8", fn() {
      // Arrange
      let body = Bytes(<<255>>)
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(422)
      |> or_fail_with("Expected to reject invalid UTF8")
    }),
    it("refuse a mismatched resolved name", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = Some(Principal("member", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "unexpected", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(404)
      |> or_fail_with("Expected to refuse a mismatched resolved name")
    }),
    it("conceal a revoked editor on save", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = Some(Principal("revoked", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(404)
      |> or_fail_with("Expected to conceal a revoked editor on save")
    }),
    it("refuse a revoked editor on restore", fn() {
      // Arrange
      let body = Text("")
      let person = Some(Principal("revoked", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Delete, "digest", body, person, commands, Disclose)
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to refuse a revoked editor on restore")
    }),
    it("withhold writes pending review", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = Some(Principal("review", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Disclose)
      // Assert
      actual
      |> should
      |> be_equal(403)
      |> or_fail_with("Expected to withhold writes pending review")
    }),
    it("avoid disclosing details of a scope mismatch", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = Some(Principal("mismatch", "org", ["admin"]))
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(500)
      |> or_fail_with(
        "Expected to avoid disclosing details of a scope mismatch",
      )
    }),
    it("require sign in for save", fn() {
      // Arrange
      let body = Text("{\"kind\":\"daily_utc\",\"hour\":21,\"minute\":0}")
      let person = None
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Put, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(401)
      |> or_fail_with("Expected to require sign in for save")
    }),
    it("require sign in for restore", fn() {
      // Arrange
      let body = Text("")
      let person = None
      let commands = services(standard_time(), None)
      // Act
      let actual = request(Delete, "digest", body, person, commands, Conceal)
      // Assert
      actual
      |> should
      |> be_equal(401)
      |> or_fail_with("Expected to require sign in for restore")
    }),
  ])
}

fn request(method, name, body, person, commands, visibility) {
  let incoming =
    Request(
      method,
      Https,
      Http1,
      "/agents/schedules/" <> name <> "/time",
      "",
      [],
      None,
      None,
      None,
      body,
      [],
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount(endpoints(), visibility), incoming)
  let response =
    run_controller_chain(
      endpoint.middleware,
      endpoint.controller,
      set_params(incoming, params),
      person,
      commands,
    )
  response.status
}

fn custom_time() {
  use hour <- field("at", int)
  success(DailyUtc(hour, 0))
}

fn draft() {
  let channel =
    create_text_topic(name: "mail", version: DefinitionVersion("one"))
  schedule(
    name: "digest",
    to: channel,
    message: fn(_) { "digest" },
    for: one_organization("org"),
  )
}

fn services(decoder, expected) {
  let agents =
    create_config() |> add_schedule(draft() |> daily_at(hour: 9, minute: 30))
  let settings =
    RuntimeConfig(
      agents,
      Nil,
      fn(_) { Ok(schema_version) },
      fn(_) { Ok(Isolated) },
      StopOnFirstRestart(3),
      NoShutdownGrace,
      ParkImmediately,
    )
  let assert Ok(runtime) = create_runtime_name(settings)
  let writer =
    ScheduleWriter(
      runtime,
      expected,
      editor,
      fn(_, _, _) { Ok(Nil) },
      apply_change,
    )
  ScheduleCommands(decoder, fn(_, _) { Ok(draft()) }, writer)
}

fn editor(_, person: Principal) {
  let roles = editor_roles(person)
  let organization = editor_organization(person)
  let right = editor_right(person)
  let policy = rules() |> allow(role("admin"), to: right)
  let current = Principal(person.id, organization, roles)
  Ok(Current(Actor(ForPerson(current), []), organization, None, policy))
}

fn apply_change(expected, change, proof: AuditRecord(Operation)) {
  let assert "org" = proof.action.organization
  let assert True = Some(change) == expected
  Ok(Nil)
}

fn editor_roles(person: Principal) {
  case person.id {
    "revoked" -> []
    _ -> ["admin"]
  }
}

fn editor_organization(person: Principal) {
  case person.id {
    "mismatch" -> "other"
    _ -> person.organization
  }
}

fn editor_right(person: Principal) {
  case person.id {
    "review" ->
      permission(ChangeSchedule)
      |> add_approval(ask(answered_by: role("reviewer")))
    _ -> permission(ChangeSchedule)
  }
}
