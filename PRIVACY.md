# Privacy

wtftokens reads local Codex session JSONL files. They can contain private
prompts, code and tool output. The reader examines bytes in memory to find
quota events. No session content is written to disk by the application.
Its account history and file positions disappear when the process exits.

Terminal and JSON output can reveal usage patterns and reset times. Treat
redirected output as private. The CLI has no accounts, runtime network
requests, analytics, update checks or default notifications. Development
tools can contact package registries and advisory databases.

Use a trusted session directory for a single account. See SECURITY.md for
filesystem limitations and reporting guidance.

With watch --notify, the operating system receives a fixed usage warning.
It may appear on the lock screen or in notification history. No percentages,
session identifiers, paths, commands or prompts are supplied to the helper.
