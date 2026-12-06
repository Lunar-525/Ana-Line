import Foundation
import AnalogCore

// MARK: - KiwiSDR / Web-888 / PhantomSDR-Plus `/W/F` Binary Waterfall Parser

struct KiwiWaterfallFrame: Sendable {
    let xBinServer: UInt32
    let zoom: Int
    let compressed: Bool
    let sequence: UInt32
    let powerDB: [Float]
    let centerHz: Double
    let spanHz: Double

    func toSpectrum() -> TVSpectrum {
        TVSpectrum(sampleRate: spanHz, centerHz: centerHz, powerDB: powerDB)
    }
}

enum KiwiWaterfallFrameParser {
    static let flagCompressedMask: UInt32 = 0x0001_0000

    /// Parses a KiwiSDR `/W/F` binary WebSocket message into a `TVSpectrum`.
    /// Layout (16-byte header + N uint8 bins, typically N = 1024):
    ///   [0..2]   "W/F"
    ///   [3]      reserved / padding
    ///   [4..7]   x_bin_server (UInt32 LE) — start offset in `fftSize * 2^maxZoom` units
    ///   [8..11]  flags_zoom   (UInt32 LE) — low 4 bits = zoom (0..14), bit 16 = compressed
    ///   [12..15] sequence     (UInt32 LE)
    ///   [16...]  uncompressed uint8 bins where dBm = byte - 255
    static func parse(
        _ data: Data,
        maxBandwidthHz: Double = 30_000_000,
        maxZoom: Int = 14,
        fftSize: Int = 1024,
        displayOffsetDB: Float = 32.0
    ) -> KiwiWaterfallFrame? {
        guard data.count > 16 else { return nil }
        return data.withUnsafeBytes { raw -> KiwiWaterfallFrame? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            guard base[0] == 0x57, base[1] == 0x2F, base[2] == 0x46 else { return nil } // "W/F"

            let xBin = UInt32(base[4])
                | (UInt32(base[5]) << 8)
                | (UInt32(base[6]) << 16)
                | (UInt32(base[7]) << 24)
            let flagsZoom = UInt32(base[8])
                | (UInt32(base[9]) << 8)
                | (UInt32(base[10]) << 16)
                | (UInt32(base[11]) << 24)
            let seq = UInt32(base[12])
                | (UInt32(base[13]) << 8)
                | (UInt32(base[14]) << 16)
                | (UInt32(base[15]) << 24)

            let compressed = (flagsZoom & flagCompressedMask) != 0
            if compressed { return nil }

            let zoom = min(max(0, maxZoom), Int(flagsZoom & 0x0F))
            let binCount = data.count - 16
            guard binCount >= 16 else { return nil }

            var powerDB = [Float](repeating: -100, count: binCount)
            for k in 0..<binCount {
                let dBm = Float(base[16 + k]) - 255.0
                powerDB[k] = min(0, max(-100, dBm + displayOffsetDB))
            }

            let spanHz = max(1_000, maxBandwidthHz / Double(1 << zoom))
            let totalMaxBins = Double(max(1, fftSize)) * Double(1 << max(0, maxZoom))
            let startHz = min(max(0, maxBandwidthHz - spanHz), (Double(xBin) / totalMaxBins) * maxBandwidthHz)
            let centerHz = startHz + spanHz / 2.0

            return KiwiWaterfallFrame(
                xBinServer: xBin,
                zoom: zoom,
                compressed: false,
                sequence: seq,
                powerDB: powerDB,
                centerHz: centerHz,
                spanHz: spanHz
            )
        }
    }
}

// MARK: - Strong Signal Peak Finder for Wideband Station Hunting

struct RadioSpectrumPeak: Equatable, Sendable {
    let frequencyHz: Double
    let powerDB: Float
    let snrDB: Float
}

enum RadioSpectrumPeakFinder {
    enum Direction {
        case previous
        case next
    }

    /// Finds strong carrier peaks rising at least `thresholdAboveFloorDB` above
    /// the spectrum's 25th-percentile noise floor, ordered by ascending frequency.
    static func peaks(
        in spectrum: TVSpectrum,
        thresholdAboveFloorDB: Float = 9.0,
        minSeparationFraction: Double = 0.008
    ) -> [RadioSpectrumPeak] {
        let bins = spectrum.powerDB
        let n = bins.count
        guard n >= 8, spectrum.sampleRate > 0 else { return [] }

        let sorted = bins.sorted()
        let floorIdx = min(n - 1, max(0, n / 4))
        let noiseFloor = sorted[floorIdx]
        let threshold = noiseFloor + thresholdAboveFloorDB

        let minSepBins = max(2, Int((Double(n) * minSeparationFraction).rounded()))
        let startHz = spectrum.centerHz - spectrum.sampleRate / 2.0
        let binHz = spectrum.sampleRate / Double(n)

        var candidates: [(index: Int, power: Float)] = []
        for i in 1..<(n - 1) {
            let p = bins[i]
            guard p >= threshold, p >= bins[i - 1], p >= bins[i + 1] else { continue }
            candidates.append((i, p))
        }

        // Greedy non-maximum suppression keeping strongest peaks separated by `minSepBins`.
        candidates.sort { $0.power > $1.power }
        var kept: [(index: Int, power: Float)] = []
        for cand in candidates {
            if kept.allSatisfy({ abs($0.index - cand.index) >= minSepBins }) {
                kept.append(cand)
            }
        }

        return kept
            .sorted { $0.index < $1.index }
            .map { item in
                let freq = startHz + (Double(item.index) + 0.5) * binHz
                return RadioSpectrumPeak(
                    frequencyHz: freq,
                    powerDB: item.power,
                    snrDB: item.power - noiseFloor
                )
            }
    }

    /// Returns the next or previous strong peak relative to `currentHz` (wrapping around).
    static func stepPeak(
        in spectrum: TVSpectrum,
        from currentHz: Double,
        direction: Direction,
        thresholdAboveFloorDB: Float = 9.0
    ) -> RadioSpectrumPeak? {
        let found = peaks(in: spectrum, thresholdAboveFloorDB: thresholdAboveFloorDB)
        guard !found.isEmpty else { return nil }
        let tolerance = max(500, spectrum.sampleRate * 0.004)
        switch direction {
        case .next:
            return found.first(where: { $0.frequencyHz > currentHz + tolerance }) ?? found.first
        case .previous:
            return found.last(where: { $0.frequencyHz < currentHz - tolerance }) ?? found.last
        }
    }
}

// MARK: - Curated Shortwave / Amateur / Time-Signal Band Presets

struct RadioWebSDRBandPreset: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let detail: String
    let centerHz: Double
    let tuningHz: Double
    let kiwiZoom: Int
    let suggestedMode: RadioSceneMode?

    static let hfPresets: [RadioWebSDRBandPreset] = [
        RadioWebSDRBandPreset(
            id: "all-hf", label: "0–30M", detail: "Full HF 0–30 MHz",
            centerHz: 15_000_000, tuningHz: 10_000_000, kiwiZoom: 0, suggestedMode: nil
        ),
        RadioWebSDRBandPreset(
            id: "49m", label: "49m", detail: "49m SW Broadcast (5.9–6.2 MHz)",
            centerHz: 6_050_000, tuningHz: 6_050_000, kiwiZoom: 6, suggestedMode: .am
        ),
        RadioWebSDRBandPreset(
            id: "40m", label: "40m", detail: "40m Ham Band (7.0–7.3 MHz)",
            centerHz: 7_100_000, tuningHz: 7_074_000, kiwiZoom: 6, suggestedMode: .lsb
        ),
        RadioWebSDRBandPreset(
            id: "31m", label: "31m", detail: "31m SW Broadcast (9.4–9.9 MHz)",
            centerHz: 9_650_000, tuningHz: 9_600_000, kiwiZoom: 5, suggestedMode: .am
        ),
        RadioWebSDRBandPreset(
            id: "time10", label: "10M", detail: "Time Signal BPM/WWV/JJY (10.000 MHz)",
            centerHz: 10_000_000, tuningHz: 10_000_000, kiwiZoom: 8, suggestedMode: .am
        ),
        RadioWebSDRBandPreset(
            id: "20m", label: "20m", detail: "20m Ham Band (14.0–14.35 MHz)",
            centerHz: 14_150_000, tuningHz: 14_200_000, kiwiZoom: 6, suggestedMode: .usb
        ),
        RadioWebSDRBandPreset(
            id: "ft8-20", label: "FT8", detail: "20m FT8 (14.074 MHz)",
            centerHz: 14_074_000, tuningHz: 14_074_000, kiwiZoom: 9, suggestedMode: .usb
        ),
        RadioWebSDRBandPreset(
            id: "15m", label: "15m", detail: "15m Ham Band (21.0–21.45 MHz)",
            centerHz: 21_200_000, tuningHz: 21_200_000, kiwiZoom: 6, suggestedMode: .usb
        ),
        RadioWebSDRBandPreset(
            id: "10m", label: "10m", detail: "10m Ham Band (28.0–29.7 MHz)",
            centerHz: 28_500_000, tuningHz: 28_400_000, kiwiZoom: 4, suggestedMode: .usb
        ),
    ]
}
