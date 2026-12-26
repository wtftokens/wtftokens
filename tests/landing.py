"""Offline release consistency checks for the static GitHub Pages site."""
import json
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
