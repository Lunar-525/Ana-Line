import Foundation

// MARK: - PWM (Pulse Width Modulation)

public struct PWMSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    /// Pulse repetition frequency (sampling / carrier frame rate) in Hz.
    public var pulseRateHz: Double = 8_000.0
    /// Modulation depth (0.1...0.85); maps m in [-1, 1] to duty cycle 0.5 ± 0.5 * depth.
    public var modulationDepth: Double = 0.70
    public var audioBandwidthHz: Double = 3_000.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              pulseRateHz.isFinite, (4_000...16_000).contains(pulseRateHz),
              modulationDepth.isFinite, (0.1...0.85).contains(modulationDepth),
              audioBandwidthHz.isFinite, (800...6_000).contains(audioBandwidthHz),
              audioBandwidthHz < pulseRateHz * 0.45,
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + min(iqSampleRate * 0.44, pulseRateHz * 3.5) < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct PWMTransmitter: Sendable {
    public let settings: PWMSettings
    private var interpFilter: TelevisionFIR
    private var rfFilter: TelevisionFIR
    private var sawPhase = 0.0
    private var cursor: Int64 = 0

    public init(settings: PWMSettings = PWMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let interpKernel = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(interpKernel)
        let rfCutoff = min(settings.iqSampleRate * 0.44, settings.pulseRateHz * 3.5)
        self.rfFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(rfCutoff, rate: settings.iqSampleRate, radius: 32))
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in audioPCM.indices { up[n * ratio] = audioPCM[n] }
        let mod = interpFilter.process(up)

        var pulses = [Float](repeating: 0, count: iqCount)
        let du = settings.pulseRateHz / settings.iqSampleRate
        let halfDepth = 0.5 * settings.modulationDepth
        for idx in 0..<iqCount {
            let m = max(-1.0, min(1.0, Double(mod[idx])))
            let duty = 0.5 + halfDepth * m
            // Fractional-sample anti-aliased edge for exact sub-sample duty cycle resolution
            let u0 = sawPhase
            let u1 = u0 + du
            let val: Double
            if u1 <= duty {
                val = 1.0
            } else if u0 >= duty {
                val = 0.0
            } else {
                val = (duty - u0) / du
            }
            pulses[idx] = Float(val)
            sawPhase = u1 >= 1.0 ? (u1 - floor(u1)) : u1
        }
        let shapedI = rfFilter.process(pulses)
        let zeroQ = [Float](repeating: 0, count: iqCount)
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: shapedI, q: zeroQ)
    }
}

public struct PWMReceiver: Sendable {
    public let settings: PWMSettings
    private var ifFilterI: TelevisionFIR
    private var ifFilterQ: TelevisionFIR
    private var audioLPF: TelevisionFIR
    private var tunePhase = 0.0
    private var dcPrevX: Float = 0
    private var dcPrevY: Float = 0
    private let dcAlpha: Float
    private var cursor: Int64 = 0

    public init(settings: PWMSettings = PWMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.44, settings.pulseRateHz * 3.8)
        let ifKernel = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 32)
        self.ifFilterI = TelevisionFIR(ifKernel)
        self.ifFilterQ = TelevisionFIR(ifKernel)
        self.audioLPF = TelevisionFIR(TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: 64))
        self.dcAlpha = Float(exp(-2.0 * Double.pi * 20.0 / Double(settings.audioSampleRate)))
    }

    public mutating func receive(_ iq: FMIQ) throws -> [Float] {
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
        var env = [Float](repeating: 0, count: n)
        for k in 0..<n {
            env[k] = hypot(fi[k], fq[k])
        }
        let lp = audioLPF.process(env)
        let ratio = settings.oversampling
        let outCount = n / ratio
        var audio = [Float](repeating: 0, count: outCount)
        let gain = Float(2.0 / settings.modulationDepth)
        for k in 0..<outCount {
            let x = lp[k * ratio]
            let y = x - dcPrevX + dcAlpha * dcPrevY
            dcPrevX = x
            dcPrevY = y
            audio[k] = y * gain
        }
        cursor += Int64(n)
        return audio
    }
}

public struct PWMEngine: Sendable {
    public let settings: PWMSettings
    public init(settings: PWMSettings = PWMSettings()) throws {
        try settings.validate()
        self.settings = settings
    }

    public func roundTrip(_ audioPCM: [Float]) throws -> [Float] {
        var tx = try PWMTransmitter(settings: settings)
        var rx = try PWMReceiver(settings: settings)
        let iq = try tx.transmit(audioPCM)
        return try rx.receive(iq)
    }
}

// MARK: - PPM (Pulse Position Modulation)

public struct PPMSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    /// Pulse frame rate in Hz.
    public var pulseRateHz: Double = 6_000.0
    /// Position modulation depth (0.1...0.85); shifts pulse center within ±0.30 * depth of the frame.
    public var positionDepth: Double = 0.70
    /// Raised-cosine pulse width as a fraction of one frame period (0.08...0.30).
    public var pulseWidthFraction: Double = 0.16
    public var audioBandwidthHz: Double = 2_400.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              pulseRateHz.isFinite, (3_000...12_000).contains(pulseRateHz),
              positionDepth.isFinite, (0.1...0.85).contains(positionDepth),
              pulseWidthFraction.isFinite, (0.08...0.30).contains(pulseWidthFraction),
              audioBandwidthHz.isFinite, (800...5_000).contains(audioBandwidthHz),
              audioBandwidthHz < pulseRateHz * 0.45,
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + min(iqSampleRate * 0.44, pulseRateHz * 4.2) < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct PPMTransmitter: Sendable {
    public let settings: PPMSettings
    private var interpFilter: TelevisionFIR
    private var rfFilter: TelevisionFIR
    private var framePhase = 0.0
    private var heldCenter = 0.5
    private var cursor: Int64 = 0

    public init(settings: PPMSettings = PPMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let interpKernel = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(interpKernel)
        let rfCutoff = min(settings.iqSampleRate * 0.44, settings.pulseRateHz * 4.2)
        self.rfFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(rfCutoff, rate: settings.iqSampleRate, radius: 32))
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in audioPCM.indices { up[n * ratio] = audioPCM[n] }
        let mod = interpFilter.process(up)

        var pulses = [Float](repeating: 0, count: iqCount)
        let du = settings.pulseRateHz / settings.iqSampleRate
        let halfWidth = settings.pulseWidthFraction * 0.5
        let maxShift = 0.30 * settings.positionDepth
        for idx in 0..<iqCount {
            if framePhase < du {
                let m = max(-1.0, min(1.0, Double(mod[idx])))
                heldCenter = 0.5 + maxShift * m
            }
            let dist = abs(framePhase - heldCenter)
            if dist < halfWidth {
                pulses[idx] = Float(0.5 * (1.0 + cos(Double.pi * dist / halfWidth)))
            } else {
                pulses[idx] = 0
            }
            framePhase += du
            if framePhase >= 1.0 {
                framePhase -= floor(framePhase)
            }
        }
        let shapedI = rfFilter.process(pulses)
        let zeroQ = [Float](repeating: 0, count: iqCount)
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: shapedI, q: zeroQ)
    }
}

public struct PPMReceiver: Sendable {
    public let settings: PPMSettings
    private var ifFilterI: TelevisionFIR
    private var ifFilterQ: TelevisionFIR
    private var audioLPF: TelevisionFIR
    private var tunePhase = 0.0
    private var framePhase = 0.0
    private var sumSin = 0.0
    private var sumCos = 0.0
    private var sumWeight = 0.0
    private var meanDelta = 0.0
    private var heldDecoded: Float = 0
    private var dcPrevX: Float = 0
    private var dcPrevY: Float = 0
    private let dcAlpha: Float
    private var cursor: Int64 = 0

    public init(settings: PPMSettings = PPMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.44, settings.pulseRateHz * 4.2)
        let ifKernel = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 32)
        self.ifFilterI = TelevisionFIR(ifKernel)
        self.ifFilterQ = TelevisionFIR(ifKernel)
        self.audioLPF = TelevisionFIR(TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: 64))
        self.dcAlpha = Float(exp(-2.0 * Double.pi * 20.0 / Double(settings.audioSampleRate)))
    }

    public mutating func receive(_ iq: FMIQ) throws -> [Float] {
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

        var decodedIQ = [Float](repeating: 0, count: n)
        let du = settings.pulseRateHz / settings.iqSampleRate
        let invScale = 1.0 / (0.30 * settings.positionDepth)

        for k in 0..<n {
            let env = Double(hypot(fi[k], fq[k]))
            // Square envelope slightly to emphasize the pulse peak over background noise
            let w = env * env
            let angle = 2.0 * Double.pi * framePhase
            sumSin += w * sin(angle)
            sumCos += w * cos(angle)
            sumWeight += w
            decodedIQ[k] = heldDecoded

            framePhase += du
            if framePhase >= 1.0 {
                framePhase -= floor(framePhase)
                if sumWeight > 1e-8 {
                    // Circular centroid relative to frame center u = 0.5
                    let delta = atan2(-sumSin, -sumCos) / (2.0 * Double.pi)
                    meanDelta += 0.025 * (delta - meanDelta)
                    heldDecoded = Float(max(-1.5, min(1.5, (delta - meanDelta) * invScale)))
                    // Gently center the pulse away from the 0/1 frame boundary under arbitrary RF delay
                    if abs(meanDelta) > 0.04 {
                        let nudge = 0.12 * meanDelta
                        framePhase -= nudge
                        if framePhase < 0 { framePhase += 1.0 }
                        if framePhase >= 1.0 { framePhase -= 1.0 }
                        meanDelta -= nudge
                    }
                } else {
                    heldDecoded *= 0.85
                }
                sumSin = 0
                sumCos = 0
                sumWeight = 0
            }
        }

        let lp = audioLPF.process(decodedIQ)
        let ratio = settings.oversampling
        let outCount = n / ratio
        var audio = [Float](repeating: 0, count: outCount)
        for k in 0..<outCount {
            let x = lp[k * ratio]
            let y = x - dcPrevX + dcAlpha * dcPrevY
            dcPrevX = x
            dcPrevY = y
            audio[k] = y
        }
        cursor += Int64(n)
        return audio
    }
}

public struct PPMEngine: Sendable {
    public let settings: PPMSettings
    public init(settings: PPMSettings = PPMSettings()) throws {
        try settings.validate()
        self.settings = settings
    }

    public func roundTrip(_ audioPCM: [Float]) throws -> [Float] {
        var tx = try PPMTransmitter(settings: settings)
        var rx = try PPMReceiver(settings: settings)
        let iq = try tx.transmit(audioPCM)
        return try rx.receive(iq)
    }
}
