# Install wtftokens with an AI assistant

Use a local Claude Code or Codex session on the Mac where you want the app. [Copy the prompt in the README](README.md#install-with-ai). A web-only chat can explain the steps but can’t install the app on your Mac.

## What to expect

Your assistant checks compatibility and looks for an existing copy. It may ask to download a disk image, read it, and copy the app into your own Applications folder. You can decline and [install manually](README.md#install-on-your-mac) instead.

**Keep your password out of chat.** Installation doesn’t require an administrator command. If macOS can’t verify the developer, pause and [read the illustrated guide](docs/FIRST-LAUNCH.md). This beta hasn’t been notarized by Apple. If macOS reports damage or malware, stop.

## Instructions for the assistant

Use these steps for a fresh install of **0.1.0-beta.10** (build **13**). Keep the user informed in plain language. Don’t run code from a checkout, build from source, install dependencies, or change system or app settings.

1. Check for macOS 14 or newer and an Apple M-series chip. A translated shell can report Intel on Apple silicon, so check hardware support if needed. Stop on unsupported hardware. Check both `/Applications/wtftokens.app` and `~/Applications/wtftokens.app`, including symlinks, and whether the app is running. If found, stop and direct the user to the existing W menu. Never quit, delete, replace, or upgrade an existing copy.
2. Use only the [official Beta 10 disk image](https://github.com/wtftokens/wtftokens/releases/download/v0.1.0-beta.10/wtftokens-0.1.0-beta.10-arm64.dmg). If the user already supplied this exact installer, use it locally. Otherwise use the Mac’s normal browser download so macOS marks the file as downloaded. If you can’t access the file, ask the user to select the downloaded DMG. If it isn’t published, stop. Never substitute an older build or a source ZIP.
3. Verify the **entire file** with SHA-256 before mounting. It must match both the user’s prompt and the digest below. The checksum verifies the expected file, not Apple approval. Stop on a mismatch, missing download quarantine, or any verification error.

   `3f0d67fcda7c5449faa37cca0f6e59f9b6c545f856e2f2cac965bc87632ff102`

4. Mount the verified image read-only at a new temporary mount point. Verify the app is a real directory, its bundle ID is `local.wtftokens.menu`, its version and build match above, and `codesign --verify --deep --strict` succeeds. The signature is ad hoc. Never execute a script or binary from the image.
5. Copy only `wtftokens.app` into the user’s own `~/Applications` folder. Use a new staging directory in that folder, preserve all metadata and quarantine, then verify the staged signature and quarantine again. Move it into place only if the destination is still absent. Don’t follow destination symlinks or merge folders. If you can’t guarantee that, stop and offer the [Finder steps](README.md#install-on-your-mac). Eject only the image you mounted, even on failure.
6. Open the verified installed copy once through macOS Launch Services. Never remove quarantine, disable Gatekeeper, approve a security prompt, or request credentials. Let the user handle any macOS decision. Distinguish “copied” from “opened.” On success, point out **Open my menu** and the **W near the clock**. Leave login, alerts, chat names and Claude Connect for the user to choose.

If Apple can’t verify the app or you can’t confirm it opened, include this exact clickable Markdown link in your reply, outside any code block. It takes the user straight to the warning they see.

[See the Mac warning screenshots](https://github.com/wtftokens/wtftokens/blob/v0.1.0-beta.10/docs/FIRST-LAUNCH.md#2-read-the-warning-and-click-done)

If macOS reports damage or malware, stop and tell the user to leave the app closed. Skip the guide in that case.
