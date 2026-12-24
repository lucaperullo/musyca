"""Who may use this home: the keys of the devices that joined by themselves, and the code a home can ask for.

Only fingerprints of both are kept."""
import hashlib
import hmac
import json
from pathlib import Path
import re
import secrets
import threading
import time
import unicodedata

LIMIT = 64
TRIES = 5


class Refused(Exception):
    pass


class Asked(Exception):
    """The home wants its code first."""


def spelled(code):
    """Spaces and capitals don't matter, as phones add them by themselves."""
    return "".join(unicodedata.normalize("NFKC",str(code)).split()).casefold()


class Doors:
    def __init__(self,path):
        self.path=Path(path)
        self.lock=threading.Lock()
        self.recent=[]
        self.stamp=None
        self.devices={}
        self.code=self.path.with_name("code.json")
        self.guessing=threading.Lock()
        self.chosen=None
        self.wrong=0
        self.closed=0
        self.read()

    def asks(self):
        return self.code.exists()

    def choose(self,code):
        """Sets the code for new devices, or none. Those that joined before stay."""
        if code is None:return self.code.unlink(missing_ok=True)
        code=spelled(code)
        if not 4<=len(code)<=32:raise ValueError("Choose a code of 4 to 32 letters or digits.")
        salt=secrets.token_hex(16)
        self.write(self.code,dict(salt=salt,hash=self.stretch(code,salt)))

    @staticmethod
    def stretch(code,salt):
        return hashlib.pbkdf2_hmac("sha256",code.encode(),bytes.fromhex(salt),200_000).hex()

    def check(self,code):
        """One guess at a time. After every five wrong ones the home listens to none for a while, twice as long each time."""
        with self.guessing:
            try:chosen,kept=self.code.stat().st_mtime_ns,json.loads(self.code.read_text())
            except FileNotFoundError:return
            if chosen!=self.chosen:self.chosen,self.wrong,self.closed=chosen,0,0
            if not isinstance(code,str) or not spelled(code):raise Asked("This home asks for its code.")
            left=self.closed-time.monotonic()
            if left>0:raise Refused("Too many wrong codes. Try again in %d min."%(left//60+1))
            if not hmac.compare_digest(self.stretch(spelled(code)[:64],kept["salt"]),kept["hash"]):
                self.wrong+=1
                if self.wrong%TRIES==0:self.closed=time.monotonic()+min(3600,60*2**(self.wrong//TRIES-1))
                raise Asked("That isn’t the code.")
            self.wrong=0

    def read(self):
        """Again whenever the file has changed, as when a device was removed from the terminal."""
        try:
            stamp=self.path.stat().st_mtime_ns
            if stamp!=self.stamp:
                self.devices=json.loads(self.path.read_text())
                self.stamp=stamp
        except FileNotFoundError:
            self.devices={}
            self.stamp=None

    @staticmethod
    def write(path,data):
        part=path.with_suffix(".part")
        part.touch(mode=0o600)
        part.write_text(json.dumps(data,indent=1))
        part.replace(path)

    def save(self):
        self.write(self.path,self.devices)
        self.stamp=self.path.stat().st_mtime_ns

    def join(self,device,name,code=None):
        if not isinstance(device,str) or not re.fullmatch("[0-9a-f]{16,64}",device):raise ValueError("Unknown device.")
        name=re.sub(r"[\x00-\x1f\x7f]","",str(name)).strip()[:48] or "A device"
        self.check(code)
        with self.lock:
            now=time.monotonic()
            self.recent=[t for t in self.recent if now-t<60]
            if len(self.recent)>=12:raise Refused("Too many devices at once. Try again in a minute.")
            self.recent.append(now)
            self.read()
            kept={k:v for k,v in self.devices.items() if v["device"]!=device}
            if len(kept)>=LIMIT:raise Refused("This home has no room for another device.")
            key=secrets.token_urlsafe(32)
            self.devices={**kept,self.mark(key):dict(device=device,name=name,since=int(time.time()))}
            self.save()
            return key

    @staticmethod
    def mark(key):
        return hashlib.sha256(key.encode()).hexdigest()

    def knows(self,key):
        with self.lock:
            self.read()
            return self.mark(key) in self.devices

    def remove(self,name):
        with self.lock:
            self.read()
            gone=[k for k,v in self.devices.items() if v["name"].lower()==name.lower()]
            for k in gone:del self.devices[k]
            if gone:self.save()
            return len(gone)


def manage(book,action,name=None,off=False):
    """What the owner does in the terminal."""
    if action=="code":
        if off:
            book.choose(None)
            return print("Everyone in this network can join with a tap.")
        try:book.choose(input("New code for this home (4 to 32 letters or digits): "))
        except ValueError as why:raise SystemExit(str(why))
        except (EOFError,KeyboardInterrupt):raise SystemExit("\nNothing changed.")
        print("New devices are asked for this code once. Devices that joined before stay connected.")
    elif action=="remove":
        count=book.remove(name)
        print("Removed." if count else "No device has that name.")
        if count:print("It can join again with the code, until you choose another." if book.asks() else "It can join again with a tap, until you choose a code.")
    else:
        for one in sorted(book.devices.values(),key=lambda d:d["since"]):
            print(time.strftime("%Y-%m-%d",time.localtime(one["since"])),one["name"])


def commands(parser):
    code=parser.add_parser("code",help="choose the code that new devices are asked for")
    code.add_argument("--off",action="store_true",help="ask for none")
    parser.add_parser("devices",help="the devices that joined by themselves")
    parser.add_parser("remove",help="let a device in no longer").add_argument("name")
