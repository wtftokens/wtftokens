"""Validate the manual-only update policy and the release artifact binding."""
import base64
from pathlib import Path
import plistlib
import sys
import xml.etree.ElementTree as ET
from zipfile import ZipFile

info = Path(sys.argv[1] if len(sys.argv) > 1 else "macos/Info.plist")
app = plistlib.loads(info.read_bytes())
repo = "https://github.com/wtftokens/wtftokens/releases/"
if not __debug__:
    raise RuntimeError("Update validation requires assertions")
assert app["SUFeedURL"] == repo + "latest/download/appcast.xml"
assert len(base64.b64decode(app["SUPublicEDKey"], validate=True)) == 32
for key in ("SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
    assert app[key] is True, key
for key in ("SUEnableAutomaticChecks", "SUEnableSystemProfiling", "SUAllowsAutomaticUpdates",
            "SUAllowsPackageUpdates", "SUEnableJavaScript"):
    assert app[key] is False, key
assert app["SUSignedFeedFailureExpirationInterval"] == 0
if len(sys.argv) == 4:
    feed, archive = map(Path, sys.argv[2:])
    channel = ET.parse(feed).getroot().find("channel")
    ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
    assert channel.findtext(ns+"bundleIdentifier") == app["CFBundleIdentifier"]
    item, = channel.findall("item")
    assert item.findtext(ns+"version") == app["CFBundleVersion"]
    version = app["CFBundleShortVersionString"]
    enclosure, = item.findall("enclosure")
    assert enclosure.get("url") == repo + f"download/v{version}/{archive.name}"
    assert int(enclosure.get("length")) == archive.stat().st_size
    with ZipFile(archive) as z:
        assert plistlib.loads(z.read("wtftokens.app/Contents/Info.plist")) == app
        assert all(p.startswith("wtftokens.app/") and ".." not in p.split("/") for p in z.namelist())
    print(enclosure.attrib[ns+"edSignature"])
