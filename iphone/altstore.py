#!/usr/bin/env python3
"""Writes website/altstore.json, the list from which AltStore and SideStore offer new versions of Musyca.

    iphone/altstore.py Musyca-iphone.ipa "What is new, in a sentence or two"

It reads the version, the build and the permissions out of the file, and keeps the versions already listed.
Put the page online only once the release has the file: the list points at it.
"""
import datetime
import hashlib
import json
import plistlib
import re
import sys
import zipfile
from pathlib import Path

PAGE = "https://lucaperullo.github.io/musyca/"
FILES = "https://github.com/lucaperullo/musyca/releases/download/"
LIST = Path(__file__).resolve().parent.parent / "website/altstore.json"


def info(ipa):
    with zipfile.ZipFile(ipa) as file:
        name = next(it for it in file.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", it))
        return plistlib.loads(file.read(name))


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    ipa, news = Path(sys.argv[1]), sys.argv[2]
    app = info(ipa)
    version = app["CFBundleShortVersionString"]
    entry = {
        "version": version,
        "buildVersion": app["CFBundleVersion"],
        "date": datetime.date.today().isoformat(),
        "localizedDescription": news,
        "downloadURL": f"{FILES}v{version}/{ipa.name}",
        "size": ipa.stat().st_size,
        "sha256": hashlib.sha256(ipa.read_bytes()).hexdigest(),
        "minOSVersion": app["MinimumOSVersion"],
    }
    before = json.loads(LIST.read_text())["apps"][0]["versions"] if LIST.exists() else []
    listed = {
        "name": "Musyca",
        # Newer versions of AltStore go by the address. Older ones refuse a list without this.
        "identifier": app["CFBundleIdentifier"] + ".source",
        "subtitle": "New versions of Musyca",
        "description": "Musyca is a free and open source music player.",
        "iconURL": PAGE + "icon.png",
        "website": PAGE,
        "tintColor": "#E8386D",
        "apps": [
            {
                "name": "Musyca",
                "bundleIdentifier": app["CFBundleIdentifier"],
                "developerName": "Musyca",
                "subtitle": "A music player in glass",
                "localizedDescription": "Your own files, any song on YouTube Music, lyrics that sing along, and a home "
                "server if you want one. Free software under the GNU General Public License, version 3.",
                "iconURL": PAGE + "icon.png",
                "tintColor": "#E8386D",
                "category": "entertainment",
                "versions": [entry] + [it for it in before if it["version"] != version],
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {key: value for key, value in sorted(app.items()) if key.endswith("UsageDescription")},
                },
            }
        ],
        "news": [],
    }
    LIST.write_text(json.dumps(listed, indent=2, ensure_ascii=False) + "\n")
    print(f"{LIST.name}: {version} ({entry['buildVersion']}), {len(listed['apps'][0]['versions'])} versions")


if __name__ == "__main__":
    main()
