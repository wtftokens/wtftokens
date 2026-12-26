# Roadmap

1. Establish native builds, a locked dependency graph and independent replay.
2. Validate account windows through upgrades, resets, duplicates and stale periods.
3. Measure polling, rotation and cold start. Design safe checkpoints only after
   measuring scan cost. Reconcile after sleep and bursts of filesystem activity.
4. Add configurable warning thresholds and opt-in native alerts with deduplication.
5. Compare multiple rendered dashboard layouts using synthetic readings. Test
   resize, keyboard control, NO_COLOR, plain output and terminal restoration.
   Show session activity separately from account usage. Validate fork replay
   before adding subagent, failure loop and cache diagnostics or reports.
6. Fuzz input, exercise long runs and benchmark 100 MB through 10 GB.
   Track CPU, memory, startup, compressed size and p95 alert latency.
7. Document diagnostics, installation and release verification. Prepare signed
   provenance, checksums and SBOMs for native binaries and package wrappers.
8. Require cross-platform CI, security review and explicit release approval.

Local reports and opt-in session volume alerts are implemented. Remaining
validation includes visible delivery under desktop permission and Focus
settings and long-running alert frequency on varied workloads.

The first native Mac menu is available locally. Next evaluate readability
with nontechnical users, keyboard and VoiceOver navigation, optional login
launch and consent controls for project labels before wider distribution.

Native login registration, notification controls and saved chat names are
implemented locally. Remaining checks include a full login cycle, delivery
under Focus and VoiceOver navigation.

Local Apple silicon DMG and first-run setup are available. Before any
external release, test on a clean Mac at the minimum OS version, complete
Developer ID signing and notarization, verify Gatekeeper and obtain approval.

Beta 1 supports local Claude Code history and peak usage alongside Codex.
Collect private feedback about installation, provider selection and clarity.
Measure large-history performance and validate changes against new Claude
Code versions. Broader distribution remains subject to release approval.
