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
    if len(sys.argv) > 2:
        subprocess.run([sys.argv[2], "--verify-budgets"], check=True,
                       env=dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp))
    # Private budget replay is independent of the displayed period and quota.
    def replay(rows, claude=False, valid=True):
        flags = ["--chat-links", "--budget-input"]
        if claude:
            flags += ["--claude", "--quota-input"]
        run = subprocess.run([sys.argv[1], "menu", str(now-100), str(now+1)] + flags,
            env=dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp),
            input=(json.dumps(rows)+"\n"+json.dumps(quota)).encode(), capture_output=True)
        assert (run.returncode == 0) == valid and uid.encode() not in run.stderr
        if valid:
            return json.loads(run.stdout)

    for claude in [False, True]:
        start = (now-1300)*1000
        request = dict(id=uid, start=start, limit=5, reset=now+3600)
        data = replay([dict(request, id=child), request], claude)
        assert data["budgets"] == [None, dict(used=8, shared=0, rapid=False, crossed=(now-100)*1000,
                                                partial=False, ended=False, updated=now-100)]
        assert data["chats"][0]["work"] == 220 and data["windows"]
        assert replay([dict(request, start=start+1000)], claude)["budgets"][0]["updated"] is None
        assert replay([dict(request, limit=20)], claude)["budgets"][0]["crossed"] is None
        assert replay([dict(request, start=now*1000)], claude)["budgets"][0]["updated"] is None
        for bad in [[request, request], [dict(request, limit=0)], [dict(request, start=-1)],
                    [dict(request, limit=101)], ["x"*8200]]:
            replay(bad, claude, False)
    # Place a baseline exactly five minutes before the last sample.
    baseline = dict(quota[0], at=now-400)
    quota.insert(1, baseline)
    events.append(dict(timestamp=stamp(400), type="event_msg",
        payload=dict(type="token_count", rate_limits=dict(secondary=dict(
            window_minutes=10080, used_percent=19, resets_at=now+3600)))))
    write(codex / ("rollout-"+uid+".jsonl"), events)
    for claude in [False, True]:
        assert replay([request], claude)["budgets"][0]["rapid"]
    quota.pop(1)
    events.pop()
    write(codex / ("rollout-"+uid+".jsonl"), events)
    # Concurrent roots, nested work, a duplicate and an out-of-order future response.
    third = "12345678-1234-4321-8123-000000000003"
    other = "12345678-1234-4321-8123-000000000004"
    for key in [third, other]:
        meta = dict(id=key)
        if key == third:
            meta["parent_thread_id"] = child
        sample = dict(timestamp=stamp(200), type="token_usage_record",
                      payload=dict(thread_id=key, turn_id="t", model="test", response_id=key, usage=usage))
        future = dict(sample, timestamp=stamp(-3600), payload=dict(sample["payload"], response_id=key+"later"))
        write(codex / ("rollout-"+key+".jsonl"),
              [dict(timestamp=stamp(600), type="session_meta", payload=meta), future, sample, sample])
    plans = [dict(request, id=other), request]
    separate, combined = replay(plans)["budgets"]
    for reading in [separate, combined]:
        assert reading["used"] == 0 and reading["shared"] == 8 and reading["crossed"] is None
    write(projects / (uid+".jsonl"), [])
    empty = menu(["--claude", "--quota-input", "--recent"])
    assert empty["comparison"] == quota and not empty["chats"]
    (base / "projects").rename(base / "history-disabled")
    only_limits = menu(["--claude", "--quota-input"])
    assert only_limits["partial"] and not only_limits["chats"]
    assert only_limits["windows"][0]["reading"]["used"] == 27
print("Codex and Claude interval, helper, privacy and no-activity cases passed")

# Use identical fixed boundaries for both providers. Older records should
# contribute to the baseline without changing the current list or chat links.
with tempfile.TemporaryDirectory() as tmp:
    week = 7 * 86400
    end = now - 10
    for claude in [False, True]:
        folder = Path(tmp) / ("projects/demo" if claude else "sessions")
        folder.mkdir(parents=True)
        rows = {uid: [], child: []}
        if not claude:
            for key in rows:
                meta = dict(id=key)
                if key == child:
                    meta["parent_thread_id"] = uid
                rows[key].append(dict(timestamp=stamp(3*week), type="session_meta", payload=meta))
        for offset, sub in [(2*week+1, False), (2*week, True), (week+1, False),
                            (week, True), (1, True), (1, True), (0, False)]:
            ts = stamp(10+offset)
            key = child if sub else uid
            if claude:
                rows[uid].append(dict(type="assistant", sessionId=uid, timestamp=ts, isSidechain=sub,
                    message=dict(id=str(offset), usage=dict(input_tokens=90, output_tokens=10, cache_read_input_tokens=500))))
            else:
                rows[key].append(dict(timestamp=ts, type="token_usage_record",
                    payload=dict(thread_id=key, turn_id="t", model="test", response_id=str(offset),
                                 usage=dict(input_tokens=590, cached_input_tokens=500, output_tokens=10))))
        for key, records in rows.items():
            if records:
                write(folder / (("" if claude else "rollout-")+key+".jsonl"), records)
        def snapshot(span):
            return json.loads(subprocess.check_output(
                [sys.argv[1], "menu", str(end-span), str(end)] + (["--claude"] if claude else []),
                env=dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp)))
        data = snapshot(week)
        comparison = data["weekly"]
        assert comparison["previous"] == 200 and comparison["previous_helpers"] == 100
        assert comparison["headline"] == "Same total"
        chat, = data["chats"]
        assert (chat["work"], chat["helpers"], chat["previous_work"]) == (200, 200, 200)
        assert uid not in json.dumps(data) and child not in json.dumps(data)
        today = snapshot(86400)
        assert today["weekly"] is None and "previous_work" not in today["chats"][0]
print("Weekly windows, deduplication, helper totals and privacy passed")

# Eight hours of weekly readings must survive a one-hour chart filter.
with tempfile.TemporaryDirectory() as tmp:
    start = now - 8 * 3600
    readings, assistants = [], []
    events = [dict(timestamp=stamp(now-start+1), type="session_meta", payload=dict(id=uid))]
    for i in range(33):
        at = start + i*900
        readings.append(dict(minutes=10080, at=at, reset=now+3600, used=40+i))
        weekly = dict(window_minutes=10080, used_percent=40+i, resets_at=now+3600)
        events.append(dict(timestamp=stamp(now-at), type="event_msg",
                           payload=dict(type="token_count", rate_limits=dict(secondary=weekly))))
        if i:
            ts = stamp(now-at+50)
            events.append(dict(timestamp=ts, type="token_usage_record",
                payload=dict(thread_id=uid, turn_id="t", model="test", response_id=str(i),
                             usage=dict(input_tokens=100, cached_input_tokens=0, output_tokens=10))))
            assistants.append(dict(type="assistant", sessionId=uid, timestamp=ts,
                message=dict(id=str(i), usage=dict(input_tokens=100, output_tokens=10))))
    for folder, name, rows in [("sessions", "rollout-"+uid, events), ("projects/demo", uid, assistants)]:
        path = Path(tmp) / folder
        path.mkdir(parents=True)
        write(path / (name+".jsonl"), rows)

    def overnight(samples, claude=True):
        plans = [dict(id=uid, start=start*1000, limit=20, reset=now+3600)]
        flags = ["--claude", "--quota-input"] if claude else []
        data = subprocess.check_output(
            [sys.argv[1], "menu", str(now-3600), str(now+1), "--chat-links", "--budget-input"] + flags,
            input=(json.dumps(plans)+"\n"+json.dumps(samples)).encode(),
            env=dict(os.environ, CODEX_HOME=tmp, CLAUDE_CONFIG_DIR=tmp))
        return json.loads(data)["budgets"][0]

    for claude in [False, True]:
        result = overnight(readings, claude)
        assert result["used"] == 32 and result["crossed"] == (start+5*3600)*1000 and not result["ended"]
    for updated in [dict(readings[-1], reset=now+8000), dict(readings[-1], used=0)]:
        result = overnight(readings[:-1]+[updated])
        assert not result["ended"] and result["partial"] and result["used"] == 31
    # One point down, then back up. Only movement above the previous
    # high can trigger the 20% budget, including after replay on restart.
    corrected = readings[:20] + [dict(r, used=v) for r, v in zip(readings[20:], [58, 59, 60])]
    for i, row in enumerate(e for e in events if e["type"] == "event_msg"):
        if i < len(corrected):
            row["payload"]["rate_limits"]["secondary"]["used_percent"] = corrected[i]["used"]
        else:
            row["payload"]["rate_limits"]["secondary"]["used_percent"] = 60
    write(Path(tmp) / "sessions" / ("rollout-"+uid+".jsonl"), events)
    for claude in [False, True]:
        result = overnight(corrected, claude)
        assert result["used"] == 20 and result["crossed"] == (start+22*900)*1000
        assert result["partial"] and not result["ended"] and not result["rapid"]
    short = [dict(r, minutes=300, reset=r["at"]+200) for r in readings]
    assert overnight(short)["updated"] is None
print("Weekly percentage budgets, overnight replay, overlap and resets passed")
