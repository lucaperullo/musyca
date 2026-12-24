"""A local file player for FFplay. No device or network access on import."""
from pathlib import Path
import os
import subprocess
import threading
import time


class LocalFiles:
    saved_ids = jobs = failed = preparing = ()
    buffered = blocked = {}
    current = prefetching = None
    progress = 0

    def plan(self):
        pass


class Slot:
    def __init__(self, room, number, preload):
        self.room, self.number, self.preload = room, number, preload
        self.item = self.process = None
        self.ready = self.closed = False
        self.cached = True
        self.birth = time.monotonic()
        self.frames = 0  # What the controller has seen
        self.played = 0  # What this player has reported
        self.gain = self.position = 0
        self.lock = threading.RLock()

    def notify(self, **data):
        self.room.events.put((self, data))

    def load(self, item, gain):
        self.item = item
        self.gain = gain
        self.path = Path(item["_path"])
        self.ready = True
        self.notify(state="ready", duration=item["seconds"]*1000)
        if not self.preload:
            self.send(do="play")

    def cancel_save(self):
        pass

    def close(self, completed=False):
        with self.lock:
            self.closed = True
            self.stop()

    def stop(self):
        old, self.process = self.process, None
        if old is not None and old.poll() is None:
            old.terminate()
            try:
                old.wait(timeout=.5)
            except subprocess.TimeoutExpired:
                old.kill()
                old.wait()

    def send(self, do=None, gain=None, pos=0):
        with self.lock:
            if self.closed or not self.item:
                return
            resume = self.process is not None
            if do=="pause":
                self.stop()
                return
            if gain is not None:
                self.gain = gain
            if do=="seek":
                self.position = pos
            if do!="play" and not resume:
                return
            self.stop()
            try:
                path = self.path.resolve(strict=True)
                if not path.is_relative_to(Path(os.environ["MEDIA_ROOT"])) or not path.is_file():
                    raise ValueError()
                self.process = subprocess.Popen(
                    ["ffplay", "-v", "error", "-nodisp", "-autoexit", "-nostats",
                     "-protocol_whitelist", "file", "-ss", str(self.position),
                     "-volume", str(round(100*self.gain)), "-i", str(path)],
                    stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except (OSError,ValueError):
                self.notify(state="error",code="file")
                return
            threading.Thread(target=self.monitor,args=(self.process,self.position),daemon=True).start()

    def monitor(self, proc, offset):
        start = time.monotonic()
        while True:
            time.sleep(.08)
            with self.lock:
                if self.process is not proc or self.closed:
                    return
                if proc.poll() is not None:
                    self.process = None
                    if proc.returncode == 0:
                        self.notify(state="ended")
                    else:
                        self.notify(state="error",code="device")
                    return
                self.position = min(self.item["seconds"],offset+time.monotonic()-start)
                self.played += 1
                self.notify(position=self.position*1000,frames=self.played)
