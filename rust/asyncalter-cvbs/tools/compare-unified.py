#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
from argparse import ArgumentParser
from array import array
from collections import defaultdict
import math
from pathlib import Path
import sys
try:
    import numpy as np
except ImportError:
    np=None
p=ArgumentParser(description="Compare unified-channel samples and telemetry")
for key in ("swift","rust","swift_log","rust_log"):
    p.add_argument(key,type=Path)
p.add_argument("--atol", type=float, default=5e-5)
a=p.parse_args()
assert 0 < a.atol < math.inf
left={x.name for x in a.swift.glob("*.f32le")}
right={x.name for x in a.rust.glob("*.f32le")}
assert left and left==right
def delta(p,q):
    if np is not None:
        x,y=(np.fromfile(k,dtype='<f4') for k in (p,q))
        assert x.size and x.shape==y.shape
        dx=np.abs(x.astype(np.float64)-y)
        assert np.isfinite(dx).all()
        return x.size,float(dx.max()),float(np.dot(dx,dx)),int((dx>a.atol).sum())
    def read(p):
        v=array('f');v.frombytes(p.read_bytes())
        if sys.byteorder!="little":v.byteswap()
        return v
    x,y=read(p),read(q)
    assert x and len(x)==len(y)
    max_abs=energy=over=0
    for u,v in zip(x,y):
        d=abs(u-v);assert math.isfinite(d)
        max_abs=max(max_abs,d);energy+=d*d;over+=d>a.atol
    return len(x),max_abs,energy,over
groups=defaultdict(list)
failed=False
for f in sorted(left):
    count,err,sq,over=delta(a.swift/f,a.rust/f)
    scenario=f.split("-")[1]
    channel=f.split(".")[1]
    groups[scenario,channel].append((count,err,sq,over,f))
    print(f"file={f} n={count} max={err:.9g} rmse={math.sqrt(sq/count):.9g} over={over}")
    failed|=over!=0
print(f"FILES={len(left)} ATOL={a.atol:.9g}")
for (scene,channel),v in sorted(groups.items()):
    n,err,sq,over,_=zip(*v)
    print(f"SCENE={scene} CHANNEL={channel} files={len(v)} max={max(err):.9g} rmse={math.sqrt(sum(sq)/sum(n)):.9g} over={sum(over)}")
def metadata(f):
    rows={}
    for line in f.read_text().splitlines():
        tag,*fields=line.split()
        rows[tag]=dict(x.split("=",1) for x in fields)
    return rows
x,y=metadata(a.swift_log),metadata(a.rust_log)
assert x and x.keys()==y.keys()
eps=dict(agc=0.002,target=0.002,confidence=0.00001,error_hz=0.05,sound_db=0.002,front_db=0.002)
dt=dict.fromkeys(eps,0.)
mismatches=0
for tag,r in x.items():
    assert r.keys()==y[tag].keys()
    for key,a0 in r.items():
        a1=y[tag][key]
        if key in eps:
            d=abs(float(a0)-float(a1));assert math.isfinite(d)
            dt[key]=max(dt[key],d)
            equal=d<=eps[key]
        else:equal=a0==a1
        if not equal:
            print(f"MISMATCH frame={tag} field={key} swift={a0} rust={a1}")
            mismatches+=1
for key,max_delta in dt.items():
    print(f"METRIC={key} max={max_delta:.9g} atol={eps[key]:.9g}")
print(f"FRAMES={len(x)} TELEMETRY_MISMATCHES={mismatches}")
sys.exit(1 if failed or mismatches else 0)
