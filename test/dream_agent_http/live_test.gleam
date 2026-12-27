//// Compare the HTTP projection to the same live runtime activity.

import dream/http/request.{Get, Http1, Https, Request, Text}
import dream/http/response
import dream/router.{find_route, run_controller_chain}
import dream_access.{
  type Principal, Actor, ForPerson, Principal, allow, create_agent_ref,
  permission, role, rules,
}
import dream_agent/access.{Operate}
import dream_agent/authorization.{Applied, Current}
import dream_agent/config.{Pin, create_config}
import dream_agent/execution.{ReaderId, Run, RunAudience, SharedOrder}
import dream_agent/goal.{Assessment, NotAssessed}
import dream_agent/identity.{
  DecisionId, DefinitionVersion, RunId, RunVersion, SessionId,
}
import dream_agent/migration.{schema_version}
import dream_agent/outcome.{
  Automatic, ProviderTurn, Running, WaitingForAgent, WaitingForDecision,
  WaitingForTask, WaitingForTimer,
}
import dream_agent/runtime.{
  ApplyingFunction, CallingModel, Idle, Isolated, LiveAccess, NoShutdownGrace,
  ParkImmediately, RunningTool, RuntimeConfig, StopOnFirstRestart, WaitingFor,
  create_runtime_name, get_live_runs, run_with_activity, start_runtime,
  stop_runtime,
}
import dream_agent_http/live.{Monitor}
import dream_agent_http/routes.{Conceal}
import dream_json/json_decoders.{timestamp_decoder}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_url, to_string}
import gleam/dynamic/decode.{field, int, list, string, success}
import gleam/json.{parse}
import gleam/option.{None, Some}
import gleam/time/timestamp.{unix_epoch}
import snippets/live_routes.{endpoints}
import snippets/mount.{mount}

pub fn tests() -> TestSuite {
  describe("Current live activities", [
    it("project calling model from the core view", fn() {
      // Arrange
      let activity = CallingModel("service", "model")
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("calling_model")
      |> or_fail_with("Expected to project calling model from the core view")
    }),
    it("project running tool from the core view", fn() {
      // Arrange
      let activity = RunningTool("task", "private")
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("running_tool")
      |> or_fail_with("Expected to project running tool from the core view")
    }),
    it("project applying function from the core view", fn() {
      // Arrange
      let activity = ApplyingFunction("step")
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("applying_function")
      |> or_fail_with(
        "Expected to project applying function from the core view",
      )
    }),
    it("project idle from the core view", fn() {
      // Arrange
      let activity = Idle
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("idle")
      |> or_fail_with("Expected to project idle from the core view")
    }),
    it("project waiting for agent from the core view", fn() {
      // Arrange
      let activity = WaitingFor(WaitingForAgent(RunId(namespace_url)))
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("waiting_for_agent")
      |> or_fail_with(
        "Expected to project waiting for agent from the core view",
      )
    }),
    it("project waiting for decision from the core view", fn() {
      // Arrange
      let activity = WaitingFor(WaitingForDecision(DecisionId(namespace_url)))
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("waiting_for_decision")
      |> or_fail_with(
        "Expected to project waiting for decision from the core view",
      )
    }),
    it("project waiting for task from the core view", fn() {
      // Arrange
      let activity = WaitingFor(WaitingForTask("server", "private"))
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("waiting_for_task")
      |> or_fail_with("Expected to project waiting for task from the core view")
    }),
    it("project waiting for timer from the core view", fn() {
      // Arrange
      let activity = WaitingFor(WaitingForTimer(unix_epoch))
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("waiting_for_timer")
      |> or_fail_with(
        "Expected to project waiting for timer from the core view",
      )
    }),
    it("project waiting for provider from the core view", fn() {
      // Arrange
      let activity = WaitingFor(ProviderTurn)
      // Act
      let actual = observe(activity)
      // Assert
      actual
      |> should
      |> be_equal("waiting_for_provider")
      |> or_fail_with(
        "Expected to project waiting for provider from the core view",
      )
    }),
    it("hide foreign activity", fn() {
      // Arrange
      let person = Some(Principal("alex", "other", []))
      // Act
      let actual = inspect_activity(person)
      // Assert
      actual
      |> should
      |> be_equal(#(200, response.Text("[]")))
      |> or_fail_with("Expected to hide foreign activity")
    }),
    it("refuse a revoked operator", fn() {
      // Arrange
      let person = Some(Principal("revoked", "org", ["operator"]))
      // Act
      let actual = inspect_activity(person)
      // Assert
      actual
      |> should
      |> be_equal(#(404, response.Text("{\"error\":\"not_found\"}")))
      |> or_fail_with("Expected to refuse a revoked operator")
    }),
    it("require an authenticated operator", fn() {
      // Arrange
      let person = None
      // Act
      let actual = inspect_activity(person)
      // Assert
      actual
      |> should
      |> be_equal(#(401, response.Text("{\"error\":\"unauthorized\"}")))
      |> or_fail_with("Expected to require an authenticated operator")
    }),

    it("withhold measurements from a stopped runtime", fn() {
      // Arrange
      let runtime = start()
      let assert Ok(Nil) = stop_runtime(runtime)
      // Act
      let actual = dispatch(runtime, Some(operator()))
      // Assert
      actual
      |> should
      |> be_equal(#(500, response.Text("{\"error\":\"live_read_failed\"}")))
      |> or_fail_with("A stale runtime cannot supply measurements")
    }),
  ])
}

fn operator() {
  Principal("alex", "org", [])
}

fn start() {
  let settings =
    RuntimeConfig(
      create_config(),
      Nil,
      fn(_) { Ok(schema_version) },
      fn(_) { Ok(Isolated) },
      StopOnFirstRestart(3),
      NoShutdownGrace,
      ParkImmediately,
    )
  let assert Ok(name) = create_runtime_name(settings)
  let assert Ok(runtime) = start_runtime(name)
  runtime
}

fn worker() {
  let pin = Pin(create_agent_ref(namespace_dns), DefinitionVersion("one"))
  Run(
    RunId(namespace_dns),
    RunVersion(namespace_url),
    Automatic,
    SessionId(namespace_dns),
    SharedOrder,
    pin,
    "org",
    Running,
    None,
    Assessment(NotAssessed, [], []),
    [],
    RunAudience(ReaderId("org", "alex"), []),
  )
}

fn access() {
  LiveAccess(Nil, authority, fn(_, _) { Ok(Nil) })
}

fn authority(_, person: Principal) {
  let roles = case person.id {
    "revoked" -> []
    _ -> ["operator"]
  }
  let current = Principal(person.id, person.organization, roles)
  let policy = rules() |> allow(role("operator"), to: permission(Operate))
  Ok(Current(Actor(ForPerson(current), []), person.organization, None, policy))
}

fn dispatch(runtime, person) {
  let request =
    Request(
      Get,
      Https,
      Http1,
      "/agents/live",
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
  let assert Some(#(endpoint, _)) =
    find_route(mount(endpoints(), Conceal), request)
  let answer =
    run_controller_chain(
      endpoint.middleware,
      endpoint.controller,
      request,
      person,
      Monitor(runtime, access()),
    )
  #(answer.status, answer.body)
}

fn inspect_activity(person) {
  let runtime = start()
  let assert Ok(result) =
    run_with_activity(
      worker(),
      runtime,
      path: "lead",
      doing: Idle,
      during: fn() { dispatch(runtime, person) },
    )
  let assert Ok(Nil) = stop_runtime(runtime)
  result
}

fn observe(activity) {
  let runtime = start()
  let assert Ok(result) =
    run_with_activity(
      worker(),
      runtime,
      path: "lead",
      doing: activity,
      during: fn() { compare(runtime) },
    )
  let assert Ok(Nil) = stop_runtime(runtime)
  result
}

fn compare(runtime) {
  let assert Ok(Applied([row])) =
    get_live_runs(runtime, access(), by: operator())
  let assert #(200, response.Text(body)) = dispatch(runtime, Some(operator()))
  let assert Ok([#(id, path, node, since, doing)]) =
    parse(body, list(worker_decoder()))
  let RunId(uuid) = row.run_id
  let assert True =
    #(id, path, node, since)
    == #(to_string(uuid), row.agent_path, row.node, row.since)
  doing
}

fn worker_decoder() {
  use id <- field("run_id", string)
  use path <- field("agent_path", string)
  use node <- field("node", string)
  use since <- field("since", timestamp_decoder())
  use doing <- field("doing", string)
  use _memory <- field("memory_bytes", int)
  use _waiting <- field("waiting_messages", int)
  use _work <- field("work_done", int)
  success(#(id, path, node, since, doing))
}
