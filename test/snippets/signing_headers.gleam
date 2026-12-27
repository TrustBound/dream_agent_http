import dream_agent/event.{type EventId}
import dream_agent_http/webhook.{type Signature, type SigningKey, create_headers}
import gleam/time/timestamp.{type Timestamp}

pub fn sign(
  event: EventId,
  time: Timestamp,
  bytes: BitArray,
  key: SigningKey,
) -> Signature {
  create_headers(event, time, bytes, key)
}
