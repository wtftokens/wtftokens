"""Independent reference for a trusted Claude Code tree. Print aggregates only."""
import json
import subprocess
import sys
from collections import Counter, defaultdict
from datetime import datetime, timezone
from pathlib import Path

binary, directory = sys.argv[1:]
root = Path(directory)
records = {}
conflicts = set()
limit = 1024 * 1024
for path in root.rglob("*.jsonl"):
    parts = path.relative_to(root).parts
    if len(parts) > 4 or (len(parts) == 4 and parts[-2] != "subagents"):
        continue
    if any(x.is_symlink() for x in (path, *path.parents)) or not path.is_file():
        continue
    with path.open("rb") as f:
        while raw := f.readline(limit + 1):
            if len(raw) > limit:
                while raw and not raw.endswith(b"\n"):
                    raw = f.readline(limit + 1)
                continue
            if not raw.endswith(b"\n") or b"input_tokens" not in raw:
                continue
            try:
                event = json.loads(raw)
                if event["type"] != "assistant":
                    continue
                message = event["message"]
                key = message["id"]
                u = message["usage"]
                read = u.get("cache_read_input_tokens", 0)
                size = u["input_tokens"] + read + u.get("cache_creation_input_tokens", 0)
                out = u["output_tokens"]
                stamp = datetime.fromisoformat(event["timestamp"].replace("Z", "+00:00"))
                thread = event["sessionId"]
            except (ValueError, KeyError, TypeError, RecursionError):
                continue
            if size + out == 0 or stamp > datetime.now(timezone.utc):
                continue
            helper = bool(event.get("agentId") or event.get("isSidechain") or path.parent.name == "subagents")
            if key in records:
                if records[key][:2] != (thread, helper):
                    conflicts.add(key)
                if records[key][2] > stamp:
                    continue
            records[key] = thread, helper, stamp, size, read, out

days = defaultdict(Counter)
children = Counter()
for k, (_, helper, stamp, size, read, out) in records.items():
    if k in conflicts:
        continue
    usage = Counter(responses=1, input=size, cached_input=read, output=out, total=size + out)
    days[str(stamp.astimezone(timezone.utc).date())] += usage
    if helper:
        children += usage
report = json.loads(subprocess.check_output([binary, "report", "--claude", "--sessions", directory, "--json"]))
assert report["days"] == days, "day mismatch"
assert report["subagent_total"] == (children or None)
assert report["total"] == (sum(days.values(), Counter()) or None)
assert report["conflicts"] == len(conflicts)
print("Verified", len(days), "days,", len(records)-len(conflicts), "responses,", children["responses"], "helper responses,",len(conflicts),"conflicts")
