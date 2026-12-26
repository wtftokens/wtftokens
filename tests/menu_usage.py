"""Check interval boundaries, grouping and opt-in destinations with synthetic data."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

now = int(time.time())
uid = "12345678-1234-4321-8123-000000000001"
child = "12345678-1234-4321-8123-000000000002"


def stamp(age):
    return datetime.fromtimestamp(now - age, timezone.utc).isoformat()


def write(path, rows):
    path.write_text("".join(json.dumps(row) + "\n" for row in rows))


with tempfile.TemporaryDirectory() as tmp:
    base = Path(tmp)
    projects = base / "projects" / "test"
    codex = base / "sessions"
    projects.mkdir(parents=True)
    codex.mkdir()
    quota = [dict(at=now-age, minutes=10080, used=used, reset=now+3600)
             for age, used in [(1300, 19), (100, 27)]]
    events = [dict(timestamp=stamp(3000), type="session_meta", payload=dict(id=uid))]
    for r in quota:
        secondary = dict(window_minutes=10080, used_percent=r["used"], resets_at=r["reset"])
        events.append(dict(timestamp=stamp(now-r["at"]), type="event_msg",
                           payload=dict(type="token_count", rate_limits=dict(secondary=secondary))))
    assistants = []
    helper = [dict(timestamp=stamp(2000), type="session_meta", payload=dict(id=child, parent_thread_id=uid))]
    for age in [1300, 500, 100, 99]:
        sub = age == 500
        usage = dict(input_tokens=120, cached_input_tokens=20, output_tokens=10)
        (helper if sub else events).append(dict(timestamp=stamp(age), type="token_usage_record",
            payload=dict(thread_id=child if sub else uid, turn_id="t", model="test",
                         response_id=str(age), usage=usage)))
        assistants.append(dict(type="assistant", sessionId=uid, timestamp=stamp(age),
            isSidechain=sub, message=dict(id=str(age), usage=dict(input_tokens=100, output_tokens=10,
                                                                  cache_read_input_tokens=20))))
    write(codex / ("rollout-"+uid+".jsonl"), events)
    write(codex / ("rollout-"+child+".jsonl"), helper)
    write(projects / (uid+".jsonl"), assistants)

    def menu(flags, readings=quota):
        return json.loads(subprocess.check_output(
            [sys.argv[1], "menu", str(now-3600), str(now+1)] + flags,
            env=dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp),
            input=json.dumps(readings).encode()))

    for flags in [[], ["--claude", "--quota-input"]]:
        result = menu(flags + ["--recent", "--chat-links"])
        assert result["comparison"] == quota
        chat, = result["chats"]
        assert (chat["work"], chat["helpers"], chat["reused"]) == (220, 110, 40)
        assert chat["destination"] == uid
        assert uid not in json.dumps(menu(flags + ["--recent"]))
        assert menu(flags)["chats"][0]["work"] == 440
    for readings in [[], [quota[0]], [quota[0], dict(quota[1], reset=now+5000)]]:
        fallback = menu(["--claude", "--quota-input", "--recent"], readings)
        assert fallback["comparison"] is None and fallback["chats"][0]["work"] == 440
    write(projects / (uid+".jsonl"), [])
    empty = menu(["--claude", "--quota-input", "--recent"])
    assert empty["comparison"] == quota and not empty["chats"]
    (base / "projects").rename(base / "history-disabled")
    only_limits = menu(["--claude", "--quota-input"])
    assert only_limits["partial"] and not only_limits["chats"]
    assert only_limits["windows"][0]["reading"]["used"] == 27
print("Codex and Claude interval, helper, privacy and no-activity cases passed")
