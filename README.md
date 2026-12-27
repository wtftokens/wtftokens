<h1 align="center">wtftokens</h1>

<p align="center">
  <a href="https://wtftokens.github.io/wtftokens/"><strong>Visit the website ↗</strong></a>
</p>

<p align="center">
  <strong>Know when Codex or Claude Code is using more than you expected.</strong><br>
  Get a warning while you work, see what kept running while you were away,<br>
  and check whether your weekly allowance will last.
</p>

<p align="center">
  <a href="#install-with-ai"><strong>Install with AI</strong></a> ·
  <a href="windows/GET-STARTED.md">Windows 11</a> ·
  <a href="#install-on-your-mac">Mac manual install</a> ·
  <a href="#session-budgets">Session budgets</a> ·
  <a href="#weekly-comparison">Weekly comparison</a> ·
  <a href="#catch-a-spike-while-you-work">Alerts</a> ·
  <a href="#away-mode">Away Mode</a> ·
  <a href="#will-your-allowance-last">Forecasts</a> ·
  <a href="#find-your-busiest-chat">Chat history</a> ·
  <a href="PRIVACY.md">Privacy</a>
</p>

**New in Beta 11** · [Give a chat a weekly budget](#session-budgets). Get an alert yourself or ask wtftokens to remind the AI once, too. Your budget now stays put when the usage meter dips.

## Install with AI

Updating from an earlier beta? On Mac, quit wtftokens and [replace the app](#install-on-your-mac). On Windows, follow the [upgrade steps](windows/README.md#update-wtftokens).

| Choose your computer | Free beta |
| --- | --- |
| **Windows 11 · x64** | [Download the installer](https://github.com/wtftokens/wtftokens/releases/download/windows-v0.1.0-beta.11/wtftokens-0.1.0-beta.11-windows-x64-setup.exe) · [Copy the Windows AI prompt](windows/GET-STARTED.md) |
| **Apple M-series Mac · macOS 14+** | [Copy the Mac AI prompt](#mac-installation) · [Install manually](#install-on-your-mac) |

**On Windows**, save the installer in Downloads, then paste the [Windows prompt](windows/GET-STARTED.md) into Codex or Claude Code. The assistant checks the file before asking to open it. This beta is unsigned. If Windows blocks it, stop and leave security settings on.

After setup, look for **W** near the clock or under the up arrow. Turn on alerts in **Settings** and try **Preview alert**. [See the Windows guide](windows/README.md) for Claude limits, Away Mode and uninstall instructions.

### Mac installation

Open **Claude Code** or **Codex** on your Mac. Copy the whole box below into a new chat. The assistant needs access to local files.

```text
Install wtftokens Beta 11 on this Mac. Follow the attached INSTALL.md or
https://github.com/wtftokens/wtftokens/blob/v0.1.0-beta.11/INSTALL.md
Use only the official Mac installer. Verify its SHA-256 before opening it:
25b9b72c122c9eb284da242fbf293c899149a84529d4e871bf68620a9f24bf10
Stop if anything is missing, fails verification, or is already installed.
Keep Mac security and my settings intact. Let me handle any prompts.
Explain what you did and where to click next in simple terms.
If Apple can't verify the app or you can't confirm it opened, include
this exact clickable Markdown link in your reply, outside any code block.
[See the Mac warning screenshots](https://github.com/wtftokens/wtftokens/blob/v0.1.0-beta.11/docs/FIRST-LAUNCH.md#2-read-the-warning-and-click-done)
If macOS reports damage or malware, skip the link and tell me to stop.
```

**If your Mac blocks the app**, [see the first-launch screenshots](docs/FIRST-LAUNCH.md). Apple hasn’t notarized this beta. Never share your password in chat. [See what the assistant will do](INSTALL.md) or [install without AI](#install-on-your-mac).

## See how it works

The tour shows the earlier Mac layout. The screenshots below show the new menu with sample data. On Windows, open the W in your system tray and choose **Alerts** for recent warnings and Away Mode reports.

![22-second tour. A banner flags a busy chat. Away Mode reports repeated failures. The weekly forecast warns of an early limit, and the usage report shows which chat to check.](docs/images/tour.gif)

## Weekly comparison

<p align="center">
  <img src="docs/images/menu-preview.png" width="44%" alt="Compact Mac overview with weekly and five-hour limits and three shortcuts.">
  <img src="docs/images/week-preview.png" width="44%" alt="100K new tokens in the last seven days compared with 80K the week before.">
</p>

**This week went up 25%. What changed?** In this example, Garden planner went from 53K to 73K tokens. Summer trip stayed at 27K. Most of the extra work went to helpers, the smaller tasks a chat starts on your behalf.

On Mac or Windows, open **W → Codex or Claude Code → Weekly comparison**. Compare the last seven days with the seven before them. Expand a chat to see its earlier total. Select **How we count** for helper usage.

The bars count new tokens recorded on this computer. Helpers are already included in their parent chat. Your plan can count usage differently. With too little history, you’ll see recorded totals without a percentage change.

## Session budgets

Want a heads-up if one chat uses 5% of your week? Open **W → Usage by chat**, expand the chat and choose **5%**. If you have 70% left, that gives this chat five percentage points of the full weekly allowance. Counting starts when you set the budget.

**Your budget stays put.** Restarting the computer or updating wtftokens keeps the budget until the saved weekly reset, unless you remove it. If the weekly meter goes from 44% down to 43% and back to 44%, the budget stays active and that rebound adds nothing. If a previous build lost a budget, set it again once.

Choose a mode for Codex or Claude Code under **Settings → Session budgets**.

| Mode | When a chat reaches its budget |
| --- | --- |
| **Shadow** (default) | With chat alerts on, a banner and chime let you know. Click the banner to open the chat. The AI receives nothing. |
| **Autonomous** | The same alert settings apply. The next supported tool result or prompt also gives the AI one reminder to keep the remaining work concise and avoid unnecessary retries. |

**Rapid budget reminders.** If a chat uses at least half its budget in the five minutes before it hits the limit, Autonomous asks the AI to finish essential work and tests first. For a 5% budget, that means at least 2.5 percentage points of your weekly allowance. Repeated failures only alert you.

Neither mode stops work or guarantees a hard cap. The estimate includes helpers and leaves out intervals shared by multiple chats. Late or missing readings can affect it. Claude Code needs **Connect** for weekly readings.

Autonomous adds two local hooks for the provider you choose. They receive events across its chats and only return a reminder to the matching budgeted chat. Restart Codex or Claude Code after enabling it. In Codex, review the two wtftokens commands in **Settings → Hooks** or `/hooks` before trusting them. The reminder may be invisible in the transcript. It uses the next supported event, so an idle chat gets no new turn. Switch back to **Shadow** before uninstalling. [Privacy and settings](PRIVACY.md#weekly-chat-budgets)

## Catch a spike while you work

<p align="center"><img src="docs/images/alerts.png" width="402" alt="Two example banners. Garden planner used 65K tokens in five minutes. In a separate example, the five-hour allowance fell seven points with no matching work on this Mac."></p>

An alert appears under the W for ten seconds. What you do next depends on what it says.

| What you see | What it means | What you can do |
| --- | --- | --- |
| **Above usual** | Garden planner used 65,000 tokens in five minutes. That’s unusually busy for your recent work. | Click **Open chat** to check progress. If the chat can’t open directly, review its activity in wtftokens. |
| **No matching work** | Your allowance fell while this Mac looked idle. Another device or a gap in the records could explain it. | Click **Review usage** to see what was active during the drop. |
| **Weekly · 10% left** | You reached the reminder you chose for this app. | Check the reset time before starting another big task. |

**Try it now.** Open **W → Settings → Preview bar** to see a sample alert. Under **Chat budgets and heavy usage**, turn on **Smart alerts** so wtftokens can learn what’s typical for you. Enable **Include Claude Code** to monitor both apps. **Unexplained drops** also needs a limit reminder turned on for the window you want to watch.

## Away Mode

You leave two chats running while you get lunch. When you return, you want to know whether either one needs your attention.

<p align="center">
  <img src="docs/images/settings.png" width="45%" alt="Settings with Away Mode on and separate Codex reminders at 10% left for five hours and 25% left for the week.">
  &nbsp;
  <img src="docs/images/history.png" width="45%" alt="Recent alerts shows two chats active while away. Garden planner was flagged for repeated failures. Below are a chat mute button and a Claude Code weekly reminder.">
</p>

1. **Before you leave**, turn on **W → Settings → Away Mode**. It starts checking after ten minutes without keyboard or mouse activity. Leave the W running.
2. **When you return**, click the **bell**. Under **While you were away**, you can see how many chats were active and which ones showed sustained high usage or repeated Codex failures.
3. **In this example**, two chats were active. Only Garden planner was flagged. Check its failed step before asking Codex to continue.

**Away Mode only reports what it found.** It never pauses a chat or sends it a message. That’s what “Test only” means in the beta.

Missed a banner? The bell keeps the last five alerts across both apps for up to 24 hours, or until you quit. You can **mute one chat for 30 minutes** and still get reminders about your limits.

## Will your allowance last?

<p align="center"><img src="docs/images/claude.png" width="374" alt="Claude Code has 73% left for the week and 39% left in the five-hour window. The forecast estimates the weekly limit will run out before reset."></p>

**73% left sounds comfortable.** But at 24% per day, that gives you roughly three days. If your weekly limit resets later than that, you might want to wait until the reset to start a large task. The daily guide shows how much you can use each day to make the remaining allowance last.

- Choose **Codex** or **Claude Code** under the W to see the latest five-hour and weekly readings, when they reset, and when the app last heard from them.
- Under **Settings → Alerts under the W**, pick a separate reminder for each limit in each app. For example, get a heads-up at **10% left** for five hours and **25% left** for the week.
- The weekly forecast needs at least a day of readings and enough change to estimate your pace. Claude Code limits require [Connect](#common-questions) on a supported plan.

## Find your busiest chat

<p align="center">
  <img src="docs/images/usage.png" width="45%" alt="Usage by chat shows a drop from 81% to 73% remaining, with Garden planner using 73K fresh tokens and Summer trip using 27K.">
  &nbsp;
  <img src="docs/images/review.png" width="45%" alt="Spikes and retries shows one retry loop in Garden planner and a five-minute peak of 65K tokens.">
</p>

**Usage by chat** — Select **Recent** on Mac or **Last hour** on Windows to investigate a drop, or compare **Today**, **Yesterday** and **All time**. Expand a chat to separate its own work from work it handed to helpers. In this example, Garden planner accounted for 73,000 of the 100,000 fresh tokens recorded on this Mac.

**Spikes and retries** (Codex) or **Usage spikes** (Claude Code) — A busy chat can be doing useful work. Here, the stronger clue is that Codex failed at the same step at least three times in two minutes. Open the conversation and check the error before retrying.

<details>
<summary>What’s a token, and why are there two percentages?</summary>

Tokens are small pieces of text the AI reads or writes. Fresh tokens count new input and replies. Text the AI reused is shown separately.

Your weekly allowance fell from 81% to 73% across the account. Garden planner’s 73% share is a separate measurement of the work recorded on this Mac. The matching numbers are a coincidence. The provider doesn’t tell wtftokens exactly how much of your allowance each chat used.

</details>

## Install on your Mac

**[Download wtftokens for Mac ↓](https://github.com/wtftokens/wtftokens/releases/download/v0.1.0-beta.11/wtftokens-0.1.0-beta.11-arm64.dmg)** · [Release notes](https://github.com/wtftokens/wtftokens/releases/tag/v0.1.0-beta.11)

Download the **.dmg** file. You can skip the source code files. You’ll need a Mac with an **Apple M-series chip** and **macOS 14 Sonoma or later**. Check both under **Apple menu → About This Mac**.

1. Double-click the **wtftokens** file ending in **.dmg**.
2. Drag **wtftokens** into **Applications**. Eject the installer in Finder.
3. Open **Applications → wtftokens**. Choose whether to show chat names, get alerts, or open the app when you log in. You can change these later.
4. Click **Open my menu**. Next time, click the **W with a dot** in the top-right menu bar near the clock. Its exact position depends on your other icons.

![Example Mac menu bar with an arrow pointing to the wtftokens W, to the left of the Wi-Fi icon and clock. The usage panel opens directly below it.](docs/images/menu-bar.png)

**Mac says “wtftokens Not Opened”?** [Follow the first-launch guide with screenshots](docs/FIRST-LAUNCH.md). Apple hasn’t notarized this beta. If your Mac reports damage or malware, stop and leave the app closed.

<details>
<summary>See the first screen</summary>

<p align="center"><img src="docs/images/setup.png" width="430" alt="First launch with optional switches for opening at login, showing chat names and enabling alerts. Open my menu is at the bottom."></p>

</details>

## Common questions

**Why is the menu empty?**<br>
Use Codex or Claude Code on this Mac, wait for a reply, then click refresh. wtftokens reads activity saved locally. Browser-only chats won’t appear.

**Why can I see Claude Code chats but no limits?**<br>
Choose **Claude Code → Connect**, restart Claude Code, then send a message. This optional step adds a local status line so supported plans can share limit readings with wtftokens. It leaves an existing custom status line alone. [Connection and disconnect instructions](docs/GUIDE.md#claude-code)

**Do my chats leave my Mac?**<br>
wtftokens processes your activity locally. You can hide chat names before sharing your screen. Checking for updates contacts GitHub without sending chat data. [Privacy details](PRIVACY.md)

---

[Full guide](docs/GUIDE.md) · [Command line](docs/GUIDE.md#local-development) · [Run the checks](docs/GUIDE.md#verify) · [Contribute](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)
