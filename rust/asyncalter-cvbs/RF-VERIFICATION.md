# Rust RF-stage parity · v0.2.0

Pinned to Lunar-525/Ana-Line `28ba89adf17d7ead6d98fda44594e495918bbd76`.

## Linux x86-64 verification

Swift 6.2.4 release (-O, language mode 6) and Rust 1.100.1 release.
The Swift oracle builds the actual AnalogCore stage sources without editing
the Swift app. On Linux, Accelerate operations are replaced with scalar
implementations, the display-only spectrum returns nil, and compiler-only
type annotations split one long low-pass expression. This is not a comparison
against macOS Accelerate or its performance.

Two formats × (Full, Mobile, Hot, live Full→Mobile→Hot) × three consecutive
frames. Program PCM → silent PCM → absent companion on the TX path; a separate
FM loopback also verifies continued narrowband modulation/demodulation and the
legacy input-IF projection with tuning and gain effects. Cases exercise live
VSB/PA and IF settings, NTSC setup, sound/video clocks, compression, VSWR, echo,
both noise realizations, tuning, overload, split sound, intercarrier mixing and
companion notch. Only fixed RF gain, echo and noise are ported; the reference
geometry/weather scene is off. Intercarrier compares its input stage as a
standalone real-signal block, not a full AFC/PLL vision-detector loop.

- 296 sample arrays, including all I/Q components and recovered PCM, at
  absolute tolerance 2e-5: zero over tolerance. Rust 1 versus 9 workers
  produced byte-identical sample files and telemetry logs.
- Frame/sample identities and all discrete flags in 24 telemetry rows agree.
  Largest floating telemetry discrepancies: forward power 1.2e-8,
  reflected power 1e-9, sound carrier 4.47e-7 dB, front input power 5.8e-8 dB.
- Nine Rust release tests: four baseband and five RF/clock/continuity tests.
  These include zero PCM versus no companion, retained state after a failed
  frame, strict repeat handling, causal split-block resampler parity,
  receiver overload, passband and notch DC gain.
- `cargo check --all-targets` passes on macOS ARM64, Windows x64 MSVC and
  Linux ARM64 targets. No runtime on those targets was tested.

| Stage | Sample arrays | Maximum absolute Swift ↔ Rust error |
|---|---:|---:|
| VSB I/Q | 32 | 0 |
| FM I/Q | 48 | 0 |
| Combined post-path RF I/Q | 48 | 1.192093e-7 |
| Shared IF I/Q | 48 | 2.384186e-7 |
| Split sound | 48 | 5.960464e-8 |
| Intercarrier | 16 | 2.980232e-8 |
| Companion notch | 8 | 8.940697e-7 |
| PCM | 24 | 0 |
| PCM with legacy IF projection | 24 | 0 |

Not implemented in this revision: terrain/weather/ionosphere propagation,
vision AFC/carrier PLL, video AGC feedback and raster recovery, the unified
end-to-end receive scheduler, spectrum display, GUI or full RF C ABI.
The previous baseband benchmark does not measure these newly ported stages.
