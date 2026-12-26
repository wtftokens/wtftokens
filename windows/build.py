"""Build an x64 Windows installer from this checkout."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tomllib

root = Path(__file__).resolve().parents[1]
os.chdir(root)
version = tomllib.loads(Path("Cargo.toml").read_text())["package"]["version"]
target = "x86_64-pc-windows-" + ("msvc" if os.name == "nt" else "gnullvm")
out = root / "target/windows"
assets = out / "input"
assets.mkdir(parents=True, exist_ok=True)
os.environ.update(DOTNET_CLI_TELEMETRY_OPTOUT="1", DOTNET_NOLOGO="1", PYTHONIOENCODING="utf-8")


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


# Rust embeds panic locations, including absolute dependency source paths.
flags = ["--remap-path-prefix=" + str(folder) + "=" + label for folder, label in (
    (Path.home(), "home"), (Path(os.environ.get("CARGO_HOME", Path.home()/".cargo")), "cargo"),
    (root, "wtftokens"))]
run("cargo", "build", "--release", "--target", target, "--locked",
    env=dict(os.environ, CARGO_ENCODED_RUSTFLAGS="\x1f".join(flags)))
shutil.copyfile(root / "target" / target / "release/wtftokens.exe", assets / "engine.exe")
with (assets / "Licenses.txt").open("wb") as f:
    run(sys.executable, "macos/Installer/notices.py", target, stdout=f)
    packages = Path(os.environ.get("NUGET_PACKAGES", Path.home()/".nuget/packages"))
    run("dotnet", "restore", "windows/Tray.csproj", "--runtime", "win-x64")
    libs = json.loads(Path("windows/obj/project.assets.json").read_text())["project"]["frameworks"]
    for dep in next(iter(libs.values())).get("downloadDependencies", []):
        if dep["name"].lower() not in ("microsoft.netcore.app.runtime.win-x64", "microsoft.windowsdesktop.app.runtime.win-x64"):
            continue
        folder = packages / dep["name"].lower() / dep["version"].strip("[]").split(",")[0]
        for doc in folder.iterdir():
            if doc.name.lower().startswith(("license", "thirdparty", "third-party")):
                f.write(b"\n" + doc.read_bytes())
run("dotnet", "publish", "windows/Tray.csproj", "-c", "Release", "--no-restore",
    "-p:Version=" + version, "-o", out / "publish")
name = f"wtftokens-{version}-windows-x64-setup.exe"
setup = out / name
shutil.copyfile(out / "publish/wtftokens.exe", setup)
with setup.open("rb") as binary:
    digest = hashlib.file_digest(binary, "sha256").hexdigest()
(out / (name + ".sha256")).write_text(f"{digest}  {name}\n", encoding="utf-8")
guide = Path("windows/INSTALL.md").read_text(encoding="utf-8")
guide = guide.replace("{{FILE}}", name).replace("{{SHA256}}", digest)
(out / "Install with AI.md").write_text(guide, encoding="utf-8")
prompt = guide.split("```text\n")[1].split("\n```")[0]
(out / "Copy into Codex or Claude Code.txt").write_text(prompt + "\n", encoding="utf-8")
print(name, digest)
