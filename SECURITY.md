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

The 1 MiB limit includes the newline. An oversized record is counted once
even when it spans polls. The skipped count also covers malformed JSON with
the literal token_count marker. It does not count every unsupported schema.
The reader trusts ancestor directories and does not detect hard links.

Review Cargo.lock changes alongside deny.toml. CI checks RustSec advisories,
licenses, sources and duplicate versions. Keep checkout pinned and review
tool version changes separately from application changes.

Opt-in desktop alerts execute a fixed absolute helper directly, with static
arguments and no shell. Only enable them on a trusted local desktop.

The macOS build uses ad hoc local signing. It is not notarized for public
distribution. Only run trusted builds. The UI starts its bundled engine
directly with numeric time bounds and treats project labels as plain text.

The app uses SMAppService for the menu login item and one per-user
LaunchAgent for the separate notification watcher. Saving alerts uses
fixed launchctl commands and a property list with the bundled engine
path, switches and numeric settings. It checks the existing label and
executable before replacing the job. No elevated helper is installed.

Beta 1 remains ad hoc signed and unnotarized. Verify the checksum over
a trusted channel and share only the installer, never the build folder.
See [Apple’s app security guidance](https://support.apple.com/en-us/102445).
The build remaps local Rust source paths, rejects embedded home paths and
packages license notices from the locked dependency graph.
