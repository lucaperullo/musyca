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
