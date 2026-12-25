"""Exercise the compiled watcher with a late baseline and unchanged latest reading."""
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def event(at, used):
    return json.dumps({
        "timestamp": datetime.fromtimestamp(at, timezone.utc).isoformat(),
        "type": "event_msg",
        "payload": {"type": "token_count", "rate_limits": {"secondary": {
            "window_minutes": 10080, "used_percent": used, "resets_at": now + 600,
        }}},
    }) + "\n"


with tempfile.TemporaryDirectory() as root:
    path = Path(root) / "events.jsonl"
    output = Path(root) / "updates"
    now = int(time.time())
    path.write_text(event(now, 94))
    with output.open("wb") as stream, subprocess.Popen(
        [sys.argv[1], "watch", "--json", "--sessions", root], stdout=stream
    ) as process:
        try:
            for expected in [0, 7]:
                deadline = time.monotonic() + 10
                while True:
                    lines = output.read_bytes().splitlines(keepends=True)
                    if lines and lines[-1].endswith(b"\n"):
                        row = json.loads(lines[-1])["windows"][0]
                        if row["rise_points"] == expected:
                            assert row["warning"] == "low allowance"
                            break
                    assert process.poll() is None and time.monotonic() < deadline
                    time.sleep(0.05)
                if expected == 0:
                    with path.open("a") as writer:
                        writer.write(event(now - 60, 87))
        finally:
            process.kill()
