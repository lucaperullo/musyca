"""Every device's own playlists, and what it shows the others at home. Audio stays in the music library."""
import hashlib
import json
import math
import os
import re
import tempfile
import threading
import time
from pathlib import Path
from urllib.parse import urlparse
from uuid import UUID

ROOT = Path("/playlists")
STORE_LOCK = threading.Lock()
MAX_BYTES = 8 * 1024**2
AWAY = 60 * 86400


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


def write(path,obj):
    data=json.dumps(obj,ensure_ascii=False).encode()
    check(len(data)<=MAX_BYTES)
    with tempfile.NamedTemporaryFile(dir=ROOT,delete=False) as tmp:
        tmp.write(data)
        tmp.flush()
        os.fsync(tmp.fileno())
    os.replace(tmp.name,path)
    return obj


def introduce(key,about):
    """What a device tells the others: its name and the mixes made on it. Nothing: they no longer see its music."""
    path=ROOT/(key+".about.json")
    if about is None:
        return path.unlink(missing_ok=True)
    check(isinstance(about,dict) and isinstance(about.get("mixes",[]),list) and len(about.get("mixes",[]))<=12)
    name=re.sub(r"[\x00-\x1f\x7f]","",label(about["name"],200)).strip()[:48]
    known=dict(name=name or "A device",mixes=[playlist(m) for m in about.get("mixes",[])])
    # Once a day also without news: that is how a device that is gone is told from a quiet one.
    if path.exists() and time.time()-path.stat().st_mtime<86400 and json.loads(path.read_text())==known:
        return
    write(path,known)


def household(key,version):
    """The playlists and mixes of the other devices, or only the version if it is the one they know."""
    marks,members=[],{}
    for path in sorted(ROOT.glob("*.about.json")):
        other=path.name.split(".")[0]
        if other==key or time.time()-path.stat().st_mtime>AWAY:
            continue
        lists=ROOT/(other+".json")
        marks.append([other,path.stat().st_mtime_ns,lists.stat().st_mtime_ns if lists.exists() else 0])
    now=hashlib.sha256(json.dumps(marks).encode()).hexdigest()[:32]
    if now==version:
        return dict(version=now)
    room=MAX_BYTES
    for other,_,_ in marks:
        about,lists=json.loads((ROOT/(other+".about.json")).read_text()),ROOT/(other+".json")
        # Two apps on one device are one member.
        one=members.setdefault(about["name"],dict(name=about["name"],lists=[],mixes=[]))
        for kind,found in (("lists",json.loads(lists.read_text()) if lists.exists() else []),("mixes",about["mixes"])):
            for item in found:
                room-=len(json.dumps(item))
                if item["tracks"] and room>0 and all(item["id"]!=p["id"] for p in one[kind]):
                    one[kind].append(item)
    shown=[m for m in members.values() if m["lists"] or m["mixes"]]
    return dict(version=now,members=sorted(shown,key=lambda m:m["name"].casefold()))


def sync(listener, body):
    """The device's own playlists after its changes. One that asks for the "house" gets the others' as well."""
    check(re.fullmatch("[0-9a-f]{64}",listener) and isinstance(body,dict))
    key = hashlib.sha256(listener.encode()).hexdigest()
    changes,deleted=body.get("changes",[]),body.get("deleted",[])
    check(isinstance(changes,list) and isinstance(deleted,list) and len(changes)+len(deleted)<=400)
    changes=[playlist(p) for p in changes]
    remove={identifier(i) for i in deleted}
    path=ROOT/(key+".json")
    with STORE_LOCK:
        stored=json.loads(path.read_text()) if path.exists() else []
        if changes or remove:
            replaced={p["id"] for p in changes}
            check(len(replaced)==len(changes) and not replaced.intersection(remove))
            merged=changes + [p for p in stored if p["id"] not in replaced and p["id"] not in remove]
            check(len(merged)<=200)
            stored=write(path,merged)
        if "house" not in body:
            return stored
        introduce(key,body.get("about"))
        return dict(own=stored,house=household(key,body["house"]))
