"""One ordered list for a paired household. Only the gateway can mutate it."""
from collections import OrderedDict
import json
import os
import tempfile
import time
import uuid
from pathlib import Path
import playlists
import recordings


class Hearts:
    def __init__(self, path=None):
        self.path=path or playlists.ROOT/"household-favourites.json"
        if self.path.is_file():
            data=json.loads(self.path.read_text())
        else:
            data={}
        self.version=data.get("version",0)
        self.songs=data.get("songs",[])
        self.removed=set(data.get("removed",[]))
        self.seen=data.get("seen",[])
        self.aliases=data.get("aliases",{})
        if data:self.update({})

    def refresh(self):
        names=recordings.aliases()
        if any(self.aliases.get(k)!=v for k,v in names.items()):
            return self.update({})
        return False

    def update(self,body):
        # Caller holds the same condition lock used by connected followers.
        imports=body.get("imports",[])
        changes=body.get("changes",[])
        playlists.check(isinstance(imports,list) and isinstance(changes,list)
                        and len(imports)<=5000 and len(changes)<=5000)
        aliases={**self.aliases,**recordings.aliases()}
        def identity(song):
            key=song["key"]
            return aliases.get(key,key)

        # The first occurrence determines order. Prefer the original video
        # metadata on collisions so saved files and guest playback both work.
        entries=OrderedDict()
        def include(song,first=False):
            key=identity(song)
            if key not in entries:
                entries[key]=song
                if first:entries.move_to_end(key,last=False)
            elif "video" in song and "video" not in entries[key]:
                entries[key]=song

        for song in self.songs:include(song)
        removed={aliases.get(k,k) for k in self.removed} - entries.keys()
        seen=dict.fromkeys(self.seen)
        for item in imports:
            song=playlists.track(item)
            if identity(song) not in removed:include(song)
        for edit in changes:
            playlists.check(isinstance(edit,dict) and type(edit.get("liked")) is bool)
            event=str(uuid.UUID(playlists.label(edit["id"],36)))
            if event in seen:continue
            seen[event]=None
            song=playlists.track(edit["song"])
            key=identity(song)
            if edit["liked"]:
                include(song,first=True)
                removed.discard(key)
            else:
                entries.pop(key,None)
                removed.add(key)
        songs=list(entries.values())
        if (songs==self.songs and removed==self.removed and len(seen)==len(self.seen)
                and aliases==self.aliases):
            return False
        version=max(self.version+1,time.time_ns()//1000)
        history=list(seen)[-4096:]
        payload=json.dumps(dict(version=version,songs=songs,removed=sorted(removed),seen=history,aliases=aliases),
                           ensure_ascii=False).encode()
        playlists.check(len(payload)<=playlists.MAX_BYTES)
        with tempfile.NamedTemporaryFile(dir=self.path.parent,delete=False) as f:
            f.write(payload)
            f.flush()
            os.fsync(f.fileno())
        os.replace(f.name,self.path)
        self.version=version
        self.songs=songs
        self.removed=removed
        self.seen=history
        self.aliases=aliases
        return True

    def snapshot(self):
        return dict(heartVersion=self.version,hearts=self.songs,heartAliases=self.aliases)
