//// A synthetic destination inspects the signed request before returning
//// typed Dream HTTP Client responses. No external requests or real keys.

import dream_agent/action.{AttemptId}
import dream_agent/event.{Cursor, EventId, FeedId}
import dream_agent_http/delivery.{
  Attempt, Delivered, Endpoint, EndpointUnavailable, Rejected, Unconfirmed,
}
import dream_agent_http/sender.{Destination, Sender, create_dispatch}
import dream_agent_http/webhook.{create_headers, create_signing_key}
import dream_http_client/client.{
  Header, HttpResponse, RemoteClosed, RequestError, ResponseError, add_header,
  get_auto_redirect, get_body, get_connect_timeout, get_headers, get_method,
  get_timeout, new, post, recorder, set_auto_redirect, set_connect_timeout,
  timeout,
}
import dream_http_client/recorder.{start, stop} as recordings
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_oid, namespace_url}
import gleam/option.{Some}
import gleam/time/timestamp.{from_unix_seconds}

pub fn tests() -> TestSuite {
  describe("Dream Client webhook adapter", [
    it(
      "deliver the original bytes as a signed POST with explicit timeouts",
      fn() {
        // Arrange
        let request =
          configured()
          |> set_auto_redirect(True)
          |> add_header("Webhook-Id", "forged")
          |> add_header("Content-Length", "99")
          |> add_header("x-public", "keep")
        // Act
        let actual = transmit(request, receiver)
        // Assert
        actual
        |> should
        |> be_equal(Ok(Delivered(204)))
        |> or_fail_with("Require signed POST and preserve configured transport")
      },
    ),
    it("record the redirect as a rejection", fn() {
      // Arrange
      let request = configured()
      // Act
      let actual =
        transmit(request, fn(_) {
          Ok(
            HttpResponse(
              307,
              [Header("location", "https://other.invalid")],
              <<>>,
            ),
          )
        })
      // Assert
      actual
      |> should
      |> be_equal(Ok(Rejected(307)))
      |> or_fail_with("Keep redirects at the original destination")
    }),
    it("omit a private error body from the receipt", fn() {
      // Arrange
      let response = HttpResponse(403, [], <<"private":utf8>>)
      // Act
      let actual =
        transmit(configured(), fn(_) { Error(ResponseError(response)) })
      // Assert
      actual
      |> should
      |> be_equal(Ok(Rejected(403)))
      |> or_fail_with("Expose only the status")
    }),
    it("preserve uncertainty when the peer disconnects", fn() {
      // Act
      let actual =
        transmit(configured(), fn(_) { Error(RequestError(RemoteClosed)) })
      // Assert
      actual
      |> should
      |> be_equal(Ok(Unconfirmed))
      |> or_fail_with("Avoid assuming delivery failed")
    }),
    it("require a connection timeout before sending", fn() {
      // Arrange
      let request = new() |> timeout(30_000)
      // Act
      let actual = transmit(request, never)
      // Assert
      actual
      |> should
      |> be_equal(Error(EndpointUnavailable))
      |> or_fail_with("Require an explicit connection timeout")
    }),
    it("require a request timeout before sending", fn() {
      // Arrange
      let request = new() |> set_connect_timeout(15_000)
      // Act
      let actual = transmit(request, never)
      // Assert
      actual
      |> should
      |> be_equal(Error(EndpointUnavailable))
      |> or_fail_with("Require an explicit request timeout")
    }),
    it("prevent recording signed requests", fn() {
      // Arrange
      let assert Ok(handle) = start(recordings.new())
      let request = configured() |> recorder(handle)
      // Act
      let actual = transmit(request, never)
      let assert Ok(Nil) = stop(handle)
      // Assert
      actual
      |> should
      |> be_equal(Error(EndpointUnavailable))
      |> or_fail_with("Keep signed requests out of recordings")
    }),
  ])
}

fn configured() {
  new() |> timeout(30_000) |> set_connect_timeout(15_000)
}

fn key() {
  let assert Ok(key) =
    create_signing_key("whsec_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
  key
}

fn never(_) {
  panic
}

fn transmit(request, transport) {
  let feed = FeedId(namespace_dns)
  let attempt =
    Attempt(
      Endpoint(namespace_url, feed),
      EventId(namespace_oid),
      Cursor(feed, 4),
      AttemptId(namespace_dns),
    )
  let sender =
    Sender(
      fn(_) {
        Ok(Destination(request, key(), from_unix_seconds(1_700_000_000)))
      },
      transport,
      fn(_, _) { panic },
    )
  create_dispatch(sender).send(attempt, "{}")
}

fn receiver(request) {
  let signature =
    create_headers(
      EventId(namespace_oid),
      from_unix_seconds(1_700_000_000),
      <<"{}":utf8>>,
      key(),
    )
  let assert True = get_method(request) == post
  let assert True = get_body(request) == <<"{}":utf8>>
  let assert True = get_auto_redirect(request) == Some(False)
  let assert True = get_connect_timeout(request) == Some(15_000)
  let assert True = get_timeout(request) == Some(30_000)
  let assert True =
    get_headers(request)
    == [
      Header("content-type", "application/json"),
      Header("webhook-id", signature.id),
      Header("webhook-timestamp", signature.timestamp),
      Header("webhook-signature", signature.value),
      Header("x-public", "keep"),
    ]
  Ok(HttpResponse(204, [], <<>>))
}
