//// Verify both exposure paths and scoped public message projections.

import dream/http/header.{Header}
import dream/http/request.{
  Bytes, Get, Http1, Https, Post, Request, Text, set_params,
}
import dream/http/response.{create_json_response}
import dream/router.{find_route, run_controller_chain}
import dream_access.{type Principal, Principal, create_agent_ref}
import dream_agent/agent.{agent, create_binding, get_completion_topic}
import dream_agent/event.{EventId}
import dream_agent/execution.{FixedWindow, PublicationWriter, create_publisher}
import dream_agent/identity.{DefinitionVersion}
import dream_agent/replay.{Available, Removed}
import dream_agent/topic.{
  type Publication, MessageEvent, MessageId, MessageStore, NamedSource,
  create_text_topic,
}
import dream_agent_http/routes.{Conceal, Forbidden, Hidden, Webhook}
import dream_agent_http/topics.{Messages, Registered, Resolve}
import dream_agent_http/webhook.{create_headers, create_signing_key}
import dream_test/matchers.{be_equal, or_fail_with, should}
import dream_test/suite.{type TestSuite}
import dream_test/unit.{describe, it}
import dream_uuid.{namespace_dns, namespace_url, to_string}
import gleam/json.{string}
import gleam/option.{None, Some}
import gleam/time/duration.{seconds}
import gleam/time/timestamp.{unix_epoch}
import snippets/mount.{mount}
import snippets/topic_routes.{endpoints}
import snippets/topic_webhook.{mount as mount_hook}

pub fn tests() -> TestSuite {
  describe("Topic messages", [
    it("publish the signed bytes as the configured principal", fn() {
      // Arrange
      let settings = binding()
      let headers = signed(valid())
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"message_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
      ))
      |> or_fail_with(
        "Expected to publish the signed bytes as the configured principal",
      )
    }),
    it("reject changed bytes before resolving a caller", fn() {
      // Arrange
      let settings = unreachable()
      let headers = signed("changed")
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with(
        "Expected to reject changed bytes before resolving a caller",
      )
    }),
    it("reject a missing signature", fn() {
      // Arrange
      let settings = unreachable()
      let headers = []
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with("Expected to reject a missing signature")
    }),
    it("refuse duplicate signed fields regardless of case", fn() {
      // Arrange
      let settings = unreachable()
      let headers = [Header("Webhook-Id", "other"), ..signed(valid())]
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with(
        "Expected to refuse duplicate signed fields regardless of case",
      )
    }),
    it("reject an unavailable secret", fn() {
      // Arrange
      let settings = Webhook(..unreachable(), secret: fn(_) { None })
      let headers = signed(valid())
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with("Expected to reject an unavailable secret")
    }),
    it("reject a stale delivery before resolving a caller", fn() {
      // Arrange
      let settings = Webhook(..unreachable(), accept: fn(_, _) { False })
      let headers = signed(valid())
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
      |> or_fail_with(
        "Expected to reject a stale delivery before resolving a caller",
      )
    }),
    it(
      "ignore the ambient caller when the configured principal is missing",
      fn() {
        // Arrange
        let settings =
          Webhook(..binding(), by: fn(_) { None }, publisher: never_publish)
        let headers = signed(valid())
        // Act
        let actual = post_hook(settings, valid(), headers)
        // Assert
        actual
        |> should
        |> be_equal(create_json_response(401, "{\"error\":\"unauthorized\"}"))
        |> or_fail_with(
          "Expected to ignore the ambient caller when the configured principal is missing",
        )
      },
    ),
    it("refuse revoked publishing authority", fn() {
      // Arrange
      let settings =
        Webhook(..binding(), by: fn(_) { Some(Principal("revoked", "org", [])) })
      let headers = signed(valid())
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with("Expected to refuse revoked publishing authority")
    }),
    it("refuse a completion topic before resolving a publisher", fn() {
      // Arrange
      let settings =
        Webhook(..binding(), topic: internal_topic(), publisher: never_publish)
      let headers = signed(valid())
      // Act
      let actual = post_hook(settings, valid(), headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with(
        "Expected to refuse a completion topic before resolving a publisher",
      )
    }),
    it("refuse a signed malformed message before the writer runs", fn() {
      // Arrange
      let settings = binding()
      let headers = signed("{")
      // Act
      let actual = post_hook(settings, "{", headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with(
        "Expected to refuse a signed malformed message before the writer runs",
      )
    }),
    it("enforce the registered topic schema before the writer runs", fn() {
      // Arrange
      let settings = binding()
      let headers = signed("42")
      // Act
      let actual = post_hook(settings, "42", headers)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with(
        "Expected to enforce the registered topic schema before the writer runs",
      )
    }),

    it("submit a registered message with the checked schema", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"message_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
      ))
      |> or_fail_with(
        "Expected to submit a registered message with the checked schema",
      )
    }),
    it("refuse a private registered target", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/private/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to refuse a private registered target")
    }),
    it("refuse a revoked registered publisher", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("revoked", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with("Expected to refuse a revoked registered publisher")
    }),
    it("reject invalid registered message data", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(Post, "/agents/topics/mail/messages", "42", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject invalid registered message data")
    }),
    it("submit a resolved message with the checked schema", fn() {
      // Arrange
      let services = fixture(Resolve(resolve))
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"message_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\"}",
      ))
      |> or_fail_with(
        "Expected to submit a resolved message with the checked schema",
      )
    }),
    it("refuse a private resolved target", fn() {
      // Arrange
      let services = fixture(Resolve(resolve))
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/private/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to refuse a private resolved target")
    }),
    it("refuse a revoked resolved publisher", fn() {
      // Arrange
      let services = fixture(Resolve(resolve))
      let person = Principal("revoked", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with("Expected to refuse a revoked resolved publisher")
    }),
    it("reject invalid resolved message data", fn() {
      // Arrange
      let services = fixture(Resolve(resolve))
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(Post, "/agents/topics/mail/messages", "42", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject invalid resolved message data")
    }),
    it("reject ambiguous registration", fn() {
      // Arrange
      let services = fixture(Registered([mail(), mail()]))
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to reject ambiguous registration")
    }),
    it("refuse publication to a completion channel", fn() {
      // Arrange
      let services = fixture(Resolve(completion))
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Post,
          "/agents/topics/mail/messages",
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to refuse publication to a completion channel")
    }),
    it("read only the authorized message and deliveries", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"message_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"accepted_at\":\"1970-01-01T00:00:00Z\",\"content\":{\"body\":\"hello\"},\"deliveries\":[\"public\"]}",
      ))
      |> or_fail_with(
        "Expected to read only the authorized message and deliveries",
      )
    }),
    it("keep the audit record when the body is gone", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("removed", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(
        200,
        "{\"message_id\":\"6ba7b810-9dad-11d1-80b4-00c04fd430c8\",\"accepted_at\":\"1970-01-01T00:00:00Z\",\"content\":{\"removed\":true},\"deliveries\":[\"public\"]}",
      ))
      |> or_fail_with("Expected to keep the audit record when the body is gone")
    }),
    it("hide foreign message content and deliveries", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("foreign", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to hide foreign message content and deliveries")
    }),
    it("hide a wrong message identifier", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(
          Get,
          "/agents/messages/" <> to_string(namespace_url),
          "\"hello\"",
          person,
          services,
        )
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to hide a wrong message identifier")
    }),
    it("distinguish a missing event from a removed body", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("missing", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with(
        "Expected to distinguish a missing event from a removed body",
      )
    }),
    it("reject invalid message identifiers", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("member", "org", ["cached"])
      // Act
      let actual =
        dispatch(Get, "/agents/messages/bad", "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(422, "{\"error\":\"invalid_input\"}"))
      |> or_fail_with("Expected to reject invalid message identifiers")
    }),
    it("withhold internal completion history", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("internal", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(404, "{\"error\":\"not_found\"}"))
      |> or_fail_with("Expected to withhold internal completion history")
    }),
    it("recheck delivery visibility", fn() {
      // Arrange
      let services = fixture(fixed())
      let person = Principal("blocked", "org", ["cached"])
      // Act
      let actual = dispatch(Get, message_path(), "\"hello\"", person, services)
      // Assert
      actual
      |> should
      |> be_equal(create_json_response(403, "{\"error\":\"forbidden\"}"))
      |> or_fail_with("Expected to recheck delivery visibility")
    }),
  ])
}

fn dispatch(method, path, body, person, services) {
  let request =
    Request(
      method,
      Https,
      Http1,
      path,
      "",
      [],
      None,
      None,
      None,
      Text(body),
      [],
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount(endpoints(), Conceal), request)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    Some(person),
    services,
  )
}

fn mail() {
  create_text_topic(name: "mail", version: DefinitionVersion("one"))
}

fn message_path() {
  "/agents/messages/" <> to_string(namespace_dns)
}

fn fixed() {
  Registered([internal_topic(), mail()])
}

fn internal_topic() {
  agent(name: "internal")
  |> create_binding(reference: create_agent_ref(namespace_url))
  |> get_completion_topic()
}

fn resolve(_, _) {
  Ok(mail())
}

fn completion(_, _) {
  Ok(internal_topic())
}

fn fixture(directory) {
  let store = MessageStore(Nil, read, fn(_, _, _) { panic })
  Messages(directory, publisher, history, store, deliveries, fn(_) { Hidden })
}

fn publisher(person: Principal, _) {
  case person.id {
    "revoked" -> Error(Forbidden)
    _ -> Ok(checked_publisher())
  }
}

fn checked_publisher() {
  let writer = PublicationWriter(Nil, MessageId(namespace_dns), save)
  let assert Ok(publisher) =
    create_publisher(writer, mode: FixedWindow, duration: seconds(1))
  publisher
}

fn save(_, person: Principal, publication: Publication, mode, period) {
  let assert Principal("member", "org", _) = person
  let assert FixedWindow = mode
  let assert 1_000_000_000 = period
  let assert "mail" = publication.name
  let assert "\"hello\"" = publication.body
  Ok(publication.id)
}

fn history(person: Principal, _) {
  case person.id {
    "internal" -> Ok(internal_topic())
    _ -> Ok(mail())
  }
}

fn read(_, person: Principal, _, _) {
  case person.id {
    "missing" -> Ok(None)
    _ -> Ok(Some(event(person)))
  }
}

fn event(person: Principal) {
  let org = case person.id {
    "foreign" -> "other"
    _ -> person.organization
  }
  MessageEvent(
    MessageId(namespace_dns),
    org,
    person.id,
    NamedSource("mail", DefinitionVersion("one")),
    unix_epoch,
    body(person.id),
  )
}

fn body(id) {
  case id {
    "removed" -> Removed
    _ -> Available("hello")
  }
}

fn deliveries(person: Principal, _) {
  case person.id {
    "blocked" -> Error(Forbidden)
    "foreign" | "missing" | "internal" -> panic
    _ -> Ok([string("public")])
  }
}

fn binding() {
  Webhook(
    topic: mail(),
    secret: fn(_) { Some(key()) },
    accept: fn(_, time) { time == unix_epoch },
    by: fn(_) { Some(Principal("member", "org", [])) },
    visibility: Conceal,
    publisher: fn(_, person, target) { publisher(person, target) },
    failure: fn(_) { Hidden },
  )
}

fn unreachable() {
  Webhook(..binding(), by: fn(_) { panic }, publisher: never_publish)
}

fn never_publish(_, _, _) {
  panic
}

fn valid() {
  "  \"hello\"\n"
}

fn key() {
  let assert Ok(key) =
    create_signing_key("whsec_AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=")
  key
}

fn signed(text) {
  let signature =
    create_headers(EventId(namespace_url), unix_epoch, <<text:utf8>>, key())
  [
    Header("WEBHOOK-ID", signature.id),
    Header("Webhook-Timestamp", signature.timestamp),
    Header("webhook-signature", signature.value),
  ]
}

fn post_hook(settings, text, headers) {
  let request =
    Request(
      Post,
      Https,
      Http1,
      "/hooks/billing",
      "",
      [],
      None,
      None,
      None,
      Bytes(<<text:utf8>>),
      headers,
      [],
      None,
      None,
    )
  let assert Some(#(endpoint, params)) =
    find_route(mount_hook(settings), request)
  run_controller_chain(
    endpoint.middleware,
    endpoint.controller,
    set_params(request, params),
    Principal("ambient", "elsewhere", []),
    Nil,
  )
}
