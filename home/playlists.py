"""Private, device-scoped playlist definitions. Audio stays in the music library."""
import hashlib
import json
import math
import os
import re
import tempfile
import threading
from pathlib import Path
from urllib.parse import urlparse
from uuid import UUID

ROOT = Path("/playlists")
STORE_LOCK = threading.Lock()
MAX_BYTES = 8 * 1024**2


def check(ok):
    if not ok:
        raise ValueError("Invalid playlist data.")


def label(text, limit):
    check(isinstance(text, str) and len(text) <= limit)
    return text


def identifier(value):
    check(isinstance(value, str))
    return str(UUID(value)).upper()


def track(item):
    check(isinstance(item, dict))
    key = label(item["key"], 96)
    suffix = label(item["ext"], 12)
    check(re.fullmatch(r"[a-zA-Z0-9]+", suffix))
    seconds = float(item["seconds"])
    check(math.isfinite(seconds) and 0 <= seconds <= 86400 * 7)
    out = dict(key=key, title=label(item["title"], 500), artist=label(item["artist"], 500),
               ext=suffix, seconds=seconds)
    if "video" in item:
        video = item["video"]
        check(isinstance(video, dict))
        vid = label(video["id"], 11)
        check(re.fullmatch("[a-zA-Z0-9_-]{11}", vid) and key == "yt-" + vid and suffix == "stream")
        data = dict(id=vid, title=out["title"], artist=out["artist"], length=label(video["length"], 16))
        if video.get("art"):
            art = urlparse(label(video["art"], 2048))
            if art.scheme == "https" and (art.hostname or "").endswith((".googleusercontent.com",".ytimg.com",".ggpht.com")):
                data["art"] = video["art"]
        if video.get("podcast") is True:
            data["podcast"] = True
        out["video"] = data
    else:
        check(re.fullmatch(r"([0-9a-f]{64}|nd-[a-zA-Z0-9_-]{1,80})", key))
        if item.get("remote"):
            out["remote"] = label(item["remote"], 96)
    return out


def playlist(item):
    check(isinstance(item,dict))
    name = label(item["name"], 80).strip()
    check(name and isinstance(item["tracks"], list) and len(item["tracks"])<=1000)
    tracks = [track(t) for t in item["tracks"]]
    keys = {t["key"] for t in tracks}
    check(len(keys)==len(tracks))
    picks=item.get("picks",[])
    check(isinstance(picks,list) and len(picks)<=len(tracks) and all(isinstance(k,str) and k in keys for k in picks))
    return dict(id=identifier(item["id"]),name=name,detail=label(item.get("detail",""),280),
                tracks=tracks,picks=picks)


def sync(listener, body):
    check(re.fullmatch("[0-9a-f]{64}",listener) and isinstance(body,dict))
    key = hashlib.sha256(listener.encode()).hexdigest()
    changes,deleted=body.get("changes",[]),body.get("deleted",[])
    check(isinstance(changes,list) and isinstance(deleted,list) and len(changes)+len(deleted)<=400)
    changes=[playlist(p) for p in changes]
    remove={identifier(i) for i in deleted}
    path=ROOT/(key+".json")
    with STORE_LOCK:
        stored=json.loads(path.read_text()) if path.exists() else []
        if not changes and not remove:
            return stored
        replaced={p["id"] for p in changes}
        check(len(replaced)==len(changes) and not replaced.intersection(remove))
        merged=changes + [p for p in stored if p["id"] not in replaced and p["id"] not in remove]
        check(len(merged)<=200)
        data=json.dumps(merged,ensure_ascii=False).encode()
        check(len(data)<=MAX_BYTES)
        with tempfile.NamedTemporaryFile(dir=ROOT,delete=False) as tmp:
            tmp.write(data)
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name,path)
        return merged
