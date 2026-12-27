"""Check public imports and the exact downstream dependency graph."""
from pathlib import Path
import subprocess
import tomllib

root = Path(__file__).resolve().parents[1]
consumer = root / "scripts/consumer"
name = tomllib.loads((root / "gleam.toml").read_text())["name"]


def packages(folder):
    data = tomllib.loads((folder / "manifest.toml").read_text())
    return {p["name"]: p for p in data["packages"]}


subprocess.run(["gleam", "build", "--warnings-as-errors"], cwd=consumer, check=True)
graph = packages(consumer)
target = graph.pop(name)
if target["source"] != "local" or (consumer / target["path"]).resolve() != root:
    raise SystemExit("The consumer must build the current checkout")
direct = tomllib.loads((root / "gleam.toml").read_text())["dependencies"]
if set(target["requirements"]) != set(direct):
    raise SystemExit("Consumer lock has stale local package dependencies")
locked = packages(root)
for key, source in graph.items():
    if source != locked.get(key):
        raise SystemExit(f"Consumer resolution differs for {key}")
if "dream_agent_voice" in graph:
    raise SystemExit("HTTP must build without the optional voice companion")
print("Verified public consumer", name, sorted(graph))
subprocess.run(["gleam", "test"], cwd=consumer, check=True)
