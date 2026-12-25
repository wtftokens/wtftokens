"""Time complete release processes on an explicitly selected trusted history."""
import json
from pathlib import Path
import statistics
import subprocess
import sys
import time

root = Path(sys.argv[1])
for mode in ("sessions", "status"):
    samples = []
    for _ in range(11):
        start = time.perf_counter()
        output = subprocess.check_output(
            ["target/release/wtftokens", mode, "--json", "--sessions", root]
        )
        samples.append((time.perf_counter() - start) * 1000)
        report = json.loads(output)
        assert report["read_errors"] == 0
        if mode == "sessions":
            assert report["sessions"]
    print(f"{mode}: first {samples[0]:.1f} ms, warm median "
          f"{statistics.median(samples[1:]):.1f} ms, warm max {max(samples[1:]):.1f} ms")

if sys.platform != "win32":
    import os
    import pty
    import select
    import termios

    def first_frame():
        master, slave = pty.openpty()
        try:
            termios.tcsetwinsize(slave, (24, 80))
            start = time.perf_counter()
            with subprocess.Popen(
                ["target/release/wtftokens", "--sessions", root],
                stdin=slave, stdout=slave, env=dict(os.environ, TERM="xterm-256color")
            ) as process:
                try:
                    data = b""
                    while b"Tab activity" not in data:
                        assert select.select([master], [], [], 10)[0], "dashboard timeout"
                        data += os.read(master, 8192)
                    elapsed = (time.perf_counter() - start) * 1000
                    os.write(master, b"q")
                    assert process.wait(timeout=5) == 0
                    return elapsed
                finally:
                    process.kill()
        finally:
            os.close(master)
            os.close(slave)

    frames = [first_frame() for _ in range(11)]
    print(f"dashboard: first {frames[0]:.1f} ms, warm median "
          f"{statistics.median(frames[1:]):.1f} ms, warm max {max(frames[1:]):.1f} ms")
