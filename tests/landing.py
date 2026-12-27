"""Offline release consistency checks for the static GitHub Pages site."""
import json
import tomllib
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]
site = root / "docs"
script = (site / "site/app.js").read_text(encoding="utf-8")
html = (site / "index.html").read_text(encoding="utf-8")
for asset in re.findall(r'(?:src|href|poster)="(site/[^"]+)"', html):
    assert (site / asset.split("?")[0]).is_file(), asset

assert 'src="site/demo-narrated.mp4"' in html
assert 'href="site/demo.mp4"' in html
assert '<track kind="captions"' in html
assert (site / "site/demo.vtt").read_text().startswith("WEBVTT")
assert 'controls playsinline muted' in html

assert html.index('data-setup="ai"') < html.index('data-setup="manual"')
assert 'class="btn" id="copy"' in html
guides = [root / "README.md", root / "windows/GET-STARTED.md"]
prompts = re.findall(r'^    prompt: (".*")$', script, re.M)
paths = re.findall(r"file: '(/releases/download/[^']+)'", script)
assert len(paths) == len(prompts) == len(guides)
for guide, prompt, path in zip(guides, prompts, paths):
    text = guide.read_text(encoding="utf-8")
    assert json.loads(prompt) == text.split("```text\n")[1].split("\n```")[0]
    assert "https://github.com/wtftokens/wtftokens" + path in text
    assert re.search(r"\b[0-9a-f]{64}\b", json.loads(prompt))
print("Local assets, release links and both AI prompts match.")

# A guide and a website can agree with each other but still point at an old build.
version = tomllib.loads((root / "Cargo.toml").read_text())["package"]["version"]
assert paths == [
    f"/releases/download/v{version}/wtftokens-{version}-arm64.dmg",
    f"/releases/download/windows-v{version}/wtftokens-{version}-windows-x64-setup.exe",
]
for view in ("chats", "week", "spikes"):
    assert f'data-view="{view}"' in html
assert 'id="back"' in html and 'id="sampleContent"' in html
for image in ("menu-preview", "week-preview"):
    path = f"docs/images/{image}.png"
    assert path in guides[0].read_text() and (root / path).is_file()
print("Both downloads match the package version and compact previews are present.")

assert 'data-mode="shadow"' in html and 'data-mode="auto"' in html
assert 'five minutes' in html and 'weekly reset' in html
assert "private preview" not in html.lower()
assert 'essential work and tests first' in script
print("Session budget modes, rapid reminders and reset explanation present.")
