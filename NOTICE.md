# What Musyca is made of

Musyca is released as a whole under the [GNU GPL v3.0](LICENSE). It is an independent app. The people
behind the projects below are not involved in it, so please bring its problems
[here](https://github.com/lucaperullo/musyca/issues), not to them.

## YouTube playback: YMusic

The playback engine comes from [YMusic](https://github.com/ymusic-io/YMusicV4) 4.0.29 (commit
`ea69b06`), copyright its authors, used under the GNU GPL v3.0. That is everything in `engine` except the
two `musyca-*` crates and `build.sh`. `engine.js` and `player.js` in `engine/scripts` are the files YMusic
released with that version, and `engine/scripts/source` holds their source. This repository's history
goes back to YMusic's own, so the complete original, with its build system, is at that commit. The
catalogue search and the parsing of its answers are adapted from it too.

Changed from December 20, 2026 on:

- The engine runs behind a small program of its own (`engine/crates/musyca-core`) on computers, and
  behind a C interface (`engine/crates/musyca-phone`) on phones. It only ever asks for sound.
- The player waits for AirPlay speakers to get ready before it moves on (`engine/mse`).
- It can take the singer out of a song while it plays (`engine/mse/native/sing*`).
- It links a small, sound-only FFmpeg into itself, and on phones it plays through the system's own
  audio output.
- Nothing contacts YMusic's servers. There are no accounts, statistics, crash reports or SponsorBlock
  lookups. Once a day Musyca asks GitHub for a newer version of itself, unless you turn that off.
- YMusic's own screens, apps, name and logo are not part of Musyca.

## Everything else

| Part | What it does | Licence |
|---|---|---|
| [simple-liquid-glass](https://github.com/lucaperullo/simple-liquid-glass) | the glass on computers and on the website | MIT |
| [FFmpeg](https://ffmpeg.org) 9.1 | decodes sound | LGPL 2.1 or later |
| [Spleeter](https://github.com/deezer/spleeter) 2 stems, by Deezer | the trained network that tells the singer from the music (`engine/sing`). The code that runs it, `engine/mse/native/sing*.c`, is Musyca's own | [MIT](engine/sing/LICENSE) |
| [QuickJS](https://bellard.org/quickjs/) | runs the playback scripts | MIT |
| [Electron](https://www.electronjs.org), with Chromium and Node.js | the window on Windows and Linux | MIT and [others](https://github.com/electron/electron/blob/main/LICENSE) |
| [React](https://react.dev) | draws the screens on computers | MIT |
| [music-metadata](https://github.com/Borewit/music-metadata) | reads the tags of your files | MIT |
| [Lucide](https://lucide.dev) | outline icons | ISC |
| [Inter](https://rsms.me/inter/), [Open Runde](https://github.com/lauridskern/open-runde), [Familjen Grotesk](https://github.com/Familjen/Familjen-Grotesk) | typefaces | SIL OFL 1.1 |
| Glass shaders on Android | see `android/assets/GLASS-NOTICES.md` | see there |
| Rust libraries | see `engine/Cargo.lock` | MIT, Apache-2.0 and similar |

Timed lyrics come from [LRCLIB](https://lrclib.net) while the app runs. None are shipped with it.

The logo, the launch animation, the launch sound, the eight songs on the website and the covers shown
there were made for Musyca. `branding/sound.py` and `branding/songs.py` synthesise every sound, with no
samples.
