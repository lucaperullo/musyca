<p align="center"><img src="branding/logo/wordmark.svg" width="460" alt="Musyca"></p>

<p align="center">Your own music and YouTube Music, in one player made of glass.<br>
Free and open source, for Mac, Windows, Linux, iPhone and Android.</p>

<p align="center"><a href="https://lucaperullo.github.io/musyca/"><b>See it work on the website</b></a></p>

<p align="center"><img src="website/shots/library.webp" width="900" alt="The library, the queue and the player"></p>

- **Your files and YouTube Music together.** Search plays the song without the video, and nobody has to
  sign in. Your own files play without internet.
- **Lyrics that fill in as the song goes.** Loop a line, shift the timing, or bring your own `.lrc` file.
- **Karaoke.** Turn the singer down in any song and sing yourself. On a phone, turning it on its side is enough.
  The voice is found on your device, and nothing is sent anywhere.
- **Discover.** Asks YouTube Music for songs like the ones you love, learns from the ones you skip, and
  goes on for as long as you listen.
- **On your TV.** Send the video to a smart TV in the same Wi-Fi. It plays in the TV's own YouTube app, and
  Musyca is the remote control.
- **Podcasts, if you want them.** Turn them on in Settings, and Search finds shows and episodes too.
- **Playlists that make themselves.** From what you love and play, worked out on your device. A new playlist of
  your own gets songs that fit from its first letter on.
- **A shared queue at home, if you want one.** Run [Musyca Home](home/README.md) on a computer. Everyone in the
  Wi-Fi joins with one tap, or with a code you choose, picks the next song, and takes the music along.
- **Real glass.** On Windows and Linux every pane is
  [simple-liquid-glass](https://github.com/lucaperullo/simple-liquid-glass). On Mac and iPhone it is Apple's own.

## Install

Take the file for your system from the [releases](https://github.com/lucaperullo/musyca/releases), and
check it against `SHA256SUMS`. Musyca isn't in any app store.

| System | File | Needs |
|---|---|---|
| Mac | `Musyca-mac.dmg` | Apple silicon, macOS 26.1 or later. [Installing it](docs/mac.md) |
| Windows | `Musyca-windows-x64.exe`, or `-arm64` | Windows 10 or later. It isn't signed yet, so [Windows may warn you](docs/windows.md) |
| Linux | `Musyca-linux-x64.deb` or `.AppImage`, or `-arm64` | Ubuntu 22.04, Debian 12 or later |
| Android | `Musyca-android.apk` | Android 10 or later, 64-bit |
| iPhone | `Musyca-iphone.ipa` | iOS 26.1 or later. [How to install it](docs/iphone.md) |

## Before you use it

Musyca is not made or approved by YouTube or Google. It streams songs through its own player, which
[YouTube's terms](https://www.youtube.com/terms) restrict. Please read [the terms and the privacy
notes](TERMS.md), and decide for yourself.

The first song can take a while to start. YouTube sometimes tells guests to wait about 15 seconds, and
Musyca does. It asks for the songs after it early, so they follow without a pause.

## Build it

| Folder | What it is | How |
|---|---|---|
| `engine` | playback, in Rust and C, shared by every app | `engine/build.sh <system>` |
| `desktop` | the Windows and Linux app: Electron, React, simple-liquid-glass | `npm ci`, then `npm run package` |
| `android` | the Android app, in Java without a build system | `android/build.sh` |
| `iphone` | the iPhone and Mac app, in SwiftUI | `iphone/build.sh` and `iphone/build-mac.sh`, or `xcodegen` and then Xcode |
| `home` | Musyca Home, the optional shared queue, in Python | [its own guide](home/README.md) |
| `website` | the page, with the app running inside it | `npm run demo` in `desktop`, then any web server |
| `branding` | the logo, the launch and every sound, as code | `python3 branding/brand.py` |

Build the engine first: `engine/build.sh` lists the systems and what each one needs. Then run the
Windows and Linux app from its source with:

```sh
cd desktop && npm ci && npm run build && npm start
```

## Licence

[GNU GPL v3.0](LICENSE). The playback engine comes from
[YMusic](https://github.com/ymusic-io/YMusicV4), whose authors shared it under the same licence.
[Everything Musyca is made of](NOTICE.md).
