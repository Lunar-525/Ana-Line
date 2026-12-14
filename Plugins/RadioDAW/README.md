# AnaLine Radio DAW Plugins (VST3 & AU)

JUCE (C++20 / CMake) plugins that bridge any DAW with the running **AnaLine** process in **DAW Mode** over lock-free POSIX shared memory (`/analine_radio_daw_v1`).

## Plugins

- **AnaLine Radio TX** (`VST3` + `AU`): Insert on any DAW track to feed stereo/mono audio into AnaLine TX slots `TX 1–16` (automatically resampled to 48 kHz when the DAW runs at another rate) and automate all 75+ TX RF, Antenna, and per-mode modulation parameters.
- **AnaLine Radio RX** (`VST3` + `AU`): Insert on a DAW track to receive demodulated stereo/mono audio from AnaLine RX slots `RX 1–4` and automate all 74+ RX RF, Antenna, and per-mode demodulation parameters.

## Build (macOS)

```bash
cmake -S Plugins/RadioDAW -B build/RadioDAW -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build/RadioDAW
```

If you already have a local JUCE checkout, pass `-DJUCE_DIR=/path/to/JUCE` (or place JUCE under `ThirdParty/JUCE`) to skip `FetchContent`.

By default (`ANALINE_COPY_PLUGINS=ON`), built bundles are automatically copied to:
- `~/Library/Audio/Plug-Ins/VST3/AnaLine Radio TX.vst3`
- `~/Library/Audio/Plug-Ins/VST3/AnaLine Radio RX.vst3`
- `~/Library/Audio/Plug-Ins/Components/AnaLine Radio TX.component`
- `~/Library/Audio/Plug-Ins/Components/AnaLine Radio RX.component`

## Usage

1. Launch **AnaLine**, open the **Radio** workspace, and switch the environment mode selector to **DAW Mode**.
2. In your DAW, insert **AnaLine Radio TX** on source tracks (assigning `TX 1`, `TX 2`, …) and **AnaLine Radio RX** on return/receive tracks (assigning `RX 1`, `RX 2`, …).
3. Connected TX/RX slots light up with a green `DAW` badge inside AnaLine.
4. Draw automation curves in your DAW for any TX/RX parameter — use **Carrier/Tuning Coarse (MHz)** + **Fine (±384 kHz)** for smooth frequency sweeps, Doppler shifts, and adjacent-channel crosstalk.
