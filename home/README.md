# Musyca Home

One shared music queue for everyone at home. It runs on a computer that stays on, plays through that
computer's speakers, and lets the Musyca apps in the house browse, add songs, seek, pause and change the
volume. It plays the music files you give it. It doesn't stream or save anything from YouTube.

Musyca works fully without it.

## Start it

You need Python 3.11 or later, OpenSSL 3, and FFmpeg with `ffplay` and `ffprobe`. Open a terminal in this
folder, put in your computer's own address, and choose a music folder:

```sh
python3 home.py setup --name "Living Room" --address 10.0.0.23 --port 4533 --music "/path/to/music"
```

```sh
python3 home.py pair
```

```sh
python3 home.py serve
```

`pair` prints a setup code. In Musyca, open **Settings → Server connection** and paste it. The code lets
people play and change the shared queue, so give it only to people you trust. Press Control-C to stop.

Useful extras for `setup`:

- `--uploads` lets paired people add their own files. Without it your folder is only read.
- `--web-lyrics` looks for timed lyrics on LRCLIB, which receives each song's title and artist. Without it,
  put an `.lrc` file with the same name beside the song.

`python3 remote.py` is a small remote for the terminal.

## Keep it safe

- Use it only on your home network. Never open its port to the internet.
- Setup makes its own certificate and password, in a hidden folder beside these files. Keep that folder
  private. Set `HOME_MUSIC_STATE` to keep it somewhere else.
- Everyone you pair can download the shared files and control the queue.
- It hasn't been checked by an independent security expert.

It was tested on macOS. `python3 -B -m unittest test_home` checks it on yours.
