//// Organization schedule overrides for authenticated Dream routers.

import dream/http/request.{
  type Request, Delete, Put, get_body_as_string, get_string_param,
}
import dream/http/response.{create_json_response}
import dream/http/status.{internal_server_error, ok}
import dream/router.{type Router, route}
import dream_access.{type Principal}
import dream_agent/authorization.{AccessDenied, Applied, ReviewRequired}
import dream_agent/runtime.{
  type ScheduleWriter, delete_schedule_time, save_schedule,
}
import dream_agent/schedule.{
  type ScheduleDraft, daily_at, every, get_timing_name, validate_schedule,
}
import dream_agent_http/routes.{
  type Access, type Refusal, Hidden, InvalidInput, Missing,
  create_error_response, get_principal,
}
import dream_json/json_decoders.{optional_field_decoder}
import gleam/dynamic/decode.{type Decoder, failure, field, int, string, success}
import gleam/json.{parse}
import gleam/option.{None, Some}
import gleam/result.{replace_error, try}
import gleam/time/duration.{type Duration, add, nanoseconds, seconds}

/// A time replacement. Only the authenticated principal supplies the organization.
pub type ScheduleTime {
  /// Hour and minute in UTC.
  DailyUtc(hour: Int, minute: Int)
  /// An exact duration checked by Dream Agent before authorization.
  Interval(period: Duration)
}

/// Bind these services to the request transaction. Resolve only exposed schedules.
pub type ScheduleCommands(services, message, transaction) {
  /// Supply the standard decoder or a harness decoder for the time alone.
  ScheduleCommands(
    decoder: Decoder(ScheduleTime),
    resolve: fn(Principal, String) ->
      Result(ScheduleDraft(services, message), Refusal),
    writer: ScheduleWriter(services, transaction),
  )
}

/// Decode the daily_utc or interval shape. The route checks the cadence
/// against the registered schedule before submitting a change.
///
/// ### Mount schedule commands <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/schedule_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/routes.{type Access}
/// import dream_agent_http/schedules.{
///   type ScheduleCommands, type ScheduleTime, add_schedule_routes,
///   schedule_time_decoder,
/// }
/// import gleam/dynamic/decode.{type Decoder}
///
/// pub fn endpoints() -> Router(
///   Access,
///   ScheduleCommands(services, message, transaction),
/// ) {
///   router() |> add_schedule_routes()
/// }
///
/// pub fn standard_time() -> Decoder(ScheduleTime) {
///   schedule_time_decoder()
/// }
/// ```
pub fn schedule_time_decoder() -> Decoder(ScheduleTime) {
  use kind <- field("kind", string)
  use hour <- optional_field_decoder("hour", int)
  use minute <- optional_field_decoder("minute", int)
  use whole <- optional_field_decoder("seconds", int)
  use fraction <- optional_field_decoder("nanoseconds", int)
  decode_time(kind, hour, minute, whole, fraction)
}

/// Mount PUT and DELETE for the authenticated organization's schedule override.
/// The writer must hold current authority and registration through commit.
///
/// ### Mount schedule commands <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/schedule_routes.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream/router.{type Router, router}
/// import dream_agent_http/routes.{type Access}
/// import dream_agent_http/schedules.{
///   type ScheduleCommands, type ScheduleTime, add_schedule_routes,
///   schedule_time_decoder,
/// }
/// import gleam/dynamic/decode.{type Decoder}
///
/// pub fn endpoints() -> Router(
///   Access,
///   ScheduleCommands(services, message, transaction),
/// ) {
///   router() |> add_schedule_routes()
/// }
///
/// pub fn standard_time() -> Decoder(ScheduleTime) {
///   schedule_time_decoder()
/// }
/// ```
pub fn add_schedule_routes(
  router: Router(Access, ScheduleCommands(services, message, transaction)),
) -> Router(Access, ScheduleCommands(services, message, transaction)) {
  router
  |> route(
    method: Put,
    path: "/schedules/:name/time",
    controller: save_time,
    middleware: [],
  )
  |> route(
    method: Delete,
    path: "/schedules/:name/time",
    controller: restore_time,
    middleware: [],
  )
}

fn decode_time(kind, hour, minute, whole, fraction) {
  case kind, hour, minute, whole, fraction {
    "daily_utc", Some(hours), Some(minutes), None, None ->
      success(DailyUtc(hours, minutes))
    "interval", None, None, Some(total), Some(extra) ->
      success(Interval(add(seconds(total), nanoseconds(extra))))
    // The required decoder placeholder never escapes a failed parse.
    _, _, _, _, _ ->
      failure(DailyUtc(0, 0), expected: "daily_utc or interval schedule")
  }
}

fn save_time(request, access, commands) {
  respond(access, submit(request, get_principal(access), commands))
}

fn restore_time(request, access, commands) {
  respond(access, restore(request, get_principal(access), commands))
}

fn resolve_plan(
  request: Request,
  person,
  commands: ScheduleCommands(services, message, transaction),
) {
  use name <- try(
    get_string_param(request, "name") |> replace_error(InvalidInput),
  )
  use draft <- try(commands.resolve(person, name))
  case get_timing_name(draft) == name {
    True -> Ok(draft)
    False -> Error(Missing)
  }
}

fn submit(request, person, commands) {
  use draft <- try(resolve_plan(request, person, commands))
  use body <- try(get_body_as_string(request) |> replace_error(InvalidInput))
  use time <- try(
    parse(body, scoped_decoder(commands.decoder)) |> replace_error(InvalidInput),
  )
  let plan = apply_time(draft, time)
  use _checked <- try(validate_schedule(plan) |> replace_error(InvalidInput))
  Ok(save_schedule(plan, commands.writer, by: person))
}

fn scoped_decoder(decoder) {
  use _organization <- optional_field_decoder(
    "organization",
    failure(Nil, expected: "organization from authentication only"),
  )
  decoder
}

fn apply_time(draft, time) {
  case time {
    DailyUtc(hour, minute) -> daily_at(draft, hour: hour, minute: minute)
    Interval(period) -> every(draft, period)
  }
}

fn restore(request, person, commands) {
  use draft <- try(resolve_plan(request, person, commands))
  Ok(delete_schedule_time(draft, commands.writer, by: person))
}

fn respond(access, result) {
  case result {
    Error(refusal) -> create_error_response(access, refusal)
    Ok(Ok(Applied(Nil))) -> create_json_response(ok, "{\"applied\":true}")
    Ok(Ok(AccessDenied(_))) | Ok(Ok(ReviewRequired(_))) ->
      create_error_response(access, Hidden)
    Ok(Error(_reason)) ->
      create_json_response(
        internal_server_error,
        "{\"error\":\"schedule_change_failed\"}",
      )
  }
}
