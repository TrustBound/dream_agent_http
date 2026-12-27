"""HT3. Mount real HTTP controllers on separate VMs against private PostgreSQL."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SESSION = "6ba7b811-9dad-11d1-80b4-00c04fd430c8"
FIRST = "6ba7b812-9dad-11d1-80b4-00c04fd430c8"
NEXT = "6ba7b814-9dad-11d1-80b4-00c04fd430c8"
HTTP = "00000000-0000-0000-0000-000000000001"
CHAT = "00000000-0000-0000-0000-000000000002"
ONE = "00000000-0000-0000-0000-000000000003"
TWO = "00000000-0000-0000-0000-000000000004"
ENV = {key: value for key, value in os.environ.items() if not key.startswith("PG")}


def tools():
    candidates = []
    if command := shutil.which("pg_config"):
        candidates.append(Path(subprocess.check_output([command, "--bindir"], text=True).strip()))
    if command := shutil.which("postgres"):
        candidates.append(Path(command).parent)
    candidates.append(Path("/Applications/Postgres.app/Contents/Versions/latest/bin"))
    for path in candidates:
        if all((path / name).is_file() for name in ("postgres", "initdb", "pg_ctl", "psql")):
            return path
    raise SystemExit("Install PostgreSQL server tools to run HT3")


def require(actual, expected):
    if actual != expected:
        raise AssertionError(f"HT3 expected {expected!r}, received {actual!r}")


def call(vm, value):
    vm.stdin.write(value + "\n")
    vm.stdin.flush()
    return vm.stdout.readline().strip()


def controller(sql, mode, item, location, replay=False):
    # Each connection starts with a new VM, without a cached session or receipt.
    paths = sorted((ROOT / "build/dev/erlang").glob("*/ebin"))
    command = ["erl", "-noshell", "-pa", *paths, "-eval", "owner_fixture:main(), halt()."]
    with subprocess.Popen(command, cwd=ROOT, env=ENV, text=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as vm:
        try:
            require(vm.stdout.readline().strip(), "ready")
            require(call(vm, item), "order")
            op = call(vm, mode)
            while not op.startswith("{"):
                if op == "receipt":
                    require(item, "next")
                    found = sql(f"SELECT accepted_position FROM agent_session_inputs WHERE session_id='{SESSION}' AND source_ref='{HTTP}' AND source_item='{TWO}'")
                    require(found, "3" if replay else "")
                    answer = "repeat" if found else "new"
                elif op == "speaker":
                    require(replay, False)
                    require(sql(f"SELECT active_agent FROM agent_sessions WHERE id='{SESSION}'"), NEXT)
                    answer = "next"
                elif op == "stored":
                    answer = sql(f"SELECT input_order FROM agent_sessions WHERE id='{SESSION}'")
                    require(answer, mode)
                elif op == "accept " + item:
                    require(replay, False)
                    if item == "first":
                        field, value = ("", "") if mode == "shared" else (",input_order", ",'per_source'")
                        sql(f"INSERT INTO agent_sessions(organization,id,created_by,active_agent{field}) VALUES ('red','{SESSION}','lee','{FIRST}'{value})")
                        require(accept(sql, HTTP, ONE), "1")
                        require(accept(sql, CHAT, ONE), "2")
                    else:
                        require(accept(sql, HTTP, TWO), "3")
                    answer = "accepted"
                elif op == "location":
                    answer = location
                elif op.startswith("forward "):
                    require(location, "remote")
                    answer = remote(command, sql, mode, item, replay, op.removeprefix("forward "))
                elif op in ("pause", "finish"):
                    require(location, "local")
                    answer = commit(sql, mode, item, replay, op)
                else:
                    raise AssertionError(f"Unexpected VM operation {op!r}")
                op = call(vm, answer)
            require(vm.wait(), 0)
            return json.loads(op)
        finally:
            if vm.poll() is None:
                vm.kill()


def remote(command, sql, mode, item, replay, request):
    with subprocess.Popen([*command[:-1], "owner_fixture:run_owner(), halt()."],
                          cwd=ROOT, env=ENV, text=True, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as owner:
        try:
            require(owner.stdout.readline().strip(), "owner")
            op = call(owner, request)
            require(op, request)
            answer = call(owner, commit(sql, mode, item, replay, op))
            require(owner.wait(), 0)
            return answer
        finally:
            if owner.poll() is None:
                owner.kill()


def commit(sql, mode, item, replay, op):
    if op == "pause":
        require(item, "first")
        require(process(sql, CHAT, ONE), "" if mode == "shared" else "1")
        require(process(sql, HTTP, ONE), "1" if mode == "shared" else "2")
        sql(f"UPDATE agent_sessions SET active_agent='{NEXT}' WHERE id='{SESSION}'")
    elif op == "finish":
        require(item, "next")
        if not replay:
            if mode == "shared":
                require(process(sql, HTTP, TWO), "")
                require(process(sql, CHAT, ONE), "2")
            require(process(sql, HTTP, TWO), "3")
            sql(f"UPDATE agent_sessions SET active_agent='{FIRST}' WHERE id='{SESSION}'")
    else:
        raise AssertionError(op)
    return "committed"


def accept(sql, source, item):
    return sql(f"SELECT (agent_accept_input('red','{SESSION}','{source}','{item}')).accepted_position")


def process(sql, source, item):
    return sql(f"SELECT ((agent_process_ordered_input('red','{SESSION}','{source}','{item}','started')).receipt).processing_position")


def scenario(command, mode, migrations, location):
    def execute(text):
        return subprocess.run(command, env=ENV, input=text, text=True, check=True,
                              stdout=subprocess.PIPE).stdout.strip()

    def sql(text):
        return execute("SET ROLE ht3_writer; SET dream_agent.organization='red'; " + text)

    execute("CREATE ROLE ht3_migrator NOSUPERUSER NOBYPASSRLS; CREATE ROLE ht3_writer NOSUPERUSER NOBYPASSRLS; GRANT USAGE, CREATE ON SCHEMA public TO ht3_migrator;")
    execute("SET ROLE ht3_migrator;\n" + migrations + "\nGRANT SELECT,INSERT,UPDATE ON agent_sessions,agent_session_inputs,agent_input_processing TO ht3_writer;")
    initial = controller(sql, mode, "first", location)
    require(initial["order"], mode)
    require(initial["execution"], "waiting")
    finished = controller(sql, mode, "next", location)
    require(finished["order"], mode)
    require(finished["execution"], "completed")
    require(controller(sql, mode, "next", location, replay=True), finished)
    positions = sql(f"SELECT accepted_position,processing_position FROM agent_input_processing WHERE session_id='{SESSION}' ORDER BY processing_position")
    require(positions, "1|1\n2|2\n3|3" if mode == "shared" else "2|1\n1|2\n3|3")
    print("Verified", location, mode, "HTTP waits, handoff, receipt replay and positions", positions.splitlines())
    return initial, finished, positions


def main():
    binary = tools()
    files = sorted((ROOT / "build/packages/dream_agent/priv/migrations").glob("*.sql"),
                   key=lambda file: int(file.name.split("_")[0]))
    migrations = "\n".join("BEGIN;\n" + f.read_text().split("--- migration:up")[1].split("--- migration:down")[0] + "\nCOMMIT;" for f in files)
    for mode in ("shared", "per_source"):
        results = []
        for location in ("local", "remote"):
            with tempfile.TemporaryDirectory(prefix="ht3-", dir="/tmp") as folder:
                data = Path(folder) / "data"
                control = [binary / "pg_ctl", "-D", data]
                subprocess.run([binary / "initdb", "-D", data, "-U", "ht3_owner",
                                "--auth-local=trust", "--auth-host=reject", "--encoding=UTF8", "--no-locale"],
                               env=ENV, check=True, stdout=subprocess.DEVNULL)
                try:
                    subprocess.run([*control, "-l", Path(folder) / "server.log", "-o", f"-h '' -k {folder}", "start"], env=ENV, check=True)
                    result = scenario([binary / "psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
                              "-h", folder, "-U", "ht3_owner", "-d", "postgres"], mode, migrations, location)
                    results.append(result)
                finally:
                    if (data / "postmaster.pid").exists():
                        subprocess.run([*control, "stop"], env=ENV, check=True)
        require(results[0], results[1])


if __name__ == "__main__":
    main()
