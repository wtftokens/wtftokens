# Local quota pipeline

The CLI resolves a trusted sessions root. The reader walks up to three nested
directories and tracks JSONL offsets in memory. The Codex decoder in lib.rs
extracts account readings from event_msg/token_count envelopes. A Reading
contains only time, duration, usage percentage and reset time. A future
provider should supply its own isolated meter per account.

Meter orders the readings and calculates changes and warnings. main.rs handles
polling and presentation. Never derive per-session spend from shared quota.
There is no database, background service or runtime network client.

Clap derives the CLI, chrono handles RFC3339 and UTC formatting, serde derives
the report schema and serde_json handles both JSONL input and JSON output.
