import dream_agent_http/webhook.{type KeyError, key_error_to_dream_error}
import dream_errors.{type Error}

pub fn classify(error: KeyError) -> Error(KeyError) {
  key_error_to_dream_error(error)
}
