"""Collect the licenses shipped by the locked Rust packages, without local paths."""
import json
from pathlib import Path
import subprocess
import sys

metadata = subprocess.check_output([
    "cargo", "metadata", "--format-version", "1", "--locked", "--offline",
    "--filter-platform", sys.argv[1] if len(sys.argv) > 1 else "aarch64-apple-darwin"
])
packages = json.loads(metadata)["packages"]
for package in sorted(packages, key=lambda p: p["name"]):
    folder = Path(package["manifest_path"]).parent
    licenses = sorted(f for f in folder.iterdir() if f.name.lower().startswith("license") and f.is_file())
    if not licenses:
        raise RuntimeError("No license files for " + package["name"])
    print(package["name"], package["version"], package["license"])
    for license_file in licenses:
        print(license_file.name)
        print(license_file.read_text(encoding="utf-8"))
    print("=" * 60)
