# Security and privacy

Use a trusted local session tree. The reader skips symbolic links under the root.
It does not defend against hostile directory replacement races. Do not run as root.
The application opens session files read-only, processes lines in memory and emits
numeric usage data and fixed labels. It has no networking, shell execution, persistent
index, or analytics. Building with Cargo can download dependencies.

JSONL lines may contain confidential material even when only quota fields are used.
The Rust reader skips records over 1 MiB, ignores unsupported schemas and waits
for a newline before processing a record. Missing data can delay alerts.
Do not rely on warnings as spending controls.

Never share raw sessions, paths, IDs, or credentials in issues. Report security
problems privately to the repository owner using only a synthetic reproduction.
