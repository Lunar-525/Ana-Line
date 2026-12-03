# Unified PAL/NTSC backend · v0.3.0

Base: Lunar-525/Ana-Line `28ba89adf17d7ead6d98fda44594e495918bbd76`.
Rust 1.100.1 and Swift 6.2.4 on the Linux x86-64 cloud machine.

The headless oracle compiles the upstream unified engine, vision detector,
shared front end, RF/scene/PA and sound stages; Linux replaces the handful of
Accelerate calls with scalar arithmetic and stubs the display-only spectrum
tap. Explicit temporaries in three Swift expressions avoid Linux type-check
timeouts without changing the arithmetic. The Swift app is not modified.

| Case | RGB arrays | Max absolute RGB error | PCM arrays | Max absolute PCM error |
|---|---:|---:|---:|---:|
| Clean reference, both standards | 6 | 3.159e-6 | 4 | 1.043e-7 |
| Weather / echo / lightning, mobile | 10 | 5.901e-6 | 8 | 1.788e-7 |
| Dropout, hold, sustained search, then reacquire, hot | 26 | 3.815e-5 | 0 | — |

- 54 sample arrays compared at 5e-5 absolute tolerance, no failing samples.
  Rust 1 and 9 workers produced byte-identical arrays and identical metadata.
- 42 frames agree on frame/sample identity, H/V/color/overall lock, tracked
  state, recovered line counts, AFC decimation and PLL stride, and lightning
  event tokens. Sync confidence matched exactly. Maximum absolute AGC and
  carrier-frequency error differences: 9e-6 dB and 9.306e-6 Hz respectively.
- Covers switching split sound to intercarrier, missing audio, silent carrier,
  shared gain feedback, reference and accelerated-equivalent vision math,
  timing jitter and vertical hold, sustained-loss decimation, and reacquisition.
  The configured marked lightning impulse is observed in both standards.
- 12 Rust release tests and an FFmpeg-generated media CLI smoke test pass,
  including rollback after front-end, sound and pre-commit injected faults.
  `cargo check --all-targets` passed for macOS ARM64, Windows x64 MSVC, and
  Linux ARM64; runtime and cross-language tests were on Linux x86-64 only.
- Not validated: native macOS Accelerate arithmetic or runtime throughput on
  a Mac/Windows machine, Apple Metal, and the Swift asynchronous frame
  scheduler. The Rust engine processes frames synchronously and retains
  worker-parallel DSP stages; no UI wiring or full RF C bridge is included.
