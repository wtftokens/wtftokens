# Beta 8 review

## Changes and evidence

- Claude quota cleanup could recursively remove a directory at the expected file location. Cleanup now uses unlink. Reads are bounded and validate the opened descriptor. On Unix the Rust telemetry reader also refuses final symlinks and avoids blocking on a FIFO. These checks do not isolate a compromised user account.
- Clamped legacy alert threshold arithmetic, consolidated per-window checks and root resolution, and reduced repeated name lookups within a poll. Watchers exit cleanly on a closed output pipe.
- Added manual signed updates. A disposable loopback installation upgraded and relaunched. Sparkle rejected separately modified XML and ZIP files. The production feed and ZIP passed public-key verification and modified copies failed. The GitHub route and native confirmation flow still need a live release test. See [release instructions](UPDATES.md).
- Cargo audit, deny, formatting and strict Clippy checks passed. Gitleaks reported no secrets in the scanned local history or source. Scanners cannot establish the absence of secrets or vulnerabilities.

## Testing and performance

51 Rust tests passed by default. The ignored replay also passed separately with synthetic data. Additional checks included CLI and watcher tests, seven Swift verification modes and nine preview renders.

| Instrumented scope | Line coverage | Missed |
| --- | ---: | ---: |
| Rust including inline tests | 91.28% | 306 of 3,509 |
| Swift preview excluding the harness | 77.56% | 833 of 3,712 |

The Rust baseline was 72.35%. The final run captures watcher shutdown as well as more scenarios. Run tests/coverage.sh for line reports. Production-only Swift launch and updater paths are outside the preview denominator. Prioritize OS callbacks, login registration, alert edge cases and fault injection. Linux and Windows CI remain unverified locally.

Synthetic CLI benchmark during concurrent work measured 435.7 ms on the first run and 143.8 ms warm median. Two warm runs exceeded 150 ms. Repeat under isolated conditions before claiming the target. Watcher latency was 513 ms median and 736 ms p95. Idle watcher CPU was 0.133% with 6.33 MiB RSS. Idle terminal CPU was 0.391% with 4.48 MiB RSS. These measurements exclude the Mac UI.

## Release preparation

The source history has been reviewed separately from the distributable
artifacts. The original Beta 8 installer predates the inline update message.
Build fresh artifacts with an incremented build number before publishing.
Keep private keys and local build directories out of release assets.
See [the release guide](UPDATES.md) for signing and upgrade checks.
