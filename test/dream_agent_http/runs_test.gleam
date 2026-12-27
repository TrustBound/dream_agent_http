//// Exercise scoped requests through the actual Dream controller chain.

import dream/http/request.{
  type Request, Get, Http1, Https, Post, Request, Text, set_params,
}
import dream/http/response
import dream/router.{find_route, get_allowed_methods, run_controller_chain}
import dream_access.{
  type Principal, Actor, Allow, AuditRecord, ForPerson, Principal, allow,
  create_agent_ref, permission, role, rules,
}
import dream_agent/access.{CancelRun, ReadConversation, ReadRuns}
import dream_agent/authorization.{Applied, Current, ManagedStore, run_authorized}
import dream_agent/execution.{
  InputSource, OnFinish, OnPauseOrFinish, PerSourceOrder, SharedOrder,
  create_session_request, set_budget, set_input, set_limits, set_source,
}
import dream_agent/goal.{
  Achieved, Assessment, EvidenceRef, NotAssessed, PartiallyAchieved,
  RequirementRef, RequirementResult, Unknown, Unmet,
}
import dream_agent/identity.{RunId, SessionId}
import dream_agent/limit.{
  RequestCap, TurnLimit, create_budget, create_limits, set_max_turns,
}
import dream_agent/outcome.{
  Cancelled, Completed, Failed, Finished, GuardrailRejected, OutputInvalid,
  Ready, Refused, Running, StoppedAtLimit, TextOutput, TrippedGuardrail, Waiting,
}
import dream_agent_http/routes.{Conceal, Forbidden, InvalidInput}
import dream_agent_http/runs.{
  Commands, Continue, Controls, Page, Present, Removed, Snapshot, Start,
  Submission,
}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{
  namespace_dns, namespace_oid, namespace_url, namespace_x500, to_string,
}
import gleam/json.{string}
import gleam/list.{all, map}
import gleam/option.{None, Some}
import gleam/result.{try}
import snippets/mount.{mount}
import snippets/run_routes.{endpoints}

pub fn tests() -> TestSuite {
  describe("Scoped run routes", [
    it(
      "refuse every operation for a signed-in member with revoked rights",
      fn() {
        // Arrange
        let person =
          Principal("revoked", "org", [
            "starter",
            "reader",
            "operator",
            "auditor",
          ])
        // Act
        let denied = statuses(person)
        // Assert
        denied
        |> should
        |> be_equal([403, 403, 403, 403, 403])
        |> or_fail_with("Never trust stale roles from the session")
      },
    ),
    it("refuse a matching member identifier from another organization", fn() {
      // Arrange
      let person = Principal("member", "other", [])
      // Act
      let denied = statuses(person)
      // Assert
      denied
      |> should
      |> be_equal([403, 403, 403, 403, 403])
      |> or_fail_with("Every operation requires the current organization")
    }),
    it("check journal and conversation authority independently", fn() {
      // Arrange
      let journal_only = Principal("journal", "org", [])
      let conversation_only = Principal("reader", "org", [])
      // Act
      let outcomes = #(statuses(journal_only), statuses(conversation_only))
      // Assert
      outcomes
      |> should
      |> be_equal(#([403, 403, 403, 403, 403], [403, 200, 403, 403, 403]))
      |> or_fail_with("Neither grant alone opens the journal")
    }),

    it("require authentication on every mounted operation", fn() {
      // Arrange
      let run = location()
      let paths = [
        #(Post, "/agents/runs"),
        #(Get, run),
        #(Post, run <> "/messages"),
        #(Post, run <> "/cancel"),
        #(Get, run <> "/steps"),
      ]
      // Act
      let guarded = all(paths, is_guarded)
      // Assert
      guarded
      |> should
      |> be_equal(True)
      |> or_fail_with("Every registered method must return 401 before dispatch")
    }),
    it("leave internal operations outside the mounted scope", fn() {
      // Arrange
      let paths = [
        "/agents/internal",
        location() <> "/journal",
        location() <> "/dispatch",
        "/runs",
        "/agents/runs/" <> to_string(namespace_dns) <> "/diagnostics",
      ]
      // Act
      let absent = all(paths, is_absent)
      // Assert
      absent
      |> should
      |> be_equal(True)
      |> or_fail_with("The public router must not reveal private operations")
    }),
    it("apply server controls before returning a paused run", fn() {
      // Arrange
      let path = "/agents/runs"
      // Act
      let result = send(Post, path, "hello", "member", Ready)
      // Assert
      result.body
      |> should
      |> be_equal(expected("shared", "waiting"))
      |> or_fail_with("Use trusted controls and the explicit pause choice")
    }),
    it("bind the follow-up to the path and wait through pauses", fn() {
      // Arrange
      let path = location() <> "/messages"
      // Act
      let result = send(Post, path, "hello", "member", Ready)
      // Assert
      result.body
      |> should
      |> be_equal(expected("per_source", "completed"))
      |> or_fail_with("Preserve the session order and omit private output")
    }),
    it("reject an invalid request before dispatch", fn() {
      // Arrange
      let path = "/agents/runs"
      // Act
      let result = send(Post, path, "bad", "member", Ready)
      // Assert
      result.status
      |> should
      |> be_equal(422)
      |> or_fail_with("Respect typed decoding failures")
    }),
    it("reject a malformed run identifier", fn() {
      // Arrange
      let path = "/agents/runs/invalid"
      // Act
      let result = send(Get, path, "", "member", Ready)
      // Assert
      result.status
      |> should
      |> be_equal(422)
      |> or_fail_with("Malformed identifiers must not reach the store")
    }),
    it("cancel with the authenticated caller and validated reason", fn() {
      // Arrange
      let path = location() <> "/cancel"
      // Act
      let result = send(Post, path, "stop", "member", Ready)
      // Assert
      result.body
      |> should
      |> be_equal(expected("shared", "cancelled"))
      |> or_fail_with("Do not disclose the cancellation details")
    }),
    it("check journal access independently of snapshot permission", fn() {
      // Arrange
      let path = location()
      // Act
      let statuses = #(
        send(Get, path, "", "member", Ready).status,
        send(Get, path <> "/steps", "", "member", Ready).status,
      )
      // Assert
      statuses
      |> should
      |> be_equal(#(200, 403))
      |> or_fail_with("Snapshot access must not authorize a journal")
    }),
    it("serve only the selected page and preserve removal markers", fn() {
      // Arrange
      let path = location() <> "/steps"
      // Act
      let result = send(Get, path, "", "auditor", Ready)
      // Assert
      result.body
      |> should
      |> be_equal(response.Text(
        "{\"steps\":[{\"id\":\"a\",\"content\":\"checked\"},{\"id\":\"b\",\"removed\":true}],\"continuation\":\"next\"}",
      ))
      |> or_fail_with("Only the authorized page belongs on the wire")
    }),
    it("project every public status without private details", fn() {
      // Arrange
      let cases = [
        #(Ready, "ready"),
        #(Running, "running"),
        #(Finished(Refused("secret")), "refused"),
        #(Finished(StoppedAtLimit(TurnLimit(1))), "stopped_at_limit"),
        #(Finished(OutputInvalid(2)), "output_invalid"),
        #(Finished(TrippedGuardrail("private", "why")), "tripped_guardrail"),
        #(Finished(Failed(GuardrailRejected("private", "why"))), "failed"),
      ]
      // Act
      let matched = all(cases, matches)
      // Assert
      matched
      |> should
      |> be_equal(True)
      |> or_fail_with(
        "Execution and requirement results have separate public fields",
      )
    }),
  ])
}

fn location() {
  "/agents/runs/" <> to_string(namespace_dns)
}

fn matches(pair) {
  let #(status, name) = pair
  send(Get, location(), "", "member", status).body == expected("shared", name)
}

fn send(method, path, body, member, status) {
  dispatch(
    incoming(method, path, body),
    Some(Principal(member, "org", [])),
    status,
  )
}

fn is_guarded(pair) -> Bool {
  let #(method, path) = pair
  let request = incoming(method, path, "")
  let methods = get_allowed_methods(mount(endpoints(), Conceal), request)
  let answer = dispatch(request, None, Ready)
  #(methods, answer.status) == #([method], 401)
}

fn is_absent(path) -> Bool {
  get_allowed_methods(mount(endpoints(), Conceal), incoming(Get, path, ""))
  == []
}

fn incoming(method, path, body) {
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
}

fn dispatch(request, person, status) {
  let assert Some(#(endpoint, params)) =
    find_route(mount(endpoints(), Conceal), request)
  let commands =
    Commands(
      prepare,
      controls,
      submit,
      fn(person, id) { read(person, id, status) },
      reason,
      cancel,
      policy,
      journal,
    )
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    person,
    commands,
  )
}

fn input() {
  create_session_request(session: SessionId(namespace_url))
  |> set_input("hello")
  |> set_source(InputSource("http", "one"))
}

fn prepare(_person, target, request: Request) {
  case request.body {
    Text("hello") -> Ok(Submission(input(), choice(target)))
    _ -> Error(InvalidInput)
  }
}

fn choice(target) {
  case target {
    Start -> OnPauseOrFinish
    Continue(_) -> OnFinish
  }
}

fn limits() {
  create_limits() |> set_max_turns(4)
}

fn budget() {
  create_budget(RequestCap(2))
}

fn controls(_person, target) {
  case target {
    Start -> Ok(Controls(limits(), Some(budget())))
    Continue(_) -> Ok(Controls(limits(), None))
  }
}

fn submit(person, target, request, wait) {
  use Nil <- try(authorize_target(person, target))
  let ready = input() |> set_limits(limits())
  case target {
    Start -> paused(request, wait, ready)
    Continue(id) -> completed(id, request, wait, ready)
  }
}

fn paused(request, wait, ready) {
  let assert OnPauseOrFinish = wait
  let assert True = request == set_budget(ready, budget())
  Ok(snapshot(SharedOrder, Waiting([])))
}

fn completed(id, request, wait, ready) {
  let assert OnFinish = wait
  let assert True = #(id, request) == #(RunId(namespace_dns), ready)
  Ok(snapshot(PerSourceOrder, Finished(Completed(TextOutput("private")))))
}

fn read(person, id, status) {
  use Nil <- try(authorize(person, ReadConversation(SessionId(namespace_url))))
  let assert True = id == RunId(namespace_dns)
  Ok(snapshot(SharedOrder, status))
}

fn reason(request: Request) {
  case request.body {
    Text("stop") -> Ok("stop")
    _ -> Error(InvalidInput)
  }
}

fn cancel(person: Principal, id, why) {
  use Nil <- try(authorize(person, CancelRun(id)))
  let assert True =
    #(person.id, id, why) == #("member", RunId(namespace_dns), "stop")
  Ok(snapshot(SharedOrder, Finished(Cancelled(person.id, why))))
}

fn policy(_person, _id, _request) {
  Ok("selected")
}

fn journal(person: Principal, _id, page) {
  let assert "selected" = page
  use Nil <- try(authorize(person, ReadRuns(create_agent_ref(namespace_oid))))
  use Nil <- try(authorize(person, ReadConversation(SessionId(namespace_url))))
  Ok(Page([Present("a", string("checked")), Removed("b")], Some("next")))
}

fn snapshot(order, status) {
  let evidence = [EvidenceRef(namespace_oid)]
  let requirements = [
    RequirementResult(RequirementRef(namespace_dns), Achieved, evidence),
    RequirementResult(RequirementRef(namespace_url), Unmet, []),
    RequirementResult(RequirementRef(namespace_oid), Unknown, []),
    RequirementResult(RequirementRef(namespace_x500), NotAssessed, []),
  ]
  Snapshot(
    RunId(namespace_dns),
    order,
    status,
    Assessment(PartiallyAchieved, requirements, evidence),
  )
}

fn expected(order, status) {
  response.Text(
    "{\"run_id\":\""
    <> to_string(namespace_dns)
    <> "\",\"order\":\""
    <> order
    <> "\",\"execution\":\""
    <> status
    <> "\",\"assessment\":{\"overall\":\"partially_achieved\",\"requirements\":[{\"id\":\""
    <> to_string(namespace_dns)
    <> "\",\"result\":\"achieved\"},{\"id\":\""
    <> to_string(namespace_url)
    <> "\",\"result\":\"unmet\"},{\"id\":\""
    <> to_string(namespace_oid)
    <> "\",\"result\":\"unknown\"},{\"id\":\""
    <> to_string(namespace_x500)
    <> "\",\"result\":\"not_assessed\"}]}}",
  )
}

fn statuses(person) {
  let path = location()
  let calls = [
    incoming(Post, "/agents/runs", "hello"),
    incoming(Get, path, ""),
    incoming(Post, path <> "/messages", "hello"),
    incoming(Post, path <> "/cancel", "stop"),
    incoming(Get, path <> "/steps", ""),
  ]
  map(calls, get_status(_, person))
}

fn get_status(request, person) {
  dispatch(request, Some(person), Ready).status
}

fn current_roles(id) {
  case id {
    "member" -> ["starter", "reader", "operator"]
    "reader" -> ["reader"]
    "auditor" -> ["reader", "auditor"]
    "journal" -> ["auditor"]
    _ -> []
  }
}

fn current_policy() {
  let agent = create_agent_ref(namespace_oid)
  rules()
  |> allow(role("starter"), to: permission(access.Start(agent)))
  |> allow(
    role("reader"),
    to: permission(ReadConversation(SessionId(namespace_url))),
  )
  |> allow(role("operator"), to: permission(CancelRun(RunId(namespace_dns))))
  |> allow(role("auditor"), to: permission(ReadRuns(agent)))
}

fn authorize(person, operation) {
  let store = ManagedStore(Nil, load_authority, record, apply)
  let assert Ok(verdict) = run_authorized(operation, store, by: person)
  case verdict {
    Applied(Nil) -> Ok(Nil)
    _ -> Error(Forbidden)
  }
}

fn load_authority(_transaction, _operation, person: Principal) {
  let current = Principal(..person, roles: current_roles(person.id))
  Ok(Current(Actor(ForPerson(current), []), "org", None, current_policy()))
}

fn record(_transaction, record) {
  let AuditRecord(_, action, _, _) = record
  let assert "org" = action.organization
  Ok(Nil)
}

fn apply(_transaction, record) {
  let AuditRecord(_, _, verdict, _) = record
  let assert Allow = verdict
  Ok(Nil)
}

fn authorize_target(person, target) {
  use Nil <- try(authorize(
    person,
    access.Start(create_agent_ref(namespace_oid)),
  ))
  case target {
    Start -> Ok(Nil)
    Continue(_) -> authorize(person, ReadConversation(SessionId(namespace_url)))
  }
}
