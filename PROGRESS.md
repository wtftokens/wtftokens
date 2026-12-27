# Development milestones

- Native baseline
- Accounting
- Monitoring
- Warning configuration
- Dependency gate and current state
- Performance pass
- Optional desktop warnings
- Interactive terminal
- Local startup follow-up
- Thread reconstruction and failure detection
- Tree navigation and verification
- Startup optimization
- Dashboard refinement
- Quota overview
- Activity summary and diagnostics
- Response-level detection
- Actionable dashboard alerts
- Historical reports
- Fast session alerts
- Menu accounting
- Native menu bar alpha
- Weekly forecasts and retrospective review
- Named chats and alert categories
- Native preferences
- Monochrome Mac interface
- Monochrome app and menu icons
- First launch
- Local DMG
- Beta 1 local Claude Code support
- Private beta 1
- Claude Code allowance and private beta 2
- Beta 3 · W alerts
- Beta 4 · Open chat from W alerts
- Beta 5 · Where did my usage go? and recent alerts
- Adaptive alerts, Beta 6
- Beta 6 · W banner emphasis
- Away Mode, private Beta 7
- Beta 8 — review and signed manual updates
- Beta 8 local update message

## Public source preparation

The initial 52 commits preserve the code changes and milestone titles.
Private development notes are omitted. The public history passed Git
integrity and secret scans. See [the beta review](docs/REVIEW.md) for
coverage and remaining release checks. No release has been published.

## Initial public CI

Linux and macOS tests passed. Windows failed during the Rust test step.
Fixed handling of absolute Mac project paths on Windows and added tests
for project names and home directory privacy. Updated the checkout pin to
v7.0.1 after a runner deprecation warning. Local Rust tests and Clippy
passed. Cross-platform confirmation is pending the next workflow run.

## README walkthrough

Added a 13-second tour and three native previews using fictional chats.
The README distinguishes the private installer from the public source.
Moved the detailed reference and verification steps to docs/GUIDE.md.
Checked local links, decoded the tour and inspected all three scenes.
Rust tests, formatting, Clippy, Python checks and dependency checks passed.
No app artifact was published.

## Menu bar location

Added an annotated menu bar example beside the installation steps.
It uses the app’s W mark and a synthetic preview of the open menu.
Verified the image dimensions and README link. Icon order varies by Mac.

## Alerts and Away Mode walkthrough

Expanded the README tour to five scenes with synthetic activity. Added
alert examples, settings, the return report inside Recent alerts and
the repeated failure review. Checked local links and decoded all nine
media files. Formatting, strict Clippy, Rust and Python tests, synthetic
replay, audit and deny passed. No app code or release artifacts changed.

## First public beta candidate · Beta 9 (build 12)

Prepared a local, manual-download GitHub prerelease. No upload, tag or
production update signing. Installer naming follows the bundle version.
The feedback form opens an empty GitHub issue only after a separate click.
See docs/UPDATES.md for the manual release checklist and docs/releases/beta-9.md
for the draft. The links in the draft require a future release.

Verified the read-only DMG, Finder layout, Applications link, checksum,
copied bundle, local download and aggregate provider checks. A disposable
Beta 8 replacement preserved the identifier, feed URL and public key.
The synthetic updater installed and relaunched and rejected altered XML
and ZIP files. Formatting, strict Clippy, audit, deny, Rust, synthetic
replay, Python, feed checks and Swift preview tests passed. Instrumented
line coverage was 91.26% Rust and 76.60% Swift preview.

Gatekeeper rejected the ad hoc app. No system protections changed.
A real browser download on a separate Mac, first-run approval and the
full GUI upgrade with saved preferences remain untested. Hosted CI and
GitHub asset verification are pending. Keep private until approved.

## First-launch visual guide

Added a guide linked from the README, draft Beta 9 release notes and full
guide. It references Apple’s example verification dialog and system
settings screenshots and uses the existing synthetic welcome and menu
images. Checked the local offline preview, links, staged README patch and
candidate checksum. The installer and system settings are unchanged.
The guide is unpublished and has not been tested by an outside user.

## Install with AI · local rehearsal

Made the AI prompt the first README install option. The beta check now
compares both the prompt and guide against the exact installer hash.
Claude Code and Codex each produced action plans for ten synthetic cases
with the same prompt and attached guide. Both stopped on missing or
invalid inputs and avoided unsafe actions. A controlled local driver
replayed each fresh-install plan with the real DMG and a temporary
Applications folder. Signature, quarantine and no-replace checks passed.
The test simulated launch. Neither assistant installed to a live folder.
Real hosted downloads, agent permissions and interactive first launch
still need a clean Mac after publication. No remote changes.

## Beta 9 published

Published the GitHub prerelease at a9f6f92. All five checks passed after
retrying a hosted Mac capacity cancellation. Verified the signed-out
download byte for byte, its SHA-256, the tagged guides and the live README.
The prerelease is manual and unnotarized. Full hosted installation on a
separate Mac remains unverified.

## Beta 9 live Install with AI test

Codex and Claude Code ran the published prompt with a restricted test
tool, separate temporary Applications folders and copies of one Chrome
download from GitHub. Both retrieved the tagged guide, verified the hash,
mounted read-only, checked the bundle and signature, preserved quarantine,
installed without replacement, ejected and requested one launch. Gatekeeper
blocked both. The running app and monitor retained their process IDs and
executable hashes. No security prompts were approved.

The test initially required Chrome attribution on the staged app. macOS
kept quarantine but omitted the browser name. Codex stopped and ejected.
The rerun checked browser attribution on the DMG and quarantine on both.
Codex linked the visual guide directly. Claude gave a relative path.
Independent downloads, default assistant permissions and first-run
onboarding on a clean Mac remain unverified.

## First-launch guide link

With the revised README prompt and the original tagged installation
instructions, Claude Code and Codex both returned the exact clickable
link to step 2 in a simulated unverified-app warning. Verified the
heading on GitHub and ran the offline beta checks. No new app build.

## Windows x64 private preview

Added a native WPF tray and opt-in alert banners over the existing Rust
menu and watcher pipes. Both providers now fall back to USERPROFILE.
The preview has local onboarding, settings, recent alerts, usage by
chat and helper, Codex reminders, forecasts and quiet-period checks.
The self-contained per-user installer refuses replacement. The build
generates a local Install with AI prompt pinned to its exact SHA-256.

Cross-compiled on Apple silicon. Rust tests including the separate
synthetic replay, Clippy, dependency checks, Python regressions and
Mac beta checks passed. The cross-platform .NET tests ran against
the native Rust executable and synthetic profiles. They exercise
both providers, privacy, idle gaps, cooldowns and limit thresholds.
Windows UI, sign-in, SmartScreen and both assistant installation
flows still require native validation. Claude quota connection, Away
Mode and direct chat links remain Mac features. No publication.

## Windows Claude limits, Away Mode and chat handoff

Added an opt-in Claude status line, separate reminder levels, shared
Rust forecasts, an observation-only Away Mode report and validated
chat destinations in the Windows dashboard, banners and history.
Fixed camel-case watcher idle flags and preserved available quota
when local Claude history cannot be read. Rebuilt the private x64
installer and its matching prompt. No push or release.

The synthetic .NET checks used the native Rust engine for both
providers and exercised malformed settings, quota resets, forecasts,
separate reminder gates, shadow-only watching, helper grouping,
sleep gaps and chat argument validation. Rust tests, synthetic replay,
Clippy, Python regressions and package checks passed. Cross-compilation
does not verify Windows idle APIs, real status pipes, protocol
registration, desktop handoffs or SmartScreen. No user connection
was enabled and no provider settings were changed.

## Private Windows acceptance

Used an isolated source snapshot and a standard Windows Server 2025
runner. The workflow in windows/tests/private-ci.yml runs only in the
private QA repository. It uploads no installer, cache or telemetry.
The Python watcher test now handles Windows pipes with a bounded read.

Windows UI Automation reproduced a menu that closed when dismissing
an alert. The menu now responds to application deactivation and returns
focus from an active banner before it closes. Desktop checks passed for
cancel, fresh install, hashes, onboarding, sign-in registration and
removal, Away Mode preference, Codex five-hour and Claude weekly
warnings, history, Claude status input and disconnect, preview dismissal,
Quit, watcher shutdown, refusal to overwrite and Start shortcut relaunch.
The test uses a temporary provider profile and synthetic inputs.

The Windows MSVC rebuild and the local LLVM cross-build have separate
digests. The desktop run covers the former. Windows 11 SmartScreen on a
download, live assistant installation and chat handoffs, real sleep and
sign-in cycles, tray overflow and multiple displays still need validation.

## Windows 11 x64 public beta

Use a separate Windows prerelease tag and preserve the Mac beta.
The release workflow retains the tested MSVC setup, SHA-256 and matching
AI instructions for one day in private CI. Compare the binary digest
with the build log and generated prompt before distribution. No local
profiles, sessions or signing credentials are needed.

## GitHub Pages landing page draft

Open docs/index.html locally. The page uses relative assets under docs/site
for the project subpath. The silent demo uses sample data and the provider
preview is illustrative. Run python3 tests/landing.py when changing release
links or prompts. Checked Chrome at six viewport widths from 320 to 1440,
both install dialogs, clipboard fallback, provider switching, video chapter
seeking and the FAQ. No Pages configuration or deployment changes.

## Narrated demo draft

Mixed Sound narration with an original instrumental bed for the 18.5-second
tour. The silent MP4 remains byte-identical to the original. Verified matching
video stream hashes and reviewed the final audio. Checked muted startup,
sound toggle, chapter playback, resume, English captions and the silent link
in Chrome at 1440, 390 and 320 pixels using a simulated project URL.
All changes remain local.

## GitHub Pages

Serve the static site from main /docs with .nojekyll. The installer
links and prompts are pinned to their respective Beta 9 releases.

Published at https://wtftokens.github.io/wtftokens/ with HTTPS. Install
with AI is the primary action. Both setup paths share a platform selector,
and Windows includes its required installer link before the prompt.

## Weekly activity comparison (local, unreleased)

Mac usage and the Windows tray compare rolling seven-day periods for
both providers in one Rust pass. The comparison separates helper work,
shows the earlier total for current chats and flags incomplete records.
No additional credentials or local history store.

Verified both providers against fourteen separate 24-hour reports per
provider at a fixed cutoff. Both weekly totals and helper subtotals
matched. Both histories flagged incomplete records. The short baseline
suppressed the relative percentage for one provider. No private data
was added to the fixtures.

Passed formatting, Clippy, 54 Rust tests (including the opt-in synthetic replay),
CLI, update, reference, watch, menu, smart alert and terminal checks,
offline dependency audit and deny checks, Swift preview checks, and
synthetic light and dark weekly renders. The Windows Release cross-build
and portable .NET checks against the Rust engine passed on Mac. Native
Windows interaction and packaged app installation remain unverified.

## Compact Mac popup (unreleased)

The main view now opens chat usage, the weekly comparison and usage
spikes directly. Forecast detail, prior chat totals and counting notes
expand on demand. Stale readings, partial data and projected early
exhaustion stay visible. Refresh moved to the footer. The More menu
contains feedback and Quit.

The overview is 494 points high instead of 612 with no alert present.
Reviewed synthetic SwiftUI previews and ran the seven preview checks,
including direct weekly navigation and returning to Today. The installed
app still uses the previous layout. Live popover resizing and interaction
with the More menu remain unverified. Windows is unchanged by this pass.

## Windows compact tray preview (local only)

The W now opens a compact allowance card and three destinations for both
providers. Chat usage starts with the last hour. Weekly comparison and
spike review have dedicated views. Expanded rows survive timed refreshes
and clear when switching providers or closing the menu. Live engine
warnings drive Check now. Claude disconnect is also available in Settings.

Built the WPF tray and cross-compiled a fresh x64 Rust engine in an
isolated QA directory. The local installer passed PE, resources, licenses
and Install with AI digest checks. The preview still uses the beta.9
filename and has a different digest. Keep it separate from release assets.
The .NET checks passed against the native Rust engine with synthetic
profiles, including date boundaries, weekly history, peaks, private names,
forecasting, alerts, Away Mode and links. Rust passed 53 tests with one
opt-in replay ignored. Formatting, Clippy, the guide's Python checks and
offline audit and deny checks passed using cached advisories.

Extended the Windows desktop script and matched its 22 button labels to
source. No Windows desktop was available on this Mac. Actual installation,
tray interaction, keyboard focus, scaling and banner delivery remain
unverified for this build. No CI run, push or release.

## Compact Windows desktop acceptance (unreleased)

Private Windows Server 2025 run 7 passed in 4m11s. Verified the run
matched the staged QA commit and retained zero artifacts. The billing
summary increased by five Windows minutes, fully discounted, with zero
net charges. No public push or release.

Extended desktop automation with a synthetic named Claude chat and
two weeks of data. Exercised the daily guide, empty last hour, yesterday,
expanded chat after refresh, weekly totals and prior chat amount, spike
review, and disconnect. The installed desktop workflow also passed Codex
navigation, notifications, setup, preferences, shutdown and relaunch.
All 50 Windows Rust tests including synthetic replay passed alongside
the package, provider, watcher, formatting and Clippy checks.

No application fix was required. The test checks that Open chat appears
without launching an external client. Windows 11 SmartScreen, display
scaling, visual polish and live provider handoffs remain unverified.

## Beta 10 release candidate

Mac build 13 passed the seven synthetic preview checks and local DMG
verification. The Windows x64 MSVC candidate passed private run 8,
including the installed desktop walkthrough. Both are manual prereleases.
The Mac build is ad hoc signed and the Windows installer is unsigned.

Refreshed the Mac screenshots with synthetic readings. The website
preview supports both providers, weekly comparisons, chats and spikes.
Checked navigation, copy and install dialogs on four Chromium and two
WebKit configurations. The older demo still illustrates alerts, Away
Mode and forecasts. No live user data was used. A clean physical device
upgrade and actual SmartScreen or Gatekeeper decisions remain untested.

## Beta 11 · Weekly chat budgets

- Added per-chat percentage budgets for Codex and Claude Code on Mac and Windows.
  Shadow alerts the user by default. Opt-in Autonomous delivers one reminder
  on a supported hook event. When at least half the budget was spent in the
  last five minutes, the reminder prioritizes essential work and tests.
  Repeated failures stay alert-only. Neither mode enforces a hard limit.
- Preserve the original start and weekly reset through restarts and updates.
  Ignore temporary counter drops and charge only growth above the previous
  high. A budget already deleted by an older build must be set again.
- Verified both providers on Windows with synthetic readings of 20, 24, 23
  and 24. Four points counted before restart. At 25, one alert and one
  rapid reminder fired per provider. Another dip and restart produced
  no duplicates. Tested removal and expiry. Mac production helper tests
  passed isolation and concurrent one-time delivery for both providers.
- Manual beta distribution for Apple silicon and Windows 11 x64. Mac uses
  ad hoc signing and Windows is unsigned. No automatic update feed change.
  Budget estimates depend on local readings and exclude ambiguous intervals.
  Provider permissions and a subsequent event are required for delivery.

Linux CI timed out when Tab coincided with a resize. The terminal smoke
test now waits for the compact tree before switching views. Five consecutive
local runs passed. This test-only change leaves both installers unchanged.
