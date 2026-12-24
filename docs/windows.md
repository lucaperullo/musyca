# Musyca on Windows

You need Windows 10 or later. Most computers take the normal version; take the ARM one only for a
computer with a Snapdragon processor.

1. Download `Musyca-windows-x64.exe` from the [releases](https://github.com/lucaperullo/musyca/releases).
2. Open it and follow its steps. It installs Musyca for you alone and needs no administrator.

## If Windows warns you

The installer isn't signed yet, so Windows doesn't know who made it and says **Windows protected your
PC**. That says nothing about what is in the file. To make sure it is the one published here, compare it
with `SHA256SUMS` from the same release, in PowerShell:

```powershell
Get-FileHash "$HOME\Downloads\Musyca-windows-x64.exe"
```

If the two match and you trust this project, press **More info** and then **Run anyway**.

On some newer computers **Smart App Control** blocks unsigned apps without that choice. Musyca can't be
installed there for now. Please don't turn that protection off for the sake of one app.

## New versions

Musyca looks for a newer version once a day and tells you. **Update** fetches it and checks that it is from the
same maker, and **Restart** installs it without questions. You can turn the looking off in **Settings → About**.
Version 1.3.0 and older can't do this yet: install the newer file over them once. Your music stays.

## Good to know

- Close the window while music plays and it goes on from the tray, next to the clock.
- The media keys, **Space**, **Ctrl ←** and **Ctrl →** control the music.
- To remove Musyca, use **Settings → Apps**. Your songs stay in `%APPDATA%\Musyca` until you delete them.
