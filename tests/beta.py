"""Offline checks for the manual GitHub prerelease. Run after macos/dmg.sh."""
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess

root = Path(__file__).resolve().parents[1]
app = root / "target/macos/wtftokens.app/Contents"
info = plistlib.loads((root / "macos/Info.plist").read_bytes())
version = info["CFBundleShortVersionString"]
match = re.fullmatch(r"\d+\.\d+\.\d+-beta\.(\d+)", version)
if not match or not __debug__:
    raise RuntimeError("Requires a beta version and enabled Python assertions")

notes = (root / f"docs/releases/beta-{match[1]}.md").read_text()
dmg = root / "target/dist" / f"wtftokens-{version}-arm64.dmg"
link = f"https://github.com/wtftokens/wtftokens/releases/download/v{version}/{dmg.name}"
assert re.findall(r"\]\((https://[^)]+\.dmg)\)", notes) == [link]
assert "#first-launch-on-macos" in notes and "### First launch on macOS" in notes
assert f"/v{version}/docs/images/menu-bar.png" in notes
assert (root / "docs/images/menu-bar.png").is_file()
assert info == plistlib.loads((app / "Info.plist").read_bytes())
assert info["LSMinimumSystemVersion"] == "14.0"
assert subprocess.check_output([app / "MacOS/engine", "--version"], text=True).strip() == f"wtftokens {version}"
assert (app / "Resources/Licenses.txt").stat().st_size > 0
digest = hashlib.sha256(dmg.read_bytes()).hexdigest()
assert Path(str(dmg) + ".sha256").read_text() == f"{digest}  {dmg.name}\n"
print(f"Beta {version} links, version, notices and DMG checksum passed")

# A rebuild changes the DMG digest even when its version stays the same.
readme = (root / "README.md").read_text()
guide = (root / "INSTALL.md").read_text()
prompt, = re.findall(r"```text\n(.*?)\n```", readme.split("## See how it works")[0], re.S)
assert f"https://github.com/wtftokens/wtftokens/blob/v{version}/INSTALL.md" in prompt
assert link in guide and f"(build **{info['CFBundleVersion']}**)" in guide
warning = "2-read-the-warning-and-click-done"
visual = f"https://github.com/wtftokens/wtftokens/blob/v{version}/docs/FIRST-LAUNCH.md#{warning}"
assert "## 2. Read the warning and click Done" in (root / "docs/FIRST-LAUNCH.md").read_text()
for text in (prompt, guide):
    assert re.search(r"^\[[^\]\n]+\]\(" + re.escape(visual) + r"\)$", text, re.M)
    assert re.findall(r"\b[0-9a-f]{64}\b", text) == [digest]
print("AI prompt and installation guide pinned to this DMG")
