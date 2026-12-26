"""Synthetic pipe regression for W alerts, without notification helpers."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, TimeoutError
import subprocess
import sys
import tempfile
import time
from watcher import close_pipe


def stamp(at):
    return datetime.fromtimestamp(at, timezone.utc).isoformat()


def read(process):
    # Windows select() accepts sockets only. Kill a stalled child before joining.
    with ThreadPoolExecutor(max_workers=1) as worker:
        try:
            line = worker.submit(process.stdout.readline).result(timeout=12)
        except TimeoutError:
            process.kill()
            raise AssertionError("watcher stalled") from None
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
            close_pipe(process)
print("Menu pipe, mixed providers and sustained alert cooldown passed")

with tempfile.TemporaryDirectory() as root:
    base = Path(root)
    projects = base / "projects" / "demo"
    codex = base / "sessions"
    codex.mkdir()
    now = int(time.time())
    ids = ["12345678-1234-4321-8123-%012d" % n for n in range(5)]
    helper = projects / ids[3] / "subagents"
    helper.mkdir(parents=True)
    (projects / (ids[3]+".jsonl")).write_text(json.dumps({
        "type": "custom-title", "sessionId": ids[3], "customTitle": "Claude garden"})+"\n")
    (helper / "agent.jsonl").write_text(json.dumps({
        "type": "assistant", "sessionId": ids[3], "isSidechain": True,
        "timestamp": stamp(now), "message": {"id": "private", "usage": {
            "input_tokens": 66000, "output_tokens": 100}}})+"\n")
    (base / "session_index.jsonl").write_text("".join(
        json.dumps({"id": ids[n], "thread_name": title})+"\n"
        for n, title in [(0, "old"), (0, "Codex\u202e  trip"), (2, "helper"), (4, "Second")]))
    def write_chat(n, parent=None, count=0):
        meta = {"id": ids[n]}
        if parent is not None:
            meta["parent_thread_id"] = ids[parent]
        records = [{"type": "session_meta", "timestamp": stamp(now-1), "payload": meta}]
        if count:
            records.append({"type": "token_usage_record", "timestamp": stamp(now),
                            "payload": {"thread_id": ids[n], "turn_id": "one", "response_id": "private",
                                        "model": "mock", "usage": {"input_tokens": count,
                                        "cached_input_tokens": 0, "output_tokens": 100}}})
        (codex / ("rollout-"+ids[n]+".jsonl")).write_text("".join(json.dumps(r)+"\n" for r in records))
    write_chat(0)
    write_chat(1, 0)
    write_chat(2, 1, 90000)
    args = [sys.argv[1], "menu-watch", "--claude-chats", "--chat-links", "--tokens", "50000"]
    for titles in [False, True]:
        with subprocess.Popen(args+(["--titles"] if titles else []), stdout=subprocess.PIPE,
                              env=dict(os.environ, CODEX_HOME=root, CLAUDE_CONFIG_DIR=root)) as process:
            try:
                first = read(process)
                for key, name, uid, total in [("codex", "Codex trip", ids[0], 90100),
                                              ("claude", "Claude garden", ids[3], 66100)]:
                    assert first[key] == [dict(id=uid, title=name if titles else None, helper=True, tokens=total)], key
                if titles:
                    write_chat(4, count=51000)
                    second = read(process)
                    assert second["codex"] == [dict(id=ids[4], title="Second", helper=False, tokens=51100)]
                    assert second["claude"] is None
            finally:
                close_pipe(process)
print("Chat links, private mode, nested helpers and overlapping alerts passed")
