# wtftokens

See how much of your Codex allowance is left and how fast it changed.

Early development. No published packages. The CLI has been built and tested on Apple Silicon.

## Local development

Use stable Rust with Cargo and an edition 2024 toolchain.

```sh
cargo run --release
cargo run -- status
cargo run -- watch
cargo run -- watch --warn-at 80 --critical-at 90 --rapid-points 3
cargo run -- status --json
```

By default the CLI reads the sessions folder under CODEX_HOME or ~/.codex.
Pass --sessions to select a trusted local directory. Use one account per directory.
In an interactive terminal, wtftokens and wtftokens watch open the dashboard.
Bars show the share remaining. Change shows the observed percentage point
increase over the displayed interval. Reset times use UTC. Tab switches
between quota and activity, arrows or j/k scroll activity, q or Ctrl-C exits.
Session numbers are temporary aliases for files written in the last two
minutes. File writes cannot prove a session is running or attribute usage.

Use status for a single reading, watch --plain for a text stream or --json
for automation. Redirected output stays plain. NO_COLOR disables dashboard
colors. Narrow terminals show a compact summary.
Only run against session files you are authorized to read.

## How warnings work

The primary and secondary fields can change places. We identify five-hour and weekly
meters by their window length, using account percentages recorded by Codex.
The newest reading wins. Equal timestamps use the larger percentage, then the later reset. Account
usage can include simultaneous work on other devices.

- Weekly usage rising at least five percentage points in ten minutes triggers a rapid usage warning.
- At 90%, 95% and 100% consumed, remaining allowance warnings take priority.
- After two minutes without a reading, the meter is stale and warnings stop.
- After a reset, wait for fresh telemetry. A missing reading tells us nothing about allowance.

Watch waits 750 ms between metadata scans and reads new bytes after the initial scan.
It keeps file positions in memory. Restarting requires a new scan. Truncation followed
by rapid regrowth between polls can escape detection. Deleted files lose their cursors,
but observed account readings remain until superseded or expired. No automatic intervention or per-agent
token accounting yet. A spike alone cannot identify a runaway agent.

## Verify

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets --all-features -- -D warnings
cargo test --locked --all-targets
python3 tests/replay.py
python3 tests/watch.py target/debug/wtftokens
python3 tests/terminal.py target/debug/wtftokens  # Unix
cargo audit --deny warnings
cargo deny check
```

The Python reference can also print the last observed account windows without a Rust build.

```sh
python3 tests/replay.py ~/.codex/sessions
```

Reference JSON contains epoch seconds. Ignore expired readings and check age_seconds
before relying on any percentage. The reference reads historical samples into memory
and is intended for one-shot validation only.

See SECURITY.md before sharing diagnostics or contributing fixtures.

Threshold flags apply to both commands. Use whole numbers with
`0 < warn-at < critical-at < 100` and `rapid-points` from 1 through 100.
A rapid rise is measured in percentage points of weekly allowance.
Check concurrent sessions and recent automation before deciding what to pause.

## Desktop warnings

Use `wtftokens watch --notify` on macOS (osascript) or Linux
(/usr/bin/notify-send). Allow notifications in OS settings. The first fresh
warning and changes in warning level can alert. Repeated samples and stale
gaps do not rearm a warning. A fresh clear reading or a reset rearms it.
State lasts only for this process. Delivery depends on the desktop and Focus
settings. Windows users can use terminal warnings.
