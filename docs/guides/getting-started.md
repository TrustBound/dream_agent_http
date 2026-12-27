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

## Verify the mounted surface

Both local and hosted checks run `make check`. The direct registration
inventory checks the companion's route declarations. The router fixture
mounts the same handlers under `/agents`, verifies each allowed method and
requires a missing principal to receive 401. It also probes internal paths.
The application remains responsible for any additional routes it mounts.

| Method and relative path | Required check after authentication |
| --- | --- |
| POST /runs | Exposed binding and current start permission |
| GET /runs/:run_id | Snapshot visibility and allowed requirements |
| POST /runs/:run_id/messages | Access to the original session and follow-up authority |
| POST /runs/:run_id/cancel | Current cancellation authority |
| GET /runs/:run_id/steps | Separate journal and content grants on every page |

The public interface check first verifies the real export. It then inserts
a hidden return type in a temporary copy and requires the checker to name
that exact failure. The published API and generated export stay unchanged.

The run fixture uses Dream Access and the core managed authorization store.
Its trusted callbacks load current roles independently of session claims,
record the verdict and check the operation before returning a result.
A start requires `Start` for the resolved agent. The fixture checks
`ReadConversation` on the session for a snapshot and checks both permissions
for a follow-up. Cancellation requires `CancelRun` for the path's run.
A journal page requires both `ReadRuns` for the agent and `ReadConversation`
for the session. An operator role or a snapshot grant alone cannot open it.
These grants are examples supplied by the fixture. Applications supply current
rules and enforce their own source and audience checks in the transaction.
