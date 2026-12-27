# Dream Agent HTTP 1.0.0 Release Notes

**Release Date:** Unreleased

## Key Highlights

Mount selected handlers under a Dream 3 router scope and pass them the current authenticated caller.

## What's New

Resolve the principal from trusted application context. Choose Conceal for identical hidden and missing responses, or Disclose to return 403 for hidden resources. A visible but forbidden operation always returns 403. The inner controller still checks the current operation and resource.

## Testing

Run `make check` for coverage, public consumer checks and documentation.

### Development evidence

The candidate uses pinned development commits, including Dream Agent
`09f96e20c268b6daac072d2abab12ed2dde6a913`. The downstream consumer builds
the local HTTP package and compares its dependency graph with the root
lock. It mounts the real peer route and checks the exact public projection,
cross-organization concealment and unauthenticated refusal. Voice stays
outside this graph.

| Check | Reproduction and scope |
| --- | --- |
| HT1 | `scripts/check-http-surface.py` checks 25 registrations and ten JSON-RPC methods. The mounted route tests exercise authentication and access. |
| HT2 | Authority and decision tests exercise current permissions, escalation and stale requests. |
| HT3 | `scripts/check-session-owners.py` compares local and separate-VM owners on one host using the installed PostgreSQL migrations. |
| HT4 | Run, journal, peer and reconciliation tests compare serialized output across interrupted streams, removed content and revoked access. |
| HT5 | Reconciliation tests verify signed bytes and the same event ID across a lost acknowledgement and a new claim. A test receiver deduplicates the effect and resumes pull and SSE across a gap. |

The test receiver uses in-memory state. Production receivers must persist
their own deduplication records and apply effects atomically. The test
does not establish exactly-once delivery by an external destination.

### Before publication

- Confirm released core and direct dependencies. Replace development pins
  using verified package ranges and refresh both manifests.
- Rerun registration, the complete package check and a clean downstream
  build against released dependencies. Review the exported interface,
  guide links and package contents.
- Keep publication, promotion and tags pending separate authorization.

## Upgrading

### Migration Guide

There is no previous release to migrate from.

## Documentation

[Getting started](../docs/guides/getting-started.md)

## Community

[Contributing](../CONTRIBUTING.md)
