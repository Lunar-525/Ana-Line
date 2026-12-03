#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
"""Compare RF sample arrays and telemetry; NumPy is optional."""
from array import array
from collections import defaultdict
import argparse
import math
from pathlib import Path
import sys

try:
    import numpy as np
except ImportError:
    np = None

p = argparse.ArgumentParser()
p.add_argument("swift", type=Path)
p.add_argument("rust", type=Path)
p.add_argument("swift_log", type=Path)
p.add_argument("rust_log", type=Path)
p.add_argument("--atol", type=float, default=2e-5)
args = p.parse_args()
assert math.isfinite(args.atol) and args.atol > 0

def files(root):
    return {x.name for x in root.glob("*.f32le")}

def diff(a, b):
    if np is not None:
        aa = np.fromfile(a, dtype="<f4")
        bb = np.fromfile(b, dtype="<f4")
        assert aa.size == bb.size and aa.size
        delta = np.abs(aa.astype(np.float64) - bb)
        assert np.isfinite(delta).all()
        return aa.size, float(delta.max()), float(np.dot(delta,delta)), int(np.count_nonzero(delta > args.atol))
    def read(path):
        value = array("f")
        value.frombytes(path.read_bytes())
        assert value.itemsize == 4
        if sys.byteorder != "little": value.byteswap()
        return value
    aa,bb=read(a),read(b)
    assert len(aa)==len(bb) and aa
    hi=sq=bad=0
    for a,b in zip(aa,bb):
        x=abs(a-b)
        assert math.isfinite(x)
        hi=max(hi,x)
        sq+=x*x
        bad+=x>args.atol
    return (len(aa),hi,sq,bad)

left,right=files(args.swift),files(args.rust)
if left != right or not left:
    p.error(f"fixture sets differ: Swift only {len(left-right)}, Rust only {len(right-left)}")
stages=defaultdict(list)
for name in sorted(left):
    tag,stream,_=name.split(".")
    n,high,sq,bad=diff(args.swift/name,args.rust/name)
    print(f"{name} n={n} max={high:.9g} rmse={math.sqrt(sq/n):.9g} out={bad}")
    stages[stream.removesuffix("-i").removesuffix("-q")].append((n,high,sq,bad,name))
print(f"FILE_COUNT={len(left)} ATOL={args.atol:.9g}")
pass_samples=True
for key, values in sorted(stages.items()):
    n,_,sq,bad,_=zip(*values)
    peak=max(values,key=lambda item:item[1])
    print(f"STAGE={key} files={len(values)} samples={sum(n)} max={peak[1]:.9g} "
          f"rmse={math.sqrt(sum(sq)/sum(n)):.9g} out={sum(bad)} worst={peak[4]}")
    pass_samples &= not sum(bad)

def parse(path):
    d={}
    for line in path.read_text().splitlines():
        tag,*pairs=line.split()
        d[tag]=dict(v.split("=",1) for v in pairs)
    return d
a,b=parse(args.swift_log),parse(args.rust_log)
assert a and a.keys()==b.keys()
metrics={"forward":3e-4,"reflected":3e-5,"carrier":8e-4,"front_db":8e-4}
maxima=dict.fromkeys(metrics,0.0)
ok=True
for tag in a:
    assert a[tag].keys()==b[tag].keys()
    for name,x in a[tag].items():
        y=b[tag][name]
        if name in metrics:
            delta=abs(float(x)-float(y))
            assert math.isfinite(delta)
            maxima[name]=max(maxima[name],delta)
            if delta>metrics[name]:
                print(f"TELEMETRY_MISMATCH {tag} {name} {x} {y}")
                ok=False
        elif x!=y:
            print(f"DISCRETE_MISMATCH {tag} {name} {x} {y}")
            ok=False
for k,v in maxima.items():
    print(f"METRIC={k} max={v:.9g} atol={metrics[k]:.9g}")
print(f"FRAMES={len(a)} DISCRETE_AND_TELEMETRY={'OK' if ok else 'FAIL'}")
sys.exit(0 if pass_samples and ok else 1)
