//// A2A 1.0 section 3.1.4 distinguishes omitted and requested page sizes.

import dream_json/json_decoders.{optional_field_decoder}
import gleam/dynamic/decode.{type Decoder, int, string, success}
import gleam/option.{type Option, None, Some}

/// Only the application can choose a size when the client omits it.
pub opaque type Policy {
  Policy(size: Int)
}

/// Pass the continuation unchanged to an audience-scoped query.
pub type Page {
  Page(size: Int, token: Option(String))
}

/// Check at route construction, independently of the first request.
pub fn create_policy(size: Int) -> Result(Policy, Nil) {
  case size {
    n if n >= 1 && n <= 50 -> Ok(Policy(n))
    _ -> Error(Nil)
  }
}

/// Preserve omission separately from explicit zero or null.
pub fn page_decoder() -> Decoder(#(Option(Int), Option(String))) {
  use size <- optional_field_decoder("pageSize", int)
  use token <- optional_field_decoder("pageToken", string)
  success(#(size, token))
}

/// A requested size can exceed the harness setting for omitted sizes.
pub fn get_page(
  policy: Policy,
  request: #(Option(Int), Option(String)),
) -> Result(Page, Nil) {
  let #(size, token) = request
  case size {
    None -> Ok(Page(policy.size, token))
    Some(n) -> validate_size(n, token)
  }
}

fn validate_size(size, token) {
  case size {
    n if n >= 1 && n <= 100 -> Ok(Page(n, token))
    _ -> Error(Nil)
  }
}
