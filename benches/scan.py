"""Warm filesystem scan throughput. Uses 100 MB of synthetic data via hard links."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time

binary = Path("target/release/wtftokens")
sample = Path("tests/fixtures/example.jsonl").read_bytes().replace(b"2026-12-31", b"2025-12-31")
prefix = b'{"type":"message","text":"'
suffix = b'"}\n'
message = prefix + b'x' * (1000 - len(prefix + suffix)) + suffix
block = (message * 998 + sample).ljust(999999, b' ') + b'\n'
assert len(block) == 1000000

with tempfile.TemporaryDirectory() as root:
    base = Path(root) / "0.jsonl"
    with base.open("wb") as output:
        for _ in range(100):
            output.write(block)
    for index in range(100):
        if index:
            os.link(base, Path(root) / f"{index}.jsonl")
        if index + 1 in (1, 10, 50, 100):
            start = time.perf_counter()
            report = json.loads(subprocess.check_output(
                [binary, "status", "--sessions", root, "--json"]
            ))
            elapsed = time.perf_counter() - start
            assert report["read_errors"] == report["skipped_records"] == 0
            assert len(report["windows"]) == 2
            print(f"{(index + 1) * 100:5} MB  {elapsed:.3f} s", flush=True)
