//// Reconcile an outbound event ID against the caller's current feed.
//// An event ID is a position lookup key and conveys no authority.

import dream/http/request.{type Request, Get, get_query_param}
import dream/http/response.{create_json_response}
import dream/http/status.{ok}
import dream/router.{type Router, route}
import dream_access.{type Principal}
import dream_agent/event.{
  type Cursor, type Entry, type EventId, type FeedId, type Update, EventId,
}
import dream_agent_http/internal/streaming/events.{entry_to_json}
import dream_agent_http/internal/streaming/replay.{
  validate_feed, validate_position,
}
import dream_agent_http/routes.{
  type Access, type Refusal, InvalidInput, create_error_response, get_principal,
}
import dream_uuid.{from_string}
import gleam/json.{array, object, to_string}
import gleam/option.{Some}
import gleam/result.{map, replace_error, try}

/// Resolve the current organization and feed independently of the supplied
/// event ID. Resolve positions from durable metadata even after body removal.
/// Select only currently permitted public entries after the given cursor,
/// omitting removed payloads. Recheck every entry against its current sources.
pub type Feed {
  /// Scope each operation to the authenticated reader.
  Feed(
    open: fn(Principal) -> Result(FeedId, Refusal),
    locate: fn(Principal, FeedId, EventId) -> Result(Cursor, Refusal),
    read: fn(Principal, Cursor) -> Result(List(Entry(Update)), Refusal),
    check: fn(Principal, Entry(Update)) -> Result(Nil, Refusal),
  )
}

/// Mount GET /events?after=event_id in the authenticated scope.
///
/// ### Mount reconciliation <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/reconciliation_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/reconciliation.{type Feed, add_reconciliation_route}
/// import dream_agent_http/routes.{type Access}
///
/// pub fn endpoints() -> Router(Access, Feed) {
///   router() |> add_reconciliation_route()
/// }
/// ```
pub fn add_reconciliation_route(
  router: Router(Access, Feed),
) -> Router(Access, Feed) {
  router
  |> route(method: Get, path: "/events", controller: reconcile, middleware: [])
}

fn reconcile(request, access, feed) {
  case load_events(request, get_principal(access), feed) {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(entries) ->
      create_json_response(
        ok,
        to_string(
          object([#("events", array(from: entries, of: entry_to_json))]),
        ),
      )
  }
}

fn load_events(request: Request, person, feed: Feed) {
  use id <- try(parse_event(request.query))
  use scope <- try(feed.open(person))
  use cursor <- try(feed.locate(person, scope, id))
  use Nil <- try(validate_feed(scope, cursor.feed))
  use entries <- try(feed.read(person, cursor))
  use Nil <- try(validate_entries(entries, person, feed, cursor, id))
  Ok(entries)
}

fn parse_event(query) {
  case get_query_param(query, "after") {
    Some(value) ->
      from_string(value) |> map(EventId) |> replace_error(InvalidInput)
    _ -> Error(InvalidInput)
  }
}

fn validate_entries(entries, person, feed: Feed, cursor: Cursor, anchor) {
  case entries {
    [] -> Ok(Nil)
    [entry, ..rest] -> validate_next(entry, rest, person, feed, cursor, anchor)
  }
}

fn validate_next(
  entry: Entry(Update),
  rest,
  person,
  feed: Feed,
  cursor: Cursor,
  anchor,
) {
  use Nil <- try(validate_feed(cursor.feed, entry.cursor.feed))
  use Nil <- try(validate_position(Some(cursor.position), entry.cursor.position))
  use Nil <- try(validate_identity(anchor, entry.id))
  use Nil <- try(feed.check(person, entry))
  validate_entries(rest, person, feed, entry.cursor, anchor)
}

fn validate_identity(anchor, id) {
  case anchor == id {
    True -> Error(InvalidInput)
    False -> Ok(Nil)
  }
}
