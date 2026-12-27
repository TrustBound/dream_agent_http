import dream_agent_http/delivery.{type Failure, failure_to_dream_error}
import dream_errors.{type Error}

pub fn classify(failure: Failure) -> Error(Failure) {
  failure_to_dream_error(failure)
}
