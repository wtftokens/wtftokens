"""Synthetic provider inputs for the installed Windows tray test."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import subprocess
import sys
import time

app, phase = sys.argv[1:]
codex = Path(os.environ["CODEX_HOME"])
claude = Path(os.environ["CLAUDE_CONFIG_DIR"])
assert codex.name == "BudgetCodex" and claude.name == "BudgetClaude"
uid = "12345678-1234-4321-8123-000000000001"
reset_file = codex / "reset.txt"
if phase == "initial":
    reset_file.write_text(str(int(time.time()) + 172800))
reset = int(reset_file.read_text())


def append(path, **row):
    with path.open("a", encoding="utf-8") as stream:
        stream.write(json.dumps(row) + "\n")


def usage(label):
    stamp = datetime.now(timezone.utc).isoformat()
    path = codex / "sessions" / f"rollout-{uid}.jsonl"
    project = claude / "projects" / "demo" / f"{uid}.jsonl"
    if label == "initial":
        append(codex / "session_index.jsonl", id=uid, thread_name="Orchard")
        append(path, type="session_meta", timestamp=stamp, payload=dict(id=uid))
        append(project, type="custom-title", sessionId=uid, customTitle="Meadow")
    tokens = dict(input_tokens=100, output_tokens=10)
    append(path, type="token_usage_record", timestamp=stamp,
           payload=dict(thread_id=uid, turn_id="t", model="test", response_id=label, usage=dict(tokens, cached_input_tokens=0)))
    append(project, type="assistant", timestamp=stamp, sessionId=uid,
           message=dict(id=label, usage=tokens))


def sample(percent):
    if phase != "connect":
        window = dict(window_minutes=10080, used_percent=percent, resets_at=reset)
        append(codex / "sessions" / f"rollout-{uid}.jsonl", timestamp=datetime.now(timezone.utc).isoformat(),
               type="event_msg", payload=dict(type="token_count", rate_limits=dict(secondary=window)))
    if phase != "initial":
        weekly = dict(used_percentage=percent, resets_at=reset)
        result = subprocess.run([app, "--claude-line"], capture_output=True, timeout=12, check=True,
                                input=json.dumps(dict(rate_limits=dict(seven_day=weekly))).encode())
        assert f"Week {100-percent}% left".encode() in result.stdout


if phase == "initial":
    usage(phase)
    sample(20)
elif phase == "connect":
    sample(20)
elif phase in ("correct", "cross", "rebound"):
    # Separate meter timestamps. A fall and recovery must not add a point.
    series = {"correct": [20, 24, 23, 24], "cross": [25], "rebound": [24, 25]}
    for index, percent in enumerate(series[phase]):
        time.sleep(1.1)
        if phase != "correct" or index:
            usage(f"{phase}-{index}")
        sample(percent)
elif phase in ("before", "deliver", "after", "off"):
    for provider, config, event in [("codex", codex / "hooks.json", "PostToolUse"),
                                    ("claude", claude / "settings.json", "UserPromptSubmit")]:
        settings = json.loads(config.read_text())
        if provider == "claude":
            assert "statusLine" in settings
        if phase == "off":
            assert "hooks" not in settings
            continue
        command = settings["hooks"][event][0]["hooks"][0]["command"]
        assert command.endswith("--budget-reminder " + provider)
        def invoke(session):
            payload = dict(session_id=session, hook_event_name=event, prompt="private-value")
            response = subprocess.run([app, "--budget-reminder", provider], capture_output=True, timeout=12,
                                      input=json.dumps(payload).encode(), check=True)
            assert not response.stderr
            return response.stdout
        assert not invoke(uid[:-1] + "2")
        if phase == "deliver":
            output = json.loads(invoke(uid))
            assert list(output) == ["hookSpecificOutput"]
            message = output["hookSpecificOutput"]
            assert message["hookEventName"] == event and "5%" in message["additionalContext"]
            assert "half this budget" in message["additionalContext"]
            assert "private-value" not in str(output)
        assert not invoke(uid)
    print("Reminder check passed", phase)
else:
    raise ValueError("Unknown fixture phase")
