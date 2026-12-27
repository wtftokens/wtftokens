"""Exercise the macOS helper with isolated synthetic profiles and no provider requests."""
import concurrent.futures
import json
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tempfile
import time
import uuid

exe = Path(sys.argv[1]).resolve(strict=True)
with tempfile.TemporaryDirectory() as temp:
    home = Path(temp).resolve()
    env = {"HOME": str(home), "CFFIXED_USER_HOME": str(home), "PATH": "/usr/bin:/bin",
           "CODEX_HOME": str(home / ".codex"), "CLAUDE_CONFIG_DIR": str(home / ".claude")}
    if "DYLD_FRAMEWORK_PATH" in os.environ:
        env["DYLD_FRAMEWORK_PATH"] = os.environ["DYLD_FRAMEWORK_PATH"]
    folder = home / "Library/Application Support/wtftokens/Claude"
    folder.mkdir(parents=True)
    now = int(time.time())
    item = dict(id=str(uuid.uuid4()), start=1000*(now-60), reset=now+600, limit=5)
    for provider in ("codex", "claude"):
        path = home / (".codex/hooks.json" if provider == "codex" else ".claude/settings.json")
        path.parent.mkdir()
        command = "'" + str(exe).replace("'", "'\\''") + "' --budget-reminder " + provider
        events = ["PostToolUse", "UserPromptSubmit"]
        hooks = {key: [{"hooks": [{"command": command, "type": "command", "timeout": 5}]}] for key in events}
        path.write_text(json.dumps({"hooks": hooks}))
        queue = folder / (provider + "-reminders.json")

        def invoke(event="PostToolUse", **extra):
            obj = dict(session_id=item["id"], hook_event_name=event, prompt="synthetic-private")
            obj.update(extra)
            result = subprocess.run(shlex.split(command), env=env, input=json.dumps(obj).encode(),
                                    capture_output=True, check=True, timeout=10)
            assert not result.stderr and b"synthetic-private" not in result.stdout
            return result.stdout

        assert not invoke()
        queue.write_text(json.dumps([item]))
        assert not invoke(session_id=str(uuid.uuid4())) and not invoke("Stop")
        assert not invoke(agent_id="helper")
        with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
            outputs = list(pool.map(invoke, events))
        reply, = [json.loads(raw) for raw in outputs if raw]
        assert list(reply) == ["hookSpecificOutput"]
        fields = reply["hookSpecificOutput"]
        assert set(fields) == {"hookEventName", "additionalContext"}
        assert fields["hookEventName"] in events and "5%" in fields["additionalContext"]
        assert not invoke() and json.loads(queue.read_text()) == []
        assert "avoid unnecessary retries" in fields["additionalContext"]
        queue.write_text(json.dumps([dict(item, rapid=True)]))
        rapid = json.loads(invoke())["hookSpecificOutput"]["additionalContext"]
        assert "5%" in rapid and "half this budget" in rapid and not invoke()
        queue.write_text(json.dumps([item]))
        path.write_text("{}")
        assert not invoke()
        assert json.loads(queue.read_text()) == [item]
print("Both Mac hook commands passed isolation and concurrent one-time delivery")
