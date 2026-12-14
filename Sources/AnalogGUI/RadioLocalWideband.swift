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
        let noiseFigureDB: Double
        let antenna: RadioAntennaSettings?

        init(xKm: Double, yKm: Double, heightM: Double, gainDB: Double,
             noiseFigureDB: Double = Double(RadioRFCalibration.defaultRXNoiseFigureDB),
             antenna: RadioAntennaSettings?) {
            self.xKm = xKm; self.yKm = yKm; self.heightM = heightM
            self.gainDB = gainDB; self.noiseFigureDB = noiseFigureDB; self.antenna = antenna
        }
    }

    /// Synthesizes a 1024-bin wideband RF spectrum over `[centerHz - spanHz/2, centerHz + spanHz/2]`
    /// calibrated in antenna-port dBm, using the exact shared propagation, terrain diffraction,
    /// weather, antenna gain, ITU-R external noise + kTB*NF floor, and live TX / Interferer waveforms.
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

        // 1. Calibrated ITU-R external + thermal k*T*B*NF noise floor per bin (dBm).
        var linearPower = [Double](repeating: 0, count: n)
        let tempC: Double? = settings.propagation.weather.enabled ? Double(settings.propagation.weather.temperatureC) : nil
        // Cap effective RBW for wideband panorama noise floor at 10 kHz so multi-GHz spans don't drown signals.
        let rbwHz = min(10_000.0, max(500.0, binHz))
        for k in 0..<n {
            let f = startHz + (Double(k) + 0.5) * binHz
            let noiseDBm = RadioRFCalibration.totalNoisePowerDBm(
                ambientPSDDBmPerHz: Double(settings.ambientNoiseDBmPerHz),
                frequencyHz: f,
                bandwidthHz: rbwHz,
                temperatureC: tempC,
                noiseFigureDB: observer.noiseFigureDB
            )
            let jitter = (hashUnit(UInt64(k), frameSeed) - 0.5) * 4.5
            linearPower[k] = pow(10.0, (noiseDBm + jitter) / 10.0)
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
            let rxPowerDB = Double(tx.powerDBm) + report.pathGainDB + antGain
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
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: jam.antenna, txHeightM: jam.heightM,
                rxAntenna: observer.antenna, rxHeightM: observer.heightM,
                frequencyHz: jam.carrierHz, path: report
            )
            let rxPowerDB = Double(jam.powerDBm) + report.pathGainDB + antGain
            let amEnv = jam.amDepth > 0.001
                ? (1.0 - jam.amDepth * 0.5 * (1.0 - cos(2.0 * .pi * max(0.2, jam.modRateHz) * time + Double(idx))))
                : 1.0
            let driftOff = jam.driftHz > 0.5
                ? jam.driftHz * (0.65 * sin(2.0 * .pi * 0.17 * time + Double(idx)) + 0.35 * sin(2.0 * .pi * 0.43 * time))
                : 0.0
            let center = jam.carrierHz + driftOff
            let peakLin = pow(10.0, rxPowerDB / 10.0) * max(0.08, amEnv * amEnv)
            let rate = max(0.05, jam.rateHz)
            let duty = min(1.0, max(0.02, jam.dutyCycle))
            let tilt = Double(jam.spectralTiltDB)

            func sweepNorm(_ cycleFrac: Double, cycleIndex: Int64) -> Double {
                switch jam.sweepMode {
                case .up: return cycleFrac - 0.5
                case .down: return 0.5 - cycleFrac
                case .triangle: return (cycleFrac < 0.5 ? cycleFrac * 2.0 : 2.0 - cycleFrac * 2.0) - 0.5
                case .random:
                    let a = hashUnit(UInt64(bitPattern: cycleIndex), UInt64(idx + 71)) - 0.5
                    let b = hashUnit(UInt64(bitPattern: cycleIndex + 1), UInt64(idx + 71)) - 0.5
                    return a + (b - a) * cycleFrac
                }
            }

            switch jam.kind {
            case .cwTone:
                let fmOff = jam.fmDeviationHz > 1 ? jam.fmDeviationHz * sin(2.0 * .pi * rate * time) : 0
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: center + fmOff, halfWidthHz: max(1_500, binHz * 1.1),
                              peakLinear: peakLin, flatTop: false)

            case .bandNoise:
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: center, halfWidthHz: visualHalfBW,
                              peakLinear: peakLin * 0.45, flatTop: true, tiltDB: tilt)

            case .sweepChirp:
                let cyc = time * rate + Double(idx) * 0.17
                let cIdx = Int64(floor(cyc))
                let phase = cyc - floor(cyc)
                let sweepFreq = center + sweepNorm(phase, cycleIndex: cIdx) * bw
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: sweepFreq, halfWidthHz: max(bw * 0.06, binHz * 1.3),
                              peakLinear: peakLin, flatTop: false)

            case .freqHopper:
                let channels = max(2, min(32, jam.lineCount))
                let hopPos = time * rate + Double(idx) * 0.29
                let hopIdx = Int64(floor(hopPos))
                let hopFrac = hopPos - floor(hopPos)
                if hopFrac <= duty {
                    let chan: Int
                    switch jam.sweepMode {
                    case .up: chan = Int(((hopIdx % Int64(channels)) + Int64(channels)) % Int64(channels))
                    case .down: chan = (channels - 1) - Int(((hopIdx % Int64(channels)) + Int64(channels)) % Int64(channels))
                    case .triangle:
                        let span2 = max(1, 2 * (channels - 1))
                        let p = Int(((hopIdx % Int64(span2)) + Int64(span2)) % Int64(span2))
                        chan = p < channels ? p : span2 - p
                    case .random:
                        chan = Int(floor(hashUnit(UInt64(bitPattern: hopIdx), UInt64(idx + 131)) * Double(channels))) % channels
                    }
                    let step = bw / Double(max(1, channels - 1))
                    let hopFreq = center - bw * 0.5 + Double(chan) * step
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: hopFreq, halfWidthHz: max(step * 0.35, binHz * 1.2),
                                  peakLinear: peakLin * 0.95, flatTop: false)
                }

            case .multiToneJam:
                let lines = max(2, min(16, jam.lineCount))
                let wobble = jam.fmDeviationHz * 0.45 * sin(2.0 * .pi * rate * time)
                for k in 0..<lines {
                    let norm = Double(k) / Double(max(1, lines - 1)) - 0.5
                    let skew = (hashUnit(UInt64(k + 17), UInt64(idx + 53)) - 0.5) * 0.3 / Double(lines)
                    let f = center + (norm + skew) * bw + ((k % 2 == 0) ? wobble : -wobble)
                    let pulse = 0.55 + 0.45 * sin(2.0 * .pi * rate * time + Double(k) * 1.618)
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(bw / Double(lines * 4), binHz * 1.0),
                                  peakLinear: peakLin * 0.5 * pulse, flatTop: false)
                }

            case .bubbleJammer:
                let stepPos = time * rate + Double(idx) * 0.41
                let stepIdx = Int64(floor(stepPos))
                let frac = stepPos - floor(stepPos)
                let u0 = hashUnit(UInt64(bitPattern: stepIdx), UInt64(idx + 211)) - 0.5
                let u1 = hashUnit(UInt64(bitPattern: stepIdx + 1), UInt64(idx + 211)) - 0.5
                let f = center + (u0 + (u1 - u0) * frac) * bw
                let env = frac <= duty ? (0.35 + 0.65 * sin(.pi * frac / max(0.05, duty))) : 0.15
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: f, halfWidthHz: max(bw * 0.16, binHz * 1.3),
                              peakLinear: peakLin * env, flatTop: false)

            case .combNoise:
                let teeth = max(2, min(12, jam.lineCount))
                let step = bw / Double(max(1, teeth - 1))
                for t in 0..<teeth {
                    let f = center - bw * 0.5 + Double(t) * step
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(step * 0.24, binHz * 1.1),
                                  peakLinear: peakLin * 0.45, flatTop: true)
                }

            case .pulseRadar:
                let cycle = (time * rate + Double(idx) * 0.23).truncatingRemainder(dividingBy: 1.0)
                if cycle < max(0.08, duty) {
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: center, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.85, flatTop: true, tiltDB: tilt)
                }

            case .othrWoodpecker:
                let cyc = time * rate + Double(idx) * 0.19
                let cIdx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                if frac < max(0.10, duty) {
                    let u = frac / max(0.10, duty)
                    let sweepF = center + sweepNorm(u, cycleIndex: cIdx) * bw
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: center, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.42, flatTop: true, tiltDB: tilt)
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: sweepF, halfWidthHz: max(bw * 0.14, binHz * 1.3),
                                  peakLinear: peakLin * 0.85, flatTop: false)
                }

            case .ionosonde:
                let cyc = time * rate + Double(idx) * 0.11
                let cIdx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                if frac < duty {
                    let u = frac / max(0.05, duty)
                    let f = center + sweepNorm(u, cycleIndex: cIdx) * bw
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(bw * 0.04, binHz * 1.2),
                                  peakLinear: peakLin, flatTop: false)
                }

            case .combSpurs:
                let teeth = max(2, min(24, jam.lineCount))
                let step = bw / Double(max(1, teeth - 1))
                for t in 0..<teeth {
                    let norm = Double(t) / Double(max(1, teeth - 1)) - 0.5
                    let tiltMul = pow(10.0, (tilt * norm) / 10.0)
                    let f = center - bw * 0.5 + Double(t) * step
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(step * 0.10, binHz * 1.0),
                                  peakLinear: peakLin * 0.55 * tiltMul, flatTop: false)
                }

            case .smpsHum:
                let teeth = max(2, min(16, jam.lineCount))
                let step = bw / Double(max(1, teeth - 1))
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: center, halfWidthHz: visualHalfBW,
                              peakLinear: peakLin * 0.12, flatTop: true, tiltDB: tilt)
                for t in 0..<teeth {
                    let norm = Double(t) / Double(max(1, teeth - 1)) - 0.5
                    let tiltMul = pow(10.0, (tilt * norm) / 10.0)
                    let f = center - bw * 0.5 + Double(t) * step
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: f, halfWidthHz: max(step * 0.16, binHz * 1.15),
                                  peakLinear: peakLin * 0.52 * tiltMul, flatTop: false)
                }

            case .powerLineArc:
                let burstHz = max(10.0, jam.modRateHz * 2.0)
                let cycle = (time * burstHz + Double(idx) * 0.37).truncatingRemainder(dividingBy: 1.0)
                let scale = cycle < max(0.15, duty) ? 0.72 : 0.12
                depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                              centerHz: center, halfWidthHz: visualHalfBW,
                              peakLinear: peakLin * scale, flatTop: true, tiltDB: tilt)

            case .plcBroadband:
                let cycle = (time * rate + Double(idx) * 0.21).truncatingRemainder(dividingBy: 1.0)
                let activeMul = cycle < duty ? 0.52 : 0.06
                let notchCount = max(1, min(4, jam.lineCount / 3))
                let notchOffsets: [Double] = {
                    switch notchCount {
                    case 1: return [0.0]
                    case 2: return [-0.28, 0.24]
                    case 3: return [-0.28, -0.03, 0.24]
                    default: return [-0.28, -0.03, 0.24, 0.38]
                    }
                }()
                let loIdx = max(0, Int(floor((center - visualHalfBW - startHz) / binHz)))
                let hiIdx = min(n - 1, Int(ceil((center + visualHalfBW - startHz) / binHz)))
                if loIdx <= hiIdx {
                    let invHalf = 1.0 / max(1.0, visualHalfBW)
                    for k in loIdx...hiIdx {
                        let f = startHz + (Double(k) + 0.5) * binHz
                        let rel = (f - center) * invHalf
                        guard abs(rel) <= 1.0 else { continue }
                        let edge = abs(rel) < 0.85 ? 1.0 : max(0, 0.5 * (1.0 + cos(.pi * (abs(rel) - 0.85) / 0.15)))
                        var notchMask = 1.0
                        for nOff in notchOffsets {
                            let d = abs((f - center) / max(1.0, bw) - nOff)
                            if d < 0.045 { notchMask *= max(0.03, d / 0.045) }
                        }
                        let tiltMul = pow(10.0, (tilt * (rel * 0.5)) / 10.0)
                        linearPower[k] += peakLin * activeMul * edge * notchMask * tiltMul
                    }
                }

            case .ignitionSpark:
                let cycle = (time * rate + Double(idx) * 0.43).truncatingRemainder(dividingBy: 1.0)
                if cycle < max(0.12, duty) {
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: center, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.65, flatTop: true, tiltDB: tilt)
                }

            case .microwaveOven:
                let mainsHz = max(10.0, jam.modRateHz)
                let cycle = (time * mainsHz + Double(idx) * 0.29).truncatingRemainder(dividingBy: 1.0)
                if cycle < duty {
                    let u = cycle / max(0.05, duty)
                    let arch = sin(.pi * u)
                    let pushF = center + (arch - 0.5) * bw * 0.85
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: center, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.30 * arch, flatTop: true)
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: pushF, halfWidthHz: max(bw * 0.22, binHz * 1.4),
                                  peakLinear: peakLin * 0.85 * arch, flatTop: false)
                }

            case .broadbandImpulse:
                let cycle = (time * rate + Double(idx) * 0.31).truncatingRemainder(dividingBy: 1.0)
                if cycle < max(0.12, duty) {
                    depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                                  centerHz: center, halfWidthHz: visualHalfBW,
                                  peakLinear: peakLin * 0.7, flatTop: true, tiltDB: tilt)
                }
            }
        }

        // 3b. All active terrestrial analog TV broadcast transmitters (TVT1–TVT2):
        // authentic 6 MHz (NTSC-M) / 8 MHz (PAL-D/K) VSB-AM vision + chroma + FM sound silhouette.
        for (idx, tv) in settings.tvTransmitters.enumerated() where tv.enabled {
            let chLo = tv.channelLowerHz - binHz * 2
            let chHi = tv.channelUpperHz + binHz * 2
            guard chHi >= startHz && chLo <= endHz else { continue }

            let report = RadioPropagationModel.evaluate(
                txXKm: tv.positionKm, txYKm: tv.positionYKm, txHeightM: tv.heightM,
                rxXKm: observer.xKm, rxYKm: observer.yKm, rxHeightM: observer.heightM,
                frequencyHz: tv.carrierHz, settings: settings.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: tv.antenna, txHeightM: tv.heightM,
                rxAntenna: observer.antenna, rxHeightM: observer.heightM,
                frequencyHz: tv.carrierHz, path: report
            )
            let rxPowerDB = Double(tv.powerDBm) + report.pathGainDB + antGain
            let fieldPulse = 0.90 + 0.10 * sin(2.0 * .pi * (tv.system.video.frameRate * 2.0) * time + Double(idx))
            let peakLin = pow(10.0, rxPowerDB / 10.0) * fieldPulse

            // 1) Vision carrier spike
            depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                          centerHz: tv.carrierHz, halfWidthHz: max(120_000, binHz * 1.3),
                          peakLinear: peakLin, flatTop: false)
            // 2) Lower vestigial sideband (-0.75 MHz ... 0)
            depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                          centerHz: tv.carrierHz - 375_000, halfWidthHz: max(375_000, binHz * 1.2),
                          peakLinear: peakLin * 0.22, flatTop: true, tiltDB: 6.0)
            // 3) Upper luminance VSB video sideband (0 ... +4.2 / +6.0 MHz)
            let videoBW = tv.system.videoMHz * 1_000_000.0
            depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                          centerHz: tv.carrierHz + videoBW * 0.5, halfWidthHz: max(videoBW * 0.5, binHz * 1.4),
                          peakLinear: peakLin * 0.16, flatTop: true, tiltDB: -8.0)
            // 4) Chroma subcarrier (+3.58 / +4.43 MHz)
            depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                          centerHz: tv.chromaSubcarrierHz, halfWidthHz: max(220_000, binHz * 1.2),
                          peakLinear: peakLin * 0.24, flatTop: false)
            // 5) FM sound carrier (+4.5 / +6.5 MHz, -10 dB relative to vision peak)
            depositSignal(into: &linearPower, startHz: startHz, binHz: binHz,
                          centerHz: tv.soundCarrierHz, halfWidthHz: max(100_000, binHz * 1.25),
                          peakLinear: peakLin * 0.35, flatTop: false)
        }

        // 4. Convert summed linear power (mW) back to calibrated antenna-port dBm.
        let floorDB = Double(RadioRFCalibration.spectrumFloorDBm)
        let ceilDB = Double(RadioRFCalibration.spectrumCeilingDBm)
        var powerDB = [Float](repeating: RadioRFCalibration.spectrumFloorDBm, count: n)
        for k in 0..<n {
            let db = 10.0 * log10(max(1e-18, linearPower[k]))
            powerDB[k] = Float(min(ceilDB, max(floorDB, db)))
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
        flatTop: Bool,
        tiltDB: Double = 0
    ) {
        let n = linearPower.count
        let loIdx = max(0, Int(floor((centerHz - halfWidthHz - startHz) / binHz)))
        let hiIdx = min(n - 1, Int(ceil((centerHz + halfWidthHz - startHz) / binHz)))
        guard loIdx <= hiIdx else { return }
        let invHalf = 1.0 / max(1.0, halfWidthHz)
        for k in loIdx...hiIdx {
            let f = startHz + (Double(k) + 0.5) * binHz
            let signedNorm = (f - centerHz) * invHalf
            let norm = abs(signedNorm)
            guard norm <= 1.0 else { continue }
            let weight: Double
            if flatTop {
                weight = norm < 0.7 ? 1.0 : max(0, 0.5 * (1.0 + cos(.pi * (norm - 0.7) / 0.3)))
            } else {
                weight = exp(-3.5 * norm * norm)
            }
            let tiltMul = abs(tiltDB) > 0.1 ? pow(10.0, (tiltDB * (signedNorm * 0.5)) / 10.0) : 1.0
            linearPower[k] += peakLinear * weight * tiltMul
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
