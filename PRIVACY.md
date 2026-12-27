# Privacy

wtftokens reads local Codex and Claude Code session JSONL files. They can contain private
prompts, code and tool output. The reader examines bytes in memory to find
quota, thread and command-completion events. No session content is written to disk by the application.
The CLI’s account history and file positions disappear when the process exits.

Terminal and JSON output can reveal usage patterns and reset times. Treat
redirected output as private. The CLI has no accounts, runtime network
requests, analytics, update checks or default notifications. Development
tools can contact package registries and advisory databases.

Use a trusted session directory for a single account. See SECURITY.md for
filesystem limitations and reporting guidance.

With watch --notify, the operating system receives a fixed usage warning.
It may appear on the lock screen or in notification history. No percentages,
session identifiers, paths, commands or prompts are supplied to the helper.


Session analysis compares thread, turn and command identifiers and command
arguments plus working directory using process-randomized in-memory hashes.
The hashes never appear in output. The CLI exposes temporary numbers,
relationships, timing, states and counts. These can reveal work patterns.

For live usage warnings the monitor compares process-local hashes of response
IDs and model names and keeps numeric token counts and timestamps in memory.
Session JSON can reveal recent usage volumes. No prompts, model names or
provider response IDs appear in these diagnostics.

Historical reports expose UTC timing and token counts by temporary thread
number. CLI desktop banners distinguish quota from session volume with fixed
text. Neither sends token counts or temporary numbers to the OS helper.

The macOS panel displays the last component of a project folder from
session metadata and local start times. The internal menu output can
therefore reveal project names. Keep it private when screen sharing.
The normal CLI reports and desktop notifications omit those names.

The W bar can show the provider, remaining percentage, reset time or
recent token volume during screen sharing. When Show chat names is
enabled, a chat alert also displays the saved title. Turn it off before
sharing. The private watcher pipe passes the affected chat UUID for
navigation even with names hidden. Clicking Open chat passes that UUID to
the desktop app via a local Codex URL or the Claude CLI's desktop resume
arguments. OS URL handling and process inspection may expose that ID.
The receiving app handles its own data and connectivity. The menu stores alert preferences and reset times locally to
avoid repeated warnings. The bar does not go to Notification Center
and may appear during Focus. Quit wtftokens to pause it.
No chat text is used to name projects.

New Mac installations ask whether to show saved Codex chat titles. The switch starts off. Existing installations retain their choice. These may contain
private information. Turn off **Show chat names** before sharing
your screen to skip the local title index and show project labels instead.
This switch stores a boolean in app preferences. Titles pass through the
private menu pipes and are never saved by wtftokens or sent to Notification Center.
No prompts are read to invent missing titles.

## Local monitoring and beta feedback

Selecting Claude Code reads local project transcripts under the Claude
configuration folder. The app checks for both providers' directories at
startup. With alerts enabled, the background monitor can read recently
modified Claude Code transcripts even when the menu is closed. Use the
Include Claude Code switch under Settings to manage this option.

Beta feedback uses the system clipboard only when you click Copy feedback.
It includes the selected provider, beta version, rating and your own words.
Clipboard managers and Universal Clipboard may have access. Avoid sensitive
information. The app does not transmit feedback or keep a feedback archive.
Opening the GitHub form takes you to a public issue page. Only paste
information you want to share publicly. Nothing is prefilled.

## Optional Claude Code allowance

The menu checks the statusLine entry in Claude Code settings.json. Connect
adds a command pointing to this installed app and rewrites the JSON, preserving
other settings. Disconnect removes the matching entry and usage file. The
helper can run even with the menu closed. It receives status line JSON on
standard input, discards unrelated fields and stores only window length,
percentage used, observation time and reset time in
~/Library/Application Support/wtftokens/Claude/usage.json. The file holds
up to a week of samples, pruned on updates. It remains until disconnected
or deleted. Disconnect before changing accounts or moving the app.
No credentials, provider API requests or usage uploads are required.

## Weekly chat budgets

If you set a budget, wtftokens saves the chat ID, chat and budget start
times, percentage, weekly reset time and whether the alert has been
handled. These stay in your Mac app preferences or Windows user registry
across restarts and updates. Budget settings contain no chat names,
messages or usage history. Anyone with access to your local preferences
could match the ID to a chat.

Remove a budget in Usage by chat to delete its saved record. Expired
budgets are cleared while the app runs or when it next starts. Remove
budgets before switching accounts or uninstalling. The app estimates
usage from local records. It never pauses chats.

### Optional AI reminders

Shadow is the default. Autonomous is a separate choice for each provider.
Enabling it immediately adds two local command hooks to the user’s Codex
`hooks.json` or Claude Code `settings.json`. Existing custom hooks prevent
setup. Restart the provider and review any permission request. This does
not connect Claude quota readings.

The provider can send local hook input including prompts, tool arguments
and results, even in chats without a budget. The helper processes up to
one MiB in memory. It uses the event, chat ID and presence of a helper ID
to decide whether to return context. It never logs or saves that input.
An enabled provider has a local reminder file containing pending budget
IDs, percentages, start times, resets and a yes/no flag for rapid use. Switching to Shadow removes
that file and the matching hooks. Switch back before moving the app,
changing accounts or uninstalling.

At the next supported tool result or prompt in the matching chat, the
helper can return one reminder containing the budget percentage. If the
chat used at least half its budget in the five minutes ending at the
crossing, the reminder also mentions that pace. Repeated failures stay
in local alerts and never trigger a message to the AI.
The provider may send this to its model and retain it as conversation
context. It may use a few tokens. The app never starts a new turn. An
already queued reminder can be used even after the menu app quits.
Turning off banners alone does not turn off Autonomous.

## In-memory history

The W holds up to five recent alerts, including timestamps, saved titles
when enabled, and local chat links, in memory for up to 24 hours. Switching
off Show chat names removes existing alert titles. Clear removes the list.
Temporary chat mutes remain active for 30 minutes or until quit. Nothing
from the alert list is persisted. The usage view receives matched UUIDs
in its private menu pipe to reopen a chat. Percentages per chat describe
only observed work on this Mac.

Smart alerts use existing local response times and token counts from up to
30 days of history for each monitored provider. The menu receives summary
statistics, activity flags and alert reasons. Baselines and pending drop
checks live in memory and clear on quit. No new files, cloud training,
account connections or permissions are needed. Disable Smart alerts to
return to fixed chat thresholds.

Away Mode is optional. The W reads the time since the last Mac input
without capturing keystrokes, pointer positions or screen contents.
When enabled, it observes both local providers even if chat banners
are off. The latest nonempty report stays in memory for up to 24 hours,
including up to five flagged chat details. Hide chat names to redact
titles. Clear recent alerts, disable Away Mode or quit to remove the
report. This feature sends no messages or session control commands.

**Check for Updates** contacts GitHub and its download infrastructure
when clicked. They can see normal network metadata such as the IP
address, requested release and user agent. The updater sends no session
records, chat titles or usage reports. Automatic checks, background
downloads and system profiling are disabled by default. Building the
Mac app downloads a pinned Sparkle distribution on first build.

## Windows beta

Windows keeps switches under the current user’s Software\wtftokens
registry key. Claude Connect is optional. It adds a status line in
Claude Code settings and saves numeric readings in
`%LOCALAPPDATA%\wtftokens\usage.json`. Disconnect before changing
accounts or uninstalling. Windows keeps the last five notices in memory
until quit. Away Mode uses elapsed idle time and holds the latest
report in memory for up to a day. Choosing Open chat passes a validated
chat ID to the Codex protocol handler or Claude Code desktop handoff.
The Windows installer and tray have no update or upload service.
