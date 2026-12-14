import Foundation

public struct NBFMSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    /// Peak frequency deviation in Hz (±2.5 kHz for 12.5 kHz channel, ±5.0 kHz for 25 kHz channel).
    public var deviationHz: Double = 5_000.0
    public var audioBandwidthHz: Double = 3_000.0
    /// Pre-emphasis / de-emphasis time constant in seconds (0 = off, 50e-6 = EU, 75e-6 = US).
    public var emphasisSeconds: Double = 75e-6
    /// Carrier squelch threshold in dBm (-130 = always open, -120...-10 = active squelch).
    public var squelchDB: Float = -130.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              deviationHz.isFinite, (1_000...8_000).contains(deviationHz),
              audioBandwidthHz.isFinite, (1_500...4_500).contains(audioBandwidthHz),
              emphasisSeconds.isFinite, (0...200e-6).contains(emphasisSeconds),
              squelchDB.isFinite, (-130...(-10)).contains(squelchDB),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + deviationHz + audioBandwidthHz + 1_000 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct NBFMDecodeSnapshot: Sendable, Equatable {
    public let rssiDB: Float
    public let squelchOpen: Bool
    public let squelchThresholdDB: Float

    public init(rssiDB: Float, squelchOpen: Bool, squelchThresholdDB: Float) {
        self.rssiDB = rssiDB
        self.squelchOpen = squelchOpen
        self.squelchThresholdDB = squelchThresholdDB
    }
}

public struct NBFMTransmitter: Sendable {
    public let settings: NBFMSettings
    private var audioLPF: TelevisionFIR
    private var interpFilter: TelevisionFIR
    private let preEmphasisAlpha: Float
    private var preEmphasisPrev: Float = 0
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: NBFMSettings = NBFMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let fs = Double(settings.audioSampleRate)
        self.audioLPF = TelevisionFIR(TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: fs, radius: 48))
        let ratio = Double(settings.oversampling)
        let interpKernel = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(interpKernel)
        if settings.emphasisSeconds > 0 {
            self.preEmphasisAlpha = Float(exp(-1.0 / (settings.emphasisSeconds * fs)))
        } else {
            self.preEmphasisAlpha = 0
        }
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        // Voice band-limiting followed by pre-emphasis and soft limiter
        let limited = audioLPF.process(audioPCM)
        var pre = [Float](repeating: 0, count: limited.count)
        let a = preEmphasisAlpha
        let invOneMinusA: Float = a > 0 ? (1.0 / max(1e-4, 1.0 - a)) : 1.0
        for idx in limited.indices {
            let x = limited[idx]
            let y: Float
            if a > 0 {
                y = (x - a * preEmphasisPrev) * invOneMinusA
                preEmphasisPrev = x
            } else {
                y = x
            }
            // Soft deviation limiter to prevent over-modulation splatter
            pre[idx] = max(-1.5, min(1.5, y))
        }

        var up = [Float](repeating: 0, count: iqCount)
        for n in pre.indices { up[n * ratio] = pre[n] }
        let shaped = interpFilter.process(up)

        var iOut = [Float](repeating: 0, count: iqCount)
        var qOut = [Float](repeating: 0, count: iqCount)
        let kPhase = 2.0 * Double.pi * settings.deviationHz / settings.iqSampleRate
        for idx in 0..<iqCount {
            phase = (phase + kPhase * Double(shaped[idx])).remainder(dividingBy: 2.0 * .pi)
            iOut[idx] = Float(cos(phase))
            qOut[idx] = Float(sin(phase))
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: iOut, q: qOut)
    }
}

public struct NBFMReceiver: Sendable {
    public let settings: NBFMSettings
    private var ifFilterI: TelevisionFIR
    private var ifFilterQ: TelevisionFIR
    private var audioLPF: TelevisionFIR
    private let deEmphasisAlpha: Float
    private var deEmphasisState: Float = 0
    private var tunePhase = 0.0
    private var prevI: Float = 1
    private var prevQ: Float = 0
    private var smoothedPower: Float = 0
    private var squelchOpenState = true
    private var squelchGain: Float = 1
    private var cursor: Int64 = 0

    public private(set) var decodeSnapshot: NBFMDecodeSnapshot

    public init(settings: NBFMSettings = NBFMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, settings.deviationHz + settings.audioBandwidthHz + 1_000)
        let ifKernel = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 48)
        self.ifFilterI = TelevisionFIR(ifKernel)
        self.ifFilterQ = TelevisionFIR(ifKernel)
        let audioKernel = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: 64)
        self.audioLPF = TelevisionFIR(audioKernel)
        if settings.emphasisSeconds > 0 {
            self.deEmphasisAlpha = Float(exp(-1.0 / (settings.emphasisSeconds * Double(settings.audioSampleRate))))
        } else {
            self.deEmphasisAlpha = 0
        }
        let alwaysOpen = settings.squelchDB <= -129.5
        self.squelchOpenState = alwaysOpen
        self.squelchGain = alwaysOpen ? 1 : 0
        self.decodeSnapshot = NBFMDecodeSnapshot(rssiDB: -140, squelchOpen: alwaysOpen, squelchThresholdDB: settings.squelchDB)
    }

    public mutating func receive(_ iq: FMIQ, rssiOffsetDB: Float = 0) throws -> [Float] {
        guard iq.sampleRate == settings.iqSampleRate,
              iq.i.count == iq.q.count,
              iq.i.count % settings.oversampling == 0,
              iq.i.allSatisfy(\.isFinite), iq.q.allSatisfy(\.isFinite) else {
            throw FMError.invalidSignal
        }
        guard iq.firstSampleIndex == cursor else { throw FMError.discontinuity }
        let n = iq.i.count
        guard n > 0 else { return [] }

        var shiftedI = iq.i
        var shiftedQ = iq.q
        if settings.tuningOffsetHz != 0 {
            let step = -2.0 * Double.pi * settings.tuningOffsetHz / settings.iqSampleRate
            for k in 0..<n {
                let c = Float(cos(tunePhase)), s = Float(sin(tunePhase))
                let ii = iq.i[k], qq = iq.q[k]
                shiftedI[k] = ii * c - qq * s
                shiftedQ[k] = ii * s + qq * c
                tunePhase = (tunePhase + step).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let fi = ifFilterI.process(shiftedI)
        let fq = ifFilterQ.process(shiftedQ)

        // Polar discriminator + IF power estimate for RSSI / Squelch
        var disc = [Float](repeating: 0, count: n)
        let scale = Float(settings.iqSampleRate / (2.0 * Double.pi * settings.deviationHz))
        var powerSum: Float = 0
        for k in 0..<n {
            let ci = fi[k], cq = fq[k]
            powerSum += ci * ci + cq * cq
            let re = ci * prevI + cq * prevQ
            let im = cq * prevI - ci * prevQ
            let magSq = re * re + im * im
            disc[k] = magSq > 1e-18 ? atan2(im, re) * scale : 0
            prevI = ci
            prevQ = cq
        }
        let blockPower = powerSum / Float(n)
        // Fast attack / responsive release so squelch closes cleanly within ~80 ms when carrier drops
        smoothedPower = smoothedPower == 0 ? blockPower : (blockPower > smoothedPower
            ? (smoothedPower * 0.25 + blockPower * 0.75)
            : (smoothedPower * 0.30 + blockPower * 0.70))
        let rssiDB = 10.0 * log10(max(smoothedPower, 1e-18)) + rssiOffsetDB

        // Hysteresis squelch decision (2 dB hysteresis)
        if settings.squelchDB <= -129.5 {
            squelchOpenState = true
        } else if squelchOpenState {
            if rssiDB < settings.squelchDB - 2.0 { squelchOpenState = false }
        } else {
            if rssiDB >= settings.squelchDB { squelchOpenState = true }
        }
        decodeSnapshot = NBFMDecodeSnapshot(
            rssiDB: max(-140, min(20, rssiDB)),
            squelchOpen: squelchOpenState,
            squelchThresholdDB: settings.squelchDB
        )

        let filtered = audioLPF.process(disc)
        let ratio = settings.oversampling
        let outCount = n / ratio
        var audio = [Float](repeating: 0, count: outCount)
        let a = deEmphasisAlpha
        let targetGain: Float = squelchOpenState ? 1.0 : 0.0
        let rampStep: Float = 1.0 / max(1.0, Float(settings.audioSampleRate) * 0.005) // 5 ms smooth gate
        for k in 0..<outCount {
            let raw = filtered[k * ratio]
            let de: Float
            if a > 0 {
                deEmphasisState = (1.0 - a) * raw + a * deEmphasisState
                de = deEmphasisState
            } else {
                de = raw
            }
            if squelchGain < targetGain {
                squelchGain = min(targetGain, squelchGain + rampStep)
            } else if squelchGain > targetGain {
                squelchGain = max(targetGain, squelchGain - rampStep)
            }
            audio[k] = de * squelchGain
        }
        cursor += Int64(n)
        return audio
    }
}

public struct NBFMEngine: Sendable {
    public let settings: NBFMSettings
    public init(settings: NBFMSettings = NBFMSettings()) throws {
        try settings.validate()
        self.settings = settings
    }

    public func roundTrip(_ audioPCM: [Float]) throws -> [Float] {
        var tx = try NBFMTransmitter(settings: settings)
        var rx = try NBFMReceiver(settings: settings)
        let iq = try tx.transmit(audioPCM)
        return try rx.receive(iq)
    }
}
