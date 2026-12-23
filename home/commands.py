"""Validated shared queue commands."""
import math
import playlists

def require(ok):
    if not ok:
        raise ValueError("Invalid speaker command.")


def resolve(cmd, library):
    require(isinstance(cmd, dict))
    action = cmd.get("action")
    require(action in ("status", "watch", "save", "cancelSave", "set", "add", "now", "insert", "start", "stop", "skip",
                       "clear", "remove", "move", "shuffle", "trim", "setGain", "next", "previous", "select"))
    clean = {k: cmd[k] for k in ("action","sequence","revision","expected","index","to","offset","gain") if k in cmd}
    if action not in ("set", "add", "now", "insert", "save", "cancelSave"):
        return clean
    items = cmd.get("tracks")
    if items is None:
        ids = cmd.get("id")
        require(isinstance(ids, list))
        items = [dict(remote=i) for i in ids]
    require(isinstance(items, list) and 1 <= len(items) <= 100)
    if action in ("save","cancelSave"):
        require(len(items)==1 and isinstance(items[0],dict) and "video" in items[0])
    tracks = []
    files = None
    for item in items:
        require(isinstance(item, dict))
        if "video" in item:
            song = playlists.track(item)
        else:
            if files is None:
                files = {t["remote"]: t for t in library()}
            remote = item.get("remote")
            require(isinstance(remote, str) and remote in files)
            song = files[remote]
        tracks.append(song)
    clean["tracks"] = tracks
    return clean


