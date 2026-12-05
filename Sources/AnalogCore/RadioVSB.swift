import Foundation

public struct VSBSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    public var audioBandwidthHz: Double = 5_000.0
    public var vestigeBandwidthHz: Double = 1_250.0
    public var carrierLevel: Double = 0.25 // 0 = suppressed carrier VSB-SC, >0 = pilot carrier VSB-AM
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              audioBandwidthHz.isFinite, (1_500...12_000).contains(audioBandwidthHz),
              vestigeBandwidthHz.isFinite, (250...3_000).contains(vestigeBandwidthHz),
              vestigeBandwidthHz < audioBandwidthHz,
              carrierLevel.isFinite, (0...1.0).contains(carrierLevel),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + audioBandwidthHz + 1_000 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

/// Asymmetric Vestigial Sideband (VSB) complex filter: passes [-vestigeHz, +audioBandwidthHz]
/// with a smooth Nyquist vestigial roll-off across 0 Hz.
private struct AsymmetricVSBFilter: Sendable {
    private var lpfI: TelevisionFIR
    private var lpfQ: TelevisionFIR
    private let shiftHz: Double
    private let sampleRate: Double
    private var phase = 0.0

    init(audioBandwidthHz: Double, vestigeHz: Double, sampleRate: Double, radius: Int = 96) {
        self.sampleRate = sampleRate
        self.shiftHz = (audioBandwidthHz - vestigeHz) * 0.5
        let halfWidth = (audioBandwidthHz + vestigeHz) * 0.5
        let k = TVSoundFilterDesign.lowpass(halfWidth, rate: sampleRate, radius: radius)
        self.lpfI = TelevisionFIR(k)
        self.lpfQ = TelevisionFIR(k)
    }

    mutating func process(i: [Float], q: [Float]) -> ([Float], [Float]) {
        let n = i.count
        guard n > 0 else { return ([], []) }
        let step = 2.0 * Double.pi * shiftHz / sampleRate
        var downI = [Float](repeating: 0, count: n)
        var downQ = [Float](repeating: 0, count: n)
        var p = phase
        for k in 0..<n {
            let c = Float(cos(p)), s = Float(sin(p))
            // Shift by -shiftHz so passband is centered at DC
            downI[k] = i[k] * c + q[k] * s
            downQ[k] = -i[k] * s + q[k] * c
            p = (p + step).remainder(dividingBy: 2.0 * .pi)
        }
        let fi = lpfI.process(downI)
        let fq = lpfQ.process(downQ)
        var upI = [Float](repeating: 0, count: n)
        var upQ = [Float](repeating: 0, count: n)
        p = phase
        for k in 0..<n {
            let c = Float(cos(p)), s = Float(sin(p))
            // Shift back by +shiftHz
            upI[k] = fi[k] * c - fq[k] * s
            upQ[k] = fi[k] * s + fq[k] * c
            p = (p + step).remainder(dividingBy: 2.0 * .pi)
        }
        phase = p
        return (upI, upQ)
    }
}

public struct VSBTransmitter: Sendable {
    public let settings: VSBSettings
    private var interpFilter: TelevisionFIR
    private var vsbFilter: AsymmetricVSBFilter
    private var cursor: Int64 = 0

    public init(settings: VSBSettings = VSBSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let k = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(k)
        self.vsbFilter = AsymmetricVSBFilter(
            audioBandwidthHz: settings.audioBandwidthHz,
            vestigeHz: settings.vestigeBandwidthHz,
            sampleRate: settings.iqSampleRate,
            radius: 96
        )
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
        let shaped = interpFilter.process(up)
        let zeroQ = [Float](repeating: 0, count: iqCount)
        var (vi, vq) = vsbFilter.process(i: shaped, q: zeroQ)
        // Compensate single-sideband 6 dB amplitude loss and add pilot carrier if configured
        let pilot = Float(settings.carrierLevel)
        for idx in 0..<iqCount {
            vi[idx] = vi[idx] * 1.6 + pilot
            vq[idx] = vq[idx] * 1.6
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: vi, q: vq)
    }
}

public struct VSBReceiver: Sendable {
    public let settings: VSBSettings
    private var vsbFilter: AsymmetricVSBFilter
    private var audioFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var dcX1: Float = 0
    private var dcY1: Float = 0
    private var cursor: Int64 = 0

    public init(settings: VSBSettings = VSBSettings()) throws {
        try settings.validate()
        self.settings = settings
        self.vsbFilter = AsymmetricVSBFilter(
            audioBandwidthHz: settings.audioBandwidthHz,
            vestigeHz: settings.vestigeBandwidthHz,
            sampleRate: settings.iqSampleRate,
            radius: 96
        )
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
        let tuneStep = -2.0 * Double.pi * settings.tuningOffsetHz / iq.sampleRate
        if settings.tuningOffsetHz != 0 {
            for n in tunedI.indices {
                let a = Double(tunedI[n]), b = Double(tunedQ[n])
                let c = cos(tunerPhase), s = sin(tunerPhase)
                tunedI[n] = Float(a * c - b * s)
                tunedQ[n] = Float(a * s + b * c)
                tunerPhase = (tunerPhase + tuneStep).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let (fi, _) = vsbFilter.process(i: tunedI, q: tunedQ)
        // Synchronous real-part detection recovers VSB baseband cleanly; DC-block strips pilot carrier
        let filtered = audioFilter.process(fi)
        let ratio = Int64(settings.oversampling)
        var pcm: [Float] = []
        pcm.reserveCapacity(filtered.count / settings.oversampling + 1)
        let r: Float = 0.995
        for idx in filtered.indices where (cursor + Int64(idx)) % ratio == 0 {
            let x = filtered[idx]
            let y = x - dcX1 + r * dcY1
            dcX1 = x; dcY1 = y
            pcm.append(y * 1.25)
        }
        cursor += Int64(fi.count)
        return pcm
    }
}

public struct VSBEngine: Sendable {
    public private(set) var transmitter: VSBTransmitter
    public private(set) var receiver: VSBReceiver

    public init(settings: VSBSettings = VSBSettings()) throws {
        transmitter = try VSBTransmitter(settings: settings)
        receiver = try VSBReceiver(settings: settings)
    }

    public mutating func process(_ pcm: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(pcm)
        return try receiver.receive(iq)
    }
}
