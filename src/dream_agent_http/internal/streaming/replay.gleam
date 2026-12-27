//// The listener wakes a reader. Only the durable reader supplies events.
//// Keep the writer's event position even across gaps and removed bodies.

import dream_access.{type Principal}
import dream_agent/event.{type Entry, type FeedId, type Update, Cursor, FeedId}
import dream_agent_http/internal/streaming/events.{entry_to_json}
import dream_agent_http/routes.{type Refusal, InvalidInput}
import dream_uuid.{from_string, to_string}
import gleam/int.{parse, to_string as decimal}
import gleam/json.{to_string as encode}
import gleam/option.{type Option, None, Some}
import gleam/result.{replace_error, try}
import gleam/string.{split_once}

/// Bind the authenticated principal and authorized feed before reading history.
pub opaque type Reader {
  Reader(person: Principal, feed: FeedId, after: Option(Int))
}

/// A frame is ready only after the final delivery check.
pub type Frame {
  Frame(id: String, data: String, next: Reader)
}

/// The harness reads the next currently visible committed update in order.
/// Recheck authorization immediately before writing even for buffered history.
pub type History {
  History(
    read: fn(Principal, FeedId, Option(Int)) ->
      Result(Option(Entry(Update)), Refusal),
    check: fn(Principal, Entry(Update)) -> Result(Nil, Refusal),
  )
}

/// Reject foreign or malformed cursors before starting a listener.
pub fn create_reader(
  person: Principal,
  feed: FeedId,
  last: Option(String),
) -> Result(Reader, Refusal) {
  case last {
    None -> Ok(Reader(person, feed, None))
    Some(text) -> resume(person, feed, text)
  }
}

/// Start with a fresh read on every wake, including the initial wake.
pub fn load_frame(
  reader: Reader,
  history: History,
) -> Result(Option(Frame), Refusal) {
  use found <- try(history.read(reader.person, reader.feed, reader.after))
  case found {
    None -> Ok(None)
    Some(entry) -> prepare_frame(reader, history, entry)
  }
}

/// Keep both pull and streaming readers on the authorized feed.
pub fn validate_feed(expected, actual) {
  case expected == actual {
    True -> Ok(Nil)
    False -> Error(InvalidInput)
  }
}

/// A resumed reader may cross gaps but cannot go backwards.
pub fn validate_position(previous, position) {
  case previous {
    Some(last) if position <= last -> Error(InvalidInput)
    _ -> Ok(Nil)
  }
}

fn resume(person, feed, text) {
  use #(name, position) <- try(
    split_once(text, ":") |> replace_error(InvalidInput),
  )
  use id <- try(from_string(name) |> replace_error(InvalidInput))
  use number <- try(parse(position) |> replace_error(InvalidInput))
  use Nil <- try(validate_feed(feed, FeedId(id)))
  Ok(Reader(person, feed, Some(number)))
}

fn prepare_frame(reader: Reader, history: History, entry: Entry(Update)) {
  let Cursor(feed, position) = entry.cursor
  use Nil <- try(validate_feed(reader.feed, feed))
  use Nil <- try(validate_position(reader.after, position))
  use Nil <- try(history.check(reader.person, entry))
  let FeedId(id) = feed
  let key = to_string(id) <> ":" <> decimal(position)
  let next = Reader(..reader, after: Some(position))
  Ok(Some(Frame(key, encode(entry_to_json(entry)), next)))
}
