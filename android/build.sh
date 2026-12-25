#!/bin/bash
# Builds Musyca-android.apk. Needs a JDK 17, the Android SDK (platform 36, build-tools 36.1.0) and
# lib/arm64-v8a/libmusyca.so, which ../engine/build.sh android-arm64 makes.
# Set KEYSTORE and KEYSTORE_PASSWORD_FILE for your own signing key; without them a test key is made.
set -eu
cd "$(dirname "$0")"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
[ -z "${JAVA_HOME:-}" ] || export PATH="$JAVA_HOME/bin:$PATH"
export PATH="$ANDROID_HOME/build-tools/36.1.0:$PATH"
sdk="$ANDROID_HOME/platforms/android-36/android.jar"
b="${BUILD_DIR:-$PWD/build}"
mkdir -p "$b"
d=$(mktemp -d "$b/assemble.XXXXXX")
trap 'rm -rf "$d"' EXIT
mkdir -p "$d/gen" "$d/classes" "$d/dex"
aapt2 compile --dir res -o "$d/res.zip"
aapt2 link -I "$sdk" --manifest AndroidManifest.xml -A assets --java "$d/gen" -o "$d/base.apk" "$d/res.zip"
javac --release 17 -encoding UTF-8 -Xlint:-options -cp "$sdk" -d "$d/classes" src/*.java "$d"/gen/io/github/lucaperullo/musyca/R.java
jar cf "$d/app.jar" -C "$d/classes" .
d8 --min-api 29 --release --lib "$sdk" --output "$d/dex" "$d/app.jar"
(cd "$d/dex" && zip -q "$d/base.apk" *.dex)
zip -q -0 "$d/base.apk" lib/arm64-v8a/*.so
# What tells the singer from the music. Not packed, so that it can be read right where it is
mkdir -p "$d/assets"
cp ../engine/sing/sing.bin "$d/assets/"
(cd "$d" && zip -q -0 base.apk assets/sing.bin)
zipalign -P 16 -f 4 "$d/base.apk" "$d/aligned.apk"
ks="${KEYSTORE:-$b/test.p12}"
pass="${KEYSTORE_PASSWORD_FILE:-$ks.password}"
if [ ! -e "$ks" ]; then
  umask 077
  openssl rand -hex 24 > "$pass"
  keytool -genkeypair -keystore "$ks" -storetype PKCS12 -storepass:file "$pass" -alias musyca -keyalg RSA -keysize 3072 -validity 10000 -dname 'CN=Musyca'
fi
apksigner sign --ks "$ks" --ks-pass "file:$pass" --out "$b/Musyca-android.apk" "$d/aligned.apk"
apksigner verify "$b/Musyca-android.apk"
ls -lh "$b/Musyca-android.apk"
