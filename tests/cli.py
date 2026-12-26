"""Exercise the public command surface in an isolated home. Never send OS alerts."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def run(*args, ok=True):
    result = subprocess.run([sys.argv[1], *args], env=env, capture_output=True, timeout=15)
    assert (result.returncode == 0) == ok, args
    assert b"private" not in result.stdout + result.stderr
    return result.stdout.decode()


def stamp(offset):
    return datetime.fromtimestamp(now + offset, timezone.utc).isoformat()


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    env = dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp)
    sessions = base / "sessions"
    projects = base / "projects"
    sessions.mkdir()
    projects.mkdir()
    assert "No supported" in run("status")
    assert "No detailed" in run("report")
    assert "No matching" in run("report", "--claude")
    run("report", "--day", "2025-02-29", ok=False)
    run("--warn-at", "101", ok=False)
    run("menu-watch", "--smart", ok=False)
    now = int(time.time())
    for i in range(8):
        name = f"private-{i}"
        meta = dict(id=name)
        if i in (1, 2):
            meta["parent_thread_id"] = "private-0"
        rows = [dict(timestamp=stamp(-120), type="session_meta", payload=meta)]
        if i < 6:
            usage = dict(input_tokens=1200, cached_input_tokens=100, output_tokens=30)
            rows.append(dict(timestamp=stamp(-10), type="token_usage_record", payload=dict(
                thread_id=name, turn_id="private", response_id=name, model="mock", usage=usage)))
        if i == 6:
            for age, used in [(45, 10), (15, 15)]:
                limits = dict(primary=dict(window_minutes=300, used_percent=used, resets_at=now + 600),
                              secondary=dict(window_minutes=10080, used_percent=40, resets_at=now-4))
                rows.append(dict(timestamp=stamp(-age), type="event_msg", payload=dict(type="token_count",
                                 rate_limits=limits, info=dict(total_token_usage=dict(total_tokens=55)))))
        (sessions / (name + ".jsonl")).write_text("".join(json.dumps(r)+"\n" for r in rows))
    assert "8 threads" in run("sessions")
    assert len(json.loads(run("sessions", "--json"))["sessions"]) == 8
    assert "7,380 tokens" in run("report")
    assert "2,460 from linked" in run("report")
    assert "depth 1" in run("report", "--by", "subagent")
    full = run("report", "--by", "session")
    assert "snapshot only" in full and "no detailed usage" in full
    assert "7,380" in run("report", "--by", "day")
    assert "No detailed" in run("report", "--day", "2001-01-01")
    assert len(json.loads(run("report", "--by", "subagent", "--json"))["sessions"]) == 2
    assert not json.loads(run("report", "--by", "day", "--json"))["sessions"]
    status = run("--plain")
    assert "85.0% left" in status and "Reset passed" in status and "points" in status
    assert len(json.loads(run("status", "--json"))["windows"]) == 2
    (sessions / "bad.jsonl").write_text('{"type":"token_count",\n')
    assert "Incomplete data" in run("status")
    (projects / "private.jsonl").write_text(json.dumps(dict(type="assistant", timestamp=stamp(-2),
        sessionId="private", message=dict(id="private", usage=dict(input_tokens=2000, output_tokens=10))))+"\n")
    assert "2,010 tokens" in run("report", "--claude")
    assert json.loads(run("report", "--claude", "--json"))["total"]["responses"] == 1
    run("report", "--sessions", str(base / "missing"), ok=False)
print("CLI summaries, dates, grouping, snapshots, limits and privacy passed")
