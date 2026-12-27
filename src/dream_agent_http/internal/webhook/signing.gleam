//// Standard Webhooks v1 signs the original bytes. Keep the decoded key
//// local to this operation, separate from attempts and delivery history.

import gleam/bit_array.{base64_encode}
import gleam/crypto.{Sha256, hmac, secure_compare}
import gleam/string.{split}

/// Use the event ID across attempts and a fresh timestamp for each send.
pub fn create_signature(
  id: String,
  timestamp: String,
  body: BitArray,
  key: BitArray,
) -> String {
  let data = <<id:utf8, ".":utf8, timestamp:utf8, ".":utf8, body:bits>>
  let digest = hmac(data, Sha256, key)
  "v1," <> base64_encode(digest, True)
}

/// A sender rotating a key may include several space-separated signatures.
pub fn has_signature(header: String, expected: String) -> Bool {
  match_signature(split(header, " "), <<expected:utf8>>)
}

fn match_signature(values, expected) {
  case values {
    [] -> False
    [first, ..rest] ->
      secure_compare(<<first:utf8>>, expected)
      || match_signature(rest, expected)
  }
}
