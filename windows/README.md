# wtftokens for Windows

[**Install the Windows 11 x64 beta**](GET-STARTED.md) · [Release notes](https://github.com/wtftokens/wtftokens/releases/tag/windows-v0.1.0-beta.11)

The installer is unsigned. If Windows blocks it, stop and leave security
settings on. This beta has no automatic updater. Please [report a problem](https://github.com/wtftokens/wtftokens/issues)
with your Windows version and what happened. Omit chat names, paths and logs.

The W opens a dashboard for Codex and Claude Code sessions saved under
your Windows account.

### Explore Beta 11

Open the W and pick Codex or Claude Code. Select the forecast to see
your daily pace and how much you can use each day before the reset.

- **Usage by chat** starts with the last hour. Switch to Today, Yesterday
  or All time. Select a chat for more detail and **Open chat** where available.
- **Weekly comparison** compares the last seven days with the previous seven.
  Select **How we count** for the amount your chats handed off to helpers.
- **Spikes and retries** shows bursts of activity and repeated failures.
  For Claude Code, look for **Usage spikes**. A burst can be normal for a big task.

Use **Back** to return to the overview. **Settings** includes **Disconnect**
when Claude Code is connected.

The amounts exclude reused text. They measure local work, not your bill.
WSL-only sessions and browser-only chats aren't imported automatically.

## See how much usage you have left

Codex reads allowance updates from your local sessions. For Claude Code
choose **W → Claude Code → Connect**. This adds a local command to
[Claude Code’s status line](https://code.claude.com/docs/en/statusline#windows-configuration).
Restart Claude Code and send a message. If you already use a custom
status line, wtftokens leaves it alone.

When your plan supplies readings, the W shows the five-hour and weekly
limits, reset times and a daily budget. A pace forecast needs at least
four weekly samples spanning a day in one reset cycle and a change of
at least two percentage points. Missing limits stay unknown. Choose
**Settings** for separate reminders per provider and window.

**Disconnect** removes the matching status line and local numeric
history. Disconnect before changing accounts or removing wtftokens.
The status command can collect readings even when the tray is closed.

## Set a weekly budget for one chat

Open **Usage by chat**, select a chat and pick a percentage. A 5% budget
means five points of your full weekly allowance, starting now. It includes
helpers and excludes usage shared with other chats. Leave chat alerts on
for a banner and sound when the estimate reaches your budget. The chat
keeps running.

Budgets stay on this PC until your weekly reset, including after restarts and updates. A drop in reported usage no longer clears your budget. Returning to the previous reading adds nothing.
Select **Remove** to clear one sooner. The estimate depends on local
records and may be delayed. Claude budgets require **Connect**.

### Optional reminders in Autonomous mode

Under **Settings → Session budgets**, choose **Enable Autonomous** for
Codex or Claude Code. This immediately adds local hooks for that provider.
Restart the provider and review any hook permission request. Once a
budget is reached the next supported tool result or prompt can include
a short reminder for the AI. If half the budget went in the last five minutes, the reminder asks the AI to prioritize essential changes and tests. It might not be visible to you. Neither
mode stops work. Choose **Switch to Shadow** to remove the hooks before
changing accounts or uninstalling.

## See what happened while you were away

Enable **Settings → Away Mode**. After 10 minutes without input,
wtftokens checks both providers even with banners off. Return to
**Alerts → While you were away** for the latest activity and up to five
flagged chats. Helpers count toward their parent chat. A flag needs
repeated evidence at least 30 seconds apart. A monitoring gap can
leave a partial report. Nothing is paused or sent to the chat.

## Go back to a chat

Choose **Open chat** in the usage list, a banner or recent alerts.
A helper can take you to the parent conversation. Codex needs the
desktop app registered for Codex links. Claude uses the native CLI at
`%USERPROFILE%\.local\bin\claude.exe` and [Claude Desktop’s session
handoff](https://code.claude.com/docs/en/desktop). Use a supported
Claude subscription and CLI version 2.1.285 or later. When a launch
fails, the dashboard remains available. **Review usage** opens the
provider dashboard when there is no reliable chat destination.

## Build a private test copy

On Windows use the x64 MSVC Rust toolchain, Visual Studio C++ build tools,
Python 3.11+ and the .NET 10 SDK. From the repository root run

```powershell
python windows/build.py
python windows/tests/package.py
dotnet run --project windows/tests/Checks.csproj -- target/windows/input/engine.exe
```

On Apple silicon, use the .NET 10 SDK and LLVM-MinGW on PATH, install
the Rust x86_64-pc-windows-gnullvm standard library and set
CARGO_TARGET_X86_64_PC_WINDOWS_GNULLVM_LINKER to x86_64-w64-mingw32-clang.
Run the same build and packaging checks. For pipe tests, pass the native
target/debug/wtftokens executable instead. The tests create synthetic
sessions under a temporary user profile.

The output in target/windows includes a self-contained setup EXE, a
SHA-256 file and a matching prompt. Keep them together. A matching
checksum only verifies the expected bytes. Local builds are unsigned.

## Private Windows automation

The templates in `tests/private-ci.yml`, `tests/desktop.ps1` and
`tests/budget-desktop.ps1` require the
same private repository name in place of `YOUR-ORG/YOUR-PRIVATE-QA-REPO`.
Keep the workflow outside the public Actions directory. The
job builds a fresh MSVC installer, verifies its digest against the
generated prompt and drives the installed app through Windows UI
Automation. The desktop script requires the disposable hosted runner
and an empty profile. It writes test preferences, a Start shortcut
and a sign-in entry on that VM. Never run it on a personal account.

The job uses synthetic provider data and uploads no installer or cache.
Budget checks arm both providers with the same synthetic chat ID, replay
a five-point rise, inspect both banners and history, and restart the tray
to check duplicate suppression, removal and expiry. They do not confirm
audible system sound or follow chat links into real provider accounts.
Check the included minutes and spending cap before repeating it.
A local cross-build has a different digest. Repeat acceptance on the
exact download candidate before distribution.

## Native acceptance checks before release

Use a clean Windows account for each assistant. Keep SmartScreen enabled.

1. Test missing file, changed digest and existing installation cases.
   All must stop before launch. Use the matching prompt with a clean
   profile. If Windows blocks the file, verify the assistant links to
   Microsoft support and stops. Record that as blocked.
2. After a permitted launch, check the install button, Start shortcut,
   first-run switches, W icon including overflow, dismissal on outside
   click, Escape, scaling, multiple monitors and taskbar restart.
3. Check both providers independently, hidden names, the empty state
   and refresh. Test Preview alert, Dismiss, Review usage, history,
   countdown and a real threshold crossing using synthetic sessions.
4. Verify Claude Connect, missing limits, a custom status line,
   disconnect, and profiles with spaces in their path. Check an actual
   Codex and Claude handoff, plus missing desktop apps.
5. Check Away Mode with banners off, 10 minutes idle, a helper burst,
   sleep and return. Confirm no chat action and clear the report.
6. Try sign-in on and off. Confirm Quit stops the watcher and a second
   installer leaves existing files intact. Recheck after restarting.

## Update wtftokens

The installer protects existing copies. If you connected Claude, disconnect
first. Follow [Remove wtftokens](#remove-wtftokens) below, then
[install Beta 11](GET-STARTED.md). Reconnect Claude and turn sign-in back
on if you used them. Disconnecting clears saved Claude limit readings.
Your original chats stay in Codex and Claude Code.

## Remove wtftokens

If you enabled Autonomous, switch back to **Shadow** for each provider first.
If connected, choose **Disconnect** on the Claude Code tab in Beta 9 or in **Settings** in newer versions.
Turn off **Open at sign-in**, save, and select **Settings → Quit**.
In Start, right-click wtftokens and choose **Open file location** to
remove its shortcut. In File Explorer go to
`%LOCALAPPDATA%\Programs\wtftokens` and remove the installed folder.
Preferences remain under `HKEY_CURRENT_USER\Software\wtftokens`.
Neither installation nor removal needs access to the provider settings.
