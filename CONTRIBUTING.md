Keep parsing, accounting and presentation separate. Use synthetic fixtures only.
Include a regression test for changes to thresholds, replay order or file handling.
Document the reason for every new dependency.

Before a release, generate and review Cargo.lock, commit it, require locked builds,
check formatting, Clippy, tests on all three platforms, cargo audit and cargo deny.
Benchmark cold scans, resident memory, idle CPU and alert latency on synthetic inputs.
Keep publishing disabled until those checks pass and installation paths are verified.
