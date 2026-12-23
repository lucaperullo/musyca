"""Small cross-platform companion for a trusted home music server."""
import base64
import getpass
import json
import ssl
import urllib.request
import uuid
from home import private


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


def connect(code):
    if not code.startswith("home1.") or len(code)>8192:
        raise ValueError("Invalid pairing code")
    pair=json.loads(base64.b64decode(code[6:],validate=True))
    server=pair["server"]
    if not private(server["host"]) or not 1024<=server["port"]<=65535:
        raise ValueError("Use a private LAN address")
    pem=ssl.DER_cert_to_PEM_cert(base64.b64decode(server["cert"],validate=True))
    context=ssl.create_default_context(cadata=pem)
    opener=urllib.request.build_opener(urllib.request.ProxyHandler({}),NoRedirect(),
        urllib.request.HTTPSHandler(context=context))
    address="https://%s:%d/"%(server["host"],server["port"])
    token=base64.b64encode(("iphone:"+pair["password"]).encode()).decode()

    def api(path,**values):
        req=urllib.request.Request(address+path,json.dumps(values).encode(),
                                   {"Authorization":"Basic "+token,"Content-Type":"application/json"})
        with opener.open(req,timeout=12) as result:
            return json.load(result)
    return api


def main():
    api=connect(getpass.getpass("Paste your private setup code (hidden) ").strip())
    songs=api("songs")
    print("Commands include list, play N, add N, heart N, pause, resume, next, previous, volume 0-100 and quit.")
    while True:
        state=api("jukebox",action="status")
        if state["tracks"]:
            song=state["tracks"][state["currentIndex"]]
            print("Playing" if state["playing"] else "Paused",song["title"],round(state["position"]), "seconds")
        try:parts=input("Music > ").lower().split()
        except EOFError:return
        if not parts:continue
        command=parts[0]
        if command=="quit":return
        if command=="list":
            songs=api("songs")
            for n,song in enumerate(songs,1):print(n,song["artist"],"·",song["title"])
        elif command in ("pause","resume","next","previous") and state["tracks"]:
            api("jukebox",action={"pause":"stop","resume":"start"}.get(command,command))
        elif len(parts)==2 and parts[1].isdigit():
            number=int(parts[1])
            if command=="volume" and number<=100:api("jukebox",action="setGain",gain=number/100)
            elif 1<=number<=len(songs):
                track=songs[number-1]
                if command=="heart":api("hearts",changes=[dict(id=str(uuid.uuid4()),song=track,liked=True)])
                elif command in ("play","add"):api("jukebox",action="now" if command=="play" else "add",tracks=[track])
        else:print("Type list to see song numbers.")


if __name__=="__main__":main()
