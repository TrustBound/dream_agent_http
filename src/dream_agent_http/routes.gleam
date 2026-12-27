//// Mount a harness-selected Dream router under an authenticated scope.
//// Resolve the principal from trusted context after application middleware.
//// Exposure never grants permission to act on the resolved resource.

import dream/http/request.{type Request}
import dream/http/response.{type Response, create_json_response}
import dream/http/status.{
  conflict, forbidden, not_found, unauthorized, unprocessable_content,
}
import dream/router.{type Router, scope}
import dream_access.{type Principal}
import gleam/option.{type Option, None, Some}

/// Choose explicitly whether to reveal that a hidden resource exists.
pub type Visibility {
  /// Return the same response as for an absent resource.
  Conceal
  /// Reveal existence to the authenticated caller.
  Disclose
}

/// Client-safe categories. Keep provider, database and diagnostic text private.
pub type Refusal {
  /// The caller may see the resource but cannot perform this operation.
  Forbidden
  /// The authenticated caller cannot see this resource.
  Hidden
  /// The requested resource does not exist.
  Missing
  /// The decision already has a terminal answer.
  Closed
  /// The request does not match the operation schema.
  InvalidInput
}

/// The principal resolved for this request and the harness visibility policy.
pub opaque type Access {
  Access(person: Principal, visibility: Visibility)
}

/// Keep the application's principal lookup and visibility policy together.
pub opaque type Settings(context) {
  Settings(person: fn(context) -> Option(Principal), visibility: Visibility)
}

/// Bind the current principal lookup without storing a caller identity.
///
/// ### Mount authenticated routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/mount.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_access.{type Principal}
/// import dream_agent_http/routes.{
///   type Access, type Visibility, add_agent_routes, route_settings,
/// }
/// import gleam/option.{type Option}
///
/// pub fn mount(
///   inner: Router(Access, services),
///   visibility: Visibility,
/// ) -> Router(Option(Principal), services) {
///   router()
///   |> add_agent_routes(
///     path: "/agents",
///     settings: route_settings(person: current_person, visibility: visibility),
///     routes: inner,
///   )
/// }
///
/// fn current_person(person: Option(Principal)) -> Option(Principal) {
///   person
/// }
/// ```
pub fn route_settings(
  person person: fn(context) -> Option(Principal),
  visibility visibility: Visibility,
) -> Settings(context) {
  Settings(person, visibility)
}

/// Read the current caller for the operation's independent authority check.
///
/// ### Read the authenticated caller <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/caller.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/routes.{type Access, get_principal}
///
/// pub fn caller(access: Access) -> String {
///   get_principal(access).id
/// }
/// ```
pub fn get_principal(access: Access) -> Principal {
  access.person
}

/// Map a refusal without revealing private explanations.
///
/// ### Refuse a hidden resource <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/refuse.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/http/response.{type Response}
/// import dream_agent_http/routes.{type Access, Hidden, create_error_response}
///
/// pub fn refuse(access: Access) -> Response {
///   create_error_response(access, Hidden)
/// }
/// ```
pub fn create_error_response(access: Access, refusal: Refusal) -> Response {
  case refusal, access.visibility {
    Missing, _ | Hidden, Conceal ->
      create_json_response(not_found, "{\"error\":\"not_found\"}")
    Forbidden, _ | Hidden, Disclose ->
      create_json_response(forbidden, "{\"error\":\"forbidden\"}")
    Closed, _ ->
      create_json_response(conflict, "{\"error\":\"decision_closed\"}")
    InvalidInput, _ ->
      create_json_response(
        unprocessable_content,
        "{\"error\":\"invalid_input\"}",
      )
  }
}

/// Mount only the selected routes. The inner controller receives authenticated
/// access and must recheck the requested operation against current policy.
///
/// ### Mount authenticated routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/mount.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_access.{type Principal}
/// import dream_agent_http/routes.{
///   type Access, type Visibility, add_agent_routes, route_settings,
/// }
/// import gleam/option.{type Option}
///
/// pub fn mount(
///   inner: Router(Access, services),
///   visibility: Visibility,
/// ) -> Router(Option(Principal), services) {
///   router()
///   |> add_agent_routes(
///     path: "/agents",
///     settings: route_settings(person: current_person, visibility: visibility),
///     routes: inner,
///   )
/// }
///
/// fn current_person(person: Option(Principal)) -> Option(Principal) {
///   person
/// }
/// ```
pub fn add_agent_routes(
  router: Router(context, services),
  path prefix: String,
  settings settings: Settings(context),
  routes routes: Router(Access, services),
) -> Router(context, services) {
  // Dream stores this callback in the router and supplies the request later.
  scope(
    router,
    path: prefix,
    with: fn(request, context, services, next) {
      enter(settings, request, context, services, next)
    },
    routes: routes,
  )
}

fn enter(
  settings: Settings(context),
  request: Request,
  context: context,
  services: services,
  next: fn(Request, Access, services) -> Response,
) -> Response {
  case settings.person(context) {
    None -> create_json_response(unauthorized, "{\"error\":\"unauthorized\"}")
    Some(person) -> next(request, Access(person, settings.visibility), services)
  }
}
