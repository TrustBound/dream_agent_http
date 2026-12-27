import dream_agent_http/webhook.{
  type Signature, type SigningKey, is_signature_valid,
}
import gleam/time/timestamp.{type Timestamp}

pub fn verify(
  headers: Signature,
  body: BitArray,
  key: SigningKey,
  accept: fn(String, Timestamp) -> Bool,
) -> Bool {
  is_signature_valid(headers, body:, key:, accept:)
}
