#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-only
from collections import defaultdict
from pathlib import Path
from statistics import median
import sys

groups = defaultdict(list)
digests = defaultdict(set)
lines = Path(sys.argv[1]).read_text().splitlines()
for i, head in enumerate(lines):
    if not head.startswith("variant="):
        continue
    parts = dict(x.split("=",1) for x in head.split())
    mode = parts["mode"].upper()
    profile = parts["profile"]
    workers = int(parts["workers"])
    key = mode, profile, parts["variant"], workers
    try:
        values = dict(x.split("=",1) for x in lines[i+1].split()[1:])
        misses, frames = map(int,parts["above_budget"].split("/"))
        assert frames == int(parts["frames"])
        groups[key].append((float(parts["fps"]), float(values["p50"]), float(values["p95"]), misses, frames))
        digests[mode,profile].add(parts["digest"])
    except (KeyError, ValueError, IndexError):
        raise SystemExit(f"Incomplete benchmark row: {head}")
assert len(groups) in (20,24) and len(digests) == 4
assert all(len(h) == 1 for h in digests.values())
assert len({len(v) for v in groups.values()}) == 1
print("| Standard | Profile | FIR | Workers | Median fps | Median P50 (ms) | Median P95 (ms) | Frames over budget |")
print("|---|---|---|---:|---:|---:|---:|---:|")
for (mode, profile, variant, workers), a in sorted(groups.items()):
    rate, p50, p95, misses, tested = list(zip(*a))
    print(f"| {mode} | {profile} | {variant} | {workers} | {median(rate):.2f} | "
          f"{median(p50):.2f} | {median(p95):.2f} | {sum(misses)}/{sum(tested)} |")
