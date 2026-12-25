"""Compare a trusted local tree with report JSON. Print only aggregates."""
from collections import Counter, defaultdict
from datetime import datetime, timezone
import json
from pathlib import Path
import subprocess
import sys
from session_replay import events

binary, directory = sys.argv[1:]
root = Path(directory)
days = defaultdict(Counter)
threads = defaultdict(Counter)
parents = {}
seen = set()
snapshots = {}
for path in root.rglob('*.jsonl'):
    if len(path.relative_to(root).parts) > 4 or not path.is_file() or any(
            p.is_symlink() for p in (path, *path.parents)):
        continue
    thread = None
    for at, kind, payload in events(path):
        if kind == 'session_meta' and thread is None:
            thread = payload['id']
            parents[thread] = payload.get('parent_thread_id')
            created = datetime.fromisoformat(payload['timestamp'].replace('Z', '+00:00'))
        if not thread or at < created or payload.get('thread_id', thread) != thread:
            continue
        if kind == 'event_msg' and payload.get('type') == 'token_count':
            total = ((payload.get('info') or {}).get('total_token_usage') or {}).get('total_tokens')
            if total and (thread not in snapshots or at >= snapshots[thread][0]):
                snapshots[thread] = at, total
        if kind != 'token_usage_record' or payload.get('thread_id') != thread:
            continue
        key = payload['response_id']
        if key in seen:
            continue
        seen.add(key)
        u = payload['usage']
        for group in (days[str(at.astimezone(timezone.utc).date())], threads[thread]):
            group.update(input=u['input_tokens'], cached_input=u['cached_input_tokens'],
                         output=u['output_tokens'], responses=1,
                         total=u['input_tokens'] + u['output_tokens'])

report = json.loads(subprocess.check_output([binary, '--sessions', directory, 'report', '--json']))
assert report['days'] == days, 'day mismatch (retry on a stable tree)'
assert report['total'] == sum(threads.values(), Counter())
def signature(tokens):
    return tuple(sorted(tokens.items()))
rows = report['sessions']
assert Counter(signature(r['tokens']) for r in rows if r['tokens']) == Counter(map(signature, threads.values()))
assert Counter(r['snapshot_total'] for r in rows if r['snapshot_total']) == Counter(
    v for k, (_, v) in snapshots.items() if k not in threads)
linked = [v for k, v in threads.items() if parents[k] in parents]
assert report['subagent_total'] == (sum(linked, Counter()) or None)
print(len(days), 'days', len(threads), 'detailed threads', len(linked), 'linked', report['total'])
