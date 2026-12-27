//// A real mounted HTTP controller and run_agent_until per test VM.
//// The test driver supplies the shared PostgreSQL admission and wait store.

import dream/http/request.{
  type Request, Http1, Https, Post, Request, Text, set_params,
}
import dream/http/response.{Text as ResponseText}
import dream/router.{find_route, run_controller_chain}
import dream_access.{Principal, create_agent_ref}
import dream_agent/agent.{
  type AgentBinding, agent, create_binding, get_agent_ref, model,
}
import dream_agent/config.{
  Codec, Definition, Pin, add_agent, add_provider, create_config,
  validate_config,
}
import dream_agent/execution.{
  type Run, type Submission, Acceptance, ActiveSession, InputSource, NewSession,
  OnFinish, OnPauseOrFinish, PerSourceOrder, ReaderId, Run, RunAudience,
  RunStore, SharedOrder, Speaker, create_request, create_session_request,
  run_agent_until, set_input, set_session_order, set_source,
}
import dream_agent/failure.{CredentialsRejected}
import dream_agent/goal.{Assessment, NotAssessed}
import dream_agent/identity.{DefinitionVersion, RunId, RunVersion, SessionId}
import dream_agent/limit.{
  RequestCap, create_budget, create_limits, set_max_turns,
}
import dream_agent/outcome.{
  Automatic, Completed, Finished, ProviderTurn, Running, TextOutput, Waiting,
}
import dream_agent/provider.{
  Capabilities, Model, ModelOptions, create_settings, provider,
}
import dream_agent_http/routes.{Conceal}
import dream_agent_http/runs.{
  Commands, Controls, Snapshot, Start, Submission as Prepared,
}
import dream_uuid.{
  namespace_dns, namespace_oid, namespace_url, namespace_x500, nil, to_string,
}
import gleam/dynamic/decode
import gleam/io.{println}
import gleam/json
import gleam/option.{None, Some}
import snippets/mount.{mount}
import snippets/run_routes.{endpoints}

pub fn main() {
  let input = exchange("ready")
  let path = case input {
    "first" -> "/agents/runs"
    _ -> "/agents/runs/" <> to_string(namespace_dns) <> "/messages"
  }
  let request =
    Request(
      Post,
      Https,
      Http1,
      path,
      "",
      [],
      None,
      None,
      None,
      Text(input),
      [],
      [],
      None,
      None,
    )
  let assert Some(#(route, params)) =
    find_route(mount(endpoints(), Conceal), request)
  let commands =
    Commands(
      prepare,
      controls,
      submit,
      fn(_, _) { panic },
      fn(_) { panic },
      fn(_, _, _) { panic },
      fn(_, _, _) { panic },
      fn(_, _, _) { panic },
    )
  let response =
    run_controller_chain(
      route.middleware,
      route.controller,
      set_params(request, params),
      Some(Principal("lee", "red", [])),
      commands,
    )
  let assert 200 = response.status
  let assert ResponseText(body) = response.body
  println(body)
}

/// Run the same owner protocol in a separate VM for a remote wait.
pub fn run_owner() {
  let choice = exchange("owner")
  println(transition(choice))
}

fn prepare(_, target, request: Request) {
  let assert Text(input) = request.body
  let draft = case target {
    Start -> create_request(agent: binding("first"))
    _ -> create_session_request(session: SessionId(namespace_url))
  }
  let ready =
    draft |> set_input(input) |> set_source(InputSource("http", input))
  Ok(Prepared(select_order(ready, exchange("order")), wait_choice(input)))
}

fn select_order(ready, mode) {
  case mode {
    "per_source" -> set_session_order(ready, PerSourceOrder)
    "shared" -> ready
    _ -> panic
  }
}

fn wait_choice(input) {
  case input {
    "first" -> OnPauseOrFinish
    _ -> OnFinish
  }
}

fn controls(_, _) {
  Ok(Controls(
    create_limits() |> set_max_turns(4),
    Some(create_budget(RequestCap(2))),
  ))
}

fn submit(person, _, request, wait) {
  let assert Ok(run) =
    run_agent_until(request, store(), by: person, return_when: wait)
  Ok(Snapshot(run.id, run.order, run.status, run.assessment))
}

fn binding(name) -> AgentBinding(Nil, String, String) {
  let id = case name {
    "first" -> namespace_oid
    _ -> namespace_x500
  }
  agent(name: name)
  |> model(Model("example", "local", ModelOptions([])))
  |> create_binding(reference: create_agent_ref(id))
}

fn definition() {
  let text = Codec(json.string, decode.string)
  Definition(DefinitionVersion("one"), text, text)
}

fn store() {
  let adapter =
    provider(
      name: "example",
      settings: create_settings(),
      send: fn(_, _, _) { Error(CredentialsRejected) },
      describe: fn(_) { Capabilities(8192, False, True, False, False, False) },
    )
  let assert Ok(registry) =
    create_config()
    |> add_provider(adapter)
    |> add_agent(binding("first"), definition: definition())
    |> add_agent(binding("next"), definition: definition())
    |> validate_config
  RunStore(
    store: Nil,
    registry:,
    sponsored: None,
    speaker: Some(speaker),
    recording: fn(_, _, _) { panic },
    receipt: receipt,
    inherited: fn(_, _, _) { Ok([]) },
    accept: accept,
    read: fn(_, _, _) { panic },
    advance: fn(_, _, _) { panic },
    await: observe,
  )
}

fn order() {
  case exchange("stored") {
    "shared" -> SharedOrder
    "per_source" -> PerSourceOrder
    _ -> panic
  }
}

fn speaker(_, session, person) {
  let name = exchange("speaker")
  Ok(Speaker(person, session, order(), binding(name), definition()))
}

fn receipt(_, key, _) {
  case exchange("receipt") {
    "new" -> Ok(None)
    "repeat" -> Ok(Some(Acceptance(key, "lee", initial("next", order()))))
    _ -> panic
  }
}

fn accept(_, submission: Submission(Nil, String, String)) {
  let name = submission.command.input
  let assert Some(InputSource("http", id)) = submission.source
  let assert True = id == name
  let assert True = submission.command.agent == binding(name)
  let assert "accepted" = exchange("accept " <> name)
  let run = initial(name, order())
  let expected = case name {
    "first" -> NewSession(run.order)
    _ -> ActiveSession(run.session_id, run.order)
  }
  let assert True = expected == submission.target
  Ok(run)
}

fn initial(name, ordering) {
  let id = case name {
    "first" -> namespace_dns
    _ -> namespace_oid
  }
  Run(
    RunId(id),
    RunVersion(nil),
    Automatic,
    SessionId(namespace_url),
    ordering,
    Pin(get_agent_ref(binding(name)), DefinitionVersion("one")),
    "red",
    Running,
    None,
    Assessment(NotAssessed, [], []),
    [],
    RunAudience(ReaderId("red", "lee"), []),
  )
}

fn observe(_, first: Run, choice, _) {
  let request = case choice {
    OnPauseOrFinish -> "pause"
    OnFinish -> "finish"
  }
  let status = status_for(owner_reply(request, exchange("location")))
  Ok(Run(..first, version: RunVersion(namespace_x500), status:))
}

fn owner_reply(request, location) {
  case location {
    "local" -> transition(request)
    "remote" -> exchange("forward " <> request)
    _ -> panic
  }
}

fn status_for(state) {
  case state {
    "waiting" -> Waiting([ProviderTurn])
    "completed" -> Finished(Completed(TextOutput("private")))
    _ -> panic
  }
}

fn transition(request) {
  let assert "committed" = exchange(request)
  result_for(request)
}

fn result_for(request) {
  case request {
    "pause" -> "waiting"
    "finish" -> "completed"
    _ -> panic
  }
}

@external(erlang, "http_owner_bridge", "exchange")
fn exchange(request: String) -> String
