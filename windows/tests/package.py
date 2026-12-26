"""Read-only checks of the local Windows build, without executing Windows code."""
from pathlib import Path
import hashlib
import re
import struct
import tomllib

root = Path(__file__).resolve().parents[2]
out = root / "target/windows"
version = tomllib.loads((root / "Cargo.toml").read_text())["package"]["version"]
name = f"wtftokens-{version}-windows-x64-setup.exe"
setup = (out / name).read_bytes()


def check_pe(data, subsystem):
    assert data[:2] == b"MZ"
    header, = struct.unpack_from("<I", data, 60)
    assert data[header:header+6] == b"PE\0\0\x64\x86"
    assert struct.unpack_from("<H", data, header+24+68)[0] == subsystem


check_pe(setup, 2)
engine = (out / "input/engine.exe").read_bytes()
check_pe(engine, 3)
assert setup == (out / "publish/wtftokens.exe").read_bytes()
assert set(x.name for x in (out / "publish").iterdir()) == {"wtftokens.exe"}
dll = (root / "windows/bin/Release/net10.0-windows/win-x64/wtftokens.dll").read_bytes()
for encoding in ("utf-8", "utf-16le"):
    assert str(Path.home()).encode(encoding) not in dll
assert engine in dll and (root / "windows/W.ico").read_bytes() in dll
assert (out / "input/Licenses.txt").read_bytes() in dll
assert "styles.baml".encode("utf-16le") in dll
digest = hashlib.sha256(setup).hexdigest()
assert (out / (name + ".sha256")).read_text().split() == [digest, name]
guide = (out / "Install with AI.md").read_text(encoding="utf-8")
prompt, = re.findall(r"```text\n(.*?)\n```",guide,re.S)
assert prompt == (out / "Copy into Codex or Claude Code.txt").read_text(encoding="utf-8").strip()
assert name in prompt and re.findall(r"\b[0-9a-f]{64}\b", prompt) == [digest]
assert "{{" not in guide and "https://support.microsoft.com/" in prompt
assert all(x in prompt for x in ["Get-FileHash", "stop", "Never unblock", "Ask me before"])
print("Windows x64 GUI, Rust engine, styles, icon, licenses and AI installer digest passed.")
