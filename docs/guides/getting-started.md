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

## Run commands

Mount `runs.add_run_routes` inside the authenticated scope. Supply
`Commands` from trusted services. Use the application's schema in
`prepare` and resolve the caller's permitted binding before constructing
a typed request. Require an explicit return choice. The controls callback
selects server limits and budget independently of the client body. Keep
inherited core budgets in force and never derive server controls from
client fields.

Forward the checked request to the core session store with the authenticated
principal. Recheck authority at submission. When continuing, resolve the
path's run to its authorized session and preserve the session order.
Return the committed snapshot. The response shows execution separately
from goal and requirement findings. Filter requirements for the current
audience before returning a snapshot. Private output, reasons, wait details
and evidence references stay outside that representation.

The journal requires its own page policy and a separate read grant. Validate
page size and continuation against the caller and run. A policy may select a
size directly or validate a client request. No implicit size is supplied.
Check the current reader and source permissions on every page. Return only
checked content or a removal marker, and keep journal continuation separate
from the public feed cursor.
