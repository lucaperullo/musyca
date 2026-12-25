"""Writes sing.bin, the two small networks that tell the singer from the music, from Spleeter's published
2-stem model (Deezer, MIT licence; the ONNX edition of k2-fsa). Weights in 8 bits, laid out as sing_net.c reads
them. No code from the source files runs.
python -I -B pack.py <folder with vocals.fp16.onnx and accompaniment.fp16.onnx> <out>"""
import sys, struct
import numpy as np

# ---- Just enough of ONNX to read a file: nodes and weights
def var(b,i):
    r=s=0
    while True:
        c=b[i]; i+=1; r|=(c&127)<<s; s+=7
        if c<128: return r,i
def fields(b):
    i=0
    while i<len(b):
        t,i=var(b,i); f,w=t>>3,t&7
        if w==0: v,i=var(b,i)
        elif w==1: v=b[i:i+8]; i+=8
        elif w==2: n,i=var(b,i); v=b[i:i+n]; i+=n
        elif w==5: v=b[i:i+4]; i+=4
        else: raise ValueError(w)
        yield f,w,v
def ints(w,v):
    if w==0: return [v]
    o=[];i=0
    while i<len(v): x,i=var(v,i); o.append(x)
    return o
def tensor(b):
    dims=[];t=0;raw=b'';name='';i32=[];i64=[];fl=[]
    for f,w,v in fields(b):
        if f==1: dims+=ints(w,v)
        elif f==2: t=v
        elif f==8: name=v.decode()
        elif f==9: raw=v
        elif f==5: i32+=ints(w,v)
        elif f==7: i64+=ints(w,v)
        elif f==4: fl+=list(np.frombuffer(v,'<f4')) if w==2 else [struct.unpack('<f',v)[0]]
    ty={1:'<f4',10:'<f2',7:'<i8',6:'<i4',9:'?',2:'u1',3:'i1'}[t]
    a=np.frombuffer(raw,ty) if raw else np.array(fl or i64 or i32, dtype='<u2' if t==10 else ty)
    if t==10 and not raw: a=a.view('<f2')
    return name,a.reshape(dims)
def attr(b):
    n='';o=None;L=[];F=[]
    for f,w,v in fields(b):
        if f==1:n=v.decode()
        elif f==3:o=v if w==0 else o
        elif f==2:o=struct.unpack('<f',v)[0]
        elif f==4:o=v.decode(errors='replace')
        elif f==5:o=tensor(v)[1]
        elif f==8:L+=ints(w,v)
        elif f==7:F+=[v]
    return n,(L or o)
def load(p):
    b=open(p,'rb').read(); g=next(v for f,w,v in fields(b) if f==7); W={};N=[];I=[];O=[]
    for f,w,v in fields(g):
        if f==5: n,a=tensor(v); W[n]=a
        elif f==1:
            d=dict(i=[],o=[],a={})
            for f2,w2,v2 in fields(v):
                if f2==1:d['i'].append(v2.decode())
                elif f2==2:d['o'].append(v2.decode())
                elif f2==4:d['op']=v2.decode()
                elif f2==5:k,x=attr(v2);d['a'][k]=x
            N.append(d)
        elif f in(11,12):
            nm=next(v2 for f2,w2,v2 in fields(v) if f2==1).decode(); (I if f==11 else O).append(nm)
    return N,W,I,O

# ---- The weights as the engine reads them
P = 16
def panels(W):  # [k, out] -> [panel][k][16]
    k, o = W.shape; n = (o + P - 1) // P; Z = np.zeros((k, n * P), 'f4'); Z[:, :o] = W
    return Z.reshape(k, n, P).transpose(1, 0, 2)
out = open(sys.argv[2], 'wb'); out.write(b'SING' + struct.pack('<II', 1, 2))
def store(W, bias, a, b):  # W list of [k,out]: one scale per output channel over all of them
    o = W[0].shape[1]; s = np.maximum.reduce([np.abs(w).max(0) for w in W]) / 127; s[s == 0] = 1
    n = (o + P - 1) // P * P; pad = lambda v: np.pad(np.asarray(v, 'f4'), (0, n - o)).tobytes()
    out.write(pad(s) + pad(bias) + pad(a) + pad(b))
    for w in W: out.write(np.clip(np.round(panels(w) / np.pad(s, (0, n - o), constant_values=1).reshape(-1, P)[:, None, :]), -127, 127).astype('i1').tobytes())
for name in ('vocals', 'accompaniment'):
    N, W, _, _ = load(f'{sys.argv[1]}/{name}.fp16.onnx'); same = {d['o'][0]: d['i'][0] for d in N if d['op'] == 'Identity'}
    g = lambda n: W[same.get(n, n)].astype('f4'); L = [(d['op'], [g(x) for x in d['i'][1:]]) for d in N if d['op'] in ('Conv', 'ConvTranspose', 'BatchNormalization')]
    it = iter(L)
    def norm():
        _, (sc, off, mean, var) = next(it); a = sc / np.sqrt(var + 1e-3); return a, off - mean * a
    for k in range(6):
        _, (w, bias) = next(it); o, i = w.shape[:2]; a, b = norm() if k < 5 else (np.ones(o), np.zeros(o))
        store([w.transpose(2, 3, 1, 0).reshape(25 * i, o)], bias, a, b)
    for k in range(6):
        _, (w, bias) = next(it); i, o = w.shape[:2]; a, b = norm(); parts = []
        for py in (0, 1):
            for px in (0, 1):  # what one output pixel hears, by whether its row and column are even
                ky = list(range(py, 5, 2))[::-1]; kx = list(range(px, 5, 2))[::-1]
                parts.append(w[:, :, ky][:, :, :, kx].transpose(2, 3, 0, 1).reshape(len(ky) * len(kx) * i, o))
        store(parts, bias, a, b)
    _, (w, bias) = next(it); out.write(w.astype('f4').tobytes() + bias.astype('f4').tobytes())
out.close()
