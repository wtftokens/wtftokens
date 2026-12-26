"""Isolated macOS smoke test. Two disposable apps and a loopback-only feed.

Build a tiny app with a test driver and the production signature policy.
Use one ephemeral test key. No access to production signing identities.
"""
import functools
import http.server
from pathlib import Path
import plistlib
import subprocess
import tempfile
import time
import sys

def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)

sparkle = Path(subprocess.check_output(["bash", "macos/sparkle.sh"], text=True).strip())
with tempfile.TemporaryDirectory(dir=Path("target").resolve()) as temp:
    root = Path(temp)
    web = root / "feed"
    web.mkdir()
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=str(web))
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    prefix = f"http://127.0.0.1:{server.server_port}/"
    keys = root / "Keys.swift"
    keys.write_text('''
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.publicKey.rawRepresentation.base64EncodedString())
print(key.rawRepresentation.base64EncodedString())
''')
    run("swiftc", "-module-cache-path", "target/swift-cache", keys, "-o", root/"keys")
    public, secret = subprocess.check_output([root/"keys"]).splitlines()
    binary = root / "UpdateDemo"
    run("clang", "-fobjc-arc", "-fmodules", "-fmodules-cache-path=target/swift-cache", "-F", sparkle,
        "-framework", "Sparkle", "-framework", "AppKit", "-Wl,-rpath,@executable_path/../Frameworks",
        "tests/UpdateDriver.m", "-o", binary)
    info = plistlib.loads(Path("macos/Info.plist").read_bytes())
    info.update(CFBundleIdentifier="local.wtftokens.synthetic-test", CFBundleExecutable="UpdateDemo",
                CFBundleName="UpdateDemo", SUFeedURL=prefix+"appcast.xml", SUPublicEDKey=public.decode(),
                NSAppTransportSecurity={"NSAllowsLocalNetworking": True})
    info.pop("CFBundleIconFile")
    for version in ("2", "1"):
        app = root/version/"UpdateDemo.app"
        contents = app/"Contents"
        (contents/"MacOS").mkdir(parents=True)
        run("ditto", binary, contents/"MacOS/UpdateDemo")
        run("ditto", sparkle/"Sparkle.framework", contents/"Frameworks/Sparkle.framework")
        info.update(CFBundleVersion=version, CFBundleShortVersionString=version+".0")
        (contents/"Info.plist").write_bytes(plistlib.dumps(info))
        run("codesign", "-s", "-", "--force", app)
        if version == "2":
            run("ditto", "-ck", "--keepParent", "--norsrc", app, web/"demo.zip")
    run(sparkle/"bin/generate_appcast", "--ed-key-file", "-", "--maximum-deltas", "0",
        "--download-url-prefix", prefix, web, input=secret+b"\n")
    del secret
    tamper = sys.argv[1] if len(sys.argv) > 1 else None
    if tamper == "feed":
        feed = web/"appcast.xml"
        data = feed.read_bytes()
        assert b"<title>2.0</title>" in data
        feed.write_bytes(data.replace(b"<title>2.0</title>", b"<title>9.9</title>"))
    elif tamper == "zip":
        archive = web/"demo.zip"
        data = bytearray(archive.read_bytes())
        data[len(data)//2] ^= 1
        archive.write_bytes(data)
    elif tamper:
        raise ValueError("expected feed or zip")
    first = subprocess.Popen(contents/"MacOS/UpdateDemo")
    server.timeout = 0.5
    deadline = time.monotonic()+75
    while not (root/"1/updated").exists():
        if first.poll() == 8 and tamper:
            assert plistlib.loads((contents/"Info.plist").read_bytes())["CFBundleVersion"] == "1"
            print("Rejected modified", tamper)
            sys.exit(0)
        if first.poll() not in (None, 0):
            raise RuntimeError(f"Test exited {first.returncode}")
        if time.monotonic() > deadline:
            raise TimeoutError("Test update did not relaunch")
        server.handle_request()
    server.server_close()
    assert tamper is None, "Modified update was installed"
    run("codesign", "--verify", "--strict", "--deep", app)
    assert plistlib.loads((contents/"Info.plist").read_bytes())["CFBundleVersion"] == "2"
    print("Signed update installed and relaunched successfully.")
