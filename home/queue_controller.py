"""Shared queue controller adapted from the home speaker for local playback."""
import json
import math
import os
from pathlib import Path
import queue
import secrets
import threading
import time

import playlists
from playback import Slot, LocalFiles

ROOT = Path(os.environ['ROOM_DIR'])
STATE = ROOT / "state.json"
MAX = 1024 * 1024
now = time.monotonic

# The output device also consumes padding during a stream underflow. Measure
# both real media progress and output frames, never frames alone.
BUFFER_AFTER = 1.0
STALLED_AFTER = 2.5
START_TIMEOUT = 22.0
REBUFFER_TIMEOUT = 5.0
MAX_REOPENS = 2
STABLE_SECONDS = 12.0


def require(condition, message="Invalid speaker command."):
    if not condition:
        raise ValueError(message)


class Room:
    def __init__(self):
        saved = json.loads(STATE.read_text()) if STATE.exists() else {}
        self.items = saved.get("items", [])
        self.index = saved.get("index", 0)
        self.gain = saved.get("gain", 0.32)
        self.position = saved.get("position", 0)
        self.playing = self.loading = False
        self.error = None
        self.active = self.prime = None
        self.cv = threading.Condition()
        self.events = queue.SimpleQueue()
        self.version = time.time_ns() // 1000
        self.revision = secrets.token_hex(10)
        self.stamp = self.checkpoint = now()
        self.advanced = self.stamp
        self.reopens = 0
        self.progress_origin = self.position
        self.moving = False
        self.waiting = self.resume_target = None
        self.completed = False
        self.retry_after = 0
        self.prime_failed = None
        self.failures = 0
        self.warm_after = 0
        self.downloads = LocalFiles()

    def persist(self):
        temp = STATE.with_suffix(".tmp")
        temp.write_text(json.dumps(dict(items=self.items, gain=self.gain, index=self.index,
                                        position=self.position), ensure_ascii=False))
        temp.replace(STATE)
        self.checkpoint = now()

    def changed(self, queue_changed=False):
        self.downloads.plan()
        if queue_changed:
            self.revision = secrets.token_hex(10)
        self.version += 1
        self.persist()
        self.cv.notify_all()

    def snapshot(self):
        tracks = [{k: v for k, v in t.items() if not k.startswith("_")} for t in self.items]
        return dict(tracks=tracks, queue=[t.get("remote") or t["key"] for t in tracks],
                    playing=self.playing, loading=self.loading, position=self.position,
                    gain=self.gain, currentIndex=self.index, revision=self.revision,
                    sequence=self.version, issue=self.error, hosted=True,
                    saved=sorted(self.downloads.saved_ids), saving=list(self.downloads.jobs),
                    saveFailed=self.downloads.failed[:], downloading=self.downloads.current,
                    progress=self.downloads.progress,
                    buffered=sorted(self.downloads.buffered.keys() - self.downloads.saved_ids),
                    prefetching=self.downloads.prefetching,
                    preparing=self.downloads.preparing,
                    bufferIssues=dict(self.downloads.blocked),
                    fromDisk=bool(self.active and getattr(self.active,"cached",False)))

    def discard(self, attr):
        slot = getattr(self, attr)
        setattr(self, attr, None)
        if slot:
            slot.close()

    def start(self, index, offset=0):
        self.discard("active")
        self.index = index
        self.error = None
        self.completed = False
        self.position = offset
        self.waiting = self.resume_target = offset if offset else None
        self.progress_origin = offset
        self.moving = False
        level = 0 if offset else self.gain
        self.playing = self.loading = True
        self.stamp = self.advanced = now()
        self.reopens = 0
        self.retry_after = 0
        item = self.items[index]
        if self.prime and (self.prime.item is item or self.prime.item is None):
            self.active, self.prime = self.prime, None
            if self.active.item is None:
                self.active.load(item, level)
            if self.active.ready and self.waiting is not None:
                self.active.send(do="seek", pos=self.waiting)
                self.waiting = None
            self.active.send(do="play", gain=level)
        else:
            self.discard("prime")
            self.active = Slot(self, 0, False)
            self.active.load(item, level)
        if offset:
            self.active.cancel_save()
        self.prime_failed = None

    def prepare(self):
        upcoming = self.items[self.index + 1] if self.index + 1 < len(self.items) else None
        if self.prime and self.prime.item is not None and (self.prime.item is not upcoming or now()-self.prime.birth > 900):
            self.discard("prime")
        if self.prime is None and now() >= self.warm_after:
            self.prime = Slot(self, 1-self.active.number if self.active else 0, True)
        if (self.playing and self.active and self.active.frames and upcoming
                and self.prime_failed is not upcoming):
            if self.prime and self.prime.item is None:
                self.prime.load(upcoming, 0)

    def command(self, data):
        with self.cv:
            a = data["action"]
            if a == "watch":
                self.cv.wait_for(lambda: data.get("sequence") != self.version, timeout=9)
                return self.snapshot()
            if a == "status":
                return self.snapshot()
            if a in ("save", "cancelSave"):
                raise ValueError("The portable host plays your music folder.")
            size = len(self.items)
            mutate = False
            stale = "Queue changed. Select the song again."
            if a in ("select", "remove", "clear", "move", "trim", "shuffle") or "revision" in data:
                require(data.get("revision") == self.revision, stale)
            if "expected" in data:
                require(self.index == data["expected"], stale)
            if a in ("add", "set", "now", "insert"):
                songs = data.get("tracks")
                require(isinstance(songs, list) and 1 <= len(songs) <= 100)
                require(len(songs) + (0 if a == "set" else size) <= 200, "The queue holds 200 songs.")
                if a == "set":
                    self.items = songs
                    self.start(0)
                elif a == "add":
                    self.items.extend(songs)
                    if not size or self.completed:
                        self.start(size)
                else:
                    at = self.index+1 if size else 0
                    self.items[at:at] = songs
                    if a == "now" or not size:
                        self.start(at)
                mutate = True
            elif a == "setGain":
                g = data.get("gain")
                require(type(g) in (float, int) and math.isfinite(g) and 0 <= g <= 1)
                self.gain = g
                if self.active and self.resume_target is None:
                    self.active.send(gain=g)
            elif a == "clear":
                self.discard("active")
                self.discard("prime")
                self.items = []
                self.index = self.position = 0
                self.playing = self.loading = self.completed = False
                self.error = None
                mutate = True
            elif a in ("move", "trim", "shuffle"):
                require(data.get("expected")==self.index, stale)
                start = self.index + 1
                require(start < size, stale)
                if a == "move":
                    src, dst = data.get("index"), data.get("to")
                    require(type(src) is int and type(dst) is int)
                    require(start <= src < size and start <= dst < size, stale)
                    self.items.insert(dst,self.items.pop(src))
                elif a == "trim":
                    del self.items[start:]
                else:
                    upcoming = self.items[start:]
                    if len(upcoming)>1:
                        secrets.SystemRandom().shuffle(upcoming)
                        if upcoming[0] is self.items[start]:
                            upcoming.append(upcoming.pop(0))
                        self.items[start:] = upcoming
                mutate = True
            elif a == "remove":
                i = data["index"]
                require(type(i) is int and self.index < i < size)
                self.items.pop(i)
                mutate = True
            elif a == "stop":
                if self.active:
                    self.active.send(do="pause")
                self.playing = self.loading = False
                self.retry_after = 0
            elif a == "start" and size:
                if self.active:
                    self.active.send(do="play")
                    self.playing = True
                    self.stamp = self.advanced = now()
                    self.loading = not self.active.ready or self.resume_target is not None
                else:
                    self.start(self.index, 0 if self.completed else self.position)
            elif a in ("next", "previous", "select", "skip") and size:
                i = data.get("index")
                if a in ("next", "previous"):
                    i = (self.index + (1 if a == "next" else -1)) % size
                require(type(i) is int and 0 <= i < size)
                offset = data.get("offset", 0)
                require(type(offset) in (int, float) and 0 <= offset <= 604800)
                if i == self.index and self.active and a == "skip":
                    self.position = self.progress_origin = offset
                    self.reopens = 0
                    self.moving = False
                    self.resume_target = offset
                    self.active.send(gain=0)
                    self.loading = self.playing
                    self.active.cancel_save()
                    if self.active.ready:
                        self.active.send(do="seek", pos=offset)
                    else:
                        self.waiting = offset
                    self.stamp = self.advanced = now()
                else:
                    self.start(i, offset)
            else:
                raise ValueError("Choose a song first.")
            self.changed(mutate)
            return self.snapshot()

    def recover(self, reason):
        # Replace just the dead worker. Keep the queue revision, next preloaded
        # item and current gain. Slot.load rechecks the verified offline cache.
        if not self.playing or self.active is None or self.reopens >= MAX_REOPENS:
            return False
        item = self.active.item
        number = self.active.number
        self.reopens += 1
        print("Playback recovery", reason, "attempt", self.reopens,
              "at", round(self.position, 2), flush=True)
        self.discard("active")
        self.waiting = self.resume_target = self.position or None
        self.progress_origin = self.position
        self.moving = False
        self.loading = True
        self.active = Slot(self, number, False)
        self.active.load(item, 0 if self.resume_target is not None else self.gain)
        if self.position:
            self.active.cancel_save()
        self.stamp = self.advanced = now()
        self.changed()
        return True

    def check_progress(self):
        if self.retry_after and now() >= self.retry_after:
            self.retry_after = 0
            if self.index+1 < len(self.items):
                self.start(self.index+1)
                self.changed()
        if not self.playing or not self.active:
            return
        elapsed = now() - min(self.stamp, self.advanced)
        if elapsed >= BUFFER_AFTER and not self.loading:
            self.loading = True
            self.changed()
        limit = STALLED_AFTER
        if not self.moving:
            limit = START_TIMEOUT if not self.reopens else 10.0
        elif self.reopens:
            # Give a freshly reopened stream time to fill its next audio buffer.
            limit = REBUFFER_TIMEOUT
        if elapsed < limit:
            return
        duration = self.active.item.get("seconds") or 0
        if self.moving and duration > 0 and self.position >= duration - .5:
            # Missing EOF is not proof of a complete recording.
            self.active.cancel_save()
            self.event(self.active, dict(state="ended"))
            return
        if not self.recover("no media progress"):
            print("Playback recovery exhausted at", round(self.position, 2), flush=True)
            self.fail()

    def fail(self, device=False):
        self.discard("active")
        self.playing = self.loading = False
        self.error = ("Laptop audio is busy. Disconnect AirPlay and try again." if device
                      else "This track could not play on the server.")
        self.failures += 1
        if not device and self.index+1 < len(self.items):
            # Each item is attempted only once in queue order. Never strand
            # playable local songs behind several unavailable streams.
            self.retry_after = now() + min(8, self.failures)
        self.changed()

    def event(self, slot, ev):
        state = ev.get("state")
        if slot is self.prime:
            if state in ("ended", "error"):
                self.prime_failed = slot.item
                self.warm_after = now()+10
                self.discard("prime")
            elif state == "ready":
                slot.ready = True
            return
        if slot is not self.active:
            return
        if state in ("ended", "error") and not self.playing:
            # A paused worker can exit during a network interruption. Keep the
            # checkpoint, and never turn a deliberate pause into an auto-skip.
            self.discard("active")
            return
        if state == "error":
            code = ev.get("code")
            print("Speaker error:", str(code)[:32], flush=True)
            if code in ("worker", "R20018", "R90033") and self.recover("worker interrupted"):
                return
            self.fail(code == "device")
            return
        if state == "ended":
            self.active = None
            slot.close(completed=True)
            if self.index+1 < len(self.items):
                self.start(self.index+1)
            else:
                self.discard("active")
                self.playing = self.loading = False
                self.completed = True
                self.position = self.items[self.index]["seconds"]
            self.changed()
            return
        if ev.get("duration"):
            slot.item["seconds"] = ev["duration"] / 1000
        if state == "ready":
            slot.ready = True
            if self.waiting is not None:
                slot.send(do="seek", pos=self.waiting)
                self.waiting = None
                if self.playing and "video" in slot.item and not getattr(slot,"cached",False):
                    slot.send(do="play")
            if not self.playing and ev.get("playing"):
                slot.send(do="pause")
        if ev.get("frames", 0) > slot.frames:
            slot.frames = ev["frames"]
            self.stamp = now()
        if not self.playing:
            return
        if ev.get("position") is not None and self.waiting is None:
            incoming = max(0, ev["position"]/1000)
            if self.resume_target is not None:
                # A fresh stream can report time zero before the seek is applied.
                # Stay muted and keep the logical position until it catches up.
                if not self.resume_target - .12 <= incoming <= self.resume_target + 2:
                    return
                self.resume_target = None
                slot.send(gain=self.gain)
            # Engine events and the decoder clock can lag each other. A late
            # sample must not rewind the clock or reset the stall deadline.
            if incoming > self.position + .01:
                self.advanced = now()
                self.position = incoming
                self.moving = True
                if incoming - self.progress_origin >= STABLE_SECONDS:
                    self.reopens = self.failures = 0
        if state == "buffering" and not self.loading:
            self.loading = True
            self.changed()
        elif (self.loading and slot.frames and self.moving and self.resume_target is None
              and now() - min(self.stamp, self.advanced) < BUFFER_AFTER
              and (ev.get("position") is not None or ev.get("frames"))):
            slot.ready = True
            self.loading = False
            self.changed()

    def run(self):
        while True:
            try:
                payload = self.events.get(timeout=.25)
            except queue.Empty:
                payload = None
            with self.cv:
                if payload:
                    self.event(*payload)
                self.check_progress()
                if self.playing and now()-self.checkpoint > 5:
                    self.persist()
                self.prepare()


