# Musyca Home

One shared music queue for everyone at home. It runs on a computer that stays on, plays through that
computer's speakers, and lets the Musyca apps in the house browse, add songs, seek, pause and change the
volume. It plays the music files you give it. It doesn't stream or save anything from YouTube.

Musyca works fully without it.

## Start it

You need Python 3.11 or later, OpenSSL 3, and FFmpeg with `ffplay` and `ffprobe`. Open a terminal in this
folder and choose a name and a music folder:

```sh
python3 home.py setup --name "Living Room" --music "/path/to/music"
```

```sh
python3 home.py serve
```

That is all. Musyca on the same Wi-Fi shows "Living Room is here" and joins with one tap. If the computer has a
firewall, let Python receive connections in your home network. Press Control-C to stop.

## Who may join

Everyone in your home network can join a new home with a tap. If you'd rather decide who gets in, choose a code:

```sh
python3 home.py code
```

A new device is then asked for it once, when it joins. Spaces and capitals don't matter. Devices that joined
before stay connected. Run the same command to choose another code, or `python3 home.py code --off` to ask for
none. After five wrong tries the home listens to no code for a minute, and longer each time after that.

Each device gets a key of its own. `python3 home.py devices` shows who joined, and
`python3 home.py remove "Name of the phone"` lets one in no longer. If that phone knows the code, choose another.

There is a stricter way too: `python3 home.py join closed` lets no device join by itself. New ones then need the
long setup code that `python3 home.py pair` prints, in **Settings → Home**. Homes made before version 1.2 work like
that until you run `python3 home.py code` or `python3 home.py join open`.

Useful extras for `setup`:

- `--code` asks you for a code right away.
- `--closed` lets no device join without the setup code.
- `--address` and `--port` fix the address. Without them the home follows the computer's own address, on
  port 4533.
- `--uploads` lets paired people add their own files. Without it your folder is only read.
- `--web-lyrics` looks for timed lyrics on LRCLIB, which receives each song's title and artist. Without it,
  put an `.lrc` file with the same name beside the song.

`python3 remote.py` is a small remote for the terminal.

## Keep it safe

- Use it only on your home network. Never open its port to the internet.
- Setup makes its own certificate and password, in a hidden folder beside these files. Keep that folder
  private. Set `HOME_MUSIC_STATE` to keep it somewhere else.
- Everyone who joins can download the shared files and control the queue. On a network you share with people
  you don't know, choose a code. It is kept only as a fingerprint, so a forgotten one can't be looked up.
- An app remembers the certificate of the home it joined, and refuses any other from then on. At the first tap it
  has to believe what the network tells it, also when you type the code. The setup code doesn't have that gap.
- It hasn't been checked by an independent security expert.

It was tested on macOS. `python3 -B -m unittest test_home` checks it on yours.
