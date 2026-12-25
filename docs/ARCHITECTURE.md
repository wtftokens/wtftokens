# Local quota pipeline

The CLI resolves a trusted sessions root. The reader walks up to three nested
directories and tracks JSONL offsets in memory. The Codex decoder in lib.rs
extracts account readings from event_msg/token_count envelopes. A Reading
contains only time, duration, usage percentage and reset time. A future
provider should supply its own isolated meter per account.

Meter orders the readings and calculates changes and warnings. main.rs handles
polling and presentation. Never derive per-session spend from shared quota.
There is no database, background service or runtime network client.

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

Initial histories at least 64 MiB across multiple files use one scoped worker
alongside the calling thread. Alternating sorted file sizes spreads large
files across both readers. Merging their bounded histories is safe because
the combined cutoff cannot be earlier than either local cutoff. Smaller
scans avoid thread setup. Each reader borrows complete lines directly from
a buffer of at most 1 MiB and assembles split lines separately.

Crossterm handles alternate-screen drawing, key events, terminal size and
raw mode. The renderer compares rows to avoid repainting unchanged data.
Unix signal-hook flags allow SIGINT, SIGHUP and SIGTERM to unwind the screen
guard. The interactive view uses process-local numeric aliases and filesystem
modification times. These are deliberately separate from quota accounting.
Desktop notification helpers receive only literal messages. One child at a
time runs independently of terminal input and polling.

The decoder deserializes only event and payload fields required for quota.
An object-only visitor prevents Serde's positional struct decoding from
treating an array as a payload. The limits subtree remains a JSON value so
a malformed slot does not invalidate its valid sibling.
