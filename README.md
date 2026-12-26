<h1 align="center">wtftokens</h1>

<p align="center">
  <strong>Where did my Codex or Claude Code usage go?</strong><br>
  See what’s left, find your busiest chats, and catch repeated failures from your Mac’s menu bar.
</p>

<p align="center">
  <a href="#install-on-your-mac">Install on your Mac</a> ·
  <a href="#find-your-busiest-chat">Explore the app</a> ·
  <a href="PRIVACY.md">Privacy</a> ·
  <a href="docs/GUIDE.md#build-the-mac-app">Build from source</a>
</p>

![13-second demo with sample data. A forecast warns that the weekly limit may run out early. Garden planner used 73,000 of 100,000 fresh tokens on this Mac. The same step failed repeatedly in that chat.](docs/images/tour.gif)

You step away for lunch. When you come back, your weekly allowance has dropped. Was it the chat you left running, a helper it started, or something on another device?

Click the **W** near the clock. wtftokens shows which chats were busy while your allowance fell. If Codex kept trying the same failed step, you’ll know where to look before asking it to try again.

## Install on your Mac

**The app is in private beta.** The source code is public. There’s no public installer yet. GitHub’s **Download ZIP** gives you the code. The Mac installer will appear under [Releases](https://github.com/wtftokens/wtftokens/releases) when it’s ready.

No Terminal or wtftokens account needed. If you received a beta installer, you’ll need a Mac with an **Apple M-series chip** and **macOS 14 Sonoma or later**. Check both under **Apple menu → About This Mac**.

1. Double-click the **wtftokens** file ending in **.dmg**.
2. Drag **wtftokens** into **Applications**. Eject the installer in Finder.
3. Open **Applications → wtftokens**. Choose whether to show chat names, get alerts, or open the app when you log in. You can change these later.
4. Click **Open my menu**. Next time, click the **W with a dot** in the top-right menu bar near the clock. Its exact position depends on your other icons.

![Example Mac menu bar with an arrow pointing to the wtftokens W, to the left of the Wi-Fi icon and clock. The usage panel opens directly below it.](docs/images/menu-bar.png)

> **If macOS blocks the app**, stop and check with the person who sent it. Apple hasn’t notarized this beta. [Read Apple’s guidance](https://support.apple.com/en-us/102445) and keep your Mac’s security settings enabled.

<details>
<summary>See the first screen</summary>

<p align="center"><img src="docs/images/setup.png" width="430" alt="First launch with optional switches for opening at login, showing chat names and enabling alerts. Open my menu is at the bottom."></p>

</details>

## Find your busiest chat

<p align="center">
  <img src="docs/images/claude.png" width="43%" alt="Claude Code overview showing 73% left for the week, 39% left for five hours, and a forecast warning.">
  &nbsp;&nbsp;
  <img src="docs/images/usage.png" width="43%" alt="Codex activity over 30 minutes. Weekly allowance fell from 81% to 73%. Garden planner used 73K fresh tokens and Summer trip used 27K.">
</p>

*Example screens use fictional chats and usage readings.*

1. **Check your limits.** Click the W and choose **Codex** or **Claude Code**. See when your limits reset and, once there’s enough history, whether your weekly allowance is likely to last.
2. **Open “Where did my usage go?”** Choose **Recent** to investigate a drop or **Today** to see the whole day. Expand a chat to see how much work came from helpers it started.
3. **Open “What’s wasting my tokens?”** Look for repeated Codex failures or a sudden burst of activity. A big task can use a lot of tokens even when everything is working.

**How to read the numbers**<br>
Tokens are small pieces of text the AI reads or writes. In the example, Garden planner used 73% of the new input and replies recorded on this Mac. That’s different from the 73% of weekly allowance left on the account. Providers don’t tell wtftokens exactly how much of your limit each chat used.

## Get a heads-up before you run out

In **W → Settings**, choose how much you want left when an alert appears. For example, set a reminder at **10% left** for the five-hour limit and **25% left** for the week. You can choose different reminders for each app.

- **Smart alerts** flag unusually busy chats. Click a chat alert to reopen the conversation where supported. The bell keeps recent alerts.
- **Away Mode** shows what kept running while you were away. You decide whether to stop anything.
- **Unexplained drops** flag a falling allowance when this Mac looks idle. Another device or missing activity records could explain it.

## Common questions

**Why is the menu empty?**<br>
Use Codex or Claude Code on this Mac, wait for a reply, then click refresh. wtftokens reads activity saved locally. Browser-only chats won’t appear.

**Why can I see Claude Code chats but no limits?**<br>
Choose **Claude Code → Connect**, restart Claude Code, then send a message. This optional step adds a local status line so supported plans can share limit readings with wtftokens. It leaves an existing custom status line alone. [Connection and disconnect instructions](docs/GUIDE.md#claude-code)

**Do my chats leave my Mac?**<br>
wtftokens processes your activity locally. You can hide chat names before sharing your screen. Checking for updates contacts GitHub without sending chat data. [Privacy details](PRIVACY.md)

---

[Full guide](docs/GUIDE.md) · [Command line](docs/GUIDE.md#local-development) · [Run the checks](docs/GUIDE.md#verify) · [Contribute](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)
