//! Builds the player's C host (media source over FFmpeg, sound output, video presenters) and links the
//! small FFmpeg that build.sh leaves in `$FFMPEG_BUILD_DIR/out/<system>` into it.

use std::path::PathBuf;

const COMMON_C: &[&str] = &[
    "mse_host.c",
    "mse_ffmpeg.c",
    "mse_caps.c",
    "mse_vt.c",
    "audio_fx.c",
    "vpresent.c",
    "vpresent_cpu.c",
    "vpipe.c",
    "file_av.c",
    "sing.c",
    "sing_net.c",
    "sing_file.c",
];
const APPLE_C: &[&str] = &["mse_vt_blit.c", "vpresent_vt.c", "vpipe_hw_vt.c", "vt_overlay_none.c"];
// libpulse-simple is dlopen'd by aq_pulse.c; only its headers are needed at build time.
// mse_hwdev_vk.c and vpresent_frames.c take the Vulkan headers (libvulkan-dev).
const LINUX_C: &[&str] = &["aq_pulse.c", "mse_hwdev.c", "mse_hwdev_vk.c", "vpipe_hw_linux.c", "vpresent_frames.c"];
const WINDOWS_C: &[&str] = &["mse_d3d11.c", "mse_d3d11_dec.c", "vpresent_d3d11.c", "vpipe_hw_d3d11.c", "aq_winmm.c"];
// d3dcompiler compiles the shader while running, dxguid has the IID_* symbols, winmm is the sound
// output, winpthread the C threads, bcrypt FFmpeg's random numbers.
const WINDOWS_LIBS: &[&str] = &["d3d11", "dxgi", "d3dcompiler_47", "dxguid", "winmm", "winpthread", "bcrypt"];
const APPLE_OBJC: &[&str] = &["mse_vt_layer.m", "mse_vt_dec.m"];
const APPLE_FRAMEWORKS: &[&str] = &[
    "AudioToolbox",
    "CoreAudio",
    "VideoToolbox",
    "CoreMedia",
    "CoreFoundation",
    "CoreVideo",
    "AVFoundation",
    "QuartzCore",
];
const LIBAV: &[&str] = &["avformat", "avcodec", "swscale", "swresample", "avutil"];

fn main() {
    println!("cargo:rerun-if-env-changed=YMUSIC_V4_DIR");
    println!("cargo:rerun-if-env-changed=FFMPEG_BUILD_DIR");
    let folder = |name: &str| PathBuf::from(std::env::var(name).unwrap_or_else(|_| panic!("{name} (set in .cargo/config.toml)")));
    let root = folder("YMUSIC_V4_DIR");
    let native = root.join("mse/native");
    let os = std::env::var("CARGO_CFG_TARGET_OS").unwrap();
    let arch = if std::env::var("CARGO_CFG_TARGET_ARCH").unwrap() == "aarch64" { "arm64" } else { "x64" };
    let target = std::env::var("TARGET").unwrap();
    let system = match os.as_str() {
        "ios" if target.ends_with("-sim") => "iphonesimulator".into(),
        "ios" if target.ends_with("-macabi") => "maccatalyst".into(),
        "ios" => "iphoneos".into(),
        "macos" => format!("mac-{arch}"),
        "android" | "linux" | "windows" => format!("{os}-{arch}"),
        other => panic!("the player has no build for {other}"),
    };
    let ffmpeg = folder("FFMPEG_BUILD_DIR").join("out").join(&system);
    assert!(ffmpeg.join("include").is_dir(), "no FFmpeg at {} (run engine/build.sh {system})", ffmpeg.display());

    let production = if std::env::var("PROFILE").as_deref() == Ok("release") { "1" } else { "0" };
    let mut c = cc::Build::new();
    c.include(&native)
        .include(root.join("quickjs/native"))
        .include(ffmpeg.join("include"))
        .opt_level(2)
        .warnings(false)
        .flag_if_supported("-w")
        .define("PRODUCTION", production);
    let own: &[&str] = match os.as_str() {
        "macos" | "ios" => APPLE_C,
        "android" => &[],
        "windows" => WINDOWS_C,
        _ => LINUX_C,
    };
    if os == "windows" {
        c.define("MSE_WIN_HW", "1");
    }
    for source in COMMON_C.iter().chain(own) {
        c.file(native.join(source));
    }
    c.compile("msehost_c");
    for entry in std::fs::read_dir(&native).unwrap().flatten() {
        println!("cargo:rerun-if-changed={}", entry.path().display());
    }

    println!("cargo:rustc-link-search=native={}", ffmpeg.join("lib").display());
    for name in LIBAV {
        println!("cargo:rustc-link-lib=static={name}");
    }
    let libraries: &[&str] = match os.as_str() {
        "macos" | "ios" => return link_apple(&native, production),
        "windows" => WINDOWS_LIBS,
        "linux" => &["dl", "m", "pthread"],
        _ => &[],
    };
    for name in libraries {
        println!("cargo:rustc-link-lib=dylib={name}");
    }
}

fn link_apple(native: &std::path::Path, production: &str) {
    let mut objc = cc::Build::new();
    objc.include(native)
        .opt_level(2)
        .warnings(false)
        .flag("-fobjc-arc")
        .flag_if_supported("-w")
        .define("PRODUCTION", production);
    for source in APPLE_OBJC {
        objc.file(native.join(source));
    }
    objc.compile("msehost_objc");
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("ios") {
        return; // Xcode links the app and names the frameworks
    }
    // rustc links with -nodefaultlibs, dropping clang's runtime, which `@available` checks call into.
    let probe = std::process::Command::new(objc.get_compiler().path())
        .arg("-print-file-name=libclang_rt.osx.a")
        .output()
        .expect("run the C compiler for its runtime library");
    let runtime = PathBuf::from(String::from_utf8_lossy(&probe.stdout).trim());
    assert!(runtime.is_file(), "no clang runtime at {} (libclang_rt.osx.a)", runtime.display());
    println!("cargo:rustc-link-search=native={}", runtime.parent().unwrap().display());
    println!("cargo:rustc-link-lib=static:-bundle=clang_rt.osx");
    for framework in APPLE_FRAMEWORKS {
        println!("cargo:rustc-link-lib=framework={framework}");
    }
    for name in ["z", "bz2", "iconv"] {
        println!("cargo:rustc-link-lib=dylib={name}");
    }
}
