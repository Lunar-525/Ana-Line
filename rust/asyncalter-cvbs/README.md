# AsyncAlter CVBS · Rust

Ana-Line's portable Rust TV stages, based on
[`28ba89a`](https://github.com/Lunar-525/Ana-Line/commit/28ba89adf17d7ead6d98fda44594e495918bbd76)
(`TVEngine.swift`, `TVStandard.swift`, encoder settings, sync timing).
The Rust port was added on 2026-12-03 and follows the repository's GNU AGPLv3
license. See [upstream LICENSE](../../LICENSE). No vendored media or
third-party LUTs are part of this patch.

## Scope

- 720 × 576 PAL and 720 × 480 NTSC, interlaced, continuous 4fsc sample clock;
  NTSC uses the upstream zero-setup baseband convention.
- RGB → CVBS including interlaced sync, colorburst and encoder damage;
  upstream's **baseband** gain, fractional echo, seeded noise and bandwidth
  filter; CVBS → RGB including pulse discrimination, burst lock, notch/comb,
  PAL delay line, and optional caller-supplied sync timing.
- A persistent configurable Rayon pool processes independent rows. Output
  ownership is disjoint; a barrier separates line demodulation and PAL
  delay-line rendering. Noise is indexed rather than tied to worker order.
  FIR kernels and interpolation coordinates are cached. Scratch is reused per
  work batch; the long channel FIR splits into independent output chunks.
  Adjacent FIR outputs use independent lanes without reordering a tap sum.
- The `rf` module adds stateful VSB and NTSC active-video setup, mono FM
  modulation/demodulation, causal resampling, separate PAs and cross-compression,
  load mismatch, one combined I/Q stream, and a fixed RF path (gain, fractional
  echo and seeded thermal noise). Includes Swift's Full/Mobile/Hot settings for
  these stages, phase continuity, and explicit silent-carrier vs absent audio.
- The shared receiver stage includes common gain, input/IF overload and AM/PM,
  tuning, complex IF filtering, split-sound and intercarrier extraction, and
  a companion notch.
- `rf::unified::Unified` adds the end-to-end vision/sound receive path, stateful
  AFC/PLL, keyed and block-feedback AGC, H/V/color lock, raster damage, and
  per-frame atomic commit. The RF scene includes ridge/terrain, antenna pattern,
  ground reflection, weather/clutter, ionospheric ingress and timed lightning.
- Not included: the Swift UI, spectrum visualization, Swift's overlapped frame
  scheduler, Metal, or a full RF C ABI. Swift targets remain unchanged.

## Build and run

From Ana-Line's root:

```sh
cd rust/asyncalter-cvbs
cargo test --release --locked
cargo build --release --locked
target/release/asyncalter bench pal 4 100 clean
target/release/asyncalter bench ntsc 4 100 stress
```

The command line accepts **packed, headerless RGB f32le**, no alpha or stride;
one frame contains 720 × height × 3 samples. CVBS is one f32le stream with
frame lengths derived from the standard and first frame index. Use the same
first index at both ends. Never pad NTSC frames to a rounded constant size.

```sh
target/release/asyncalter encode pal 4 input.rgb.f32le out.cvbs.f32le 0
target/release/asyncalter decode pal 4 out.cvbs.f32le decoded.rgb.f32le 0
target/release/asyncalter roundtrip pal 4 input.rgb.f32le roundtrip.rgb.f32le 0
```

These CLI commands use default settings and stream one frame at a time. The
Rust library exposes the tuning/settings structs, external sync timing, and
decode telemetry. A malformed stream never replaces an existing output.

## Swift bridge

Use the C header and Clang module map in `include/`, and link
`target/release/libasyncalter_cvbs.a` on a matching architecture. The minimal
ABI exports default encode/decode and required-buffer sizing; it does not
expose all Rust settings. Reuse one engine and pass flat `[Float]` buffers.
Do **not** cast a Swift `[SIMD3<Float>]` buffer to packed triples.

```sh
# Linux example; omit -Xlinker -lm on an Apple SDK.
swiftc -I include tools/ffi-smoke.swift target/release/libasyncalter_cvbs.a \
  -Xlinker -lm -o ffi-smoke
./ffi-smoke
```

## Verify

```sh
tools/swift-golden.sh ../.. /tmp/aa-swift
target/release/asyncalter fixtures 1 /tmp/aa-rust-1
target/release/asyncalter fixtures 9 /tmp/aa-rust-9
diff -rq /tmp/aa-rust-1 /tmp/aa-rust-9
python3 tools/compare-fixtures.py /tmp/aa-swift /tmp/aa-rust-9
tools/bench-linux.sh
# Optional media-entry-point test (requires FFmpeg):
tools/cli-smoke.sh
```

Fixture comparison requires Python 3 and Swift 6; set `SWIFTC` if needed.
The extractor compiles upstream's Swift reference functions in isolation.
The Linux oracle substitutes a scalar implementation only for the Accelerate
convolution used by the baseband channel filter. The Swift encoder/decoder
use their existing `.reference` paths. No real tape capture, Apple Accelerate
runtime comparison, or complete RF-chain parity is claimed.

Results from the cloud VM are in [VERIFICATION.md](VERIFICATION.md). To
recreate the scalar-FIR control with the same CLI and all other optimizations:

```sh
cargo build --release --locked --features scalar-fir --target-dir target/scalar
FRAMES=36 BASELINE_BIN=target/scalar/release/asyncalter tools/bench-linux.sh
```


## RF-stage parity (v0.2)

The Rust API exposes these stages without changing or linking the Swift app.
Use one state object per continuous stream. A silent PCM frame has a carrier;
an absent frame does not. The caller supplies detected video rather than raw
RF to the real-signal intercarrier API. The program below generates identical
inputs to the standalone Swift oracle, not broadcast hardware output.

```sh
tools/swift-rf-golden.sh ../.. /tmp/aa-rf-swift > /tmp/aa-rf-swift.log
cargo build --release --locked --example rf-fixtures
target/release/examples/rf-fixtures 1 /tmp/aa-rf-1 > /tmp/aa-rf-1.log
target/release/examples/rf-fixtures 9 /tmp/aa-rf-9 > /tmp/aa-rf-9.log
diff -rq /tmp/aa-rf-1 /tmp/aa-rf-9
diff /tmp/aa-rf-1.log /tmp/aa-rf-9.log
python3 tools/compare-rf.py /tmp/aa-rf-swift /tmp/aa-rf-9 /tmp/aa-rf-swift.log /tmp/aa-rf-9.log
```

See [RF-VERIFICATION.md](RF-VERIFICATION.md) for the measured error and scope.


## Unified backend (v0.3)

Run a visual-only end-to-end RF round trip on packed RGB using default settings:
```sh
target/release/asyncalter unified pal 4 input.rgb.f32le result.rgb.f32le 0
```
For accompanying PCM, weather or receiver controls use the library: create one
`rf::unified::Unified` per stream, construct `Settings::for_standard`, then call
`process_rgb` or `process` with the frame index and optional 48 kHz PCM.
`Reception` exposes RGB, audio, lock and telemetry. Read stage progress from `Unified`. Frames
commit atomically; use a fresh engine after a seek when you want reset behavior.

Reproduce the cloud comparison:
```sh
tools/swift-rf-golden.sh ../.. /tmp/aa-unified-swift --unified > /tmp/aa-unified-swift.log
cargo build --release --locked --example unified-fixtures
target/release/examples/unified-fixtures 1 /tmp/aa-unified-1 > /tmp/aa-unified-1.log
target/release/examples/unified-fixtures 9 /tmp/aa-unified-9 > /tmp/aa-unified-9.log
diff -rq /tmp/aa-unified-1 /tmp/aa-unified-9
diff /tmp/aa-unified-1.log /tmp/aa-unified-9.log
python3 tools/compare-unified.py /tmp/aa-unified-swift /tmp/aa-unified-9   /tmp/aa-unified-swift.log /tmp/aa-unified-9.log
```
See [UNIFIED-VERIFICATION.md](UNIFIED-VERIFICATION.md) for measured parity.
