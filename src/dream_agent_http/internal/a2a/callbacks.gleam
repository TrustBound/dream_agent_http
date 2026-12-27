//// Keep incoming secrets separate from the task-scoped public response.

import dream_agent/identity.{RunId}
import dream_agent_http/internal/a2a/operations.{load_authorized_task}
import dream_agent_http/internal/a2a/output.{get_fault}
import dream_agent_http/internal/a2a/pages.{page_decoder}
import dream_agent_http/internal/a2a/parameters.{decode}
import dream_agent_http/internal/a2a/reply.{
  Internal, InvalidParameters, TaskMissing, UnsupportedPush,
}
import dream_agent_http/peer.{
  type Peer, type Push, type Registration, Authentication, Proposed,
}
import dream_json/json_decoders.{optional_field_decoder}
import dream_uuid.{from_string, to_string}
import gleam/dynamic/decode.{field, string, success}
import gleam/json.{object, preprocessed_array, string as text}
import gleam/list.{length, try_map}
import gleam/option.{None, Some}
import gleam/result.{map_error, replace_error, try}

pub type Operation {
  Create
  Read
  Delete
  List
}

/// Recheck read access before any configuration-specific operation.
pub fn handle_push(operation, params, person, peer: Peer) {
  use push <- try(require_push(peer.push))
  use raw <- try(decode(params, task_decoder()))
  use id <- try(from_string(raw) |> replace_error(InvalidParameters))
  use task <- try(load_authorized_task(RunId(id), person, peer.tasks))
  apply_operation(operation, params, person, task.id, push)
}

fn task_decoder() {
  use task <- field("taskId", string)
  success(task)
}

fn require_push(candidate) {
  case candidate {
    None -> Error(UnsupportedPush)
    Some(push) -> Ok(push)
  }
}

fn apply_operation(operation, params, person, task, push) {
  case operation {
    Create -> save_registration(params, person, task, push)
    Read -> load_registration(params, person, task, push)
    Delete -> delete_registration(params, person, task, push)
    List -> load_registrations(params, person, task, push)
  }
}

fn save_registration(params, person, task, push: Push) {
  use request <- try(decode(params, proposal_decoder(task)))
  use stored <- try(push.save(person, request) |> map_error(get_fault))
  validate_registration(stored, task, request.id)
}

fn proposal_decoder(task) {
  use id <- optional_field_decoder("id", string)
  use url <- field("url", string)
  use token <- optional_field_decoder("token", string)
  use authentication <- optional_field_decoder(
    "authentication",
    credentials_decoder(),
  )
  success(Proposed(task, id, url, token, authentication))
}

fn credentials_decoder() {
  use scheme <- field("scheme", string)
  use credentials <- optional_field_decoder("credentials", string)
  success(Authentication(scheme, credentials))
}

fn id_decoder() {
  use id <- field("id", string)
  success(id)
}

fn load_registration(params, person, task, push: Push) {
  use id <- try(decode(params, id_decoder()))
  use stored <- try(push.read(person, task, id) |> map_error(get_fault))
  validate_registration(stored, task, Some(id))
}

fn delete_registration(params, person, task, push: Push) {
  use id <- try(decode(params, id_decoder()))
  use stored <- try(push.read(person, task, id) |> map_error(get_fault))
  use _ <- try(validate_registration(stored, task, Some(id)))
  use Nil <- try(push.remove(person, task, id) |> map_error(get_fault))
  Ok(object([]))
}

fn validate_registration(record: Registration, task, expected) {
  case record.task == task, expected {
    False, _ -> Error(TaskMissing)
    _, Some(id) if record.id != id -> Error(TaskMissing)
    _, _ -> Ok(registration_to_json(record))
  }
}

fn registration_to_json(record: Registration) {
  let RunId(task) = record.task
  object([
    #("taskId", text(to_string(task))),
    #("id", text(record.id)),
    #("url", text(record.url)),
  ])
}

fn load_registrations(params, person, task, push: Push) {
  use #(requested, token) <- try(decode(params, page_decoder()))
  use Nil <- try(validate_request(requested))
  use size <- try(push.size(person, task, requested) |> map_error(get_fault))
  use Nil <- try(validate_size(requested, size))
  use page <- try(push.list(person, task, size, token) |> map_error(get_fault))
  use Nil <- try(validate_count(page.items, size))
  use items <- try(try_map(page.items, validate_registration(_, task, None)))
  Ok(object([#("configs", preprocessed_array(items)), ..get_token(page.next)]))
}

fn validate_request(requested) {
  case requested {
    Some(maximum) if maximum <= 0 || maximum > 2_147_483_647 ->
      Error(InvalidParameters)
    _ -> Ok(Nil)
  }
}

fn validate_size(requested, size) {
  case requested {
    _ if size <= 0 -> Error(Internal)
    Some(maximum) if size > maximum -> Error(Internal)
    _ -> Ok(Nil)
  }
}

fn validate_count(items, size) {
  case length(items) > size {
    True -> Error(Internal)
    False -> Ok(Nil)
  }
}

fn get_token(next) {
  case next {
    Some(token) -> [#("nextPageToken", text(token))]
    None -> []
  }
}
