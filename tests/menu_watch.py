"""Synthetic pipe regression for W alerts, without notification helpers."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
import time


def stamp(at):
    return datetime.fromtimestamp(at, timezone.utc).isoformat()


def read(process):
    assert select.select([process.stdout], [], [], 12)[0], "watcher stalled"
    line = process.stdout.readline()
    assert b"private" not in line
    return json.loads(line)


with tempfile.TemporaryDirectory() as root:
    base = Path(root)
    projects = base / "projects"
    projects.mkdir()
    codex = base / "sessions"
    codex.mkdir()
    now = int(time.time())
    limit = {"window_minutes": 300, "used_percent": 90, "resets_at": now + 600}
    row = {"timestamp": stamp(now), "type": "event_msg",
           "payload": {"type": "token_count", "rate_limits": {"primary": limit}}}
    (codex / "chat.jsonl").write_text(json.dumps(row) + "\n")
    with (projects / "private.jsonl").open("w") as stream:
        for age in [130, 65, 0]:
            event = {"type": "assistant", "sessionId": "private", "timestamp": stamp(now-age),
                     "message": {"id": "private-%d" % age,
                                 "usage": {"input_tokens": 20000, "output_tokens": 200}}}
            print(json.dumps(event), file=stream)
    args = [sys.argv[1], "menu-watch", "--codex-limits", "--claude-chats",
            "--sustained", "--tokens", "50000"]
    with subprocess.Popen(args, stdout=subprocess.PIPE,
                          env=dict(os.environ, CODEX_HOME=root, CLAUDE_CONFIG_DIR=root)) as process:
        try:
            first = read(process)
            assert first["claude"] == 60600 and first["codex"] is None
            assert first["windows"][0]["reading"]["minutes"] == 300
            assert read(process)["claude"] is None
        finally:
            process.terminate()
print("Menu pipe, mixed providers and sustained alert cooldown passed")
