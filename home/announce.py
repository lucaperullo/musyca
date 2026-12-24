"""Tells the devices in the same network that this home is there (multicast DNS service discovery)."""
import socket
import struct
import threading
import time

GROUP,PORT = "224.0.0.251",5353
KIND = "_musyca._tcp.local"
ALL = "_services._dns-sd._udp.local"
PTR,TXT,A,SRV,ANY = 12,16,1,33,255


def address():
    """This computer's address in the network it uses. Nothing is sent."""
    with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1",9))
            return s.getsockname()[0]
        except OSError:
            return None


def labels(name):
    return b"".join(bytes([len(p)])+p for p in name)+b"\0"


def dotted(text):
    return [p.encode() for p in text.split(".")]


def questions(data):
    """The names asked for. A question may point back at an earlier one."""
    count=struct.unpack_from(">H",data,4)[0]
    if data[2]&0x80 or count>32:return []
    at,found=12,[]
    for _ in range(count):
        name,back,jumps=[],0,0
        while True:
            size=data[at]
            if size>=192:
                back=back or at+2
                at=(size&63)<<8|data[at+1]
                jumps+=1
                if jumps>20:raise ValueError()
                continue
            at+=1
            if not size:break
            name.append(data[at:at+size])
            at+=size
        at=back or at
        kind,_=struct.unpack_from(">HH",data,at)
        at+=4
        found.append((b".".join(name).lower(),kind))
    return found


class Announcement(threading.Thread):
    def __init__(self,name,ident,port,facts):
        super().__init__(daemon=True)
        # A name may be 63 bytes long, and two homes may share one.
        short=name.encode()[:56].decode(errors="ignore")
        self.me=[f"{short} {ident[:4]}".encode()]+dotted(KIND)
        self.host=dotted(f"musyca-{ident[:12]}.local")
        self.port=port
        self.facts=facts
        self.place=None
        self.ended=threading.Event()

    def record(self,name,kind,data,ttl,own=True):
        return labels(name)+struct.pack(">HHIH",kind,0x8001 if own else 1,ttl,len(data))+data

    def answer(self,place,ttl=120,ident=0):
        text=b"".join(bytes([len(p)])+p for p in (f"{k}={v}".encode()[:255] for k,v in self.facts().items()))
        found=[self.record(dotted(KIND),PTR,labels(self.me),ttl,own=False),
               self.record(self.me,SRV,struct.pack(">HHH",0,0,self.port)+labels(self.host),ttl),
               self.record(self.me,TXT,text,ttl),
               self.record(self.host,A,socket.inet_aton(place),ttl)]
        return struct.pack(">HHHHHH",ident,0x8400,0,len(found),0,0)+b"".join(found)

    def open(self,place):
        s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM)
        s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
        if hasattr(socket,"SO_REUSEPORT"):s.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEPORT,1)
        s.bind(("",PORT))
        s.setsockopt(socket.IPPROTO_IP,socket.IP_ADD_MEMBERSHIP,socket.inet_aton(GROUP)+socket.inet_aton(place))
        s.setsockopt(socket.IPPROTO_IP,socket.IP_MULTICAST_IF,socket.inet_aton(place))
        s.setsockopt(socket.IPPROTO_IP,socket.IP_MULTICAST_TTL,255)
        s.settimeout(1)
        return s

    def asked(self,data):
        mine={KIND.encode():(PTR,ANY),b".".join(self.me).lower():(SRV,TXT,ANY),b".".join(self.host).lower():(A,ANY)}
        return any(kind in mine.get(name,()) for name,kind in questions(data))

    def run(self):
        s=None
        while not self.ended.is_set():
            try:
                place=address()
                if place!=self.place or s is None:
                    if s:s.close()
                    s,self.place=None,place
                    if not place:
                        self.ended.wait(3)
                        continue
                    s=self.open(place)
                    for _ in range(2):
                        s.sendto(self.answer(place),(GROUP,PORT))
                        self.ended.wait(1)
                try:data,sender=s.recvfrom(9000)
                except TimeoutError:continue
                try:
                    if not self.asked(data):continue
                except (IndexError,ValueError,struct.error):continue
                if sender[1]==PORT:s.sendto(self.answer(place),(GROUP,PORT))
                else:s.sendto(self.answer(place,10,struct.unpack_from(">H",data)[0]),sender)
            except OSError:
                # The network went away, or another program keeps the port to itself.
                if s:s.close()
                s=None
                self.ended.wait(5)
        if s:
            try:s.sendto(self.answer(self.place,0),(GROUP,PORT))
            except OSError:pass
            s.close()

    def close(self):
        self.ended.set()
        self.join(4)
