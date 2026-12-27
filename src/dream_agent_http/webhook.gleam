//// Standard Webhooks v1. Resolve secrets at the destination boundary.
//// Never log keys, signed headers, request bodies or response bodies.

import dream_agent/event.{type EventId, EventId}
import dream_agent_http/internal/webhook/signing.{
  create_signature, has_signature,
}
import dream_errors.{type Error, Invalid}
import dream_uuid.{to_string}
import gleam/bit_array.{base64_decode, byte_size}
import gleam/int.{parse, to_string as decimal}
import gleam/result.{replace_error, try}
import gleam/time/timestamp.{
  type Timestamp, from_unix_seconds, to_unix_seconds_and_nanoseconds,
}

/// A decoded Standard Webhooks secret. Keep this out of persisted records.
pub opaque type SigningKey {
  SigningKey(bytes: BitArray)
}

/// The error never includes the original value.
pub type KeyError {
  /// A serialized key must use the whsec_ prefix and Base64.
  InvalidEncoding
  /// The Standard Webhooks HMAC key must contain 24 to 64 bytes.
  InvalidLength
}

/// Signed request headers. Preserve the exact body bytes during transport.
pub type Signature {
  /// Standard Webhooks ID, timestamp and versioned signature.
  Signature(id: String, timestamp: String, value: String)
}

/// Decode a secret supplied by the harness's key manager.
/// Use a cryptographically random key. Length validation cannot verify entropy.
///
/// ### Read a key from a trusted secret source <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/signing_key.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/webhook.{
///   type KeyError, type SigningKey, create_signing_key,
/// }
///
/// pub fn decode(secret: String) -> Result(SigningKey, KeyError) {
///   create_signing_key(secret)
/// }
/// ```
pub fn create_signing_key(encoded: String) -> Result(SigningKey, KeyError) {
  case encoded {
    "whsec_" <> data -> parse_key(data)
    _ -> Error(InvalidEncoding)
  }
}

/// Sign the event ID, attempt time and original body. A retry preserves
/// the ID and uses the current attempt time.
///
/// ### Sign the original payload <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/signing_headers.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent/event.{type EventId}
/// import dream_agent_http/webhook.{type Signature, type SigningKey, create_headers}
/// import gleam/time/timestamp.{type Timestamp}
///
/// pub fn sign(
///   event: EventId,
///   time: Timestamp,
///   bytes: BitArray,
///   key: SigningKey,
/// ) -> Signature {
///   create_headers(event, time, bytes, key)
/// }
/// ```
pub fn create_headers(
  id: EventId,
  at: Timestamp,
  body: BitArray,
  key: SigningKey,
) -> Signature {
  let EventId(event) = id
  let name = to_string(event)
  let #(seconds, _) = to_unix_seconds_and_nanoseconds(at)
  let time = decimal(seconds)
  Signature(name, time, create_signature(name, time, body, key.bytes))
}

/// Verify the original HTTP bytes before decoding. The harness checks the
/// signed time and event ID against its own clock and durable replay policy.
/// Only invoke that policy after a matching signature.
///
/// ### Verify before decoding the body <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/signature_check.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/webhook.{
///   type Signature, type SigningKey, is_signature_valid,
/// }
/// import gleam/time/timestamp.{type Timestamp}
///
/// pub fn verify(
///   headers: Signature,
///   body: BitArray,
///   key: SigningKey,
///   accept: fn(String, Timestamp) -> Bool,
/// ) -> Bool {
///   is_signature_valid(headers, body:, key:, accept:)
/// }
/// ```
pub fn is_signature_valid(
  headers: Signature,
  body body: BitArray,
  key key: SigningKey,
  accept accept: fn(String, Timestamp) -> Bool,
) -> Bool {
  let expected =
    create_signature(headers.id, headers.timestamp, body, key.bytes)
  case has_signature(headers.value, expected) {
    False -> False
    True -> validate_time(headers, accept)
  }
}

/// Preserve the typed failure without including any key material.
///
/// ### Report an invalid key safely <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/signing_error.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/webhook.{type KeyError, key_error_to_dream_error}
/// import dream_errors.{type Error}
///
/// pub fn classify(error: KeyError) -> Error(KeyError) {
///   key_error_to_dream_error(error)
/// }
/// ```
pub fn key_error_to_dream_error(error: KeyError) -> Error(KeyError) {
  Invalid("Invalid webhook signing key", error)
}

fn validate_time(headers: Signature, accept) {
  case parse(headers.timestamp) {
    Error(Nil) -> False
    Ok(seconds) -> accept(headers.id, from_unix_seconds(seconds))
  }
}

fn parse_key(data) {
  use bytes <- try(base64_decode(data) |> replace_error(InvalidEncoding))
  validate_key(bytes)
}

fn validate_key(bytes) {
  case byte_size(bytes) {
    count if count >= 24 && count <= 64 -> Ok(SigningKey(bytes))
    _ -> Error(InvalidLength)
  }
}
