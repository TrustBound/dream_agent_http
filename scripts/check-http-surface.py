"""Cross-check direct route registrations and the downstream API gate."""

from collections import Counter
import json
from pathlib import Path
import re
import subprocess
import tempfile

# Section 21.2, relative to the app-selected agent scope. The mounted
# controller test checks actual resolution and authentication independently.
expected = [
    ("Post", "/a2a", "handle_request"),
    ("Post", "<webhook path>", "receive_webhook"),
    ("Get", "/events", "reconcile"),
    ("Get", "/runs/:run_id/events", "subscribe"),
    ("Get", "/.well-known/agent-card.json", "show_card"),
    ("Get", "/live", "show_live"),
    ("Post", "/topics/:name/messages", "publish"),
    ("Get", "/messages/:message_id", "show"),
    ("Put", "/rules/:rule_id", "put_rule"),
    ("Delete", "/rules/:rule_id", "remove_rule"),
    ("Put", "/stand-ins/:grant_id", "issue"),
    ("Delete", "/stand-ins/:grant_id", "withdraw"),
    ("Get", "/decisions", "list_open"),
    ("Get", "/decisions/:decision_id", "show"),
    ("Post", "/decisions/:decision_id/approve", "approve"),
    ("Post", "/decisions/:decision_id/deny", "deny"),
    ("Post", "/decisions/:decision_id/answer", "answer"),
    ("Post", "/decisions/:decision_id/reassign", "reassign"),
    ("Put", "/schedules/:name/time", "save_time"),
    ("Delete", "/schedules/:name/time", "restore_time"),
    ("Post", "/runs", "start"),
    ("Get", "/runs/:run_id", "show"),
    ("Post", "/runs/:run_id/messages", "follow"),
    ("Post", "/runs/:run_id/cancel", "cancel"),
    ("Get", "/runs/:run_id/steps", "journal"),
]
actual = []
for source in Path("src").rglob("*.gleam"):
    text = "\n".join(line.split("//", 1)[0] for line in source.read_text().splitlines())
    calls = re.findall(r'\b(?:route|route_stream)\s*\(', text)
    routes = re.findall(
        r'\b(?:route|route_stream)\s*\(\s*method:\s*(\w+),\s*'
        r'path:\s*"([^"]+)",\s*controller:\s*(\w+),', text
    )
    # Only the signed controller can use the caller-selected webhook path.
    dynamic = re.findall(
        r'\broute\(\s*router,\s*method: Post,\s*path: path,\s*'
        r'controller: fn\(request, _context, services\) \{\s*'
        r'receive_webhook\(request, settings, services\)\s*\},', text
    )
    routes.extend(("Post", "<webhook path>", "receive_webhook") for _ in dynamic)
    tasks = re.findall(
        r'\broute\(\s*router,\s*method: Post,\s*path: "/a2a",\s*'
        r'controller: fn\(request, access, commands\) \{\s*'
        r'handle_request\(request, access, commands, resolve, policy\)\s*\},', text
    )
    routes.extend(("Post", "/a2a", "handle_request") for _ in tasks)
    if len(routes) != len(calls):
        raise SystemExit(f"Review unrecognized registration in {source}")
    actual.extend(routes)
if Counter(actual) != Counter(expected):
    raise SystemExit(f"Check the HTTP surface against section 21.2: {actual}")
print("Verified direct HTTP registrations", sorted(actual))

# One mounted path dispatches both the basic and optional peer services.
operations = [
    "SendMessage", "GetTask", "ListTasks", "CancelTask",
    "SubscribeToTask", "SendStreamingMessage",
    "CreateTaskPushNotificationConfig", "GetTaskPushNotificationConfig",
    "DeleteTaskPushNotificationConfig", "ListTaskPushNotificationConfigs",
]
root = Path("src/dream_agent_http")
handlers = [root / "a2a.gleam", root / "internal/a2a/operations.gleam"]
methods = [name for handler in handlers for name in
           re.findall(r'^\s*"([^"]+)"\s*->', handler.read_text(), re.MULTILINE)]
if Counter(methods) != Counter(operations):
    raise SystemExit(f"Review the A2A method inventory: {methods}")
print("Verified A2A method inventory", sorted(methods))

# Prove that the actual gate rejects an unaliased private return type.
interface = json.loads(Path("build/interface.json").read_text())
module = interface["modules"]["dream_agent_http/routes"]
module["functions"]["get_private_fixture"] = {
    "return": {"kind": "named", "module": "dream_agent_http/internal/probe",
               "name": "HiddenFixture", "parameters": []}
}
with tempfile.TemporaryDirectory() as folder:
    sample = Path(folder) / "leak.json"
    sample.write_text(json.dumps(interface))
    check = subprocess.run(["sh", ".github/scripts/check-hidden-types.sh", sample],
                           text=True, stdout=subprocess.PIPE)
if check.returncode != 1 or "get_private_fixture names dream_agent_http/internal/probe.HiddenFixture" not in check.stdout:
    raise SystemExit("The public API gate did not identify the injected hidden return type")
print("Verified rejection of the isolated hidden-type fixture")
