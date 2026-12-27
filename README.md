# Dream Agent HTTP

## What is Dream Agent HTTP?

Mount selected handlers under a Dream 3 router scope and pass them the current authenticated caller.

## Features

Resolve the principal from trusted application context. Choose Conceal for identical hidden and missing responses, or Disclose to return 403 for hidden resources. A visible but forbidden operation always returns 403. The inner controller still checks the current operation and resource.

Mount run, journal, decision, schedule, topic and authority handlers as needed.
Use the public feed for pull and server-sent events. A signed notification
identifies an event that the receiver can reconcile under current access.
The A2A peer route adds optional task subscriptions and push configuration
to the basic task methods. The application supplies storage, identity and
destination policy.

## A Quick Example

### Mount authenticated routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/mount.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a> <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/docs/guides/getting-started.md#usage"><img align="right" alt="Guide: Getting started with Dream Agent HTTP" title="Guide: Getting started with Dream Agent HTTP" src="https://img.shields.io/badge/%F0%9F%93%96_read-guide-blue.svg?style=flat-square"></a>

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

## Installation

This package is under development. Use the integration branch locally and run `gleam deps download` from its root. No Hex release is available yet.

## Guides

[Getting started](docs/guides/getting-started.md)

## Requirements

The Erlang target. CI checks Gleam 1.19.2 and Erlang/OTP 28.
For the full package check, install PostgreSQL server tools and run
`make check`. The session ownership fixture
starts disposable local clusters.

## About Dream

Part of the [Dream](https://github.com/TrustBound/dream) family of packages for Gleam.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
