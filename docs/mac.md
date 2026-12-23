# Musyca on a Mac

You need a Mac with Apple silicon and macOS 26.1 or later.

1. Download `Musyca-mac.dmg` from the [releases](https://github.com/lucaperullo/musyca/releases) and open it.
2. Drag Musyca into Applications, and open it from there.

## If macOS doesn't open it

Apple has scanned the Mac app in this project's releases for malware, so macOS only asks whether you want
to open something from the internet. If it says that Apple could not check Musyca, you have a build from
somewhere else, or one you made yourself. Allow it only if you trust where it comes from:

1. Close the message with **Done**.
2. Open **System Settings → Privacy & Security** and scroll down to the line about Musyca.
3. Press **Open Anyway** and confirm. macOS asks this once.

To check the file first, compare this with `SHA256SUMS` from the same release:

```sh
shasum -a 256 ~/Downloads/Musyca-mac.dmg
```

## Good to know

- Close the window and the music plays on. **⌘Q** ends it.
- The media keys, **Space**, **⌘←** and **⌘→** control the music.
- Musyca keeps its copies of your songs in its own folder, so moving your originals changes nothing.
- If you pair a home server, its login stays in that folder too, readable only by you.
