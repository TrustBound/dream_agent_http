//// Only synthetic fixture bytes are used for key and wire checks.

import dream_agent/event.{EventId}
import dream_agent_http/webhook.{
  InvalidEncoding, InvalidLength, Signature, create_headers, create_signing_key,
  is_signature_valid,
}
import dream_errors.{Invalid}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns}
import gleam/bit_array.{base64_encode}
import gleam/result.{map}
import gleam/time/timestamp.{from_unix_seconds}

import snippets/signing_error.{classify}

pub fn tests() -> TestSuite {
  describe("Standard Webhooks v1", [
    it("omit secret bytes from the shared error", fn() {
      // Act
      let actual = classify(InvalidLength)
      // Assert
      actual
      |> should
      |> be_equal(Invalid("Invalid webhook signing key", InvalidLength))
      |> or_fail_with("Report only the typed cause")
    }),
    it("accept the matching signature during rotation", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = Signature(..signed, value: "v1,old " <> signed.value)
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: current)
      // Assert
      actual
      |> should
      |> be_equal(True)
      |> or_fail_with(
        "Expected to accept the matching signature during rotation",
      )
    }),
    it("reject changed body bytes before policy", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = signed
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{} ":utf8>>, key:, accept: never)
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with("Expected to reject changed body bytes before policy")
    }),
    it("reject a forged signature before policy", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = Signature(..signed, value: "v1,wrong")
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: never)
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with("Expected to reject a forged signature before policy")
    }),
    it("reject a changed timestamp before policy", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = Signature(..signed, timestamp: "1700000001")
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: never)
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with("Expected to reject a changed timestamp before policy")
    }),
    it("reject a changed identifier before policy", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = Signature(..signed, id: "other")
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: never)
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with("Expected to reject a changed identifier before policy")
    }),
    it("honor a replay refusal for a matching signature", fn() {
      // Arrange
      let key = fixture()
      let signed =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          <<"{}":utf8>>,
          key,
        )
      let headers = signed
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: fn(_, _) {
          False
        })
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with(
        "Expected to honor a replay refusal for a matching signature",
      )
    }),
    it("reject a signed nonnumeric timestamp", fn() {
      // Arrange
      let key = fixture()

      let headers =
        Signature(
          "fixture",
          "invalid",
          "v1,f3ShmrblIbeENa7TFl8BVcYTkeujess6njRRyw7fQnw=",
        )
      // Act
      let actual =
        is_signature_valid(headers, body: <<"{}":utf8>>, key:, accept: never)
      // Assert
      actual
      |> should
      |> be_equal(False)
      |> or_fail_with("Expected to reject a signed nonnumeric timestamp")
    }),

    it("reject 23 decoded bytes", fn() {
      // Arrange
      let encoded = "whsec_" <> base64_encode(<<0:size(184)>>, True)
      // Act
      let actual = create_signing_key(encoded) |> map(fn(_) { Nil })
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLength))
      |> or_fail_with("Validate the decoded byte count")
    }),
    it("accept 24 decoded bytes", fn() {
      // Arrange
      let encoded = "whsec_" <> base64_encode(<<0:size(192)>>, True)
      // Act
      let actual = create_signing_key(encoded) |> map(fn(_) { Nil })
      // Assert
      actual
      |> should
      |> be_equal(Ok(Nil))
      |> or_fail_with("Validate the decoded byte count")
    }),
    it("accept 64 decoded bytes", fn() {
      // Arrange
      let encoded = "whsec_" <> base64_encode(<<0:size(512)>>, True)
      // Act
      let actual = create_signing_key(encoded) |> map(fn(_) { Nil })
      // Assert
      actual
      |> should
      |> be_equal(Ok(Nil))
      |> or_fail_with("Validate the decoded byte count")
    }),
    it("reject 65 decoded bytes", fn() {
      // Arrange
      let encoded = "whsec_" <> base64_encode(<<0:size(520)>>, True)
      // Act
      let actual = create_signing_key(encoded) |> map(fn(_) { Nil })
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidLength))
      |> or_fail_with("Validate the decoded byte count")
    }),
    it("reject missing prefix", fn() {
      // Act
      let actual = create_signing_key("wrong")
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidEncoding))
      |> or_fail_with("Reject malformed key material")
    }),
    it("reject invalid base64", fn() {
      // Act
      let actual = create_signing_key("whsec_!!!!")
      // Assert
      actual
      |> should
      |> be_equal(Error(InvalidEncoding))
      |> or_fail_with("Reject malformed key material")
    }),
    it("match an independent HMAC fixture over the original bytes", fn() {
      // Arrange
      let assert Ok(key) =
        create_signing_key("whsec_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
      let body = <<"{\"type\":\"run.waiting\"}":utf8>>
      // Act
      let actual =
        create_headers(
          EventId(namespace_dns),
          from_unix_seconds(1_700_000_000),
          body,
          key,
        )
      // Assert
      actual
      |> should
      |> be_equal(Signature(
        "6ba7b810-9dad-11d1-80b4-00c04fd430c8",
        "1700000000",
        "v1,3FKW8b+ZA5GLs80voZBNFaEgE0xpXO3O8DKellFm1S4=",
      ))
      |> or_fail_with("Match the independent signing fixture")
    }),
  ])
}

fn fixture() {
  let assert Ok(key) =
    create_signing_key("whsec_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
  key
}

fn current(id, time) {
  #(id, time)
  == #("6ba7b810-9dad-11d1-80b4-00c04fd430c8", from_unix_seconds(1_700_000_000))
}

fn never(_, _) {
  panic
}
