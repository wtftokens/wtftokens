"""Unix pseudo-terminal smoke test with synthetic quota and private file names."""
from datetime import datetime, timezone
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time


def resize(fd, width, height):
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", height, width, 0, 0))


def until(fd, target):
    deadline = time.monotonic() + 5
    output = b""
    while target not in output:
        assert time.monotonic() < deadline, "terminal timeout"
        if select.select([fd], [], [], .1)[0]:
            output += os.read(fd, 8192)
    assert b"secret" not in output
    return output


def check(root, interrupt):
    master, slave = pty.openpty()
    resize(slave, 82, 23)
    before = termios.tcgetattr(slave)
    env = dict(os.environ, TERM="xterm-256color", NO_COLOR="1")
    try:
        with subprocess.Popen([sys.argv[1], "--sessions", root], stdin=slave,
                              stdout=slave, env=env) as process:
            try:
                frame = until(master, b"Tab activity")
                assert all(word not in frame for word in (b"root", b"child", b"depth", b"nested"))
                assert b"#" not in frame and b"skipped" not in frame
                assert (b"Last activity" if interrupt else b"Running time") in frame
                assert (b"0 active" if interrupt else b"1 active") in frame
                if not interrupt:
                    assert b"Repeated failures" in frame
                assert b"Reset in" in frame and b"UTC" in frame
                assert b"Weekly" in frame and b"low allowance" in frame and b"5 hours" in frame
                assert not re.search(rb"\x1b\[[0-9;]*m", frame)
                if not interrupt:
                    print(re.sub(rb"\x1b\[[0-9;?]*[a-zA-Z]", b"\n", frame).decode().replace("\n\n", "\n").strip())
                os.write(master, b"d")
                details = until(master, b"d back")
                assert b"Records skipped" in details and b"Over 1 MiB" in details
                os.write(master, b"d")
                until(master, b"Tab activity")
                os.write(master, b"\t")
                frame = until(master, "1–3 of 3".encode())
                assert all(key in frame for key in (b"THREAD", b"STATE", b"FAILED", b"AGE", b"t tree"))
                assert b"#" in frame
                assert b"3 threads" in frame and b"1 nested" in frame
                os.write(master, b"t")
                tree = until(master, b"t recent")
                assert b"Session tree" in tree and b"depth 2" in tree
                if not interrupt:
                    assert b"retry loop?" in tree
                    write_event("leaf", now, "event_msg", {
                        "type": "task_complete", "turn_id": "secret-turn"})
                    recovered = until(master, b"completed")
                    assert b"retry loop?" not in recovered
                resize(slave, 40, 12)
                os.kill(process.pid, signal.SIGWINCH)
                # Wait for the compact layout before sending input. A resize
                # signal and a simultaneous keypress can race on Linux.
                until(master, b"wtftokens   Session tree")
                os.write(master, b"\t")
                frame = until(master, b"Tab activity")
                assert b"Last activity" in frame and b"#" not in frame
                assert b"Weekly" in frame and "━".encode() not in frame
                if interrupt:
                    process.terminate()
                else:
                    os.write(master, b"q")
                until(master, b"\x1b[?1049l")
                assert process.wait(timeout=3) == 0
                assert termios.tcgetattr(slave) == before
            finally:
                process.kill()
    finally:
        os.close(master)
        os.close(slave)


def write_event(name, at, kind, payload):
    with (Path(root) / (name + ".jsonl")).open("a") as f:
        print(json.dumps({"timestamp": datetime.fromtimestamp(at, timezone.utc).isoformat(),
                          "type": kind, "payload": payload}), file=f)


def check_usage(root, cache):
    start = int(time.time()) - 150
    write_event("usage", start, "session_meta", {"id": "secret-thread"})
    write_event("usage", start, "event_msg", {"type": "task_started", "turn_id": "secret-turn"})
    for i in range(8 if cache else 12):
        write_event("usage", start + 12 * (i + 1) + (48 if cache else 0), "token_usage_record", {
            "thread_id": "secret-thread", "turn_id": "secret-turn", "response_id": str(i),
            "model": "secret-model", "usage": {"input_tokens": 10000,
                "cached_input_tokens": 9000 if cache and i < 5 else 0, "output_tokens": 500}})
    master, slave = pty.openpty()
    resize(slave, 82, 23)
    try:
        with subprocess.Popen([sys.argv[1], "--sessions", root], stdin=slave, stdout=slave,
                              env=dict(os.environ, TERM="xterm-256color")) as process:
            try:
                frame = until(master, b"Tab activity")
                assert (b"Cache drop" if cache else b"Possible runaway") in frame
                assert b"#" not in frame
                os.write(master, b"\t")
                detail = until(master, b"Tab quota")
                assert (b"cache drop" if cache else b"runaway?") in detail
                assert (b"Cache reuse" if cache else b"12 responses") in detail
                write_event("usage", int(time.time()), "event_msg",
                            {"type": "task_complete", "turn_id": "secret-turn"})
                until(master, b"completed")
                os.write(master, b"\t")
                frame = until(master, b"Tab activity")
                assert b"Cache drop" not in frame and b"Possible runaway" not in frame
                os.write(master, b"q")
                assert process.wait(timeout=3) == 0
            finally:
                process.kill()
    finally:
        os.close(master)
        os.close(slave)


for cache in (False, True):
    with tempfile.TemporaryDirectory() as root:
        check_usage(root, cache)


with tempfile.TemporaryDirectory() as root:
    now = int(time.time())
    with (Path(root) / "secret.jsonl").open("w") as f:
        for at, weekly, short in [(now - 480, 86, 36), (now, 92, 38)]:
            limits = {key: {"used_percent": used, "window_minutes": minutes,
                            "resets_at": now + minutes * 30}
                      for key, used, minutes in [("primary", short, 300), ("secondary", weekly, 10080)]}
            print(json.dumps({"timestamp": datetime.fromtimestamp(at, timezone.utc).isoformat(),
                              "type": "event_msg", "payload": {"type": "token_count",
                              "rate_limits": limits}}), file=f)
    for name, parent in [("root", None), ("child", "root"), ("leaf", "child")]:
        write_event(name, now - 20, "session_meta", {
            "id": name, "parent_thread_id": parent,
            "timestamp": datetime.fromtimestamp(now - 20, timezone.utc).isoformat()})
    write_event("leaf", now - 10, "event_msg", {"type": "task_started", "turn_id": "secret-turn"})
    for i in range(3):
        write_event("leaf", now - 5 + i, "event_msg", {
            "type": "item_completed", "thread_id": "leaf", "turn_id": "secret-turn",
            "item": {"type": "CommandExecution", "id": str(i), "status": "failed",
                     "exit_code": 1, "command": ["secret-command"]}})
    check(root, False)
    check(root, True)
