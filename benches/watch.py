"""macOS release benchmark. Uses synthetic data and ps for the child only."""
import datetime
import json
import math
from pathlib import Path
import random
import select
import statistics
import subprocess
import tempfile
import time

binary = "target/release/wtftokens"


def sample(process):
    line = subprocess.check_output(
        ["ps", "-p", str(process.pid), "-o", "time=", "-o", "rss="], text=True
    )
    cpu, rss = line.split()
    minutes, seconds = cpu.split(":")
    return int(minutes) * 60 + float(seconds), int(rss) / 1024


def receive(process, expected):
    assert select.select([process.stdout], [], [], 10)[0], "watch timeout"
    report = json.loads(process.stdout.readline())
    assert report["windows"][0]["reading"]["used"] == expected
    assert not report["read_errors"] and not report["skipped_records"]


def append(path, used):
    now = datetime.datetime.now(datetime.timezone.utc)
    event = {"timestamp": now.isoformat(), "type": "event_msg", "payload": {
        "type": "token_count", "rate_limits": {"primary": {
            "used_percent": used, "window_minutes": 10080, "resets_at": reset}}}}
    with path.open("a") as f:
        print(json.dumps(event), file=f)


with tempfile.TemporaryDirectory() as root:
    reset = int(time.time()) + 86400
    record = b'{"type":"response_item","text":"' + b'x' * 4061 + b'"}\n'
    for i in range(240):
        path = Path(root) / f'{i}.jsonl'
        path.write_bytes(record * 1024)
    append(path, 1)
    args = ["--json", "--sessions", root]
    starts = []
    for _ in range(6):
        start = time.monotonic()
        subprocess.run([binary, "status", *args], check=True, stdout=subprocess.DEVNULL)
        starts.append(round(1000 * (time.monotonic() - start), 1))
    print("startup ms", starts, "warm median", statistics.median(starts[1:]), flush=True)
    with subprocess.Popen([binary, "watch", *args], stdout=subprocess.PIPE) as process:
        try:
            receive(process, 1)
            start_cpu, rss = sample(process)
            start = time.monotonic()
            time.sleep(15)
            end_cpu, idle = sample(process)
            print("idle CPU %", round(100 * (end_cpu-start_cpu)/(time.monotonic()-start), 3),
                  "idle RSS MiB", idle, flush=True)
            delays = []
            rng = random.Random(17)
            for value in range(2, 32):
                time.sleep(rng.random())
                start = time.monotonic()
                append(path, value)
                receive(process, value)
                delays.append(round(1000 * (time.monotonic() - start), 1))
                rss = max(rss, sample(process)[1])
            print("latency ms median", statistics.median(delays), "p95",
                  sorted(delays)[math.ceil(.95*len(delays))-1], "max sampled RSS MiB", rss)
        finally:
            process.kill()

    # Exercise the actual alternate screen as well as the JSON monitor.
    import pty
    import os
    import termios
    master, slave = pty.openpty()
    try:
        termios.tcsetwinsize(slave, (24, 80))
        with subprocess.Popen([binary, "watch", "--sessions", root], stdin=slave,
                              stdout=slave, env=dict(os.environ, TERM="xterm-256color")) as process:
            try:
                data = b""
                while b"Tab activity" not in data:
                    assert select.select([master], [], [], 5)[0]
                    data += os.read(master, 8192)
                start_cpu, rss = sample(process)
                start = time.monotonic()
                while time.monotonic() - start < 15:
                    if select.select([master], [], [], .5)[0]:
                        os.read(master, 8192)
                end_cpu, idle = sample(process)
                print("dashboard idle CPU %", round(100 * (end_cpu-start_cpu)/(time.monotonic()-start), 3),
                      "idle RSS MiB", idle)
                os.write(master, b"q")
                assert process.wait(timeout=3) == 0
            finally:
                process.kill()
    finally:
        os.close(master)
        os.close(slave)
