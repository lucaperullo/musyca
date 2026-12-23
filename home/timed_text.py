"""Shared LRC reader for instant offline timing and subsequent vocal alignment."""
import re
import math

TAG=re.compile(r"\[(\d+):(\d+(?:\.\d+)?)\]")


def parse(text,duration):
    rows={}
    offset=re.search(r"\[offset:([+-]?\d+)\]",text,re.I)
    delay=int(offset.group(1))/1000 if offset else 0
    for raw in text.splitlines():
        content=re.sub(r"<\d+:\d+(?:\.\d+)?>","",TAG.sub("",raw)).strip()
        for m in TAG.finditer(raw):
            t=max(0,int(m[1])*60+float(m[2])-delay)
            if t<duration:rows[t]=content
    times=sorted(rows)
    words=[]
    for line,t in enumerate(times):
        fields=rows[t].split()
        if not fields:continue
        end=times[line+1] if line+1<len(times) else duration
        if end<=t:continue
        weights=[math.sqrt(max(1,sum(c.isalnum() for c in f))) for f in fields]
        span=min(end-t, max(1.35,sum(weights)*.78),9.)
        for part,weight in zip(fields,weights):
            until=t+weight*span/sum(weights)
            words.append(dict(start=round(t,3),end=round(until,3),text=part,lineNumber=line,matched=False))
            t=until
    return words


