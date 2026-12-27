# Getting started with Dream Agent HTTP

[Usage](#usage)

<a id="usage"></a>

## Usage

Resolve the principal from trusted application context. Choose Conceal for identical hidden and missing responses, or Disclose to return 403 for hidden resources. A visible but forbidden operation always returns 403. The inner controller still checks the current operation and resource.

### Mount authenticated routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/mount.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>

```gleam
import dream/router.{type Router, router}
import dream_access.{type Principal}
import dream_agent_http/routes.{
  type Access, type Visibility, add_agent_routes, route_settings,
}
import gleam/option.{type Option}

pub fn mount(
  inner: Router(Access, services),
  visibility: Visibility,
) -> Router(Option(Principal), services) {
  router()
  |> add_agent_routes(
    path: "/agents",
    settings: route_settings(person: current_person, visibility: visibility),
    routes: inner,
  )
}

fn current_person(person: Option(Principal)) -> Option(Principal) {
  person
}
```
