"""Independent aggregate comparison. Never print session data or identifiers."""
from collections import Counter, defaultdict
from datetime import datetime
import json
from pathlib import Path
import subprocess
import sys

LIMIT = 1024 * 1024


def events(path):
    with path.open('rb') as stream:
        while line := stream.readline(LIMIT + 1):
            if len(line) > LIMIT:
                while line and not line.endswith(b'\n'):
                    line = stream.readline(LIMIT + 1)
                continue
            if not line.endswith(b'\n'):
                break
            try:
                event = json.loads(line)
                at = datetime.fromisoformat(event['timestamp'].replace('Z', '+00:00'))
                yield at, event['type'], event['payload']
            except (KeyError, TypeError, ValueError, RecursionError, AttributeError):
                continue


def reference(root):
    parents = {}
    turns = defaultdict(set)
    attempts = defaultdict(dict)
    for path in root.rglob('*.jsonl'):
        if any(p.is_symlink() for p in (path, *path.parents)) or not path.is_file():
            continue
        if len(path.relative_to(root).parts) > 4:
            continue
        thread = None
        for at, kind, payload in events(path):
            if kind == 'session_meta' and thread is None:
                thread = payload['id']
                parents[thread] = payload.get('parent_thread_id')
                created = datetime.fromisoformat(payload['timestamp'].replace('Z', '+00:00'))
            if not thread or kind != 'event_msg' or at < created:
                continue
            if payload.get('thread_id', thread) != thread:
                continue
            turn = payload.get('turn_id')
            if not turn:
                continue
            if payload.get('type') in ('task_started', 'task_complete', 'turn_aborted'):
                turns[thread].add(turn)
            item = payload.get('item', {})
            if (payload.get('type') != 'item_completed' or payload.get('thread_id') != thread
                    or item.get('type') != 'CommandExecution'):
                continue
            failed = item.get('status') == 'failed' and item.get('exit_code') not in (None, 0)
            # Keep only a process-randomized hash of argv and cwd.
            fingerprint = hash((tuple(item.get('command') or []), item.get('cwd')))
            attempts[thread].setdefault(item['id'], (at, turn, fingerprint, failed))

    children = Counter(parents.values())
    result = Counter()
    for thread in parents:
        chain = set()
        ancestor = thread
        while ancestor in parents and ancestor not in chain:
            chain.add(ancestor)
            ancestor = parents[ancestor]
        depth = len(chain) - 1 if ancestor is None else None
        cmds = sorted(attempts[thread].values())
        episodes = 0
        previous = False
        for a, b, c in zip(cmds, cmds[1:], cmds[2:]):
            hit = (a[1:] == b[1:] == c[1:] and c[-1] and a[0] < b[0] < c[0]
                   and (c[0] - a[0]).total_seconds() <= 120)
            episodes += int(hit and not previous)
            previous = hit
        result[depth, children[thread], len(turns[thread]), len(cmds),
               sum(cmd[-1] for cmd in cmds), episodes] += 1
    return result


if __name__ == '__main__':
    root = Path(sys.argv[2])
    expected = reference(root)
    report = json.loads(subprocess.check_output(
        [sys.argv[1], 'sessions', '--json', '--sessions', root]))
    rows = report['sessions']
    actual = Counter((r['depth'], r['children'], r['turns'], r['commands'],
                      r['failures'], r['failure_loops']) for r in rows)
    assert expected == actual, 'Aggregate mismatch or concurrent append. Retry on a stable tree.'
    print('Matched threads', len(rows), 'skips', report['skipped_records'],
          'read errors', report['read_errors'])
    print({k: sum(r[k] for r in rows) for k in
           ('children', 'turns', 'commands', 'failures', 'failure_loops', 'partial')})
