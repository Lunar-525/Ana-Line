#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-only
# Invoke from the crate root after cargo build --release. CPU ids are overridable.
set -euo pipefail
bin=${BIN:-target/release/asyncalter}
one=${ONE_CPU:-0}
many=${MANY_CPUS:-0-8}
frames=${FRAMES:-50}
runs=${RUNS:-3}
grep -m1 'model name' /proc/cpuinfo
grep Cpus_allowed_list /proc/self/status
for ((rep=1;rep<=runs;rep++)); do
  for profile in clean stress; do
    for mode in pal ntsc; do
      for workers in 1 2 4 6 9; do
        cpu=$many; [[ $workers != 1 ]] || cpu=$one
        printf 'variant=lanes round=%s affinity=%s ' "$rep" "$cpu"
        taskset -c "$cpu" "$bin" bench "$mode" "$workers" "$frames" "$profile"
      done
      if [[ -n ${BASELINE_BIN:-} ]]; then
        printf 'variant=scalar-fir round=%s affinity=%s ' "$rep" "$one"
        taskset -c "$one" "$BASELINE_BIN" bench "$mode" 1 "$frames" "$profile"
      fi
    done
  done
done
