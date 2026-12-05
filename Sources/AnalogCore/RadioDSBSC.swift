import Foundation

public struct DSBSCSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var audioBandwidthHz: Double = 5_000.0
    public var costasEnabled: Bool = true
    public var loopBandwidthHz: Double = 25.0
    public var manualPhaseDeg: Double = 0.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              audioBandwidthHz.isFinite, (1_000...15_000).contains(audioBandwidthHz),
              loopBandwidthHz.isFinite, (2...150).contains(loopBandwidthHz),
              manualPhaseDeg.isFinite, (-180...180).contains(manualPhaseDeg),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + audioBandwidthHz < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct DSBSCDecodeSnapshot: Sendable, Equatable {
    public let costasLocked: Bool
    public let carrierOffsetHz: Double
    public let phaseErrorDeg: Double
    public let signalStrength: Float

    public init(costasLocked: Bool = false, carrierOffsetHz: Double = 0, phaseErrorDeg: Double = 0, signalStrength: Float = 0) {
        self.costasLocked = costasLocked
        self.carrierOffsetHz = carrierOffsetHz
        self.phaseErrorDeg = phaseErrorDeg
        self.signalStrength = signalStrength
    }
}

/// Pure Double-Sideband Suppressed Carrier (DSB-SC) modulator: zero carrier, symmetric USB + LSB.
public struct DSBSCTransmitter: Sendable {
    public let settings: DSBSCSettings
    private var interpFilter: TelevisionFIR
    private var cursor: Int64 = 0

    public init(settings: DSBSCSettings = DSBSCSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let k = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(k)
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in audioPCM.indices {
            up[n * ratio] = audioPCM[n]
        }
        let shaped = interpFilter.process(up)
        // Pure DSB-SC at zero-IF: I = m(t), Q = 0 (no DC carrier offset!)
        let outQ = [Float](repeating: 0, count: iqCount)
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: shaped, q: outQ)
    }
}

/// DSB-SC synchronous receiver with 2nd-order Costas Loop carrier recovery (180°-invariant phase lock).
public struct DSBSCReceiver: Sendable {
    public let settings: DSBSCSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var cursor: Int64 = 0

    // Costas Loop state
    private var loopPhase = 0.0
    private var loopFreqHz = 0.0
    private var armI = 0.0
    private var armQ = 0.0
    private var powerI = 0.0
    private var powerQ = 0.0
    private var phaseErrSmooth = 0.0

    public var decoded: DSBSCDecodeSnapshot {
        let total = powerI + powerQ
        let lockMetric = total > 1e-6 ? (powerI - powerQ) / total : 0
        return DSBSCDecodeSnapshot(
            costasLocked: settings.costasEnabled && total > 1e-5 && lockMetric > 0.55,
            carrierOffsetHz: loopFreqHz,
            phaseErrorDeg: phaseErrSmooth * 180.0 / Double.pi,
            signalStrength: Float(min(1.0, sqrt(total) * 3.0))
        )
    }

    public init(settings: DSBSCSettings = DSBSCSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, settings.audioBandwidthHz + 600)
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 96)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            settings.audioBandwidthHz,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
    }

    public mutating func receive(_ iq: FMIQ) throws -> [Float] {
        guard iq.sampleRate == settings.iqSampleRate, iq.i.count == iq.q.count,
              iq.i.allSatisfy(\.isFinite), iq.q.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        guard iq.firstSampleIndex == cursor else { throw FMError.discontinuity }
        guard !iq.i.isEmpty else { return [] }

        var tunedI = iq.i, tunedQ = iq.q
        let iqRate = settings.iqSampleRate
        let tuneStep = -2.0 * Double.pi * settings.tuningOffsetHz / iqRate
        if settings.tuningOffsetHz != 0 {
            for n in tunedI.indices {
                let a = Double(tunedI[n]), b = Double(tunedQ[n])
                let c = cos(tunerPhase), s = sin(tunerPhase)
                tunedI[n] = Float(a * c - b * s)
                tunedQ[n] = Float(a * s + b * c)
                tunerPhase = (tunerPhase + tuneStep).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let fi = ifI.process(tunedI)
        let fq = ifQ.process(tunedQ)

        // 2nd-order critically damped Costas loop gains
        let omegaN = 2.0 * Double.pi * settings.loopBandwidthHz / iqRate
        let kp = 1.414 * omegaN
        let kiHz = (omegaN * omegaN) * iqRate / (2.0 * Double.pi)
        let armAlpha = min(0.5, 2.0 * Double.pi * min(4_000, settings.audioBandwidthHz) / iqRate)
        let manualRad = settings.manualPhaseDeg * Double.pi / 180.0

        var demod = [Float](repeating: 0, count: fi.count)
        for n in fi.indices {
            let phase = settings.costasEnabled ? loopPhase : manualRad
            let c = cos(phase), s = sin(phase)
            let x = Double(fi[n]), y = Double(fq[n])
            // Rotate complex baseband by -phase
            let bbI = x * c + y * s
            let bbQ = -x * s + y * c
            demod[n] = Float(bbI)

            // Smooth arm filters & energy balance
            armI += (bbI - armI) * armAlpha
            armQ += (bbQ - armQ) * armAlpha
            powerI += (armI * armI - powerI) * 0.001
            powerQ += (armQ * armQ - powerQ) * 0.001

            if settings.costasEnabled {
                let norm = max(1e-5, armI * armI + armQ * armQ)
                // Normalized Costas error: 0.5 * sin(2 * phaseError), invariant to 180° flips
                let err = (armI * armQ) / norm
                phaseErrSmooth += (err - phaseErrSmooth) * 0.002
                loopFreqHz = max(-500, min(500, loopFreqHz + kiHz * err))
                loopPhase += 2.0 * Double.pi * loopFreqHz / iqRate + kp * err
                if loopPhase > Double.pi { loopPhase -= 2.0 * Double.pi }
                else if loopPhase < -Double.pi { loopPhase += 2.0 * Double.pi }
            }
        }

        let filtered = audioFilter.process(demod)
        let ratio = Int64(settings.oversampling)
        let pcm = filtered.indices.compactMap { (cursor + Int64($0)) % ratio == 0 ? filtered[$0] : nil }
        cursor += Int64(fi.count)
        return pcm
    }
}

public struct DSBSCEngine: Sendable {
    public private(set) var transmitter: DSBSCTransmitter
    public private(set) var receiver: DSBSCReceiver

    public var decoded: DSBSCDecodeSnapshot { receiver.decoded }

    public init(settings: DSBSCSettings = DSBSCSettings()) throws {
        transmitter = try DSBSCTransmitter(settings: settings)
        receiver = try DSBSCReceiver(settings: settings)
    }

    public mutating func process(_ pcm: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(pcm)
        return try receiver.receive(iq)
    }
}
