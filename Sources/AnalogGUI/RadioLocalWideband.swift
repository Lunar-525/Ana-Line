import Foundation
import AnalogCore

// MARK: - Unified Local Panorama Viewport Math (48 kHz Detail ↔ 768 kHz IQ ↔ 3 GHz Full Band)

enum RadioLocalWidebandViewport {
    static let minBandHz: Double = RadioSceneSettings.minFrequencyHz   // 1.8 MHz
    static let maxBandHz: Double = RadioSceneSettings.maxFrequencyHz   // 3000.0 MHz
    static let fullBandSpanHz: Double = maxBandHz - minBandHz          // 2998.2 MHz
    static let iqSpanHz: Double = RadioSceneSettings.sampleRate        // 768 kHz
    static let minSpanHz: Double = iqSpanHz / RadioPanoramaViewport.maxZoom // 48 kHz

    struct SpanPreset: Identifiable, Sendable {
        let id: String
        let label: String
        let spanHz: Double
    }

    static let spanPresets: [SpanPreset] = [
        SpanPreset(id: "full-band", label: "1.8–3000 MHz (Full)", spanHz: fullBandSpanHz),
        SpanPreset(id: "500m", label: "500 MHz", spanHz: 500_000_000),
        SpanPreset(id: "100m", label: "100 MHz", spanHz: 100_000_000),
        SpanPreset(id: "20m", label: "20 MHz", spanHz: 20_000_000),
        SpanPreset(id: "5m", label: "5 MHz", spanHz: 5_000_000),
        SpanPreset(id: "iq-1x", label: "768 kHz (IQ ×1)", spanHz: iqSpanHz),
        SpanPreset(id: "iq-4x", label: "192 kHz (×4)", spanHz: iqSpanHz / 4.0),
        SpanPreset(id: "iq-16x", label: "48 kHz (×16)", spanHz: minSpanHz),
    ]

    struct BandJumpPreset: Identifiable, Sendable {
        let id: String
        let label: String
        let detail: String
        let centerHz: Double
        let spanHz: Double
    }

    static let bandPresets: [BandJumpPreset] = [
        BandJumpPreset(id: "all", label: "ALL", detail: "Full Simulated RF Band (1.8–3000 MHz)", centerHz: (minBandHz + maxBandHz) / 2.0, spanHz: fullBandSpanHz),
        BandJumpPreset(id: "hf", label: "HF", detail: "HF Shortwave (1.8–30 MHz)", centerHz: 15_900_000, spanHz: 28_200_000),
        BandJumpPreset(id: "6m", label: "6m", detail: "6m VHF Band (48–56 MHz)", centerHz: 52_000_000, spanHz: 8_000_000),
        BandJumpPreset(id: "fm", label: "FM", detail: "FM Broadcast (88–108 MHz)", centerHz: 98_000_000, spanHz: 20_000_000),
        BandJumpPreset(id: "2m", label: "2m", detail: "Airband & 2m VHF (118–158 MHz)", centerHz: 138_000_000, spanHz: 40_000_000),
        BandJumpPreset(id: "70cm", label: "70cm", detail: "70cm UHF Band (428–446 MHz)", centerHz: 437_000_000, spanHz: 18_000_000),
        BandJumpPreset(id: "ism", label: "ISM", detail: "915 MHz ISM Band (902–928 MHz)", centerHz: 915_000_000, spanHz: 26_000_000),
        BandJumpPreset(id: "24g", label: "2.4G", detail: "2.4 GHz ISM Band (2400–2484 MHz)", centerHz: 2_442_000_000, spanHz: 84_000_000),
    ]

    static func clampSpan(_ spanHz: Double) -> Double {
        guard spanHz.isFinite else { return iqSpanHz }
        return min(fullBandSpanHz, max(minSpanHz, spanHz))
    }

    static func clampCenter(_ centerHz: Double, spanHz: Double) -> Double {
        let s = clampSpan(spanHz)
        let half = s / 2.0
        let lo = minBandHz + half
        let hi = maxBandHz - half
        if lo >= hi { return (minBandHz + maxBandHz) / 2.0 }
        guard centerHz.isFinite else { return (minBandHz + maxBandHz) / 2.0 }
        return min(hi, max(lo, centerHz))
    }

    /// Continuous cursor-anchored zoom across the entire 48 kHz – 2998.2 MHz span.
    /// `factor > 1` zooms in (narrower span); `factor < 1` zooms out (wider span).
    static func zoomAnchored(
        currentCenterHz: Double,
        currentSpanHz: Double,
        factor: Double,
        anchorFraction: Double
    ) -> (centerHz: Double, spanHz: Double) {
        let oldSpan = clampSpan(currentSpanHz)
        let oldCenter = clampCenter(currentCenterHz, spanHz: oldSpan)
        guard factor.isFinite, factor > 0 else { return (oldCenter, oldSpan) }
        let frac = min(1, max(0, anchorFraction))
        let newSpan = clampSpan(oldSpan / factor)
        let cursorHz = oldCenter + (frac - 0.5) * oldSpan
        let rawCenter = cursorHz - (frac - 0.5) * newSpan
        return (clampCenter(rawCenter, spanHz: newSpan), newSpan)
    }

    static func formatSpan(_ spanHz: Double) -> String {
        if spanHz >= 1_000_000_000 {
            return String(format: "%.2fG", spanHz / 1_000_000_000)
        }
        if spanHz >= 1_000_000 {
            let mhz = spanHz / 1_000_000
            return mhz >= 100 ? String(format: "%.0fM", mhz) : (mhz >= 10 ? String(format: "%.1fM", mhz) : String(format: "%.2fM", mhz))
        }
        let khz = spanHz / 1_000
        return khz >= 100 ? String(format: "%.0fk", khz) : String(format: "%.1fk", khz)
    }
}

// MARK: - Physics-Driven Local Wideband RF Panorama Synthesizer (1.8–3000 MHz)

enum RadioLocalWidebandSynthesizer {
    struct Observer: Sendable {
        let xKm: Double
        let yKm: Double
        let heightM: Double
        let gainDB: Double
        let antenna: RadioAntennaSettings?
    }

    /// Synthesizes a 1024-bin wideband RF spectrum over `[centerHz - spanHz/2, centerHz + spanHz/2]`
    /// using the exact shared propagation, terrain diffraction, weather, antenna gain,
    /// ITU-R external noise roll-off, and live TX / Interferer waveforms.
    static func synthesize(
        settings: RadioSceneSettings,
        soloedTX: Set<UUID>,
        observer: Observer,
        centerHz: Double,
        spanHz: Double,
        time: Double,
        bins: Int = 1024
    ) -> TVSpectrum {
        let n = max(64, bins)
        let clampedSpan = RadioLocalWidebandViewport.clampSpan(spanHz)
        let clampedCenter = RadioLocalWidebandViewport.clampCenter(centerHz, spanHz: clampedSpan)
        let startHz = clampedCenter - clampedSpan / 2.0
        let endHz = clampedCenter + clampedSpan / 2.0
        let binHz = clampedSpan / Double(n)
        let frameSeed = UInt64(max(0, Int64((time * 60.0).rounded())))

        // 1. ITU-R frequency-dependent noise floor with realistic per-bin PSD variance.
        var linearPower = [Double](repeating: 0, count: n)
        let baseNoiseDB = Double(settings.noiseDB) + observer.gainDB
        for k in 0..<n {
            let f = startHz + (Double(k) + 0.5) * binHz
            let extFactor = Double(RadioPropagationModel.externalNoiseFactor(frequencyHz: f))
            let noiseDB = baseNoiseDB + 20.0 * log10(max(0.05, extFactor))
            let jitter = (hashUnit(UInt64(k), frameSeed) - 0.5) * 4.5
            linearPower[k] = pow(10.0, (noiseDB + jitter) / 10.0)
        }

        // 2. All active local transmitters (T1–T16) with full propagation & antenna link budget.
        for (idx, tx) in settings.transmitters.enumerated() {
            let onAir = soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
            guard onAir else { continue }
            let naturalBW = max(1_000.0, tx.parameters.bandwidth(tx.mode))
            let visualHalfBW = max(naturalBW * 0.5, binHz * 1.15)
            guard tx.carrierHz + visualHalfBW >= startHz && tx.carrierHz - visualHalfBW <= endHz else { continue }

            let report = RadioPropagationModel.evaluate(
                txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                rxXKm: observer.xKm, rxYKm: observer.yKm, rxHeightM: observer.heightM,
                frequencyHz: tx.carrierHz, settings: settings.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: tx.antenna, txHeightM: tx.heightM,
                rxAntenna: observer.antenna, rxHeightM: observer.heightM,
                frequencyHz: tx.carrierHz, path: report
            )
            let rxPowerDB = Double(tx.powerDB) + report.relativeGainDB + antGain + observer.gainDB
            let modPulse: Double
            switch tx.mode {
            case .cw:
                let dotHz = max(2.0, Double(tx.wordsPerMinute) * 0.4)
                let wave = sin(2.0 * .pi * dotHz * time + Double(idx))
                modPulse = wave > -0.15 ? 1.0 : 0.08
            case .ft8, .aprs, .pocsag:
                let burst = sin(2.0 * .pi * 0.65 * time + Double(idx) * 1.7)
                modPulse = burst > -0.4 ? 1.0 : 0.25
            default:
                modPulse = 0.85 + 0.15 * sin(2.0 * .pi * 3.1 * time + Double(idx) * 1.3)
            }
            let peakLin = pow(10.0, rxPowerDB / 10.0) * modPulse
            depositSignal(
                into: &linearPower,
                startHz: startHz,
                binHz: binHz,
                centerHz: tx.carrierHz,
                halfWidthHz: visualHalfBW,
                peakLinear: peakLin,
                flatTop: tx.mode == .wfm || tx.mode == .lora || tx.mode == .c4fm
            )
        }

        // 3. All active local RF interferers (J1–J8) with live time-varying spectral signatures.
        for (idx, jam) in settings.interferers.enumerated() where jam.enabled {
            let bw = max(1_000.0, jam.effectiveBandwidthHz)
            let visualHalfBW = max(bw * 0.5, binHz * 1.2)
            guard jam.carrierHz + visualHalfBW >= startHz && jam.carrierHz - visualHalfBW <= endHz else { continue }

            let report = RadioPropagationModel.evaluate(
                txXKm: jam.positionKm, txYKm: jam.positionYKm, txHeightM: jam.heightM,
                rxXKm: observer.xKm, rxYKm: observer.yKm, rxHeightM: observer.heightM,
                frequencyHz: jam.carrierHz, settings: settings.propagation
            )
            let rxPowerDB = Double(jam.powerDB) + report.relativeGainDB + observer.gainDB
            let peakLin = pow(10.0, rxPowerDB / 10.0)

            switch jam.kind {
            case .cwTone:
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: jam.carrierHz, halfWidthHz: max(1_500, binHz * 1.1),
                              peakLinear: peakLin, flatTop: false)

            case .bandNoise:
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: jam.carrierHz, halfWidthHz: visualHalfBW,
                              peakLinear: peakLin * 0.45, flatTop: true)

            case .sweepChirp:
                let rate = max(0.1, Double(jam.rateHz))
                let phase = (time * rate + Double(idx) * 0.17).truncatingRemainder(dividingBy: 1.0)
                let sweepFreq = jam.carrierHz + (phase - 0.5) * bw
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: sweepFreq, halfWidthHz: max(bw * 0.06, binHz * 1.3),
                              peakLinear: peakLin, flatTop: false)

            case .pulseRadar:
                let prf = max(0.5, Double(jam.rateHz))
                let cycle = (time * prf + Double(idx) * 0.23).truncatingRemainder(dividingBy: 1.0)
                if cycle < 0.28 {
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: jam.carrierHz, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.85, flatTop: true)
                }

            case .combSpurs:
                let teeth = 7
                let step = bw / Double(max(1, teeth - 1))
                for t in 0..<teeth {
                    let f = jam.carrierHz - bw / 2.0 + Double(t) * step
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(step * 0.12, binHz * 1.0),
                                  peakLinear: peakLin * 0.55, flatTop: false)
                }

            case .broadbandImpulse:
                let rate = max(0.5, Double(jam.rateHz))
                let cycle = (time * rate + Double(idx) * 0.31).truncatingRemainder(dividingBy: 1.0)
                if cycle < 0.18 {
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: jam.carrierHz, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.7, flatTop: true)
                }
            }
        }

        // 4. Convert summed linear power back to dB (-100 ... 0 dB).
        var powerDB = [Float](repeating: -100, count: n)
        for k in 0..<n {
            let db = 10.0 * log10(max(1e-12, linearPower[k]))
            powerDB[k] = Float(min(0.0, max(-100.0, db)))
        }
        return TVSpectrum(sampleRate: clampedSpan, centerHz: clampedCenter, powerDB: powerDB)
    }

    private static func depositSignal(
        into linearPower: inout [Double],
        startHz: Double,
        binHz: Double,
        centerHz: Double,
        halfWidthHz: Double,
        peakLinear: Double,
        flatTop: Bool
    ) {
        let n = linearPower.count
        let loIdx = max(0, Int(floor((centerHz - halfWidthHz - startHz) / binHz)))
        let hiIdx = min(n - 1, Int(ceil((centerHz + halfWidthHz - startHz) / binHz)))
        guard loIdx <= hiIdx else { return }
        let invHalf = 1.0 / max(1.0, halfWidthHz)
        for k in loIdx...hiIdx {
            let f = startHz + (Double(k) + 0.5) * binHz
            let norm = abs(f - centerHz) * invHalf
            guard norm <= 1.0 else { continue }
            let weight: Double
            if flatTop {
                weight = norm < 0.7 ? 1.0 : max(0, 0.5 * (1.0 + cos(.pi * (norm - 0.7) / 0.3)))
            } else {
                let g = exp(-3.5 * norm * norm)
                weight = g
            }
            linearPower[k] += peakLinear * weight
        }
    }

    private static func hashUnit(_ a: UInt64, _ b: UInt64) -> Double {
        var x = a &* 0x9E37_79B9_7F4A_7C15 ^ (b &* 0xBF58_476D_1CE4_E5B9)
        x ^= x >> 30
        x &*= 0xBF58_476D_1CE4_E5B9
        x ^= x >> 27
        x &*= 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x & 0x00FF_FFFF) / Double(0x0100_0000)
    }
}
