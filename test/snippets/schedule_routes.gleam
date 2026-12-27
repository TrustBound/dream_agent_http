import dream/router.{type Router, router}
import dream_agent_http/routes.{type Access}
import dream_agent_http/schedules.{
  type ScheduleCommands, type ScheduleTime, add_schedule_routes,
  schedule_time_decoder,
}
import gleam/dynamic/decode.{type Decoder}

pub fn endpoints() -> Router(
  Access,
  ScheduleCommands(services, message, transaction),
) {
  router() |> add_schedule_routes()
}

pub fn standard_time() -> Decoder(ScheduleTime) {
  schedule_time_decoder()
}
