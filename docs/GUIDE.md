# wtftokens guide

[Back to the overview](../README.md) · [Mac menu](#mac-menu-bar) · [Command line](#local-development) · [Run the checks](#verify) · [Build the app](#build-the-mac-app)

## Install on Mac

The Mac beta targets Apple silicon Macs running macOS 14 or later.
It is ad hoc signed. macOS may block downloaded copies until Developer ID
signing and notarization are complete.

1. Open the wtftokens DMG and read **Beta Guide**. If a Finder window doesn't appear, select
   **wtftokens** under Locations in Finder.
2. Drag **wtftokens** onto **Applications**. Eject the disk image.
3. Open **wtftokens** from Applications. Choose any options you want and
   click **Open my menu**. The W with a dot is your menu bar shortcut.

No Terminal or separate runtime is needed. You can finish before starting
your first local chat. Once either app has saved activity, refresh the menu and
enable any alerts you want in Settings. Existing users keep their settings.

If the developer cannot be verified, see the [first-launch screenshots](FIRST-LAUNCH.md)
before proceeding. Never disable system protections. Stop if the file may
be unsafe. If you already have an older version, quit it from the W menu
before replacing it in the same Applications folder.

On Mac, choose **… → Beta feedback** to rate clarity and write a note. Copy it and
review it before pasting into a public GitHub issue. No logs are attached.
The draft disappears when you close the menu.

## Updates

Beta 8 introduces **W → Settings → Check for Updates…**. Earlier
versions need a one-time manual upgrade. Checks require a published
signed feed. The [release guide](UPDATES.md) explains how to
prepare and test it. The first Mac build downloads Sparkle 2.11.1
and checks the archive against a pinned SHA-256.

## Claude Code

Select **Claude Code** at the top of the menu, then **Usage by chat → All time** to try
an existing history. Reports cover assistant replies in local project
transcripts, helper usage, cache reads and five-minute spikes. Browser
chats and command retry detection are outside the Claude Code adapter.

For remaining usage, choose **Claude Code → Connect**, restart Claude Code
and send a message. This adds a local [status line](https://code.claude.com/docs/en/statusline)
command to Claude Code settings. Existing custom lines are left alone.
Supported plans report five-hour and weekly limits independently. Check
the last reported time, especially after using another device. A weekly
forecast needs at least four readings spanning a day with at least two
percentage points of change. Readings over six hours old cannot predict pace.
Use **Settings → Disconnect** before moving or deleting wtftokens or
changing accounts. This removes the command and saved readings.
Chat totals and burst alerts work without this connection.

For Claude chat alerts, turn on **Settings → Heavy chat or helper use →
Include Claude Code**. New users who enable
background alerts during setup include detected providers.

## Local development

Use stable Rust with Cargo and an edition 2024 toolchain.

```sh
cargo run --release
cargo run -- status
cargo run -- watch
cargo run -- watch --warn-at 80 --critical-at 90 --rapid-points 3
cargo run -- status --json
cargo run --release -- sessions --json
```

Use `wtftokens report --claude` for Claude Code daily, thread and helper reports. Use `watch --plain --notify --with-claude` to include Claude Code bursts. The Claude Code root defaults to ~/.claude/projects, or projects under CLAUDE_CONFIG_DIR.

By default the Codex CLI reader uses the sessions folder under CODEX_HOME or ~/.codex.
Pass --sessions to select a trusted local directory. Use one account per directory.
In an interactive terminal, wtftokens and wtftokens watch open the dashboard.
Bars show the share remaining. Change shows the observed percentage point
increase over the displayed interval. Wide terminals show a countdown and
the UTC reset time together. The activity table shows thread state, parent,
turns, commands, failures, loops and time since the latest event. Tab switches
between quota and activity, arrows or j/k scroll activity, q or Ctrl-C exits.
Press t in activity to group sessions into a tree. Page Up, Page Down and
Home navigate longer histories. Session numbers last for this process only.
The quota screen shows elapsed time for the longest active turn, or time
since the last event when idle. Press d to inspect skipped records and
read errors in Diagnostics. Press d again to return.

Use status for a single reading, watch --plain for a text stream or --json
for automation. Redirected output stays plain. NO_COLOR disables dashboard
colors. Narrow terminals show a compact summary.
Only run against session files you are authorized to read.

## Session history

Use `wtftokens sessions` for a snapshot or `wtftokens sessions --json` for
structured data. The activity view lists recent threads first with current
retry warnings pinned above them. In tree view, each child shows its parent
number and depth. Depth two or greater indicates nested work. Missing
ancestors, disputed links and cycles have unknown depth.

An active thread has an open turn with recent lifecycle, item or response telemetry
within two minutes. An idle open turn becomes stale. These are observations,
not proof of a running process. Quota is shared across the account.

A suspected retry loop requires three consecutive distinct failed executions
of the same argument list in the same working directory and turn within
120 seconds. A success, different command, ambiguous ordering or unknown
outcome breaks the sequence. Inspect the underlying error before retrying.
A completed or stale turn clears the live warning. The history retains the
episode count. Intentional retries can qualify. Skipped events can hide or
distort a sequence. Plain watch and watch JSON show account limits. Desktop alerts can also flag [heavy sessions](#fast-session-notifications). Use the interactive dashboard for live session warnings.

## When to check an agent

The quota screen shows one live session action at a time. Repeated failures
take priority, followed by possible runaway work and cache degradation.
Press Tab for the affected thread and supporting evidence.

- **Possible runaway** means sustained heavy use over multiple responses.
  Check progress before pausing a stalled task. A large prompt alone cannot
  trigger it. Intensive planned work can also qualify.
- **Cache drop** means a previously high cached share of input fell across
  several substantial requests. Check for repeated changes to shared context.
  Compaction and legitimate context changes can also reduce reuse.

Both require recent detailed responses from the same active turn and model.
Missing telemetry leaves usage unknown. The warnings clear on completion,
staleness or recovery. These heuristics cannot determine actual quota cost
or prove an agent is stuck. See [the thresholds](ARCHITECTURE.md#per-response-warnings).
The sessions JSON includes recent response evidence under `usage` when available.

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
but observed account readings remain until superseded or expired. The monitor never stops agents or assigns account quota to individual sessions. A spike alone cannot identify a runaway agent.

## Verify

```sh
cargo fmt --all -- --check
cargo clippy --locked --all-targets --all-features -- -D warnings
cargo test --locked --all-targets
cargo build --locked
python3 tests/cli.py target/debug/wtftokens
python3 tests/update.py
python3 tests/replay.py
python3 tests/watch.py target/debug/wtftokens
python3 tests/menu_watch.py target/debug/wtftokens
python3 tests/smart_alerts.py target/debug/wtftokens
python3 tests/menu_usage.py target/debug/wtftokens
python3 tests/terminal.py target/debug/wtftokens  # Unix
cargo audit --deny warnings
cargo deny check
```

On macOS, install `rustup component add llvm-tools-preview` and run
`bash tests/coverage.sh` for line reports in target/coverage. The Swift
report covers the preview build. The production entry point, native
installation and packaging helpers require separate integration checks.

The Python reference can also print the last observed account windows without a Rust build.

```sh
python3 tests/replay.py ~/.codex/sessions
```

Reference JSON contains epoch seconds. Ignore expired readings and check age_seconds
before relying on any percentage. The reference reads historical samples into memory
and is intended for one-shot validation only.

See [SECURITY.md](../SECURITY.md) before sharing diagnostics or contributing fixtures.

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

## Startup benchmark

After `cargo build --release --locked`, run
`python3 benches/startup.py ~/.codex/sessions` on a trusted session tree.
The script measures full JSON process launches and, on Unix with Python 3.11+,
time to the dashboard footer in an 80×24 pseudo-terminal. It reports the first
run separately from ten warm launches. The OS file cache is left intact.

## Historical usage

Run `wtftokens report` for daily totals and the five busiest threads and
linked subagents. Expand a table with `--by day`, `--by session` or
`--by subagent`. Add `--day YYYY-MM-DD` to filter by UTC response date.
For example, `wtftokens report --by session --day 2026-12-25 --json`.
The overall total always covers all matching threads. Linked subagents
are already included. Match temporary numbers within the same report only.

Input includes cache hits. Total equals input plus output, with no extra
charge added for reasoning. Counts describe observed responses and cannot
predict quota. Snapshot-only threads appear separately in expanded lists
without date filters. Missing, skipped or capped data can understate usage.
Validate a trusted, stable tree with
`python3 -B tests/report_replay.py target/release/wtftokens ~/.codex/sessions`.

### Fast session notifications

Keep `wtftokens watch --notify` running on the desktop that has the logs.
Alongside quota alerts, the default session threshold is 50,000 uncached
input plus output tokens in a rolling five minutes. Customize with
`wtftokens watch --notify --session-tokens 25000`. Each thread counts
independently across turns. Tab opens Activity with the highest flagged
volume and temporary session number. The main dashboard stays unchanged.

Only detailed responses with fresh activity in the last minute qualify.
Recent gaps, conflicts and incomplete threads suppress alerts. Simultaneous
crossings share a banner. A thread must clear and wait at least five minutes
from its last alert to rearm. Restarting resets this state. This is a
volume signal and does not imply waste or a billing amount.

## Mac menu bar

Open wtftokens.app and click the W with a dot near the clock. The weekly
card shows the last recorded allowance and its timestamp. Select **Where
did my usage go?** for recent activity, Today, Yesterday or All time.
Recent compares two allowance readings within the last hour when available,
and ranks chats active during that interval. If there is no comparable
pair, it shows the last hour of local activity. No connection is required
for local totals. Expand a chat to open it where supported and separate
main chat work, helpers and reused input. Projects can have multiple chats.
Fresh tokens are uncached input plus output. Their shares cannot tell you
how much weekly allowance each chat consumed.

Click the bell for the five most recent alerts across Codex and Claude Code.
A dot beside the W indicates unread alerts. Click an alert to go back to
its chat or allowance. Mute a chat for 30 minutes without disabling account
warnings. Repeat alerts for a linked chat replace the earlier entry.
History starts when this version runs. It clears on quit, after 24 hours
or when you choose **Clear**. Preview bars never enter the list.

Warnings above the date selector refer to current activity. They suggest
things to check before continuing. The app never interrupts Codex.
Open **Settings → Alerts under the W**. Changes save automatically.
Choose Off or 5%, 10%, 15%, 20%, 25%, 30% or 50% remaining for each
five-hour and weekly limit, separately for Codex and Claude Code.
The first fresh reading at or below the selected amount triggers a bar
once per reset and threshold. Claude limits require **Connect**.

**Heavy chat or helper use** lets you choose a minimum of 25K, 50K or
100K fresh tokens in five minutes. **Smart alerts** starts on for chat
monitoring. Settings shows a typical alert threshold for each provider
based on the last 30 days. While learning, it uses a 100K minimum.
A volume spike needs three responses over at least two minutes and
substantial work beyond the largest response. Codex retry loops and
possible runaway activity can warn sooner, above your chosen minimum.
One smart chat bar appears per provider per 15 minutes. Look in Recent
alerts for other qualifying chats. Low allowance alerts stay separate.
Turn smart alerts off for fixed thresholds, with optional sustained use.

**Unexplained drops** watches enabled limits during smart monitoring.
If an allowance falls by at least five percentage points within 15
minutes while this Mac appears idle, the W waits another minute for
delayed activity. Click the alert to review recent usage. Other devices,
apps or missing records could explain the difference. Claude needs
both chat monitoring and Connect for this check.

The bar disappears after ten seconds. Click a chat alert to open the
conversation, or × to dismiss. A helper points to its parent chat.
**Preview bar** shows an example without changing alert settings.

The W menu replaces its previous system notification job on upgrade.
Closing the pop-up or Terminal leaves alerts active. Quitting wtftokens
pauses them. Enable **Open the menu at login** to bring them back at login.
**Show chat names** includes saved titles in the menu and on the W bar.
Turn it off before sharing your screen. Links still work with titles hidden.

[Codex local chat links](https://learn.chatgpt.com/docs/app/commands)
open in the desktop app. Claude Code uses
[Claude Desktop resume](https://code.claude.com/docs/en/desktop#coming-from-the-cli)
with an installed CLI and eligible subscription. Claude cannot move
sessions still running in a terminal or in the background. If the link
is missing or the handoff fails, wtftokens shows the alert in usage review.
The separate CLI command `watch --notify` still uses system notifications.

Keep the app in Applications so login and alert paths stay valid.

### Build the Mac app

From the repository root, use the following commands on a Mac with Rust, Python 3 and Xcode command line tools.

```sh
bash macos/build.sh
target/macos/wtftokens.app/Contents/MacOS/wtftokens --check
open target/macos/wtftokens.app
```

The check reads detected local histories and prints only aggregate counts.
For a synthetic layout preview, run

```sh
swiftc -parse-as-library -D PREVIEW -module-cache-path "$PWD/target/swift-cache" macos/*.swift -o target/render-menu
target/render-menu --verify-quota
target/render-menu --verify-monitor
target/render-menu --verify-smart
target/render-menu --verify-away
target/render-menu --away
target/render-menu --alerts  # synthetic W banners in target/alert-pair.png
target/render-menu --verify-links
target/render-menu --verify-history
target/render-menu --usage
target/render-menu --history
target/render-menu
open target/menu-preview.png
```

### Away Mode

Turn on **W → Settings → Away Mode**. After 10 minutes without Mac
input, the menu checks local Codex and Claude Code activity. It flags
continued unusually heavy work or repeated Codex failures for review.
Your regular alerts keep their existing settings. Claude Connect is
optional for this feature.

After you return, open the bell for **While you were away**. The latest
nonempty check shows active chats and up to five examples. A flag means
the chat is worth reviewing. This beta never pauses or messages a chat.
The feature starts off on new installs. See [session control research](SESSION_CONTROL.md).

### Will my allowance last?

The weekly card estimates whether you will reach reset at your current
average pace. It needs at least a day of readings and a measurable change.
The daily guide spreads what remains evenly until reset. Both use recorded
account percentages, independent of the token counts in your chats.

Open **Spikes and retries** for Codex or **Usage spikes** for Claude for current warnings and a review of
the chosen dates. Check repeated failures first. Busy moments show the
largest five-minute spike in each chat or its helpers above the 50,000
fresh token threshold. Large tasks can be productive. The app cannot
measure how much usage could have been avoided.

## Build and check a local DMG

On Apple silicon with Xcode, Rust and Python 3.10+, use a dedicated
packaging environment. Only the build machine needs these tools.

```sh
python3 -m venv target/dmg-env
target/dmg-env/bin/python -m pip install --require-hashes --only-binary=:all: -r macos/Installer/requirements.txt
bash macos/dmg.sh
```

The script creates the app, mounts a temporary image, writes its Finder
layout and checks a read-only copy. The DMG and SHA-256 file are under
`target/dist`. Use `target/render-menu --verify-first-run` after compiling
the preview to test preference migration. Use `--welcome` or
`--welcome --missing --dark` to render the two welcome states.
