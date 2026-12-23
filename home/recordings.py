"""Resolve a saved FLAC and its exact original video to one karaoke identity."""
import json
from pathlib import Path
import re
import threading
import time

INDEX=Path("/room/kept")
_lock=threading.Lock()
_due=0
_by_file={}

_stamp=None

def aliases():
    global _due,_by_file,_stamp
    with _lock:
        try: stamp=INDEX.stat().st_mtime_ns
        except FileNotFoundError: return {}
        if stamp!=_stamp or time.monotonic()>=_due:
            found={}
            for marker in INDEX.glob("*.json"):
                if not re.fullmatch(r"[a-zA-Z0-9_-]{11}",marker.stem):continue
                try:
                    folder=Path(json.loads(marker.read_bytes())["file"]).parent.name
                except (OSError,ValueError,TypeError,KeyError):
                    continue
                if re.fullmatch(r"[a-f0-9]{64}",folder):
                    found[folder]="yt-"+marker.stem
            _stamp=stamp
            _by_file=found
            _due=time.monotonic()+3
        return _by_file


def original(key):
    if not re.fullmatch(r"[a-f0-9]{64}",key):return key
    return aliases().get(key,key)


def recording(song):
    key=original(song["key"])
    if key==song["key"]:return song
    return dict(song,key=key,video={"id":key[3:]})
