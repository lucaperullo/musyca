#!/bin/bash
# Builds Musyca-iphone.ipa, unsigned: whoever installs it signs it with their own Apple ID.
# Needs Xcode 26 or later, xcodegen, and lib/iphoneos, which ../engine/build.sh iphoneos makes.
set -euo pipefail
cd "$(dirname "$0")"
b="${BUILD_DIR:-$PWD/build}"
mkdir -p "$b"
xcodegen generate --quiet
xcodebuild -project Musyca.xcodeproj -scheme Musyca -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$b/derived" -quiet CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build
rm -rf "$b/Payload" "$b/Musyca-iphone.ipa"
mkdir "$b/Payload"
cp -R "$b/derived/Build/Products/Release-iphoneos/Musyca.app" "$b/Payload/"
# The debugging table names the folders of the computer it was built on.
xcrun strip -S -x "$b/Payload/Musyca.app/Musyca"
(cd "$b" && zip -qry Musyca-iphone.ipa Payload && rm -rf Payload)
ls -l "$b/Musyca-iphone.ipa"
