//// A2A discovery for the authenticated caller. Card metadata is public copy.
//// Never derive skills from tool, prompt or credential data.

import dream/http/request.{Get}
import dream/http/response.{create_json_response}
import dream/http/status.{internal_server_error, ok}
import dream/router.{type Router, route}
import dream_access.{type AgentRef, type Principal}
import dream_agent/agent.{type AgentBinding, get_agent_ref}
import dream_agent_http/routes.{
  type Access, type Refusal, Hidden, create_error_response, get_principal,
}
import gleam/json.{array, bool, object, preprocessed_array, string, to_string}
import gleam/list.{filter, map, unique}

/// A2A input or output media types in the harness's preferred order.
pub type Modes {
  /// The protocol requires a first supported media type.
  Modes(first: String, others: List(String))
}

/// Search terms approved for discovery.
pub type Tags {
  /// A2A requires at least one tag per skill.
  Tags(first: String, others: List(String))
}

/// Public metadata only. Choose a unique public identifier per skill.
pub type Skill {
  /// Do not include internal prompts, tool names or credentials.
  Skill(id: String, name: String, description: String, tags: Tags)
}

/// A binding projected to its stable reference and approved metadata.
pub opaque type Exposure {
  Exposure(reference: AgentRef, skill: Skill)
}

/// Describe the actual deployed JSON-RPC interface. Supply a public HTTPS
/// endpoint in production. Never construct this URL from request headers.
pub type Card {
  /// Advertise only capabilities that the endpoint implements.
  Card(
    name: String,
    description: String,
    version: String,
    endpoint: String,
    inputs: Modes,
    outputs: Modes,
    streaming: Bool,
    push_notifications: Bool,
  )
}

/// The harness may supply registered exposures or resolve them per request.
pub type Discovery {
  /// Check current visibility by reference. Dispatch needs its own authority.
  Discovery(
    card: Card,
    resolve: fn(Principal) -> Result(List(Exposure), Refusal),
    visible: fn(Principal, AgentRef) -> Bool,
  )
}

/// Associate a registered binding with the metadata approved for discovery.
///
/// ### Expose an authenticated A2A card <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/agent_card.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_access.{type Principal}
/// import dream_agent/agent.{type AgentBinding}
/// import dream_agent_http/discovery.{
///   type Discovery, type Exposure, Skill, Tags, add_card_route, create_exposure,
/// }
/// import dream_agent_http/routes.{
///   type Visibility, add_agent_routes, route_settings,
/// }
/// import gleam/option.{type Option}
///
/// pub fn routes(visibility: Visibility) -> Router(Option(Principal), Discovery) {
///   router()
///   |> add_agent_routes(
///     path: "/",
///     settings: route_settings(person: current_person, visibility: visibility),
///     routes: router() |> add_card_route(),
///   )
/// }
///
/// pub fn public_skill(
///   binding: AgentBinding(services, input, output),
/// ) -> Exposure {
///   create_exposure(
///     binding,
///     metadata: Skill(
///       "billing",
///       "Billing",
///       "Check invoices",
///       Tags("accounts", ["invoices"]),
///     ),
///   )
/// }
///
/// fn current_person(person: Option(Principal)) -> Option(Principal) {
///   person
/// }
/// ```
pub fn create_exposure(
  binding: AgentBinding(services, input, output),
  metadata skill: Skill,
) -> Exposure {
  Exposure(get_agent_ref(binding), skill)
}

/// Mount the A2A card under the authenticated root scope.
///
/// ### Expose an authenticated A2A card <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/agent_card.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_access.{type Principal}
/// import dream_agent/agent.{type AgentBinding}
/// import dream_agent_http/discovery.{
///   type Discovery, type Exposure, Skill, Tags, add_card_route, create_exposure,
/// }
/// import dream_agent_http/routes.{
///   type Visibility, add_agent_routes, route_settings,
/// }
/// import gleam/option.{type Option}
///
/// pub fn routes(visibility: Visibility) -> Router(Option(Principal), Discovery) {
///   router()
///   |> add_agent_routes(
///     path: "/",
///     settings: route_settings(person: current_person, visibility: visibility),
///     routes: router() |> add_card_route(),
///   )
/// }
///
/// pub fn public_skill(
///   binding: AgentBinding(services, input, output),
/// ) -> Exposure {
///   create_exposure(
///     binding,
///     metadata: Skill(
///       "billing",
///       "Billing",
///       "Check invoices",
///       Tags("accounts", ["invoices"]),
///     ),
///   )
/// }
///
/// fn current_person(person: Option(Principal)) -> Option(Principal) {
///   person
/// }
/// ```
pub fn add_card_route(
  router: Router(Access, Discovery),
) -> Router(Access, Discovery) {
  router
  |> route(
    method: Get,
    path: "/.well-known/agent-card.json",
    controller: show_card,
    middleware: [],
  )
}

fn show_card(_request, access, discovery: Discovery) {
  let person = get_principal(access)
  case discovery.resolve(person) {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(items) -> show_visible(access, discovery, items)
  }
}

fn show_visible(access, discovery: Discovery, items) {
  let skills =
    items
    |> filter(is_visible(discovery, get_principal(access), _))
    |> map(get_skill)
  case skills {
    [] -> create_error_response(access, Hidden)
    _ -> render_card(discovery.card, skills)
  }
}

fn is_visible(discovery: Discovery, person, item: Exposure) -> Bool {
  discovery.visible(person, item.reference)
}

fn get_skill(item: Exposure) -> Skill {
  item.skill
}

fn render_card(card, skills) {
  let ids = map(skills, get_id)
  case unique(ids) == ids {
    True -> create_json_response(ok, to_string(card_to_json(card, skills)))
    False ->
      create_json_response(
        internal_server_error,
        "{\"error\":\"invalid_card\"}",
      )
  }
}

fn get_id(skill: Skill) -> String {
  skill.id
}

fn card_to_json(card: Card, skills) {
  let interface =
    object([
      #("url", string(card.endpoint)),
      #("protocolBinding", string("JSONRPC")),
      #("protocolVersion", string("1.0")),
    ])
  let capabilities =
    object([
      #("streaming", bool(card.streaming)),
      #("pushNotifications", bool(card.push_notifications)),
    ])
  object([
    #("name", string(card.name)),
    #("description", string(card.description)),
    #("version", string(card.version)),
    #("supportedInterfaces", preprocessed_array([interface])),
    #("capabilities", capabilities),
    #("defaultInputModes", modes_to_json(card.inputs)),
    #("defaultOutputModes", modes_to_json(card.outputs)),
    #("skills", array(skills, skill_to_json)),
  ])
}

fn modes_to_json(modes: Modes) {
  array([modes.first, ..modes.others], string)
}

fn skill_to_json(skill: Skill) {
  object([
    #("id", string(skill.id)),
    #("name", string(skill.name)),
    #("description", string(skill.description)),
    #("tags", array([skill.tags.first, ..skill.tags.others], string)),
  ])
}
