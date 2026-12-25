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
