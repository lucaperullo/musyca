"""Private LAN music host for a trusted household. Python 3.11+."""
import argparse
import base64
import functools
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import json
import math
import os
from pathlib import Path
import secrets
import shutil
import signal
import ssl
import subprocess
import tempfile
import threading
import time
from urllib.parse import unquote

import announce
import commands
import cuehub
import doors
import hearts
import playlists
import recordings
from timed_text import parse

ROOT = Path(os.environ.get("HOME_MUSIC_STATE", ".home-music")).resolve()
CONFIG = ROOT/"config.json"
TYPES = {".mp3",".flac",".wav",".aac",".m4a",".ogg",".aiff",".alac"}
NETWORKS = [ipaddress.ip_network(n) for n in ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16")]


def private(address):
    return any(ipaddress.ip_address(address) in n for n in NETWORKS)


def here(config):
    """The address of this home now. Without a fixed one it follows the computer's own."""
    return config["host"] if not config.get("moves") else announce.address() or config["host"]


def certificate():
    return ssl.PEM_cert_to_DER_cert((ROOT/"cert.pem").read_text())


def joining():
    """"open": devices in this network join by themselves, with the home's code if it has one. "code": only with
    the setup code, as in homes made before 1.2."""
    return "open" if json.loads(CONFIG.read_text()).get("join")=="open" else "code"


def setup(args):
    if CONFIG.exists():
        raise SystemExit("A home is already configured. Keep its credentials or choose another state directory.")
    moves=not args.address
    args.address=args.address or announce.address()
    if not args.address:raise SystemExit("Connect this computer to your home network first.")
    if not private(args.address) or not 1024<=args.port<=65535 or not 1<=len(args.name)<=48:
        raise SystemExit("Choose a private LAN IPv4 address, port 1024–65535 and a name up to 48 characters.")
    if not all(shutil.which(exe) for exe in ("openssl","ffplay","ffprobe")):
        raise SystemExit("Install OpenSSL and FFmpeg including ffplay and ffprobe first.")
    media = Path(args.music).resolve()
    if media.is_relative_to(ROOT) or ROOT.is_relative_to(media):
        raise SystemExit("Choose a separate music folder outside the private configuration.")
    media.mkdir(parents=True,exist_ok=True)
    ROOT.mkdir(mode=0o700,parents=True,exist_ok=True)
    subprocess.run(["openssl","req","-x509","-newkey","ec","-pkeyopt","ec_paramgen_curve:prime256v1","-pkeyopt","ec_param_enc:named_curve",
                    "-sha256","-nodes","-days","825","-subj","/CN=Musyca Home",
                    "-addext","subjectAltName=IP:"+args.address,"-keyout",str(ROOT/"key.pem"),
                    "-out",str(ROOT/"cert.pem")],check=True)
    config=dict(host=args.address,port=args.port,music=str(media),name=args.name,
                moves=moves,join="code" if args.closed else "open",
                lyrics=args.web_lyrics,uploads=args.uploads,password=secrets.token_urlsafe(32))
    CONFIG.write_text(json.dumps(config,indent=2))
    print("Configured",args.name,"on",args.address,"port",args.port)
    print("Now start it with: python3 home.py serve")
    if args.closed:return
    print("Musyca on this network then offers to join it.")
    if args.code:doors.manage(doors.Doors(ROOT/"devices.json"),"code")
    else:print("Nobody needs a code. To ask for one: python3 home.py code")


def welcome(config,key):
    """What an app needs to know this home and to be let in."""
    server=dict(name=config["name"],host=here(config),port=config["port"],
                cert=base64.b64encode(certificate()).decode(),localOnly=True)
    return dict(server=server,password=key)


def invitation(config):
    return "home1."+base64.b64encode(json.dumps(welcome(config,config["password"])).encode()).decode()


@functools.lru_cache(maxsize=8000)
def probe(path,size,mtime):
    result=subprocess.run(["ffprobe","-v","error","-protocol_whitelist","file","-select_streams","a:0",
        "-show_entries","stream=codec_name:format=duration:format_tags=artist,title","-of","json",str(path)],
        capture_output=True,timeout=12,check=True)
    data=json.loads(result.stdout)
    duration=float(data["format"]["duration"])
    if not data["streams"] or not math.isfinite(duration) or not 0<duration<=86400:raise ValueError()
    tags={k.lower():v for k,v in data["format"].get("tags",{}).items()}
    with path.open("rb") as f:key=hashlib.file_digest(f,"sha256").hexdigest()
    return dict(key=key,remote=key,title=tags.get("title",path.stem)[:500],
                artist=tags.get("artist","Unknown artist")[:500],seconds=duration,
                ext=path.suffix.lower()[1:],_path=str(path))


class Household:
    def __init__(self,config):
        self.config=config
        self.media=Path(config["music"]).resolve()
        os.environ.update(ROOM_DIR=str(ROOT),MEDIA_ROOT=str(self.media))
        playlists.ROOT=ROOT/"playlists"
        cuehub.MAPS=ROOT/"cues"
        cuehub.SOURCE=ROOT/"requests"
        recordings.INDEX=ROOT/"kept"
        for folder in (playlists.ROOT,cuehub.MAPS,cuehub.SOURCE,recordings.INDEX):
            folder.mkdir(mode=0o700,exist_ok=True)
        from queue_controller import Room
        self.room=Room()
        self.hearts=hearts.Hearts()
        self.doors=doors.Doors(ROOT/"devices.json")
        self.scan_lock=threading.Lock()
        self.scan()
        # Revalidate every saved path against the current media root.
        old=self.room.items
        self.room.items=[self.tracks[t["key"]] for t in old if t["key"] in self.tracks]
        if len(old)!=len(self.room.items):
            self.room.index=0
            self.room.position=0
        threading.Thread(target=self.room.run,daemon=True).start()

    def scan(self):
        with self.scan_lock:
            tracks={}
            for path in self.media.rglob("*"):
                if path.suffix.lower() not in TYPES or path.is_symlink() or not path.is_file():continue
                try:
                    path=path.resolve(strict=True)
                    if not path.is_relative_to(self.media):continue
                    stat=path.stat()
                    song=probe(path,stat.st_size,stat.st_mtime_ns)
                    tracks[song["key"]]=song
                    lrc=path.with_suffix(".lrc")
                    if lrc.is_file() and not lrc.is_symlink() and lrc.stat().st_size<=500000:
                        target=cuehub.MAPS/(song["key"]+".json")
                        if not target.exists() or lrc.stat().st_mtime_ns>target.stat().st_mtime_ns:
                            words=parse(lrc.read_text(encoding="utf-8-sig"),song["seconds"])
                            if words:cuehub.save_source(target,dict(kind="synced",words=words))
                except (KeyError,ValueError,TypeError,OSError,subprocess.SubprocessError):
                    continue
            self.tracks=tracks

    def control(self,req):
        start=time.monotonic()
        with self.room.cv:
            if req.get("action")=="follow":
                self.room.cv.wait_for(lambda:self.room.version!=req.get("sequence")
                    or self.hearts.version!=req.get("heartVersion"),timeout=1.5 if self.room.playing else 6)
                state=self.room.snapshot()
                if self.hearts.version!=req.get("heartVersion"):state.update(self.hearts.snapshot())
            else:
                cmd=commands.resolve(req,lambda:list(self.tracks.values()))
                if any("video" in t for t in cmd.get("tracks",[])):
                    raise ValueError("This host plays files in its music folder.")
                state=self.room.command(cmd)
            state["sampleUs"]=time.monotonic_ns()//1000
        if self.config["lyrics"]:
            cuehub.schedule(state)
        elif state["tracks"]:
            state["cueVersion"]=cuehub.version(state["tracks"][state["currentIndex"]]["key"])
        state["processingMs"]=(time.monotonic()-start)*1000
        return state


class Handler(BaseHTTPRequestHandler):
    def log_message(self,*args):pass

    def reply(self,value,status=200):
        data=json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type","application/json")
        self.send_header("Content-Length",str(len(data)))
        self.send_header("Cache-Control","no-store")
        self.end_headers()
        self.wfile.write(data)

    def upload(self,home,length):
        if not home.config["uploads"]:return self.reply({"error":"Uploads are disabled."},403)
        suffix=Path(unquote(self.headers.get("X-Filename",""))).suffix.lower()
        if suffix not in TYPES or not 0<length<=256*1024**2:raise ValueError()
        if shutil.disk_usage(home.media).free-length<2*1024**3:raise ValueError()
        with tempfile.TemporaryDirectory(dir=home.media) as folder:
            temp=Path(folder)/"upload.partial"
            with temp.open("xb") as f:
                remaining=length
                while remaining:
                    data=self.rfile.read(min(remaining,131072))
                    if not data:raise ValueError()
                    f.write(data)
                    remaining-=len(data)
            stat=temp.stat()
            song=probe(temp,stat.st_size,stat.st_mtime_ns)
            final=home.media/(song["key"]+suffix)
            if not final.exists():temp.replace(final)
        home.scan()
        self.reply({"key":song["key"]})

    def welcomed(self,home):
        try:
            user,_,key=base64.b64decode(self.headers.get("Authorization","")[6:],validate=True).decode().partition(":")
        except ValueError:
            return False
        self.owner=user=="iphone" and hmac.compare_digest(key.encode(),home.config["password"].encode())
        return self.owner or (user=="iphone" and home.doors.knows(key))

    def join(self,home,length):
        if joining()!="open":return self.reply({"error":"This home wants its setup code."},403)
        if not 0<length<=2000:raise ValueError()
        guest=json.loads(self.rfile.read(length))
        try:key=home.doors.join(guest["device"],guest.get("name",""),guest.get("code"))
        except doors.Refused as why:return self.reply({"error":str(why)},429)
        except doors.Asked as why:return self.reply({"error":str(why),"ask":"code"},403)
        print("Joined:",home.doors.devices[home.doors.mark(key)]["name"],flush=True)
        self.reply(welcome(home.config,key))

    def code(self,home,length):
        """Whether new devices are asked for a code, and choosing it. Only for those who have the setup code."""
        if not self.owner:return self.reply({"error":"Only a device that was set up with the setup code can change this."},403)
        if not 0<=length<=2000:raise ValueError()
        wanted=json.loads(self.rfile.read(length)) if length else {}
        if "code" in wanted:
            try:home.doors.choose(wanted["code"])
            except ValueError as why:return self.reply({"error":str(why)},400)
            if joining()!="open" and wanted["code"] is not None:CONFIG.write_text(json.dumps({**json.loads(CONFIG.read_text()),"join":"open"},indent=2))
        self.reply({"set":home.doors.asks()})

    def do_POST(self):
        home=self.server.house
        try:
            n=int(self.headers.get("Content-Length","0"))
            if self.path=="/join":return self.join(home,n)
            if not self.welcomed(home):return self.reply({"error":"Check pairing."},401)
            if self.path=="/upload":return self.upload(home,n)
            if self.path=="/code":return self.code(home,n)
            if not 0<=n<=playlists.MAX_BYTES:raise ValueError()
            obj=json.loads(self.rfile.read(n)) if n else {}
            if not isinstance(obj,dict):raise ValueError()
            key=self.headers.get("X-Song","")
            if self.path=="/songs":
                home.scan()
                return self.reply([{k:v for k,v in t.items() if not k.startswith("_")} for t in home.tracks.values()])
            if self.path=="/jukebox":return self.reply(home.control(obj))
            if self.path=="/playlists":return self.reply(playlists.sync(self.headers.get("X-Listener",""),obj))
            if self.path=="/hearts":
                with home.room.cv:
                    if home.hearts.update(obj):home.room.cv.notify_all()
                    data=home.hearts.snapshot()
                return self.reply(data)
            if self.path=="/download":
                path=Path(home.tracks[key]["_path"]).resolve(strict=True)
                if not path.is_relative_to(home.media):raise ValueError()
                with path.open("rb") as f:
                    self.send_response(200)
                    self.send_header("Content-Length",str(os.fstat(f.fileno()).st_size))
                    self.send_header("Content-Type","application/octet-stream")
                    self.end_headers()
                    shutil.copyfileobj(f,self.wfile)
                return
            if self.path in ("/lyrics","/cues"):
                data=cuehub.data(key)
                return self.reply(data if self.path=="/cues" else (data or {}).get("words"))
            if self.path=="/cover":
                self.send_response(204)
                self.end_headers()
                return
            self.reply({"error":"Unsupported endpoint."},404)
        except (ValueError,KeyError,TypeError,OSError,subprocess.SubprocessError):
            self.reply({"error":"Check the request and music folder."},400)


class Server(ThreadingHTTPServer):
    def verify_request(self,request,address):
        # Only from the home network, and only to this home's own address in it.
        if ipaddress.ip_address(address[0]).is_loopback:return True
        return private(address[0]) and request.getsockname()[0]==here(self.house.config)

    def finish_request(self,request,address):
        request.settimeout(30)
        try:
            with self.tls.wrap_socket(request,server_side=True) as conn:
                self.RequestHandlerClass(conn,address,self)
        except OSError:
            pass


def main():
    os.umask(0o077)
    parser=argparse.ArgumentParser(description=__doc__)
    commands=parser.add_subparsers(dest="action",required=True)
    configure=commands.add_parser("setup")
    configure.add_argument("--address",help="a fixed address of this computer. Without it, the home follows the computer's own")
    configure.add_argument("--port",default=4533,type=int)
    configure.add_argument("--name",default="Musyca Home")
    configure.add_argument("--music",required=True)
    configure.add_argument("--web-lyrics",action="store_true")
    configure.add_argument("--uploads",action="store_true")
    configure.add_argument("--code",action="store_true",help="choose a code that new devices are asked for")
    configure.add_argument("--closed",action="store_true",help="let nobody join without the setup code that pair prints")
    commands.add_parser("pair")
    commands.add_parser("serve")
    commands.add_parser("join",help="let devices in this network join by themselves, or not").add_argument("who",choices=("open","closed"))
    doors.commands(commands)
    args=parser.parse_args()
    if args.action=="setup":return setup(args)
    config=json.loads(CONFIG.read_text())
    if args.action=="pair":
        print(invitation(config))
        return
    if args.action=="join":
        CONFIG.write_text(json.dumps({**config,"join":"open" if args.who=="open" else "code"},indent=2))
        print("Devices in this network can join by themselves." if args.who=="open" else "New devices need the setup code that pair prints.")
        return
    if args.action in ("code","devices","remove"):
        doors.manage(doors.Doors(ROOT/"devices.json"),args.action,getattr(args,"name",None),getattr(args,"off",False))
        if args.action=="code" and joining()!="open":CONFIG.write_text(json.dumps({**config,"join":"open"},indent=2))
        return
    if not private(here(config)):raise SystemExit("Set the private LAN address in config.json.")
    with Server(("" if config.get("moves") else config["host"],config["port"]),Handler) as server:
        server.tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        server.tls.minimum_version=ssl.TLSVersion.TLSv1_2
        server.tls.load_cert_chain(ROOT/"cert.pem",ROOT/"key.pem")
        server.house=Household(config)
        print("Serving",config["name"],here(config),config["port"],flush=True)
        ident=hashlib.sha256(certificate()).hexdigest()[:32]
        sign=announce.Announcement(config["name"],ident,config["port"],lambda:dict(v=1,n=config["name"],id=ident,join=joining()))
        sign.start()
        # Also when the system stops it, so that the apps no longer offer a home that is gone.
        signal.signal(signal.SIGTERM,signal.default_int_handler)
        try:server.serve_forever()
        except KeyboardInterrupt:pass
        finally:
            sign.close()
            room=server.house.room
            with room.cv:
                room.discard("active")
                room.discard("prime")


if __name__=="__main__":main()
