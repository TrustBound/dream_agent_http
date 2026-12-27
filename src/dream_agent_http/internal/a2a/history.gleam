//// Interpret numeric protocol sentinels only at the request boundary.

import dream_agent_http/internal/a2a/reply.{
  type Fault, Internal, InvalidParameters,
}
import dream_agent_http/task.{type History, NoClientLimit, NoHistory, Recent}
import gleam/list.{length}
import gleam/option.{type Option, None, Some}

/// Decode omitted, zero and positive lengths independently.
pub fn get_history(count: Option(Int)) -> Result(History, Fault) {
  case count {
    None -> Ok(NoClientLimit)
    Some(0) -> Ok(NoHistory)
    Some(n) if n > 0 -> Ok(Recent(n))
    Some(_) -> Error(InvalidParameters)
  }
}

/// Reject a broken adapter response without silently truncating it.
pub fn validate_history(rows: List(a), count: Int) -> Result(List(a), Fault) {
  case length(rows) <= count {
    True -> Ok(rows)
    False -> Error(Internal)
  }
}
