# Getting started with Dream Agent HTTP

[Usage](#usage)

<a id="usage"></a>

## Usage

Resolve the principal from trusted application context. Choose Conceal for identical hidden and missing responses, or Disclose to return 403 for hidden resources. A visible but forbidden operation always returns 403. The inner controller still checks the current operation and resource.

### Mount authenticated routes <a href="https://github.com/TrustBound/dream_agent_http/blob/1.0.0/test/snippets/mount.gleam"><img align="right" alt="Tested snippet" src="https://img.shields.io/badge/%F0%9F%A7%AA_tested-snippet-lightgreen.svg?style=flat-square"></a>

```gleam
import dream/router.{type Router, router}
import dream_access.{type Principal}
import dream_agent_http/routes.{
  type Access, type Visibility, add_agent_routes, route_settings,
}
import gleam/option.{type Option}

pub fn mount(
  inner: Router(Access, services),
  visibility: Visibility,
) -> Router(Option(Principal), services) {
  router()
  |> add_agent_routes(
    path: "/agents",
    settings: route_settings(person: current_person, visibility: visibility),
    routes: inner,
  )
}

fn current_person(person: Option(Principal)) -> Option(Principal) {
  person
}
```

## Run commands

Mount `runs.add_run_routes` inside the authenticated scope. Supply
`Commands` from trusted services. Use the application's schema in
`prepare` and resolve the caller's permitted binding before constructing
a typed request. Require an explicit return choice. The controls callback
selects server limits and budget independently of the client body. Keep
inherited core budgets in force and never derive server controls from
client fields.

Forward the checked request to the core session store with the authenticated
principal. Recheck authority at submission. When continuing, resolve the
path's run to its authorized session and preserve the session order.
Return the committed snapshot. The response shows execution separately
from goal and requirement findings. Filter requirements for the current
audience before returning a snapshot. Private output, reasons, wait details
and evidence references stay outside that representation.

The journal requires its own page policy and a separate read grant. Validate
page size and continuation against the caller and run. A policy may select a
size directly or validate a client request. No implicit size is supplied.
Check the current reader and source permissions on every page. Return only
checked content or a removal marker, and keep journal continuation separate
from the public feed cursor.

## Verify the mounted surface

Both local and hosted checks run `make check`. The direct registration
inventory checks the companion's route declarations. The router fixture
mounts the same handlers under `/agents`, verifies each allowed method and
requires a missing principal to receive 401. It also probes internal paths.
The application remains responsible for any additional routes it mounts.

| Method and relative path | Required check after authentication |
| --- | --- |
| POST /runs | Exposed binding and current start permission |
| GET /runs/:run_id | Snapshot visibility and allowed requirements |
| POST /runs/:run_id/messages | Access to the original session and follow-up authority |
| POST /runs/:run_id/cancel | Current cancellation authority |
| GET /runs/:run_id/steps | Separate journal and content grants on every page |

The public interface check first verifies the real export. It then inserts
a hidden return type in a temporary copy and requires the checker to name
that exact failure. The published API and generated export stay unchanged.

The run fixture uses Dream Access and the core managed authorization store.
Its trusted callbacks load current roles independently of session claims,
record the verdict and check the operation before returning a result.
A start requires `Start` for the resolved agent. The fixture checks
`ReadConversation` on the session for a snapshot and checks both permissions
for a follow-up. Cancellation requires `CancelRun` for the path's run.
A journal page requires both `ReadRuns` for the agent and `ReadConversation`
for the session. An operator role or a snapshot grant alone cannot open it.
These grants are examples supplied by the fixture. Applications supply current
rules and enforce their own source and audience checks in the transaction.

## Organization schedule times

Mount `add_schedule_routes` under the authenticated scope. Supply `ScheduleCommands` with a decoder, a resolver for exposed drafts and a writer bound to the current transaction. For a scope mounted at `/agents`, send `PUT /agents/schedules/digest/time` with either `{"kind":"daily_utc","hour":21,"minute":0}` or `{"kind":"interval","seconds":90,"nanoseconds":0}`. Supply every component of one shape. Interval components are added as an exact duration. Use `schedule_time_decoder()` for this format or provide a decoder returning `DailyUtc` or `Interval` for your own format.

The authenticated person supplies the organization. A top-level organization field fails even when null. The resolver must check visibility for the person and return a draft matching the requested name. Dream Agent validates the time, checks the registration and requests current ChangeSchedule authority. The writer must hold membership, policy and registration stable through commit, record the verdict and apply only to the organization on the audit action. Commit successful work before sending the response.

Send `DELETE /agents/schedules/digest/time` to clear this organization's override and resume the time in code. Both methods return 200 after application. Invalid time input returns 422. Denied and pending decisions leave the time unchanged and follow the configured visibility. A writer failure returns 500 without exposing its details.

## Reviewed decisions

Mount `add_decision_routes` under the authenticated agent scope. Provide a trusted `Commands` adapter for listing, reading and committing decisions, plus decoders for edited arguments and question answers. Only include authorized public JSON in the details. Filter the query by current organization and reviewer permissions before loading content.

Read `GET /agents/decisions` or `GET /agents/decisions/:decision_id`. Send the exact displayed `version` and `action` back in the JSON body of every POST under that decision. The version is a UUID. The action is either null for a question without an action or an object containing both `reference` and `revision` UUIDs. Omission fails validation.

- `/approve` accepts an optional `reason`. Providing `arguments` submits an edit. The harness assigns the new revision and resolves the required review before execution.
- `/deny` requires a `message`.
- `/answer` requires an `answer` in the harness schema.
- `/reassign` requires a `recipient` and a `reason`.

The writer must check current membership, assignment, policy and reviewed history under the same lock as the write. Resolve any permission to accept an earlier screen from stored policy and the unchanged action. Revalidate answers against the stored question and authorize the recipient before transfer. Save the audit and wake-up transactionally. Return success only after commit. A saved review never proves a tool ran.

## Saved rules and stand-in consent

Mount `add_authority_routes` in the authenticated scope. Supply an `Authority` with the immutable rule catalog and a transaction-bound store. For `PUT /agents/rules/:rule_id`, send the document produced by Dream Access `serialize_rules` for that catalog. Use `DELETE` on the same UUID to remove the rule. The core reloads current authority under the organization's edit lock, records the verdict and applies only an allowed edit.

For `PUT /agents/stand-ins/:grant_id`, send only an RFC 3339 expiry, for example `{"expires_at":"2030-01-01T00:00:00.123Z"}`. Resolve the intended binding and stable grant ID from the authenticated owner's trusted registration. For `DELETE`, resolve the original grant under that owner and organization. Check live authority and grant state inside the writer transaction. Return the stored change and commit before sending a successful response.

Resolve missing or inaccessible resources through the scoped refusal types. A writer failure or inconsistent record returned by a trusted store produces a generic server error. Keep details in authorized diagnostics.

## Topic messages

Mount `add_topic_routes` with a `Messages` adapter. Use `Registered` for explicitly accepted topics or `Resolve` for a per-principal lookup. An unresolved, ambiguous or mismatched name cannot publish. The endpoint accepts only named topics and leaves completion channels private.

Send the topic's JSON value to `POST /agents/topics/:name/messages`. The trusted publisher supplies a stable proposed ID and its explicit duplicate policy. Resolve current publish authority inside the write transaction. A malformed body returns 422 before publication. A successful response contains the committed message ID, which may refer to an earlier accepted submission.

For `GET /agents/messages/:message_id`, resolve the original topic and version under the reader's current access. Project only authorized content and deliveries in one consistent read snapshot. The core checks event identity, source, reader and organization. Removed content retains its event and timestamp. Return only a safe refusal through the failure mapper. Keep error details, routing keys and subjects private.

## Operator activity

Mount `add_live_route` with a `Monitor` for the current runtime and a request-scoped `LiveAccess` transaction. Resolve the authenticated operator's current identity and permissions and commit the audit before sending the response. Only an applied Operate check can expose measurements.

`GET /agents/live` shows the organization's active workers on this node. Each row includes the run ID, agent path, node, current activity category, its start time, VM memory bytes, queued messages and work done in BEAM reductions. The response omits raw model and tool details, arguments and waiting identifiers. Parked workers are absent. A live sample does not establish durable ownership.

## Authenticated A2A discovery

Mount `add_card_route` with `add_agent_routes` at the root path `/` for `GET /.well-known/agent-card.json`. Supply `Discovery` with approved public service details, a resolver and a current visibility check. Configure the actual deployed JSON-RPC URL and supported capabilities. Use an absolute HTTPS URL in production and keep credentials out of all public metadata.

For a fixed directory, use `create_exposure` on each intended binding and return those exposures from the resolver. For a dynamic directory, resolve the exposures for the authenticated principal. Neither path enumerates the runtime. Only visible skills appear, in resolver order. Use a unique public skill ID for each. Supply a first media type for each direction and a first tag for each skill, as required by [A2A 1.0](https://a2a-protocol.org/v1.0.0/specification/).

An anonymous request receives 401. With no visible skills, Conceal returns 404 and Disclose returns 403. Duplicate visible IDs fail without returning a partial card. Discovery grants no authority to start a run. Check that separately at dispatch.

## Resumable public updates

Mount `add_event_route` inside the authenticated scope. Connect to
`GET /agents/runs/:run_id/events`. Each SSE event has an ID of the form
`feed-uuid:position`. Send that ID unchanged in `Last-Event-ID` to continue
on another server. Positions belong to the combined feed. Two children can
report the same local step number and still have distinct positions.

Supply `Streams` callbacks that resolve the authorized feed, register a
listener, read the next visible committed update and check its sources against
current grants immediately before delivery. Registration precedes the initial
read. Send `ReadCommitted` after a commit or a store reconnect. A signal carries
no event data. Monitor the subject owner to release the listener when it exits.

An invalid cursor or one from another feed returns 422 before streaming.
After upgrade, failed registration, loss of access, read failure, write failure
or `Disconnect` closes the stream. Resume from the last event the client
received. The JSON envelope contains `event_id`, the originating `run_id`
and the public `update`. Keep diagnostics on a separate authorized interface.

## Reconcile public events

Mount `add_reconciliation_route` in the authenticated scope. Send the stable
event UUID from a webhook as `GET /agents/events?after=<event_id>`. The
response `events` array uses the same public envelopes as SSE, strictly after
the supplied event. A stream's `feed-uuid:position` belongs in
`Last-Event-ID` and cannot replace a webhook ID.

Bind `Feed.open` to the caller's authorized outbound feed. Resolve the anchor
under that scope using durable metadata. The read callback must select only
visible entries and omit removed bodies while preserving positions. The final
check runs for each entry before any response is sent. A later denial withholds
the whole response under the configured visibility policy.

## Signed webhook delivery

Bind each endpoint ID to its authorized feed. On startup, reconnect and a
stored timer wake, use `run_delivery` to claim a due event from the durable
store. The host must commit the claim before returning it, recover unfinished
claims and fence settlement by the current attempt ID. Commit the receipt and
any timer returned by the existing retry policy together. Use `load_receipts`
with a store query scoped to the current reader, endpoint and event.

Resolve the current destination and signing material inside the sender.
Supply a trusted Dream HTTP Client request with explicit request and connection
timeouts. Keep recorders off signed requests. The adapter sets POST, replaces
the signed headers and sends the same bytes it signed. A redirect stays at
the registered endpoint and its status is recorded. Client 7 may resend a
POST once within a single attempt when the peer definitely did not process it.
A lost response leaves delivery unconfirmed. Deduplicate by event ID.

Only `run.waiting`, `run.finished`, `decision.opened`, `decision.escalated`
and `decision.closed` produce notifications. Each contains only `id`, `type`
and `object_id`. Fetch content separately under current authorization.

Use a randomly generated Standard Webhooks secret from the endpoint's secret
manager. `create_signing_key` checks the `whsec_` prefix and the decoded
24–64 byte length. Never log keys, signatures, destination credentials or
raw bodies. For an incoming delivery, call `is_signature_valid` over the
original bytes before decoding. The supplied acceptance function must check
the signed time and event ID against the application's clock and durable
replay policy. Signature verification alone cannot prevent replay.

For supervised delivery, use `build_webhook_child` with the same store and
dispatch callbacks as `run_delivery`. Allocate the worker name once at boot.
Choose the restart policy, significance, positive startup timeout in milliseconds
and either `NoShutdownGrace` or a positive `ShutdownGrace` for this worker.
The shutdown choice is independent of the runtime registry. Both durations
must fit BEAM timers.

Register the listener in `listen` and monitor its owner for cleanup. On each
start the worker registers first and then scans for due work. Send `ReadDue`
after commits, reconnects and retry timers. In `observe`, choose `ReadNext`
for more work, `Park` to wait for a wake or `Done` to exit normally. A
permanent child restarts even on normal exit. Keep claims, retry times and
receipts in durable storage so replacement workers can recover them.

## Receive a signed topic message

Mount `add_topic_webhook` at a dedicated application path. Supply a `Webhook`
with one named topic, the current signing key lookup, a signed ID and time
acceptance check, and a `by` lookup for the configured principal. Resolve the
publisher from trusted services. Recheck publish permission when committing.
Do not derive the principal from the body or the incoming session.

Pass Dream the original UTF-8 body unchanged. A missing key, ambiguous
signature fields, a failed signature or a missing principal returns 401.
The acceptance check runs only after signature verification. A signed body
that fails the topic schema returns 422. Only a successful commit returns
a message ID. Coordinate replay handling with the durable publication
transaction so a failed write can be recovered.

## Serve A2A task calls

Mount `add_task_route` inside `add_agent_routes` for the signed-in caller.
The relative path is `POST /a2a`. Pass a page size from 1 through 50 for
requests that omit it. Explicit client sizes can be 1 through 100. The
adapter rejects an invalid setting before registering the controller.

Supply `task.Commands` for application storage and dispatch. The A2A card
lists discoverable skills. Independently check each call against exposed
bindings and current authority. Validate message parts, requested media
types, tenant and extensions against that binding. Treat all input as
untrusted, including the message ID. Keep it stable across redelivery.

- For `NewSession`, establish a context. For `Context`, continue the
  authorized session under its existing input order. For `Follow`, recheck
  the task and context together when committing the input. The HTTP check
  cannot replace an atomic check in the harness.
- For `ReturnOnAdmission`, return the admitted task. For `WaitForResult`,
  wait for terminal execution or a decision that needs input or authorization.
  A provider wait is still working. A2A uses the waiting path when
  `returnImmediately` is absent. This choice does not change local run APIs.
- Scope reads, cancellation and page tokens to the current caller. Filter
  before counting or paging. Use the same authorized snapshot for totals
  and results. Include the continuation on every non-final page. Never
  reuse a token across callers or filters.
- Return only checked, currently authorized content. Omitted history length
  means `NoClientLimit`. Zero becomes `NoHistory` and skips the lookup.
  `Recent(count)` requests the latest permitted entries, in conversation
  order. An oversized response is rejected. List calls skip artifacts
  unless requested. A task's status describes execution independently of
  its goal assessment.

The server uses Dream Agent's correlated call parser and rejects duplicate
JSON keys. Keep raw parameters and private run outcomes out of diagnostics.

## Check session ownership across requests

The package check requires PostgreSQL server tools. It starts a disposable
cluster on a private socket and applies the installed Dream Agent migrations.
The fixture drives mounted HTTP controllers and `run_agent_until` through a
test store. It compares a local owner with a separate BEAM VM using a test
channel. It checks shared and per-source order, changes the active agent
between requests, and replays a receipt after reconnect. Run this check
independently after `gleam build` with `python3 -B scripts/check-session-owners.py`.
The fixture uses synthetic run transitions and no application database.

## Stream A2A tasks and manage callbacks

Use `add_peer_route` in place of `add_task_route` on the same mount.
Supply a `Peer` with task commands and enable streaming and push separately.
Advertise only the capabilities available to this caller.

For `SendStreamingMessage`, admit the message in `StreamUpdates` mode.
For `SubscribeToTask`, resolve the existing task under current authority.
The listener registers before the first snapshot. Read the task and its
committed cursor together. Project only entries for this task, using the
state at each entry. A sibling can advance the cursor without producing
a frame. A terminal status closes the stream. Reconnect by subscribing
again for a fresh authorized snapshot. Use the run events endpoint for
cursor-based replay.

For push, bind the authenticated tenant, caller, task and configuration in
each store operation. Recheck write authority and ownership atomically
when saving or removing. Validate destinations before storing and sending.
Keep tokens and credentials in secret storage. Return a public URL with
no secret components. The harness delivers A2A StreamResponse messages
to registered endpoints. A configuration alone starts no worker.

Reject explicit sizes outside the positive int32 range before calling the page policy.
The push size callback receives the requested maximum or None. Choose a
positive size within that maximum. Scope the continuation to the authorized
query and omit it on the last page. A store response that exceeds the
selection or mixes tasks fails as a whole.
