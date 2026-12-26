"""Synthetic smart monitor frames. No provider settings or external helpers."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from watcher import close_pipe


def stamp(t):
    return datetime.fromtimestamp(t, timezone.utc).isoformat()


with tempfile.TemporaryDirectory() as root:
    now = int(time.time())
    for folder in ["sessions", "projects"]:
        directory = Path(root) / folder
        directory.mkdir()
        codex = folder == "sessions"
        baseline = 30000 if codex else 80000
        for n in [1, 2]:
            name = "private-%s" % n
            with (directory / (name + ".jsonl")).open("w") as stream:
                if codex:
                    print(json.dumps(dict(type="session_meta", timestamp=stamp(now-300000),
                                          payload=dict(id=name))), file=stream)
                samples = [(now-day*86400-i*600, baseline) for day in [1, 2] for i in range(12)] if n == 1 else []
                samples += [(now-130, 50000), (now-65, 50000), (now, 50000)] if n == 1 else [(now, 999999)]
                for i, (at, amount) in enumerate(samples):
                    rid = name + str(i)
                    usage = dict(input_tokens=amount, cached_input_tokens=0, output_tokens=0)
                    if codex:
                        event = dict(type="token_usage_record", timestamp=stamp(at),
                                     payload=dict(thread_id=name, turn_id="turn", response_id=rid,
                                                  model="mock", usage=usage))
                    else:
                        event = dict(type="assistant", sessionId=name, timestamp=stamp(at),
                                     message=dict(id=rid, usage=usage))
                    print(json.dumps(event), file=stream)
    args = [sys.argv[1], "menu-watch", "--claude-chats", "--chat-links", "--smart", "--tokens", "50000"]
    with subprocess.Popen(args, stdout=subprocess.PIPE,
                          env=dict(os.environ, CODEX_HOME=root, CLAUDE_CONFIG_DIR=root)) as proc:
        try:
            line = proc.stdout.readline()
            assert b"private" not in line
            frame = json.loads(line)
            assert "away" not in frame
            activity = frame["activity"]
            for key, base in [("codex", 30000), ("claude", 80000)]:
                assert activity[key]["periods"] == 24 and activity[key]["median"] == base, activity
                assert not activity[key+"Idle"]
            assert frame["claude"] is None
            assert len(frame["codex"]) == 1 and frame["codex"][0]["reason"] == "unusual"
            assert frame["codex"][0]["tokens"] == 150000
        finally:
            close_pipe(proc)
    with subprocess.Popen([sys.argv[1], "menu-watch", "--away", "50000"], stdout=subprocess.PIPE,
                          env=dict(os.environ, CODEX_HOME=root, CLAUDE_CONFIG_DIR=root)) as proc:
        try:
            for _ in range(2):
                line = proc.stdout.readline()
                assert b"private" not in line
                frame = json.loads(line)
                assert frame["codex"] is None and frame["claude"] is None and not frame["windows"]
                for provider in ["codex", "claude"]:
                    rows = frame["away"][provider]
                    assert len(rows) == 2
                    assert all(row["at"] == now and row["title"] is None and "id" not in row for row in rows)
                    assert [row["reason"] for row in rows if row["reason"]] == (["unusual"] if provider == "codex" else [])
        finally:
            close_pipe(proc)
print("Independent shadow observations across both providers passed")
print("Separate profiles, single-response suppression and sustained spike passed")

with tempfile.TemporaryDirectory() as root:
    sessions = Path(root) / "sessions"
    sessions.mkdir()
    (Path(root) / "projects").mkdir()
    now = int(time.time())
    log = sessions / "chat.jsonl"
    log.write_text(json.dumps(dict(type="session_meta", timestamp=stamp(now-600),
                                   payload=dict(id="private"))) + "\n")
    args = [sys.argv[1], "menu-watch", "--codex-limits", "--claude-chats", "--smart", "--tokens", "50000"]
    with subprocess.Popen(args, stdout=subprocess.PIPE,
                          env=dict(os.environ, CODEX_HOME=root, CLAUDE_CONFIG_DIR=root)) as proc:
        try:
            def frame():
                return json.loads(proc.stdout.readline())

            def append(total, used):
                limit = dict(window_minutes=300, used_percent=used, resets_at=now+600)
                payload = dict(type="token_count", rate_limits=dict(primary=limit),
                               info=dict(total_token_usage=dict(total_tokens=total)))
                with log.open("a") as stream:
                    print(json.dumps(dict(type="event_msg", timestamp=stamp(time.time()), payload=payload)), file=stream)

            first = frame()["activity"]
            assert not first["codexIdle"] and not first["claudeIdle"]
            append(0, 10)
            quiet = frame()
            assert quiet["activity"]["codexIdle"] and quiet["windows"][0]["reading"]["used"] == 10
            append(5000, 17)
            assert not frame()["activity"]["codexIdle"]
        finally:
            close_pipe(proc)
print("Quota-only update, missing provider and local counter change passed")
