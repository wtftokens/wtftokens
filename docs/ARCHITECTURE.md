# Local quota pipeline

The CLI resolves a trusted sessions root. The reader walks up to three nested
directories and tracks JSONL offsets in memory. The Codex decoder in lib.rs
extracts account readings from event_msg/token_count envelopes. A Reading
contains only time, duration, usage percentage and reset time. A future
provider should supply its own isolated meter per account.

Meter orders the readings and calculates changes and warnings. main.rs handles
polling and presentation. Never derive per-session spend from shared quota.
The Rust CLI has no database or runtime network client.

Clap derives the CLI, the time crate handles RFC3339 and UTC formatting, serde derives
the report schema and serde_json handles both JSONL input and JSON output.

Each poll samples a file's size before reading the clock and consumes at most
that many bytes. Later appends wait for the next poll. A length and modification
time pair avoids rereading unchanged incomplete lines. A changed identity,
observed shrink or same-size rewrite with a changed timestamp restarts that
file. Deleted paths lose their cursor. Observations already received are
account facts and are retained independently of source file lifetime.

memchr supplies byte and substring search on the hot scan path. It was already
in the lockfile via serde_json. The literal token_count prefilter assumes
ordinary Codex serialization and misses Unicode-escaped spellings.

Initial multi-file histories of at least 64 MiB spread files across two
quota readers or four session readers. When a rollout reaches 256 MiB,
session mode isolates the largest file so event-heavy smaller files can
run concurrently. A large rollout with initial metadata can split at the
first newline within 16 MiB after its midpoint. The probe skips bytes without
materializing oversized records. Each half has the same thread identity and a
private meter. Only a successful pair commits observations and the final
cursor. Without a safe boundary, reading stays sequential. File appends are
still processed incrementally. Compact Codex headers let the reader skip
unrelated event bodies. Unknown layouts retain the marker search.

Crossterm handles alternate-screen drawing, key events, terminal size and
raw mode. The renderer compares rows to avoid repainting unchanged data.
Unix signal-hook flags allow SIGINT, SIGHUP and SIGTERM to unwind the screen
guard. The interactive view uses process-local numeric aliases and event times.
Session reconstruction is separate from quota accounting.
Desktop notification helpers receive only literal messages. One child at a
time runs independently of terminal input and polling.

The decoder deserializes only event and payload fields required for quota.
An object-only visitor prevents Serde's positional struct decoding from
treating an array as a payload. The limits subtree remains a JSON value so
a malformed slot does not invalidate its valid sibling.

## Session reconstruction

Only sessions and the interactive dashboard enable tracking. Each file cursor
owns a trace. Resetting or dropping a cursor removes its contribution. The
first session_meta payload.id identifies a thread. Related threads can share
session_id. The direct parent_thread_id or nested thread_spawn field links
a child. Ignore events before thread creation and foreign-thread events.
Lifecycle records require a turn ID. Completed items additionally require
a matching thread_id. Earlier history with rewritten timestamps and absent
ownership cannot always be separated. Records before metadata are ignored.

Per-thread maps retain the newest lifecycle state for each turn and deduplicate
commands by item ID. File copies merge by thread. Limit each map to 8,192
entries per trace and merged thread. Conflicts or overflow mark the summary
partial and suppress live retry warnings. Global skipped records are reported
separately. Unrecognized command schemas do not imply success. A failed
execution needs failed status plus nonzero exit code. Only completed status
with zero exit code counts as success.

An iterative parent walk memoizes depths and detects cycles. The dashboard
can traverse resolved children in depth-first order. The retries module
orders attempts by event timestamp and counts overlapping qualifying triples
as one episode. Its inputs contain only process-local keys, times and outcomes.
The independent reference in tests/session_replay.py compares aggregate
per-thread tuples for the observed Codex schema. Run it with a release binary
path and a trusted sessions directory. Concurrent writes can change totals.

## Per-response warnings

Only token_usage_record with a matching thread, turn, model, response ID
and valid input, cached input and output counts contributes. Account snapshots
and cumulative turn/thread counters are excluded. The process hashes IDs
and model names for comparison. Response maps merge across file ranges and
copied sessions. Exact duplicates count once. Conflicting duplicates and
incomplete usage break continuity. Beyond 8,192 responses per trace or merged
thread, usage warnings are disabled for that history.

The detector sorts samples from the active turn in the last five minutes.
It uses the latest continuous model segment, breaking at gaps over two
minutes. Tied timestamps in the segment suppress detection. Only complete
traces with a response in the last minute can warn. Cached tokens are
subtracted from input, and reasoning is never added on top of output.

The initial heuristics are conservative engineering choices.

- Possible runaway requires at least 12 responses spanning two minutes,
  and 100,000 uncached input plus output tokens after removing the single
  largest response. At least six responses, including two of the latest
  three, must each contribute at least 4,096 such tokens.
- Cache degradation requires five consecutive responses with at least 80%
  cached input followed by at least three at or below 50%. Each needs at
  least 4,096 input tokens. The latest three must have at least 16,384
  uncached input tokens combined. A recovery breaks the low-hit streak.

The optional replay test reads authorized local files in append order,
evaluates at each response and prints aggregate counts of qualifying windows.
It does not measure real-world accuracy. A window is not an incident.

```sh
WTFTOKENS_REPLAY_DIR="$HOME/.codex/sessions" cargo test --locked --release --lib local_usage_history -- --ignored --nocapture
```

## Historical reports

A one-shot report uses the existing session scan and bounded response maps
(8,192 entries per trace). Group by UTC response date and direct thread.
Deduplicate response keys globally and exclude conflicts. Only resolved
descendants enter the subagent subtotal. The latest positive cumulative
snapshot is displayed separately for threads without detailed responses.
Inherited totals have no safe daily attribution. No persistent index.

## Session notifications

Watch with notifications reconstructs sessions even in plain mode.
Sum deduplicated direct uncached input and output across turns in the last
300 seconds. Require a response in the last minute. Latch each temporary
label until it clears and a five-minute monotonic cooldown expires.
Coalesce simultaneous crossings and serialize helpers with quota priority.
Only Activity shows the affected thread and volume.

## Native macOS menu

A SwiftUI panel hosted by AppKit launches the bundled Rust executable on
open, date selection, manual refresh and every 30 seconds while visible.
The hidden menu command returns JSON over a local pipe. The app reads the
pipe off the UI thread. A second pipe carries W alert data while the app runs.

Swift supplies half-open Unix timestamp ranges using local calendar
midnights. Rust applies the range to detailed responses before summing
input minus cached input plus output. Each resolved descendant contributes
once to its root chat and the helper subset. Unresolved threads stand alone.
Account readings and alerts remain live across date selections. A fast-use
hint follows the standard 50,000 threshold independent of watch overrides.

## Weekly forecast and review

The meter retains the last weekly reading per 15-minute interval (673
buckets maximum), merging by observation time, usage and reset. Work back
from the latest reading until a reset shifts by over 60 seconds, a usage
decrease appears or the weekly boundary is reached. Require four occupied
intervals, at least 24 hours and two percentage points of change. Project
the observed difference over elapsed time, including idle time. Suppress
stale (>6 hours), expired and already-passed projections. Divide remaining
allowance by days to reset at the last reading for the daily guide when
at least a day remains. The projection assumes unchanged average use.

Menu review counts a retry episode on the first qualifying third failure.
For each thread, sort period-filtered deduplicated responses and sum fresh
tokens in a trailing five-minute window, excluding the left boundary.
Pick the largest single-thread peak per root chat, never adding simultaneous
peaks across helpers. Live warnings remain independent of the date filter.

## Chat titles and notification categories

The private menu command accepts --titles. Only in that mode, match the
local session_index.jsonl against the same process-local thread hashes.
Use the last complete matching name. Skip nonregular files, indexes over
8 MiB, records over 16 KiB and incomplete lines. Strip controls, truncate
to 120 characters and display as plain text. Helpers use the root title.
Regular report serialization omits names.

The watcher accepts --quota-only or --sessions-only with --notify. An
allowance-only plain watcher skips session reconstruction. A session-only
watcher omits quota readings from notification decisions.

## Native preferences

On upgrade, migrate the recognized local.wtftokens.monitor LaunchAgent
to UserDefaults and retire that job to avoid duplicate system alerts.
Login remains controlled by SMAppService. The app owns a menu-watch
child. Every five seconds it sends one JSON line of Codex windows and
new peak counts by provider. The child exits on a broken pipe. Claude
limits come from the numeric status line file when enabled. Neither
source needs titles. Chat cooldowns are process-local and independent
per provider. The sustained mode checks for three nonzero replies over
two minutes and discounts the largest when testing half the threshold.

Only readings up to 120 seconds old with a future reset qualify.
A reset timestamp per provider, duration and threshold suppresses repeats
across launches with 60 seconds of jitter tolerance. The menu queues
ten-second notices, using a nonactivating panel anchored to the status
button while closed and an inline card while open. No OS notification
helper runs for this path. Use --verify-monitor on the Swift preview
and tests/menu_watch.py on the compiled engine to check synthetic data.

## Native icon artwork

The menu bar template and the app icon share a Core Graphics path in
macos/Brand.swift. The status item uses a single alpha mask. The Swift
artwork tool draws ten app icon representations with simplified shading
at small sizes. The build packages them with iconutil before signing.
The light and dark comparison is generated at target/brand-preview.png.

## First launch

The app checks for a read-only volume or App Translocation before showing
the menu. In those cases it explains how to install and exits. A new
installation checks whether a readable Codex sessions directory exists.
Usage scans start after the welcome screen. Login, saved titles and
persistent alerts are independent opt-ins. A completion flag in user
defaults prevents repeats. Existing monitor, login or title preferences
skip setup on upgrade. Closing without finishing leaves setup available
through the menu icon. No chat text is stored in onboarding preferences.

## Local Mac disk image

The app and Rust engine target arm64. The SwiftUI app requires macOS 14.
The build uses AppKit for a two-resolution TIFF backdrop. Hash-pinned
build-only Python wheels ds-store and mac-alias encode Finder layout and
the volume-relative background alias without scripting Finder. Neither
is included in the app. The disk image has a standard Applications link
and a custom volume icon. The packaging script checks the architecture,
verifies the read-only UDZO image and Finder metadata, checks signatures,
copies the app out, ejects the volume and runs an empty-session smoke test.

## Claude Code

The second local adapter reads bounded, newline-terminated project JSONL
records, including subagents. The latest nonzero observation per message
within a transcript replaces earlier streaming updates. The shared report
excludes conflicts across threads. Hashes stay in process. A root chat
groups helpers by session and agent identity. Start times reflect the
earliest counted reply. Four readers at most scan a selected history.
The Claude watcher checks recently modified files every ten seconds and
reuses unchanged numeric results. A changed recent transcript is reread.
The two providers have independent burst latches. Only Codex transcripts feed Meter.

As described in Anthropic's [cache accounting guide](https://platform.claude.com/docs/en/build-with-claude/prompt-caching),
total input includes normal input, cache writes and cache reads. Fresh
work counts normal input, cache writes and output. Cache reads appear
separately. This is an activity measure, not a bill or plan percentage.
Records over one MiB, unfinished lines, conflicting messages, per-thread
limits and missing transcripts can all reduce coverage.

The menu resolves providers independently and never infers Claude plan
limits. The selected provider is stored locally. Feedback uses an in-memory
draft and a user-initiated clipboard write. There is no submission endpoint.
For a trusted tree run
`python3 -B tests/claude_replay.py target/release/wtftokens ~/.claude/projects`
to compare independent daily, cache and helper accounting.

### Claude Code allowance

An opt-in [Claude Code status line](https://code.claude.com/docs/en/statusline)
runs the menu executable with --claude-line before AppKit startup. The
helper accepts up to one MiB on stdin, extracts only five_hour and seven_day
rate limits, and serializes updates under a directory lock. Atomic snapshots
retain five-hour readings by 15-minute bucket and preserve weekly changes
within each bucket, matching the Windows policy. Settings changes
require an absent or exactly matching command. The menu passes a read-only
file descriptor to a separate Rust Meter via menu --claude --quota-input.
Expired limits are hidden. Forecast guards are shared with Codex.
This assumes one account per installation and a stable app location.

## Chat links in the W bar

The menu requests --chat-links on its private watcher pipe and --titles
only with names enabled. Changing that preference clears pending chat
notices and restarts the chat reader. Plain CLI alerts retain generic text.
Use newly latched labels, sort by volume and follow exact lineage to the
root. Coalesce simultaneous helpers per root. Match a UUID against the
same process-local session hash before passing it to the menu. Codex
uses rollout filenames or the local title index. Claude uses the root
transcript filename, including for subagents with an older parent file.
Only look up titles on a crossing. Avoid prompt-derived names.

Swift accepts canonical UUIDs, targets the installed Codex bundle or
runs Claude with separate --desktop and --resume arguments on click.
The launcher never passes a prompt, title or transcript-provided directory.
A missing target or a failed handoff opens a usage card in the menu.

## Recent usage and alert history

For menu --recent, retain up to one hour of account readings per window
across worker and large-file merges. The ten-minute alert horizon is
unchanged. Walk backwards from a live reading at most 30 minutes old.
Stop at a decrease, reset, over 60 seconds of reset drift or more than
30 minutes between readings. Prefer a weekly change, then a five-hour
change, then a comparable flat pair. Compare completed seconds (first,
last] using the existing half-open local range. If no pair is suitable,
keep the caller's last-hour range. Chat shares exclude reused input.
Match root filenames against process-local identity hashes for opt-in
menu links. Skip incomplete or unresolved targets. Reports omit links.

AlertHistory retains the latest five real notices across providers in
memory. Replace prior entries for the same linked chat. Prune after
24 hours and mark read on opening history. Chat mutes use the provider
and validated parent ID for 30 minutes. Account alerts have no chat
target and bypass mutes. Dropping title consent redacts buffered titles.

## Adaptive menu alerts

With menu-watch --smart, compute a provider baseline on startup and
hourly. For each active UTC five-minute bin keep the peak rolling
five-minute fresh work of any single thread. Deduplicate responses,
exclude conflicts and partial traces, and omit the two newest bins.
Look back 30 days. Reuse Codex cursors and scan recent Claude files
only for opted-in chat monitoring. The volume gate is the greatest
of the configured floor, twice the lower median and nearest-rank p95.
Use at least 100K until 24 active bins span two UTC dates. Require
three responses over 120 seconds and half the threshold beyond the
largest. Prioritize failure loops and possible runaway evidence above
the floor. The W routes additional chat alerts to memory for 15 minutes
per provider. The independent limit gate retains its reset rules.

DropDetector compares fresh readings for each enabled window while
local monitoring reports quiet. Require 5 points over at most 900
seconds in one reset cycle, then wait 60 seconds for late local work.
Clear on missed polls over 20 seconds, work, missing data, usage decrease,
reset drift over 60 seconds, limit warning or restart. Only warn with
a reading at most 120 seconds old. Cool down for one hour per provider.
This detects a lack of matching evidence. It cannot identify activity
on another device or translate tokens into subscription percentages.

## Away Mode shadow observations

The single watcher accepts an optional --away floor independent of
alert opt-ins. It reuses reconstruction and profiles for both providers.
Every poll reports process-local thread and root labels, last response
time, rolling fresh work, an optional diagnostic and, when allowed, the
root title for a candidate. Alert cooldowns never supply the evidence.
Skip unresolved roots, partial records and stale work. Terminal Codex
turns are ineligible for intervention. Claude uses response volume and
does not supply the Codex command retry signal.

Swift requests elapsed time since any HID input via CGEventSource on
a utility task. After 600 seconds without input, accept only responses
from the observed away interval. Require the same diagnostic on the
same thread on distinct responses at least 30 seconds apart with no
observed break. Merge findings by provider and root. The peak measure
is a trailing five-minute count, which may include earlier work.
Missing timers or gaps above 20 seconds break continuity. Return on
input and keep the last nonempty report in memory for up to a day.
No control path from the state machine to a provider exists.

## Beta 8 distribution and file boundaries

The Rust library uses the already locked libc crate on Unix for the
O_NOFOLLOW and O_NONBLOCK constants. Safe standard-library file APIs
open the descriptor and verify its type before parsing. This covers
the last component only. Ancestors must remain trusted.

The Mac app links Sparkle 2.11.1 for signed release verification,
installation and relaunch. Its tarball is pinned by SHA-256 in
macos/sparkle.sh. The standard updater is created only on demand and
retained beyond the popover. The CLI and status line never start it.
The release ZIP is signed locally and versioned independently of the
Git branch. The local verifier uses CryptoKit with only the public
key. Tests use a synthetic application and never the production key.

## Windows tray beta

The Windows x64 client uses .NET 10 WPF for native layout and keyboard
controls, plus the framework's WinForms NotifyIcon for Explorer integration.
The Windows ICO packages the Mac W artwork at five sizes. No web runtime,
Rust GUI dependencies or alternate accounting pipeline are introduced.
The self-contained installer stages a per-user folder, refuses replacement
and checks the installed engine against its embedded resource on startup.
Optional sign-in, a Start shortcut, preferences and the opt-in Claude
connection use per-user storage. The Windows client has no network client.

A short-lived menu process reads the selected local calendar interval
on the visible page. An opt-in menu-watch child supplies both providers'
smart signals and Codex limits. Titles are optional. Only validated UUIDs can select a chat on a user click. The five most recent notices and alert cooldowns live in
memory. The Windows quiet-period detector requires fresh samples, a
five-point drop in 15 minutes and a further minute without local work.
A missing heartbeat, reset or activity breaks the comparison. Claude uses a separate detector and numeric readings from its
optional status line. See [Windows build and checks](../windows/README.md).

The installed Windows app handles --claude-line before WPF startup and
the single-instance check. Connect edits only the statusLine setting
in the user config, rejecting custom commands, linked settings files
and malformed input. A file lock serializes writers. The helper retains up to 700 numeric readings for a week. It keeps
the latest five-hour reading in each 15-minute bucket. For weekly usage
it keeps the first and latest reading of each run of equal percentages
within a bucket, so a later refresh does not move a rise to a different
chat. A same-second correction replaces the previous reading.
The Rust menu receives these on standard input with --quota-input.
Valid limits remain available if chat history is missing, marked partial.

GetLastInputInfo supplies idle duration. The same Rust watcher sends
--away observations independently of alert settings. Provider and
thread labels are scoped to one process. Gaps interrupt the report.
Only the latest nonempty report survives in memory for up to a day.
There is no session control. The Open chat action builds a fixed
Codex URI or invokes the native Claude CLI with separate --desktop
and --resume arguments. Provider data cannot supply a command or path.

## Weekly activity comparison

The private menu recognizes a range of exactly 604800 seconds as a
rolling week. Both clients end it just after the current Unix second.
The preceding window has the same length and ends at the selected
start, exclusively. These are elapsed hours, independent of calendar
weeks, daylight saving transitions and allowance resets.

After response deduplication and conflict rejection, the report also
collects the earlier week's fresh work per thread and helper subtotal.
It folds earlier work into the same chat roots without returning old-only
chats, titles or links. The earlier total includes those inactive chats.
No additional scan, stored history, quota input or live watcher is needed.
Ordinary report JSON omits the private fields.

The explanatory sentence compares the absolute changes in helper work
and remaining work. This describes observed activity, not billing or
why the provider's limits changed. Withhold relative change when the
earlier value is zero or no detailed response reaches the start of the
first week. Even an older record cannot establish continuous coverage.
The clients retain the incomplete-history notice for either window.

## Weekly session budgets

In Usage by chat or Weekly comparison, expand a chat with a validated
root and select 5%, 10%, 20%, 30% or 50% of the full weekly allowance.
The provider must supply a current weekly window. Claude Code requires
the optional local quota connection. No automatic connection is made.
Remove a budget to start again. The native apps hold up to 32 budgets
per provider. They restore them before the first menu refresh, including
quiet launches, and replay available local records from the original
start. Versioned per-provider values in the existing macOS preferences
and Windows current-user registry survive application replacement.
Each record contains the root UUID, chat and budget start times, limit,
weekly reset and a handled flag to suppress repeated alerts. The flag
is saved before presenting the bar, even if a crossing is muted.

Validate the saved shape, UUIDs, bounds and unique roots on restore.
Drop expired plans on launch and on the existing 30-second timer,
including with alerts disabled. The saved reset time is authoritative.
A missing report, a different meter window or a stale ended result cannot
delete an unexpired plan or mark its reminder handled. Empty lists delete their settings value. A budget
armed in an older memory-only build must be set again once after upgrading.

The private menu input starts with a bounded JSON line containing the root
UUID, start in Unix milliseconds, percentage and weekly reset in seconds.
The optional Claude quota payload follows. Results are in request order.
A missing root yields null. No control handles, new command-line identifiers,
new dependencies or enforcement.

With chat alerts or Autonomous enabled, each native app reuses its 30-second refresh
to check armed providers even with the menu closed. A visible report
serves its own provider. Background checks use a seven-day report and
skip providers already being checked. Reject results after a plan list
changes. Stop polling a provider once its budgets expire, end or cross.
On macOS, Claude banners also require Include Claude Code.

The first estimated crossing per provider and plan goes through the
existing local bar, history and chat link. Honor hidden titles and Mac
chat mutes. Play the native Glass or Windows Asterisk cue when presenting
the bar, never on a repeated reading. Sound follows system settings.
Late readings can delay the alert. No alert pauses or messages a chat.

Only a one-shot menu request with budgets retains detailed weekly samples
for the relevant period (up to seven days, one per second). The account
meter stays independent from session reconstruction. Budget replay uses
the existing deduplicated fresh-work events and root grouping outside the
display period. It never converts tokens to quota or estimates a cost.

Start at the first weekly sample at or after the setup second. For each
consecutive pair no more than 30 minutes apart, inspect work after the
first reading through the second. A rise with only this root and its helpers
active contributes to the displayed estimate. A rise with multiple roots
is shown separately and excluded from every budget. Ignore intervals with
no matching work. Record the first estimated crossing in hundredths of a
percentage point. A lower weekly reading marks the estimate partial.
Only count rises above the highest matching reading observed so far,
including readings from idle or shared intervals in that high-water mark.
Ignore samples with reset drift beyond 60 seconds and resume from a fresh
matching baseline without attributing the gap. Stop at the saved weekly
reset. Never carry a budget into the next week.

These are observations of account usage during chat activity. Other devices,
unobserved applications, coarse timestamps and delayed reporting can all
distort them. Missing data may lower or raise estimates. Missing history is
flagged conservatively and late records can revise a result. A percentage
estimate must never trigger an automatic stop.

## Optional reminders in Autonomous mode

Shadow is the default for each provider. An explicit Settings action installs
two synchronous hooks in the user config and creates a private provider
outbox. This action is independent of banner settings. Refuse to overwrite
custom hooks. Revoke the outbox before removing the matching configuration.
The existing native settings lock serializes changes, crossing updates and
consumption. The Rust CLI remains offline and read-only.

Only a newly handled crossing can enqueue a reminder. Store just the
budget ID, original start, limit, reset and rapid-use flag. Older pending
entries default to the ordinary reminder. At the first crossing, Rust sums
exclusive weekly meter increases whose entire observed intervals fit in
the preceding 300 seconds. Twice the sum in hundredths must reach the
assigned budget in hundredths. No token conversions or prorating. The
global partial-history indicator may include unrelated chats. All readings
remain estimates. A later burst cannot upgrade a past crossing. Repeated
failures never enter the reminder queue. Each save reconciles the queue
with the provider’s live plans. Validate the hook configuration, session
UUID, supported event, expiry and bounded input. Ignore events with an
agent ID. Remove the pending entry before emitting context. This favors
at-most-once output over retries when the provider exits or rejects the
result. No provider acknowledgment is available. Delivery depends on
client hook support, trust, and a later event. See [session controls](SESSION_CONTROL.md).
