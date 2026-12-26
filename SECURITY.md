# Security and privacy

Use a trusted local session tree. The reader skips symbolic links under the root.
It does not defend against hostile directory replacement races. Do not run as root.
The Rust reader opens session files read-only and processes lines in memory.
Unix opens refuse final symlinks and nonregular files. The CLI has no
network client. Private menu output can include optional local titles,
project labels and session links. Keep it out of logs. The Mac menu
can open provider apps at the user's request. Claude Connect changes
the local status line command only on explicit opt-in.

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

The W menu owns its watcher and uses SMAppService for login. Migration
checks the old launch agent label and executable before retiring it.

The manual Mac updater uses [Sparkle](https://sparkle-project.org/documentation/)
with a pinned release key, signed feeds bound to the bundle identifier
and archive verification before extraction. Package updates and JavaScript
are disabled. A valid signature establishes who controlled the signing
key. It cannot guarantee the quality of the signed build. Future release
builds require review and secure custody of the signing key. See
[release instructions](docs/UPDATES.md).

The first DMG is ad hoc signed and unnotarized. Verify its checksum
through a trusted channel. See [Apple’s app security guidance](https://support.apple.com/en-us/102445).
The build remaps local Rust source paths and packages license notices.
