"""Bake the measured iOS lens basis from the owner's local Simple Liquid Glass Pro checkout.

The output is a linear data texture, sampled in point coordinates by Android RuntimeShader.
It contains two displacement fields and the top, bottom and end transfer curves.
"""
from pathlib import Path
import numpy as np
import re
import sys

source = Path(sys.argv[1]) / 'src/ios/shader'
maps = (source/'lensFieldData.ts').read_text()
rim = (source/'clearLensKnots.ts').read_text()
width, height = 201, 751


def vector(string):
    return np.fromstring(string,sep=',')


def ramps(section, points):
    groups = re.findall(r'clamp\(\([du] - vec4\(([^)]+)\)\) \* vec4\(([^)]+)\)',section)
    return np.concatenate([np.clip((points[:,None]-vector(origin))*vector(scale),0.,1.)
                           for origin,scale in groups],axis=1)


def field(name, coords, depths):
    positional = ramps(maps.split('vec2 lensMap(vec2')[1],coords)
    section = maps.split('vec2 lensMap'+name+'(')[1].split('return vec2(x, y);')[0]
    distance = ramps(section,depths)
    domain = np.column_stack((np.ones(len(depths)),distance,np.zeros((len(depths),3))))[:,:16]
    out=[]
    for axis in ['x','y']:
        coefficients=[]
        for row in section.split(axis+' += dot(')[1:]:
            block = row.split(');')[0]
            base = vector(re.search(r'vec4\(([^)]+)\)',block)[1])
            matrices = re.findall(r'mat4\(([^)]+)\)',block)
            assert len(matrices)==3
            # vec4 * mat4 selects a column for each output component in GLSL.
            matrix = np.concatenate([vector(m).reshape(4,4) for m in matrices], axis=1)
            coefficients.append(base+np.einsum('ij,kj->ik',positional,matrix))
        assert len(coefficients)==4
        out.append(np.einsum('ij,kj->ik',domain,np.concatenate(coefficients,axis=1)))
    return np.stack(out,axis=-1)


def curve(name):
    section=rim.split('vec4 lensKnotsDark'+name+'(')[1].split('}')[0]
    t=ramps(section,np.linspace(0,20,width))
    base=vector(re.search(r'return vec4\(([^)]+)\)',section)[1])
    matrix=np.concatenate([vector(m).reshape(4,4) for m in re.findall(r'mat4\(([^)]+)\)',section)])
    return base+np.einsum('ij,jk->ik',t,matrix)


u=np.linspace(0,2,width)
d=np.linspace(0,37.5,height)
data=np.zeros((height+3,width,4))
for i,kind in enumerate(('Tab','Slider')):
    f=field(kind,u,d)
    assert np.isfinite(f).all() and np.abs(f).max()<40
    print(kind,'max displacement in points',np.abs(f).max(axis=(0,1)))
    data[:height,:,i*2:i*2+2]=f
for i,edge in enumerate(('Top','Bottom','End')):
    data[height+i]=curve(edge)
# Verify a grid of intermediate positions against the unbaked GLSL coefficients.
for i,kind in enumerate(('Tab','Slider')):
    exact=field(kind,u[:-1:4]+.005,d[:-1:7]+.025)
    baked=data[:height,:,i*2:i*2+2].astype(np.float16).astype(float)
    sample=((baked[1:,1:]+baked[:-1,1:]+baked[1:,:-1]+baked[:-1,:-1])*.25)[::7,::4]
    delta=np.abs(exact-sample)
    print(kind,'max interpolation error',delta.max())
    assert delta.max()<.03

# The iOS tab lens exposes the unblurred scene in four staggered bands per channel.
# Bake those weights into the same floating-point lookup, instead of doing 12
# four-term corner tests on every pixel of a moving lens.
profile=(source/'clearLens.ts').read_text()
calls=re.findall(r'iosStripW\(q, rim, (.*?)\)\)',profile)
assert len(calls)==3
x=np.linspace(-50,50,width)
y=np.linspace(-39,-23,81)[:,None]
rim_y=-37.25*np.maximum(1-(np.maximum(abs(x)-18.87,0)/39.48)**2.1,.0001)**(1/2.1)
def sat(a):
    return np.clip(a,0.,1.)
def transmission(args):
    groups=re.findall(r'vec[24]\(([^)]+)\)',args+')')
    head,left,right,at,fold=map(vector,groups)
    length,radius,drop,gap=np.where((x<0)[None,:],left[:,None],right[:,None])
    offset=np.where(x<0,at[0],at[1])
    corner=radius*(1-np.sqrt(1-sat((y-head[1]+radius)/radius)**2))
    cut=0
    above=0
    for j in range(4):
        distance=abs(x)-(j-1.5)*gap
        upper=rim_y+head[0]+drop*(np.maximum(distance-offset,0)/12)**2
        cap=sat(2*(length-corner-distance)+.5)
        cut+=cap*sat(2*(y-upper)+.5)*sat(2*(head[1]-y)+.5)
        above+=cap*sat(2*(np.minimum(upper,head[1])-y)+.5)
    line=head[2]*np.exp(-((y-rim_y-fold[0])/fold[1])**2)
    lift=line+(1-line)*sat((abs(x)-head[3])/14)
    return sat(1-.25*(cut+above*(1-lift)))
strip=np.ones((len(y),width,4))
for i,call in enumerate(calls):
    strip[:,:,i]=transmission(call)
assert np.isfinite(strip).all()
np.concatenate((data,strip)).astype('<f2').tofile(Path(__file__).resolve().parents[1]/'assets/lens.f16')
