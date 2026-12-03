#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
import argparse
from array import array
import math
from pathlib import Path
import sys

p = argparse.ArgumentParser(description="Compare Swift and Rust f32le fixtures")
p.add_argument("reference", type=Path)
p.add_argument("candidate", type=Path)
p.add_argument("--atol", type=float, default=1e-5)
a = p.parse_args()
if a.atol < 0 or not math.isfinite(a.atol):
    p.error("atol must be non-negative and finite")
left = sorted(x.name for x in a.reference.glob("*.f32le"))
right = sorted(x.name for x in a.candidate.glob("*.f32le"))
if left != right or not left:
    p.error("fixture filenames do not match or are empty")

def samples(path):
    result = array("f")
    result.frombytes(path.read_bytes())
    if sys.byteorder != "little":
        result.byteswap()
    return result

passed = True
for name in left:
    x, y = samples(a.reference / name), samples(a.candidate / name)
    if len(x) != len(y) or not x:
        p.error(f"fixture has empty or mismatched sample count: {name}")
    hi = total = 0.0
    bad = 0
    for u, v in zip(x,y):
        d = abs(u-v)
        if not math.isfinite(d):
            p.error(f"non-finite sample: {name}")
        hi = max(hi,d)
        total += d*d
        bad += d > a.atol
    print(f"{name} n={len(x)} max={hi:.9g} rmse={math.sqrt(total/len(x)):.9g} out={bad}")
    passed &= bad == 0
print(f"{len(left)} fixtures compared at absolute tolerance {a.atol:g}")
sys.exit(0 if passed else 1)
