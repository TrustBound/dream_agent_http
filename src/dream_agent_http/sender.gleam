//// Map a committed webhook attempt to a single signed Dream HTTP request.
//// Resolve the current endpoint and key afresh for each attempt.

import dream_agent_http/delivery.{
  type Attempt, type Dispatch, type Failure, type Outcome, type Schedule,
  Delivered, Dispatch, EndpointUnavailable, Rejected, Unconfirmed,
}
import dream_agent_http/webhook.{type SigningKey, create_headers}
import dream_http_client/client.{
  type ClientRequest, type Header, type HttpResponse, type SendError, Header,
  RequestError, ResponseError, get_connect_timeout, get_headers, get_recorder,
  get_timeout, headers, method, post, set_auto_redirect, set_body_bits,
}
import gleam/bit_array.{from_string}
import gleam/list.{filter}
import gleam/option.{None, Some}
import gleam/result.{try}
import gleam/string.{lowercase}
import gleam/time/timestamp.{type Timestamp}

/// Resolve from the current trusted registration. Credentials and transport
/// settings belong to the harness. Do not persist this value in a receipt.
pub type Destination {
  /// Pass a destination-bound request and the time of this attempt.
  Destination(request: ClientRequest, key: SigningKey, at: Timestamp)
}

/// Supply Dream HTTP Client's send function or a deterministic transport
/// using the same typed request and response. Never log the signed request.
pub type Sender {
  /// Keep credentials outside the durable store.
  Sender(
    resolve: fn(Attempt) -> Result(Destination, Failure),
    transmit: fn(ClientRequest) -> Result(HttpResponse, SendError),
    retry: fn(Attempt, Outcome) -> Schedule,
  )
}

/// Bind the transport to the durable delivery driver. The request must
/// specify request and connect timeouts. Do not attach a recorder to a
/// signed request. The sender sets POST and disables automatic redirects.
///
/// ### Bind Dream HTTP Client to the sender <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/webhook_sender.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>
///
/// ```gleam
/// import dream_agent_http/delivery.{
///   type Attempt, type Dispatch, type Failure, type Outcome, type Schedule,
/// }
/// import dream_agent_http/sender.{type Destination, Sender, create_dispatch}
/// import dream_http_client/client.{send}
///
/// pub fn bind(
///   resolve: fn(Attempt) -> Result(Destination, Failure),
///   retry: fn(Attempt, Outcome) -> Schedule,
/// ) -> Dispatch {
///   create_dispatch(Sender(resolve, send, retry))
/// }
/// ```
pub fn create_dispatch(sender: Sender) -> Dispatch {
  Dispatch(fn(attempt, data) { deliver(sender, attempt, data) }, sender.retry)
}

fn deliver(sender: Sender, attempt: Attempt, data) {
  use target <- try(sender.resolve(attempt))
  use Nil <- try(validate_request(target.request))
  let request = create_request(target, attempt, from_string(data))
  Ok(classify(sender.transmit(request)))
}

fn validate_request(request) {
  case get_recorder(request) {
    None ->
      validate_timeouts(get_timeout(request), get_connect_timeout(request))
    Some(_) -> Error(EndpointUnavailable)
  }
}

fn validate_timeouts(request, connect) {
  case request, connect {
    Some(wait), Some(setup) if wait > 0 && setup > 0 -> Ok(Nil)
    _, _ -> Error(EndpointUnavailable)
  }
}

fn create_request(target: Destination, attempt: Attempt, bytes) {
  let signature = create_headers(attempt.event, target.at, bytes, target.key)
  let retained = filter(get_headers(target.request), retain)
  target.request
  |> method(post)
  |> set_auto_redirect(False)
  |> set_body_bits(bytes)
  |> headers([
    Header("content-type", "application/json"),
    Header("webhook-id", signature.id),
    Header("webhook-timestamp", signature.timestamp),
    Header("webhook-signature", signature.value),
    ..retained
  ])
}

fn retain(header: Header) {
  case lowercase(header.name) {
    "content-type"
    | "content-length"
    | "transfer-encoding"
    | "webhook-id"
    | "webhook-signature"
    | "webhook-timestamp" -> False
    _ -> True
  }
}

fn classify(result) {
  case result {
    Ok(response) -> classify_response(response)
    Error(ResponseError(response)) -> Rejected(response.status)
    Error(RequestError(_failure)) -> Unconfirmed
  }
}

fn classify_response(response: HttpResponse) {
  case response.status {
    status if status >= 200 && status < 300 -> Delivered(status)
    _ -> Rejected(response.status)
  }
}
