#!/bin/bash
# Builds Musyca-mac.dmg, for Macs with Apple silicon.
# Needs Xcode 26 or later, xcodegen, and lib/macosx, which ../engine/build.sh maccatalyst makes.
#
#   SIGN    the name of a "Developer ID Application" certificate. Without one the app is signed for
#           nobody, and macOS asks people to allow it in System Settings.
#   NOTARY  a keychain profile made with `xcrun notarytool store-credentials`. With it Apple checks the
#           app and the image, and macOS doesn't stop them.
set -euo pipefail
cd "$(dirname "$0")"
b="${BUILD_DIR:-$PWD/build}"
sign="${SIGN:--}"
mkdir -p "$b"
xcodegen generate --quiet
xcodebuild -project Musyca.xcodeproj -scheme Musyca -configuration Release -destination 'generic/platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath "$b/derived-mac" -quiet CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= build

disk="$b/disk"
rm -rf "$disk" "$b/Musyca-mac.dmg" "$b/raw.dmg"
mkdir -p "$disk/.background"
app="$disk/Musyca.app"
cp -R "$b/derived-mac/Build/Products/Release-maccatalyst/Musyca.app" "$app"
# The debugging table names the folders of the computer it was built on.
xcrun strip -S -x "$app/Contents/MacOS/Musyca"
cp ../LICENSE "$app/Contents/Resources/LICENSE.txt"
cp ../NOTICE.md "$app/Contents/Resources/"
cp ../engine/COPYING.LGPLv2.1 "$app/Contents/Resources/FFmpeg-LICENSE.txt"
stamp=(); [ "$sign" = - ] || stamp=(--timestamp)
codesign --force --options runtime ${stamp[@]+"${stamp[@]}"} --entitlements mac/Musyca.entitlements --sign "$sign" "$app"
codesign --verify --strict "$app"

approve() { xcrun notarytool submit "$1" --keychain-profile "$NOTARY" ${NOTARY_KEYCHAIN:+--keychain "$NOTARY_KEYCHAIN"} --wait; }
# The app carries its own approval, so it also opens for the first time without internet.
if [ -n "${NOTARY:-}" ]; then
  ditto -c -k --keepParent "$app" "$b/app.zip"
  approve "$b/app.zip"
  rm "$b/app.zip"
  xcrun stapler staple "$app"
fi

# The window of the image: its picture, and where the icons lie
cp mac/background.tiff "$disk/.background/"
cp mac/DS_Store "$disk/.DS_Store"
ln -s /Applications "$disk/Applications"
hdiutil create -quiet -volname Musyca -srcfolder "$disk" -fs HFS+ -format ULFO "$b/Musyca-mac.dmg"
rm -rf "$disk"
[ "$sign" = - ] || codesign --timestamp --sign "$sign" "$b/Musyca-mac.dmg"
if [ -n "${NOTARY:-}" ]; then
  approve "$b/Musyca-mac.dmg"
  xcrun stapler staple "$b/Musyca-mac.dmg"
fi
ls -l "$b/Musyca-mac.dmg"
