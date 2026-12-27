# Dream Agent HTTP 1.0.0 Release Notes

**Release Date:** Unreleased

## Key Highlights

Mount selected handlers under a Dream 3 router scope and pass them the current authenticated caller.

## What's New

Resolve the principal from trusted application context. Choose Conceal for identical hidden and missing responses, or Disclose to return 403 for hidden resources. A visible but forbidden operation always returns 403. The inner controller still checks the current operation and resource.

## Testing

Run `make check` for coverage, public consumer checks and documentation.

## Upgrading

### Migration Guide

There is no previous release to migrate from.

## Documentation

[Getting started](../docs/guides/getting-started.md)

## Community

[Contributing](../CONTRIBUTING.md)
