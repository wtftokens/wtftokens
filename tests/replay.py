"""Independent reference for checking the Rust CLI against Codex snapshots."""
import argparse
from collections import defaultdict
from datetime import datetime
import json
import math
from pathlib import Path
import time

MAX = 1024 * 1024


def samples(file):
    while True:
        line = file.readline(MAX + 1)
        if not line:
            return
        if len(line) > MAX:
            while line and not line.endswith(b'\n'):
                line = file.readline(MAX + 1)
            continue
        if not line.endswith(b'\n') or b'token_count' not in line:
            continue
        try:
            event = json.loads(line)
            payload = event['payload']
            if event['type'] != 'event_msg' or payload['type'] != 'token_count':
                continue
            limits = payload.get('rate_limits') or {}
            if limits.get('limit_id', 'codex') != 'codex':
                continue
            at = int(datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00')).timestamp())
            for name in ('primary', 'secondary'):
                w = limits.get(name) or {}
                minutes = w.get('window_minutes')
                if minutes not in (300, 10080):
                    continue
                used, reset = w.get('used_percent'), w.get('resets_at')
                if 0 <= used <= 100 and math.isfinite(used) and at < reset:
                    yield minutes, at, used, reset
        except (ValueError, KeyError, TypeError, AttributeError, RecursionError, OverflowError):
            continue


def report(events, now):
    windows = defaultdict(dict)
    for minutes, at, used, reset in events:
        if at <= now and (used, reset) > windows[minutes].get(at, (-1, 0)):
            windows[minutes][at] = used, reset
    for minutes, data in sorted(windows.items()):
        end = max(data)
        used, reset = data[end]
        start, base = end, used
        for t in sorted(data, reverse=True):
            value, boundary = data[t]
            if end - t > 600 or abs(reset - boundary) > 60 or boundary <= end or value > base:
                break
            start, base = t, value
        warning = None
        if now < reset and now - end <= 120:
            for threshold, label in [(100, 'limit reached'), (95, 'critical'), (90, 'low allowance')]:
                if used >= threshold:
                    warning = label
                    break
            if not warning and minutes == 10080 and used >= base + 5:
                warning = 'rapid usage'
        yield dict(reading=dict(minutes=minutes, at=end, used=used, reset=reset),
                   warning=warning, expired=now >= reset, age_seconds=now-end,
                   rise_points=used-base, span_seconds=end-start)


def verify():
    with (Path(__file__).parent / 'fixtures/example.jsonl').open('rb') as f:
        events = list(samples(f))
    assert len(events) == 8
    expected = [None, 'rapid usage', 'rapid usage', 'low allowance', 'critical', 'limit reached', None]
    for i, label in enumerate(expected, 2):
        rows = list(report(events[:i], events[i-1][1]))
        assert len(rows) == 2 and rows[1]['warning'] == label
    assert list(report(reversed(events), events[-1][1])) == rows
    assert list(report(events[:5], events[4][1]+121))[1]['warning'] is None
    assert all(row['expired'] for row in report(events, 1800000000))
    print('Reference checks passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('directory', nargs='?', type=Path)
    args = parser.parse_args()
    if not args.directory:
        verify()
    else:
        events = []
        for depth in range(4):
            for path in args.directory.glob('*/' * depth + '*.jsonl'):
                if path.is_symlink() or not path.is_file() or any(p.is_symlink() for p in path.parents):
                    continue
                with path.open('rb') as f:
                    events.extend(samples(f))
        print(json.dumps(list(report(events, int(time.time())))))
