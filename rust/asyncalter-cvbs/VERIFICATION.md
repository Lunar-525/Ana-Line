# Verification · AsyncAlter CVBS Rust

## Numerical and integration verification

- Base commit: `28ba89adf17d7ead6d98fda44594e495918bbd76` (Ana-Line).
- Linux x86-64: Rust 1.100.1 Release and Swift 6.2.4 `-O`.
- The original Swift reference encode/decode functions were compiled in
  isolation. The Linux oracle uses an edge-clamped scalar stand-in for
  `vDSP_conv` in the baseband channel bandwidth filter; it does not recreate
  Apple Accelerate's performance or exact floating-point instruction order.
- 30 f32le comparisons across PAL and NTSC, frame indices 0, 1, and 29: 12 TX
  CVBS, 6 damaged RX CVBS, and 12 decoded RGB. Inputs are color bars and
  patterned RGB; stress includes encoder damage, fractional echo, seeded
  Gaussian noise, bandwidth loss, comb separation and chroma leakage.
- No samples exceeded absolute error 1e-5. Maximum absolute errors:
  **1.192093e-7** TX CVBS, **1.788139e-7** RX CVBS and **1.072884e-6**
  decoded RGB. Rust fixture outputs matched byte-for-byte with 1 and 9 workers,
  as did the scalar-FIR diagnostic vs the optimized FIR.
- All four release tests passed. The Swift C ABI smoke test invoked Rust NTSC
  encode and decode and verified rejection of an undersized destination.
  A three-frame FFmpeg-generated PAL stream produced identical results from
  separate encode/decode and combined roundtrip through the CLI.
- `cargo check --all-targets` passed for `aarch64-apple-darwin`,
  `x86_64-pc-windows-msvc` and `aarch64-unknown-linux-gnu`. This is compile
  checking, not linked binaries or runtime validation on those platforms.

## CPU benchmark

Cloud VM: Xeon Platinum 8573C, 9 visible logical CPUs. One-worker runs were
pinned to CPU 0; other runs were allowed on CPUs 0–8. Rust release build with
default target flags. Three runs per configuration, 8 warm-up frames and 36
timed frames per run. The table reports medians of the per-run metrics and
the pooled count of frames exceeding PAL's 40.00 ms or NTSC's 33.37 ms
budget. Digest equality was checked across workers and implementations.

This measures actual ported DSP on generated inputs, not a synthetic FIR alone:
clean times encode + decode, while stress also runs the baseband channel filter,
noise, echo, and comb separation. It excludes file I/O, UI, rendering and the
RF/audio chain. Scheduling can vary on the shared VM; these are not a
guarantee of sustained playback.

| Standard | Profile | FIR | Workers | Median fps | Median P50 (ms) | Median P95 (ms) | Frames over budget |
|---|---|---|---:|---:|---:|---:|---:|
| NTSC | clean | lanes | 1 | 41.27 | 23.05 | 28.08 | 5/108 |
| NTSC | clean | lanes | 2 | 99.39 | 9.85 | 13.82 | 1/108 |
| NTSC | clean | lanes | 4 | 116.56 | 7.80 | 11.81 | 0/108 |
| NTSC | clean | lanes | 6 | 109.88 | 6.84 | 16.69 | 2/108 |
| NTSC | clean | lanes | 9 | 114.67 | 7.30 | 22.41 | 1/108 |
| NTSC | clean | scalar-fir | 1 | 20.38 | 45.38 | 61.90 | 106/108 |
| NTSC | stress | lanes | 1 | 23.68 | 41.33 | 49.22 | 108/108 |
| NTSC | stress | lanes | 2 | 44.89 | 20.92 | 36.28 | 9/108 |
| NTSC | stress | lanes | 4 | 55.73 | 15.59 | 24.73 | 2/108 |
| NTSC | stress | lanes | 6 | 77.90 | 12.32 | 19.03 | 0/108 |
| NTSC | stress | lanes | 9 | 81.93 | 11.65 | 17.95 | 0/108 |
| NTSC | stress | scalar-fir | 1 | 15.56 | 62.95 | 79.82 | 108/108 |
| PAL | clean | lanes | 1 | 30.46 | 32.97 | 40.44 | 5/108 |
| PAL | clean | lanes | 2 | 69.44 | 13.67 | 18.68 | 0/108 |
| PAL | clean | lanes | 4 | 86.16 | 11.16 | 15.59 | 0/108 |
| PAL | clean | lanes | 6 | 109.26 | 8.91 | 11.53 | 1/108 |
| PAL | clean | lanes | 9 | 96.50 | 9.78 | 15.13 | 0/108 |
| PAL | clean | scalar-fir | 1 | 14.60 | 64.73 | 86.17 | 108/108 |
| PAL | stress | lanes | 1 | 13.60 | 70.90 | 87.89 | 108/108 |
| PAL | stress | lanes | 2 | 30.05 | 30.48 | 40.90 | 10/108 |
| PAL | stress | lanes | 4 | 39.23 | 24.14 | 52.85 | 19/108 |
| PAL | stress | lanes | 6 | 51.72 | 17.97 | 28.16 | 2/108 |
| PAL | stress | lanes | 9 | 55.69 | 17.03 | 24.62 | 0/108 |
| PAL | stress | scalar-fir | 1 | 10.49 | 90.72 | 123.29 | 108/108 |
