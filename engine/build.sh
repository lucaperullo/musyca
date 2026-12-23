#!/bin/bash
# Builds Musyca's playback engine, with the small FFmpeg it needs inside.
#
#   engine/build.sh windows-x64 | windows-arm64 | linux-x64 | linux-arm64 | mac-arm64 | mac-x64
#   engine/build.sh android-arm64
#   engine/build.sh iphoneos | iphonesimulator | maccatalyst
#
# Every system needs Rust 1.99.1 with its target added, make and curl. On top of that:
#   Windows and Linux   zig and cargo-zigbuild, both from `pip install ziglang cargo-zigbuild`, with the
#                       folder of that python3 first in PATH. This works from any computer.
#   Android             the NDK, at ANDROID_NDK_HOME or in ANDROID_HOME
#   iPhone and Mac      Xcode. The Mac app is the iPhone one, made with Catalyst
#
# FFmpeg comes from its own release and has only the sound decoders the player uses, under the LGPL 2.1.
# Set WORK to keep the work somewhere else than engine/work, JOBS for the number of processors, and RUST for
# another Rust.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(dirname "$here")"
work="${WORK:-$here/work}"
jobs="${JOBS:-4}"
version="${RUST:-1.99.1}"
system="${1:-}"

FFMPEG=9.1
FFMPEG_SHA=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
VULKAN=1.4.309
PULSE=17.0
NDK=30.0.14904198

zig=""
case "$system" in
  windows-x64) rust=x86_64-pc-windows-gnu zig=x86_64-windows-gnu os=mingw32 arch=x86_64 ;;
  windows-arm64) rust=aarch64-pc-windows-gnullvm zig=aarch64-windows-gnu os=mingw32 arch=aarch64 ;;
  linux-x64) rust=x86_64-unknown-linux-gnu zig=x86_64-linux-gnu.2.35 os=linux arch=x86_64 ;;
  linux-arm64) rust=aarch64-unknown-linux-gnu zig=aarch64-linux-gnu.2.35 os=linux arch=aarch64 ;;
  mac-arm64) rust=aarch64-apple-darwin sdk=macosx os=darwin arch=arm64 since=-mmacosx-version-min=12.0 ;;
  mac-x64) rust=x86_64-apple-darwin sdk=macosx os=darwin arch=x86_64 since=-mmacosx-version-min=12.0 ;;
  android-arm64) rust=aarch64-linux-android os=android arch=aarch64 ;;
  iphoneos) rust=aarch64-apple-ios sdk=iphoneos os=darwin arch=arm64 since=-miphoneos-version-min=17.0 ;;
  iphonesimulator) rust=aarch64-apple-ios-sim sdk=iphonesimulator os=darwin arch=arm64 since=-mios-simulator-version-min=17.0 ;;
  maccatalyst) rust=aarch64-apple-ios-macabi sdk=macosx os=darwin arch=arm64 since="-target arm64-apple-ios17.0-macabi" ;;
  *) sed -n '2,16p' "$0"; exit 2 ;;
esac
tools="$work/bin/$system"
out="$work/ffmpeg/out/$system"
mkdir -p "$work/src" "$tools" "$out"

fetch() { # url file [sha256]
  [ -s "$work/src/$2" ] || { curl -sSfL "$1" -o "$work/src/$2.part" && mv "$work/src/$2.part" "$work/src/$2"; }
  [ -z "${3:-}" ] || echo "$3  $work/src/$2" | shasum -a 256 -c - >/dev/null || { echo "$2 is not the expected file" >&2; exit 1; }
}

# ---- The C compiler, under the names a toolchain has
tool() { printf '#!/bin/sh\nexec %s "$@"\n' "$2" > "$tools/$1"; chmod +x "$tools/$1"; }
if [ -n "$zig" ]; then
  # FFmpeg asks for linker options that zig sets by itself and does not take.
  cat > "$tools/cc" <<CC
#!/bin/bash
args=()
for a in "\$@"; do
  case "\$a" in -Wl,--pic-executable*|-Wl,--image-base*|-Wl,--nxcompat*) ;; *) args+=("\$a") ;; esac
done
exec python3 -m ziglang cc -target $zig "\${args[@]}"
CC
  chmod +x "$tools/cc"
  tool ar "python3 -m ziglang ar"; tool ranlib "python3 -m ziglang ranlib"; tool nm nm
elif [ "$os" = android ]; then
  ndk="${ANDROID_NDK_HOME:-${ANDROID_HOME:-$HOME/Library/Android/sdk}/ndk/$NDK}"
  llvm="$(echo "$ndk"/toolchains/llvm/prebuilt/*/bin)"
  tool cc "$llvm/aarch64-linux-android28-clang"; tool strip "$llvm/llvm-strip"
  for name in ar ranlib nm; do tool $name "$llvm/llvm-$name"; done
else
  tool cc "xcrun -sdk $sdk clang -arch $arch $since"
  for name in ar ranlib nm; do tool $name "xcrun -sdk $sdk $name"; done
fi

# ---- FFmpeg
if [ ! -f "$out/lib/libavcodec.a" ]; then
  fetch "https://ffmpeg.org/releases/ffmpeg-$FFMPEG.tar.xz" "ffmpeg-$FFMPEG.tar.xz" "$FFMPEG_SHA"
  source="$work/ffmpeg/$system"
  rm -rf "$source"; mkdir -p "$source"
  tar -xf "$work/src/ffmpeg-$FFMPEG.tar.xz" -C "$source" --strip-components 1
  cd "$source"
  # Catalyst's system files have no OpenGL ES, which FFmpeg expects on everything like an iPhone
  [ "$system" != maccatalyst ] || { sed 's/^#if TARGET_OS_IPHONE$/#if TARGET_OS_IPHONE \&\& !TARGET_OS_MACCATALYST/' libavcodec/videotoolbox.c > vt.c && mv vt.c libavcodec/videotoolbox.c; }
  ./configure --prefix="$out" --enable-cross-compile --target-os="$os" --arch="$arch" \
    --cc="$tools/cc" --ar="$tools/ar" --ranlib="$tools/ranlib" --nm="$tools/nm" --strip=true \
    --enable-static --disable-shared --enable-pic --disable-debug --disable-programs --disable-doc --disable-autodetect \
    --disable-x86asm --disable-network --disable-everything --enable-pthreads --disable-w32threads \
    --disable-avfilter --disable-avdevice --enable-protocol=file,pipe \
    --enable-demuxer=aac,mpegts,mov,mp3,matroska,ogg,wav,flac --enable-parser=aac,mpegaudio,opus,vorbis,flac \
    --enable-decoder=aac,aac_latm,mp3,opus,vorbis,flac,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le \
    > configure.log 2>&1 || { tail -30 ffbuild/config.log; exit 1; }
  # zig still lists a function that glibc dropped, without its header
  [ "$os" != linux ] || { sed 's/^#define HAVE_SYSCTL 1/#define HAVE_SYSCTL 0/' config.h > config.new && mv config.new config.h; }
  make -j"$jobs" > make.log 2>&1 || { grep -m5 -B2 -A6 'error' make.log; exit 1; }
  make install > /dev/null 2>&1
  cd "$here"; rm -rf "$source"
fi

if [ "$os" = linux ]; then # Headers only: Musyca opens both libraries while it runs, if they are there.
  fetch "https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags/v$VULKAN.tar.gz" "vulkan-$VULKAN.tar.gz"
  fetch "https://www.freedesktop.org/software/pulseaudio/releases/pulseaudio-$PULSE.tar.xz" "pulse-$PULSE.tar.xz"
  mkdir -p "$work/include"
  tar -xf "$work/src/vulkan-$VULKAN.tar.gz" -C "$work/include" --strip-components 2 "Vulkan-Headers-$VULKAN/include"
  tar -xf "$work/src/pulse-$PULSE.tar.xz" -C "$work/include" --strip-components 2 "pulseaudio-$PULSE/src/pulse"
  sed -e 's/@PA_MAJOR@/17/;s/@PA_MINOR@/0/;s/@PA_API_VERSION@/12/;s/@PA_PROTOCOL_VERSION@/35/;s/@PACKAGE_VERSION@/17.0.0/' \
    "$work/include/pulse/version.h.in" > "$work/include/pulse/version.h"
fi

# ---- The engine
cd "$here"
export FFMPEG_BUILD_DIR="$work/ffmpeg" CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$work/target}"
# The program doesn't carry the folder names of the computer it was built on.
export RUSTFLAGS="--remap-path-prefix=$here=engine --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo"
maps="-ffile-prefix-map=$here=engine -ffile-prefix-map=$work=work -ffile-prefix-map=${CARGO_HOME:-$HOME/.cargo}=cargo"
built="$CARGO_TARGET_DIR/$rust"
name="$(echo "$rust" | tr '-' '_')"
export IPHONEOS_DEPLOYMENT_TARGET=17.0 MACOSX_DEPLOYMENT_TARGET=12.0
if [ -n "$zig" ]; then
  export "CFLAGS_$name=$maps -I$work/include"
  [ "$os" = linux ] && rust="$rust.2.35"
  cargo +"$version" zigbuild -j "$jobs" --release -p musyca-core --target "$rust"
elif [[ "$system" == mac-* ]]; then
  export "CFLAGS_$name=$maps"
  cargo +"$version" build -j "$jobs" --release -p musyca-core --target "$rust"
else
  export "CFLAGS_$name=$maps"
  if [ "$os" = android ]; then
    export "CC_$name=$tools/cc" "AR_$name=$tools/ar" "CARGO_TARGET_AARCH64_LINUX_ANDROID_LINKER=$tools/cc"
  fi
  cargo +"$version" build -j "$jobs" --profile phone -p musyca-phone --target "$rust"
fi

# ---- Where each app looks for it
case "$system" in
  android-arm64)
    lib="$root/android/lib/arm64-v8a"; mkdir -p "$lib"
    "$tools/cc" -shared -fPIC -O2 $maps -Wl,-z,max-page-size=16384 -Wl,--no-undefined -Wl,--gc-sections -Wl,--exclude-libs,ALL \
      -o "$lib/libmusyca.so" "$root/android/bridge.c" "$built/phone/libmusyca_phone.a" -landroid -llog -lmediandk -ldl -lm -lz
    "$tools/strip" "$lib/libmusyca.so"; ls -l "$lib/libmusyca.so" ;;
  iphone*|maccatalyst)
    lib="$root/iphone/lib/${system/maccatalyst/macosx}"; mkdir -p "$lib" # Xcode's names
    cp "$built/phone/libmusyca_phone.a" "$lib/"; ls -l "$lib/libmusyca_phone.a" ;;
  *)
    lib="$here/out/${system/windows/win}"; mkdir -p "$lib" # electron-builder's name for Windows
    exe=""; [ "$os" = mingw32 ] && exe=.exe
    cp "$built/release/musyca-core$exe" "$lib/"; ls -l "$lib/musyca-core$exe" ;;
esac
