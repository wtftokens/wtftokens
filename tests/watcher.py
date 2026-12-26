"""Close the menu pipe as the native app does, allowing coverage counters to flush."""
import subprocess


def close_pipe(process):
    process.stdout.close()
    try:
        result = process.wait(timeout=15)
        assert result == 0, "watcher failed on pipe close"
    except subprocess.TimeoutExpired:
        process.kill()
        process.wait()
        raise
