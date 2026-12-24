"""Loopback-only integration test with temporary audio and an isolated key."""
import base64
import ipaddress
import json
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.request as web
import urllib.error
import wave
import uuid

import home


class LocalHostTest(unittest.TestCase):
    def test_household(self):
        with tempfile.TemporaryDirectory() as root:
            home.ROOT=Path(root)/"state"
            home.CONFIG=home.ROOT/"config.json"
            os.environ["HOME_MUSIC_STATE"]=str(home.ROOT)
            os.environ["SDL_AUDIODRIVER"]="dummy"
            media=Path(root)/"songs"
            subprocess.run([sys.executable,"-B",home.__file__,"setup","--music",str(media),
                            "--address","10.0.0.23","--uploads","--name","Test Room"],check=True)
            data=subprocess.check_output([sys.executable,"-B",home.__file__,"pair"]).strip()
            self.assertTrue(data.startswith(b'home1.'))
            invite=json.loads(base64.b64decode(data[6:]))
            self.assertEqual(invite["server"]["name"],"Test Room")
            token=base64.b64encode(("iphone:"+invite["password"]).encode()).decode()
            config=json.loads(home.CONFIG.read_text())
            self.assertTrue(home.private(config["host"]))
            self.assertFalse(home.private("8.8.8.8"))
            with wave.open(str(media/"Example.wav"),"wb") as w:
                w.setparams((1,2,16000,0,"NONE",""))
                w.writeframes(bytes(16000*2*10))
            (media/"Example.lrc").write_text("[00:01.00]test one\n[00:04.00]test two")
            with home.Server(("127.0.0.1",0),home.Handler) as http:
                http.tls=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
                http.tls.load_cert_chain(home.ROOT/"cert.pem",home.ROOT/"key.pem")
                http.house=home.Household(config)
                threading.Thread(target=http.serve_forever,daemon=True).start()
                client=ssl.create_default_context(cafile=str(home.ROOT/"cert.pem"))
                # The isolated server uses loopback while the generated LAN
                # certificate names the configured address. Verify its exact DER.
                client.check_hostname=False
                def call(endpoint,body=None,auth=token,headers=None):
                    raw=body if isinstance(body,bytes) else json.dumps(body or {}).encode()
                    req=web.Request("https://127.0.0.1:%d/"%http.server_port+endpoint,raw,
                        {"Authorization":"Basic "+auth,**(headers or {})})
                    with web.urlopen(req,context=client,timeout=8) as reply:
                        self.assertEqual(reply.fp.raw._sock.getpeercert(binary_form=True),
                                         base64.b64decode(invite["server"]["cert"]))
                        return reply.read() if endpoint=="download" else json.load(reply)
                try:
                    with self.assertRaises(urllib.error.HTTPError) as failure:
                        call("songs",auth="invalid")
                    self.assertEqual(failure.exception.code,401)
                    # A tap is enough here: the device gets a key of its own, and loses it when it is removed.
                    guest=call("join",dict(device="ab"*16,name="Test phone"),auth="")
                    self.assertEqual(guest["server"]["cert"],invite["server"]["cert"])
                    self.assertNotEqual(guest["password"],invite["password"])
                    mine=base64.b64encode(("iphone:"+guest["password"]).encode()).decode()
                    self.assertTrue(call("songs",auth=mine))
                    self.assertNotIn(guest["password"],(home.ROOT/"devices.json").read_text())
                    again=call("join",dict(device="ab"*16,name="Test phone"),auth="")
                    fresh=base64.b64encode(("iphone:"+again["password"]).encode()).decode()
                    for old,code in ((mine,401),(fresh,None)):
                        if code is None:self.assertTrue(call("songs",auth=old));continue
                        with self.assertRaises(urllib.error.HTTPError) as failure:call("songs",auth=old)
                        self.assertEqual(failure.exception.code,code)
                    self.assertIn(b"Test phone",subprocess.check_output([sys.executable,"-B",home.__file__,"devices"]))
                    subprocess.run([sys.executable,"-B",home.__file__,"remove","test phone"],check=True)
                    with self.assertRaises(urllib.error.HTTPError) as failure:call("songs",auth=fresh)
                    self.assertEqual(failure.exception.code,401)
                    # With a code, a new device has to know it. Without, or once it is off, a tap is enough.
                    terminal=lambda *words,typed=None:subprocess.run([sys.executable,"-B",home.__file__,*words],input=typed,text=True,capture_output=True)
                    self.assertTrue(terminal("code",typed="ab1").returncode)
                    self.assertEqual(terminal("code",typed="Kitchen 42").returncode,0)
                    self.assertNotIn("itchen",(home.ROOT/"code.json").read_text())
                    self.assertEqual((home.ROOT/"code.json").stat().st_mode&0o777,0o600)
                    def knock(code=None):
                        try:return bool(call("join",dict(device="ef"*16,name="Guest",**({} if code is None else {"code":code})),auth="")["password"])
                        except urllib.error.HTTPError as no:return no.code,json.load(no).get("ask")
                    self.assertEqual(knock(),(403,"code"))
                    self.assertEqual(knock("kitchen43"),(403,"code"))
                    self.assertTrue(knock("kitchen42") is True)
                    self.assertEqual([knock("wrong") for _ in range(5)],[(403,"code")]*5)
                    self.assertEqual(knock("Kitchen 42"),(429,None))
                    self.assertTrue(call("songs"))
                    terminal("code",typed="another one")
                    self.assertTrue(knock("Another One") is True)
                    terminal("code","--off")
                    self.assertTrue(knock() is True)
                    # The same from an app that was set up with the setup code, but not from one that joined
                    guest=base64.b64encode(("iphone:"+call("join",dict(device="ef"*16,name="Guest"),auth="")["password"]).encode()).decode()
                    self.assertEqual(call("code"),{"set":False})
                    self.assertEqual(call("code",dict(code="Garden 7")),{"set":True})
                    self.assertEqual(knock(),(403,"code"))
                    for body,auth,number in ((dict(code="mine"),guest,403),(dict(code="abc"),None,400)):
                        with self.assertRaises(urllib.error.HTTPError) as failure:call("code",body,**({"auth":auth} if auth else {}))
                        self.assertEqual(failure.exception.code,number)
                    self.assertEqual(call("code",dict(code=None)),{"set":False})
                    subprocess.run([sys.executable,"-B",home.__file__,"join","closed"],check=True)
                    for request,code in ((lambda:call("songs",auth=fresh),401),(lambda:call("join",dict(device="ab"*16),auth=""),403)):
                        with self.assertRaises(urllib.error.HTTPError) as failure:request()
                        self.assertEqual(failure.exception.code,code)
                    song=call("songs")[0]
                    self.assertNotIn("_path",song)
                    self.assertEqual(song["seconds"],10)
                    headers={"X-Song":song["key"]}
                    self.assertEqual(len(call("cues",headers=headers)["words"]),4)
                    audio=call("download",headers=headers)
                    self.assertEqual(audio,(media/"Example.wav").read_bytes())
                    self.assertEqual(call("upload",audio,headers={"X-Filename":"track.wav"})["key"],song["key"])
                    result=call("jukebox",dict(action="set",tracks=[song]))
                    time_limit=time.monotonic()+6
                    while result["loading"] and time.monotonic()<time_limit:
                        result=call("jukebox",dict(action="follow",sequence=result["sequence"],playing=True,heartVersion=0))
                    self.assertTrue(result["playing"] and not result["loading"])
                    self.assertTrue(result["cueVersion"]>0)
                    # Longer than the controller waits for progress: the song must run on untouched.
                    time.sleep(3.5)
                    result=call("jukebox",dict(action="status"))
                    self.assertTrue(result["playing"] and result["position"]>3)
                    self.assertEqual(http.house.room.reopens,0)
                    self.assertFalse(call("jukebox",dict(action="stop"))["playing"])
                    call("hearts",dict(changes=[dict(id=str(uuid.uuid4()),song=song,liked=True)]))
                    remote=call("jukebox",dict(action="follow",sequence=-1,heartVersion=-1))
                    self.assertEqual(remote["hearts"][0]["key"],song["key"])
                    call("jukebox",dict(action="clear",revision=result["revision"]))
                finally:
                    http.shutdown()
                    with http.house.room.cv:
                        http.house.room.discard("active")
                        http.house.room.discard("prime")


if __name__=="__main__":unittest.main()
