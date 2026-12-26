# Updating wtftokens

Beta 8 adds **Settings → Check for Updates…**. Install the DMG once
on Macs running an earlier beta. The button requests the signed update
feed on GitHub and lets the user install and relaunch. It replaces the
installed application, including its Rust engine. It leaves source
checkouts and uncommitted changes alone.

## First public beta • manual download

Prepare Beta 9 as a **prerelease** for Apple silicon. The installer
does not require the Sparkle signing key. A prerelease is not served by
the current latest-release update channel. Older installations can use
the DMG. Keep regular updates separate.

1. Run the [checks](GUIDE.md#verify), then [build the DMG](GUIDE.md#build-and-check-a-local-dmg).
   Run `python3 tests/beta.py` to check the candidate against its notes,
   package versions and checksum. Pin the tested DMG digest in both
   README.md and INSTALL.md. Recheck the prompt after any rebuild.
   Keep the exact tested DMG and checksum.
2. Test on another supported Mac with normal download quarantine.
   Confirm the warning matches [Apple’s guidance](https://support.apple.com/en-us/102445).
   Stop on damage or malware warnings. Verify drag and drop, eject,
   first launch, the W, preview bar, local chat discovery and quitting.
   Confirm an upgrade keeps settings. Do not distribute until reviewed.
3. After explicit approval and green CI on the candidate, use tag
   `v0.1.0-beta.9` at the tested commit, mark the release as a prerelease
   and use [the release notes](releases/beta-9.md). Attach only
   `wtftokens-0.1.0-beta.9-arm64.dmg` and its `.dmg.sha256` file.
   Never include older feeds, signing tools or the whole build folder.
4. Once public, verify the direct link while signed out. Compare the
   downloaded checksum and the tagged INSTALL.md. Remove the prelaunch
   notice, leave Install with AI first and link the DMG in the manual
   section. Test both assistants against the hosted files on a clean Mac.

## Regular releases with signed updates

1. Confirm ownership of [wtftokens/wtftokens](https://github.com/wtftokens/wtftokens)
   and protect the release account. A manual check first requests the feed headers. A missing feed
   (HTTP 404) shows the installed version and an availability note in
   Settings. If this persists after launch, check the release asset name
   and visibility. Connection failures show a retry message. A branch push alone
   never makes an installable update.
2. Review the release diff and CI results. Increment the numeric
   CFBundleVersion above every published build. Keep the human version
   in Cargo.toml, Cargo.lock, Info.plist, beta labels and DMG name aligned.
3. Run the [verification checks](GUIDE.md#verify), including coverage. On the signing Mac
   with the DMG prerequisites, run `bash macos/release.sh`. The script
   uses Sparkle's generate_appcast with the login Keychain account
   local.wtftokens.menu. macOS may request access for signing. Only
   approve the expected tool during your release. Ordinary app users
   never need the maintainer key. Verification uses the public key and
   runs independently with `bash macos/verify-update.sh target/dist`.
4. Check the SHA-256 manifest and test upgrade on a separate Mac.
   Create a draft GitHub release using the exact tag
   `v<CFBundleShortVersionString>`. Attach only the matching ARM64 DMG, ZIP, SHA-256
   manifest and `appcast.xml` from target/dist. Never edit the signed
   XML or rebuild an archive after signing. Never upload target/ itself.
5. When ready to offer the build to everyone, publish it as the latest
   regular release. GitHub's latest release route skips prereleases.
   Verify that the [feed URL](https://github.com/wtftokens/wtftokens/releases/latest/download/appcast.xml)
   serves the exact signed bytes and that an older test installation
   upgrades. Use a higher build number for fixes.

Keep the release key backed up securely outside the repository. Never
commit private material or pass it on a command line. Strict feed and
pre-extraction checks are enabled. Losing the signing key may require a
fresh trusted manual install. Fork maintainers must replace the feed URL,
key, bundle identifier, signing account and release checks for their own
distribution. A fork built unchanged trusts upstream updates.

## Isolated update tests

On a Mac with an interactive login, run `python3 tests/update_demo.py`,
then repeat with `feed` and `zip` as the final argument. The fixture uses
an ephemeral test key, a loopback-only server, two disposable app builds
and a test-only Sparkle user driver. It exercises replacement and relaunch
without touching the installed W or signing credentials. The two negative
tests require a rejected update and an unchanged installed version.
