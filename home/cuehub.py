"""Look up text from public catalog metadata. The audio analyser itself has no network."""
import json
import recordings
from timed_text import parse
import re
import threading
import time
import unicodedata
import urllib.parse
import urllib.request
from pathlib import Path

SOURCE=Path("/requests")
MAPS=Path("/cues")
KEY=re.compile(r"(?:yt-[A-Za-z0-9_-]{11}|[a-f0-9]{64}|nd-[a-zA-Z0-9_-]{1,80})")
lock=threading.Lock()
waiting=set()


# File timestamps on the canonical map may predate a client's cached
# transcript. Give each identity transition a new, monotonic revision.
revisions={}
def selected(key):
    if not KEY.fullmatch(key):raise ValueError("Invalid song.")
    original=recordings.original(key)
    primary=MAPS/(original+".json")
    source=SOURCE/(original+".json")
    if source.is_file():
        row=json.loads(source.read_bytes())
        if row.get("instrumental") or row.get("plain") and not row.get("text"):
            return source
        if row.get("text"):
            # Serve the cached timed text immediately while the model is
            # processing another track, including on the very first play.
            if not primary.is_file():return source
            existing=json.loads(primary.read_bytes())
            if existing.get("kind")!="synced" or existing.get("sourceId")!=row.get("sourceId"):
                return source
    if primary.is_file():return primary
    return MAPS/(key+".json")

def data(key):
    path=selected(key)
    try:
        result=json.loads(path.read_bytes())
        if path.parent==SOURCE:
            if result.get("instrumental"):
                return dict(kind="instrumental", words=[])
            if result.get("plain") and not result.get("text"):
                return dict(kind="plain",plain=result["plain"],words=[])
            result=dict(kind="synced",sourceId=result.get("sourceId"),
                        words=parse(result["text"],result["duration"]))
        words=result.get("words",[])
        # Only publish validated, ordered word intervals. Server speech guesses
        # stay private to the analyser when they are sparse or repetitive.
        valid=[]
        for word in words:
            start,end=word["start"],word["end"]
            if not (0<=start<end<=604800) or not word["text"].strip():continue
            if valid and start<valid[-1]["end"]:continue
            valid.append(word)
        if result.get("kind")=="speech":
            if len(valid)<20 or len({w["text"].casefold() for w in valid})<9:return None
            if sum(bool(w.get("matched")) for w in valid)<max(10,len(valid)*.45):return None
        if not valid:return None
        result["words"]=valid
        return result
    except FileNotFoundError:return None

def version(key):
    if not KEY.fullmatch(key):return 0
    path=selected(key)
    try:stamp=path.stat().st_mtime_ns
    except FileNotFoundError:return 0
    with lock:
        old=revisions.get(key)
        if not old or old[:2]!=(path,stamp):
            revisions[key]=(path,stamp,max(time.time_ns()//1000,old[2]+1 if old else 1))
        return revisions[key][2]


def normalize(text):
    return "".join(c for c in unicodedata.normalize("NFKD",text.casefold()) if c.isalnum())


def base_title(title):
    return re.sub(r"(?i)\s*[(\[]\s*(?:feat\.?|ft\.?|featuring|with |official |lyrics?\b|remaster).*?[\])]","",title).strip()


def primary(artist):
    return re.split(r"(?i)\s+(?:feat\.?|ft\.?|featuring|with|&)\s+|,\s+|;\s*", artist)[0].strip()


def metadata_score(track,row):
    duration=track.get("seconds") or 0
    delta=abs((row.get("duration") or 0)-duration)
    if not duration or delta>max(3,min(7,duration*.022)):return None
    title=row.get("trackName") or row.get("name") or ""
    artist=row.get("artistName") or ""
    if not normalize(title) or not normalize(artist):return None
    if normalize(base_title(title))!=normalize(base_title(track["title"])):return None
    if normalize(primary(artist))!=normalize(primary(track["artist"])):return None
    return delta + int(normalize(artist)!=normalize(track["artist"]))*.5 + int(normalize(title)!=normalize(track["title"]))


def score(track,row):
    rank=metadata_score(track,row)
    if rank is None:return None
    duration=track.get("seconds") or 0
    text=row.get("syncedLyrics") or ""
    if not text or len(text)>150000 or row.get("instrumental"):return None
    stamps=re.findall(r"\[(\d{1,3}):(\d{2}(?:\.\d+)?)\]",text)
    if len(stamps)<2:return None
    times=[60*int(m)+float(sec) for m,sec in stamps]
    if max(times)>duration+3 or max(times)-min(times)<min(10,duration*.2):return None
    return rank,-len(stamps)


def fresh(path):
    if not path.exists():return False
    old=json.loads(path.read_text())
    if old.get("schema")!=3 and not (old.get("schema")==2 and old.get("text")):return False
    age=time.time()-path.stat().st_mtime
    return age < (90 if old.get("retry") else 30*86400 if old.get("text") else 21600)


def lookup(track):
    key=track["key"]
    path=SOURCE/(key+".json")
    try:
        if fresh(path):return
        duration=track.get("seconds",0)
        title,artist=track["title"],track["artist"]
        simple,lead=base_title(title),primary(artist)
        queries=[dict(track_name=title,artist_name=artist),
                 dict(track_name=simple,artist_name=lead),
                 dict(q=simple+" "+lead)]
        best=plain=instrumental=None
        seen=set()
        for params in queries:
            query=urllib.parse.urlencode(params)
            if query in seen:continue
            seen.add(query)
            req=urllib.request.Request("https://lrclib.net/api/search?"+query,
                headers={"User-Agent":"Musyca/1.0"})
            with urllib.request.urlopen(req,timeout=8) as result:
                rows=json.loads(result.read(2500000))
            for row in rows:
                rating=metadata_score(track,row)
                if rating is not None and rating <= 3:
                    if row.get("instrumental") and (instrumental is None or rating<instrumental[0]):
                        instrumental=(rating,row)
                    if row.get("plainLyrics") and not row.get("instrumental") and (plain is None or rating<plain[0]):
                        plain=(rating,row)
                rank=score(track,row)
                if rank is not None and (best is None or rank<best[0]):
                    best=rank,row
            if best and best[0][0]<=1:break
        fallback=plain or instrumental
        row=best[1] if best else fallback[1] if fallback else {}
        entry=dict(text=row.get("syncedLyrics") if best else None,duration=duration,schema=3,
                   plain=(row.get("plainLyrics") or "")[:100000],
                   instrumental=bool(row.get("instrumental")),source="LRCLIB",sourceId=row.get("id"))
        if not best and path.exists() and json.loads(path.read_text()).get("text"):
            # Never erase a usable offline backup on an empty catalogue response.
            entry=json.loads(path.read_text())
            entry.update(schema=3,retry=True)
        save_source(path,entry)
    except Exception as e:
        try:
            old=json.loads(path.read_bytes()) if path.exists() else dict(text=None,duration=track.get("seconds",0))
            old.update(schema=3,retry=True)
            save_source(path,old)
        except (ValueError,OSError):pass
        print("Lyric metadata unavailable:",type(e).__name__,flush=True)
    finally:
        with lock:waiting.discard(key)


def save_source(path,entry):
    temp=path.with_suffix(".tmp")
    temp.write_text(json.dumps(entry,ensure_ascii=False))
    temp.replace(path)

def schedule(state):
    items=state.get("tracks") or []
    index=state.get("currentIndex",0)
    if not 0<=index<len(items):return
    state["cueVersion"]=version(items[index]["key"])
    if not state["playing"]:items=items[:index+1]
    for item in items[index:index+4]:
        song=recordings.recording(item)
        key=song["key"]
        if not KEY.fullmatch(key) or not song.get("artist") or not song.get("title"):continue
        path=SOURCE/(key+".json")
        if fresh(path):continue
        with lock:
            if key in waiting or len(waiting)>3:continue
            waiting.add(key)
        threading.Thread(target=lookup,args=(song,),daemon=True).start()
