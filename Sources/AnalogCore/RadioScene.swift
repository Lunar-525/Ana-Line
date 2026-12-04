import Foundation
import Accelerate
import Dispatch

public enum RadioSceneMode: String, CaseIterable, Codable, Sendable {
    case am = "AM", fm = "FM", wfm = "WFM", usb = "USB", lsb = "LSB", cw = "CW", rtty = "RTTY", pm = "PM"
}

public struct RadioStationParameters: Codable, Equatable, Sendable {
    public var am = AMSettings()
    public var fm = FMSettings()
    public var wfm = WFMSettings()
    public var ssb = SSBSettings()
    public var cw = CWSettings()
    public var rtty = RTTYSettings()
    public var pm = PMSettings()
    public init() {}
    public func sampleRate(_ mode: RadioSceneMode) -> Double {
        switch mode {
        case .am: am.iqSampleRate
        case .fm: fm.iqSampleRate
        case .wfm: wfm.iqSampleRate
        case .usb, .lsb: ssb.iqSampleRate
        case .cw: cw.iqSampleRate
        case .rtty: rtty.iqSampleRate
        case .pm: pm.iqSampleRate
        }
    }
    public func bandwidth(_ mode: RadioSceneMode) -> Double {
        switch mode {
        case .am: am.audioBandwidthHz * 3
        case .fm: (fm.deviationHz + fm.audioBandwidthHz) * 2
        case .wfm: (wfm.deviationHz + 57_000) * 2
        case .usb, .lsb: ssb.audioBandwidthHz
        case .cw: cw.receiveBandwidthHz
        case .rtty: rtty.shiftHz + max(240, rtty.baudRate * 3)
        case .pm: (pm.phaseDeviationRadians + 1) * pm.audioBandwidthHz * 2
        }
    }
    func validate(_ mode: RadioSceneMode) throws {
        let audioRate: Int
        switch mode {
        case .am: try am.validate(); audioRate = am.audioSampleRate
        case .fm: try fm.validate(); audioRate = fm.audioSampleRate
        case .wfm: try wfm.validate(); audioRate = wfm.audioSampleRate
        case .usb, .lsb: try ssb.validate(); audioRate = ssb.audioSampleRate
        case .cw: try cw.validate(); audioRate = cw.audioSampleRate
        case .rtty: try rtty.validate(); audioRate = rtty.audioSampleRate
        case .pm: try pm.validate(); audioRate = pm.audioSampleRate
        }
        guard audioRate == 48_000, [96_000.0, 192_000, 384_000].contains(sampleRate(mode)) else {
            throw FMError.invalidSettings
        }
    }
}

public struct RadioSceneTX: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var enabled = true
    public var mode: RadioSceneMode = .am
    /// Absolute carrier frequency in Hz (30 MHz – 3000 MHz).
    public var carrierHz = RadioSceneSettings.defaultFrequencyHz
    /// Relative carrier drive; 0 dB is unit amplitude before propagation.
    public var powerDB: Float = 0
    /// Horizontal X position in km (-10...10). Used in both 1D and 2D modes.
    public var positionKm = 1.0
    /// Horizontal Y position in km (-10...10). Used in 2D mode.
    public var positionYKm = 0.0
    /// Antenna height above ground in meters (2...300).
    public var heightM = 40.0
    public var toneHz = 440.0
    public var morseText = "CQ DE ANA LINE"
    public var wordsPerMinute = 20.0
    public var rttyText = "RYRYRY CQ DE ANA LINE 73"
    public var parameters = RadioStationParameters()
    public init(id: UUID = UUID()) { self.id = id }
}

public struct RadioSceneRX: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var enabled = true
    public var mode: RadioSceneMode = .am
    /// Absolute tuning frequency in Hz (30 MHz – 3000 MHz).
    public var tuningHz = RadioSceneSettings.defaultFrequencyHz
    public var gainDB: Float = 0
    /// Horizontal X position in km (-10...10). Used in both 1D and 2D modes.
    public var positionKm = 0.0
    /// Horizontal Y position in km (-10...10). Used in 2D mode.
    public var positionYKm = 0.0
    /// Antenna height above ground in meters (2...150).
    public var heightM = 15.0
    public var overloadEnabled = false
    public var parameters = RadioStationParameters()
    public init(id: UUID = UUID()) { self.id = id }
}

public struct RadioSceneSettings: Codable, Equatable, Sendable {
    /// Per-receiver local RF observation window sample rate (768 kHz = ±384 kHz).
    public static let sampleRate = 768_000.0
    public static let minFrequencyHz = 30_000_000.0
    public static let maxFrequencyHz = 3_000_000_000.0
    public static let defaultFrequencyHz = 100_000_000.0
    /// Fixed 16-channel mixer rack: stations are muted/powered rather than added/removed.
    public static let transmitterSlots = 16
    public static let defaultEnabledTransmitters = 4
    public static let receiverSlots = 2

    public var transmitters: [RadioSceneTX] = []
    public var receivers: [RadioSceneRX] = []
    /// External AWGN floor in dB (relative to unit carrier at 100 MHz reference).
    public var noiseDB: Float = -80
    /// Extra global multipath reflection gain (0...0.8) and delay (µs).
    public var echoGain: Float = 0
    public var echoDelayMicroseconds = 30.0
    /// Deterministic seed for shared environment AWGN and lightning events.
    public var seed: UInt64 = 42
    /// 1D / 2D terrain, diffraction, ground reflection and weather propagation model.
    public var propagation = RadioPropagationSettings()

    public init() {}

    public func validate() throws {
        try propagation.validate()
        guard transmitters.count <= Self.transmitterSlots, receivers.count <= Self.receiverSlots,
              Set(transmitters.map(\.id)).count == transmitters.count,
              Set(receivers.map(\.id)).count == receivers.count,
              noiseDB.isFinite, (-120...(-20)).contains(noiseDB),
              echoGain.isFinite, (0...0.8).contains(echoGain),
              echoDelayMicroseconds.isFinite, (0...1000).contains(echoDelayMicroseconds) else {
            throw FMError.invalidSettings
        }
        for tx in transmitters {
            try tx.parameters.validate(tx.mode)
            guard tx.carrierHz.isFinite,
                  (Self.minFrequencyHz...Self.maxFrequencyHz).contains(tx.carrierHz),
                  tx.powerDB.isFinite, (-60...12).contains(tx.powerDB),
                  tx.positionKm.isFinite, (-10...10).contains(tx.positionKm),
                  tx.positionYKm.isFinite, (-10...10).contains(tx.positionYKm),
                  tx.heightM.isFinite, (2...300).contains(tx.heightM),
                  tx.toneHz.isFinite, (100...5000).contains(tx.toneHz),
                  tx.wordsPerMinute.isFinite, (5...60).contains(tx.wordsPerMinute),
                  tx.morseText.count <= 140,
                  tx.rttyText.count <= 200 else {
                throw FMError.invalidSettings
            }
        }
        for rx in receivers {
            try rx.parameters.validate(rx.mode)
            guard rx.tuningHz.isFinite,
                  (Self.minFrequencyHz...Self.maxFrequencyHz).contains(rx.tuningHz),
                  rx.gainDB.isFinite, (-24...24).contains(rx.gainDB),
                  rx.positionKm.isFinite, (-10...10).contains(rx.positionKm),
                  rx.positionYKm.isFinite, (-10...10).contains(rx.positionYKm),
                  rx.heightM.isFinite, (2...150).contains(rx.heightM) else {
                throw FMError.invalidSettings
            }
        }
    }

    /// Default 16-channel mixer scene: all 16 slots present, first 4 powered on
    /// around 100.000 MHz so they are immediately visible in RX 1's 768 kHz window.
    public static func defaultScene() -> Self {
        var result = Self()
        result.transmitters = (0..<transmitterSlots).map { slot in
            var tx = RadioSceneTX()
            tx.enabled = slot < defaultEnabledTransmitters
            // Spread 16 channels 40 kHz apart across 99.720 – 100.320 MHz so every
            // channel falls inside the default 100.000 MHz ±384 kHz panorama when unmuted.
            tx.carrierHz = defaultFrequencyHz + Double(slot - 7) * 40_000
            tx.toneHz = 440 + Double(slot % 8) * 110
            // Distribute positions nicely in 1D/2D space (1 km ring for the first 4).
            let angle = Double(slot) * (.pi / 8)
            let radius = slot < 4 ? 1.0 : 1.5 + Double(slot % 4) * 1.2
            tx.positionKm = (cos(angle) * radius * 10).rounded() / 10
            tx.positionYKm = (sin(angle) * radius * 10).rounded() / 10
            tx.heightM = 40
            return tx
        }
        var rx1 = RadioSceneRX()
        rx1.tuningHz = result.transmitters[0].carrierHz
        rx1.positionKm = 0; rx1.positionYKm = 0
        var rx2 = RadioSceneRX()
        rx2.tuningHz = result.transmitters[1].carrierHz
        rx2.positionKm = -0.5; rx2.positionYKm = 0.5
        result.receivers = [rx1, rx2]
        return result
    }

    /// Compatibility alias returning the 16-slot mixer scene.
    public static func eightStationScene() -> Self { defaultScene() }
}

private enum SceneModulator: Sendable {
    case am(AMTransmitter), fm(FMTransmitter), wfm(WFMTransmitter), ssb(SSBTransmitter), cw(CWTransmitter), rtty(RTTYTransmitter), pm(PMTransmitter)
    init(_ tx: RadioSceneTX) throws {
        switch tx.mode {
        case .am: self = .am(try AMTransmitter(settings: tx.parameters.am))
        case .fm: self = .fm(try FMTransmitter(settings: tx.parameters.fm))
        case .wfm: self = .wfm(try WFMTransmitter(settings: tx.parameters.wfm))
        case .usb, .lsb:
            var s = tx.parameters.ssb; s.sideband = tx.mode == .usb ? .usb : .lsb
            self = .ssb(try SSBTransmitter(settings: s))
        case .cw: self = .cw(try CWTransmitter(settings: tx.parameters.cw))
        case .rtty: self = .rtty(try RTTYTransmitter(settings: tx.parameters.rtty))
        case .pm: self = .pm(try PMTransmitter(settings: tx.parameters.pm))
        }
    }
    mutating func process(_ pcm: [Float], right: [Float]? = nil) throws -> FMIQ {
        switch self {
        case .am(var x): let result = try x.transmit(pcm); self = .am(x); return result
        case .fm(var x): let result = try x.transmit(pcm); self = .fm(x); return result
        case .wfm(var x):
            let result = try x.transmit(left: pcm, right: right ?? pcm)
            self = .wfm(x)
            return result
        case .ssb(var x): let result = try x.transmit(pcm); self = .ssb(x); return result
        case .cw(var x): let result = try x.transmit(pcm); self = .cw(x); return result
        case .rtty(var x): let result = try x.transmit(pcm); self = .rtty(x); return result
        case .pm(var x): let result = try x.transmit(pcm); self = .pm(x); return result
        }
    }
}

private enum SceneDemodulator: Sendable {
    case am(AMReceiver), fm(FMReceiver), wfm(WFMReceiver), ssb(SSBReceiver), cw(CWReceiver), rtty(RTTYReceiver), pm(PMReceiver)
    init(_ rx: RadioSceneRX) throws {
        switch rx.mode {
        case .am: var s = rx.parameters.am; s.tuningOffsetHz = 0; self = .am(try AMReceiver(settings: s))
        case .fm: var s = rx.parameters.fm; s.tuningOffsetHz = 0; self = .fm(try FMReceiver(settings: s))
        case .wfm: var s = rx.parameters.wfm; s.tuningOffsetHz = 0; self = .wfm(try WFMReceiver(settings: s))
        case .usb, .lsb:
            var s = rx.parameters.ssb; s.sideband = rx.mode == .usb ? .usb : .lsb; s.tuningOffsetHz = 0
            self = .ssb(try SSBReceiver(settings: s))
        case .cw: var s = rx.parameters.cw; s.tuningOffsetHz = 0; self = .cw(try CWReceiver(settings: s))
        case .rtty: var s = rx.parameters.rtty; s.tuningOffsetHz = 0; self = .rtty(try RTTYReceiver(settings: s))
        case .pm: var s = rx.parameters.pm; s.tuningOffsetHz = 0; self = .pm(try PMReceiver(settings: s))
        }
    }
    mutating func process(_ iq: FMIQ) throws -> (left: [Float], right: [Float]?) {
        switch self {
        case .am(var x): let result = try x.receive(iq); self = .am(x); return (result, nil)
        case .fm(var x): let result = try x.receive(iq); self = .fm(x); return (result, nil)
        case .wfm(var x): let result = try x.receiveStereo(iq); self = .wfm(x); return (result.left, result.right)
        case .ssb(var x): let result = try x.receive(iq); self = .ssb(x); return (result, nil)
        case .cw(var x): let result = try x.receive(iq); self = .cw(x); return (result, nil)
        case .rtty(var x): let result = try x.receive(iq); self = .rtty(x); return (result, nil)
        case .pm(var x): let result = try x.receive(iq); self = .pm(x); return (result, nil)
        }
    }
    var cwDecode: CWDecodeSnapshot? {
        if case .cw(let x) = self { return x.decoded }
        return nil
    }
    var rttyDecode: RTTYDecodeSnapshot? {
        if case .rtty(let x) = self { return x.decoded }
        return nil
    }
    var wfmDecode: WFMDecodeSnapshot? {
        if case .wfm(let x) = self { return x.decoded }
        return nil
    }
}

/// Zero-IF baseband output of one transmitter on the 768 kHz RF grid.
/// Decoupling modulation from carrier frequency shifting allows the same
/// baseband signal to be projected into multiple independent RX windows.
private struct SceneTXBaseband: Sendable {
    let i: [Float]
    let q: [Float]
    let active: Bool
}

private struct SceneTXState: Sendable {
    var configuration: RadioSceneTX
    var modulator: SceneModulator
    var resampler: TVComplexResampler
    var rfCursor: Int64 = 0
    /// Output cursor aligned to `modulator`'s own sample clock so resampler
    /// input/output indices stay locked even after power-off culling or mode swaps.
    var modulatorRFCursor: Int64 = 0
    var amplitude = 0.0

    init(_ tx: RadioSceneTX) throws {
        configuration = tx
        modulator = try SceneModulator(tx)
        resampler = TVComplexResampler(
            inputRate: tx.parameters.sampleRate(tx.mode),
            outputRate: RadioSceneSettings.sampleRate,
            radius: 16
        )
    }

    /// Produce zero-IF 768 kHz baseband with smooth power ramping.
    /// When the station is powered off and its ramp has settled, returns an
    /// inactive marker without running modulation or resampling.
    mutating func process(_ pcm: [Float], right: [Float]? = nil, tx: RadioSceneTX, neededByAnyRX: Bool, measure: Bool) throws -> SceneTXBaseband {
        if configuration.mode != tx.mode || configuration.parameters != tx.parameters {
            let oldAmplitude = amplitude
            let oldCursor = rfCursor
            self = try Self(tx)
            amplitude = oldAmplitude
            rfCursor = oldCursor
            // `modulator` & `resampler` start fresh at index 0 -> keep `modulatorRFCursor = 0`.
        }
        configuration = tx
        let count = pcm.count * 16
        let target = tx.enabled ? pow(10, Double(tx.powerDB) / 20) : 0

        // Fast cull: powered off and ramp settled -> zero DSP cost.
        if !tx.enabled && amplitude < 1e-6 {
            amplitude = 0
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }

        // Fast cull: no receiver window observes this frequency and no spectrum is needed.
        if !neededByAnyRX && !measure {
            let decay = exp(-Double(count) / (RadioSceneSettings.sampleRate * 0.003))
            amplitude = target + (amplitude - target) * decay
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }

        let iq = try modulator.process(pcm, right: right)
        var (i, q) = resampler.process(
            i: iq.i, q: iq.q,
            inputStart: iq.firstSampleIndex,
            outputStart: modulatorRFCursor,
            outputCount: count
        )
        modulatorRFCursor += Int64(count)
        let smooth = 1 - exp(-1 / (RadioSceneSettings.sampleRate * 0.003))
        if abs(target - amplitude) < 1e-6 {
            amplitude = target
            var gain = Float(target)
            vDSP_vsmul(i, 1, &gain, &i, 1, vDSP_Length(count))
            vDSP_vsmul(q, 1, &gain, &q, 1, vDSP_Length(count))
        } else {
            var amp = amplitude
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        amp += smooth * (target - amp)
                        let g = Float(amp)
                        ri[n] *= g
                        rq[n] *= g
                    }
                }
            }
            amplitude = amp
        }
        rfCursor += Int64(count)
        return SceneTXBaseband(i: i, q: q, active: true)
    }
}

/// Deterministic circular complex Gaussian AWGN generator (CN(0, 1)) using
/// Box-Muller + Accelerate vForce, indexed by absolute RF sample so overlapping
/// receiver windows observe the exact same coherent external noise process.
private enum RadioEnvironmentNoise {
    @inline(__always) private static func uniform(_ key: UInt64) -> Float {
        var z = key
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
    }

    /// Generate `count` samples of unit-power complex circular Gaussian noise
    /// (E[|z|^2] = 1, so I and Q each have variance 0.5).
    static func generate(count: Int, startSample: Int64, seed: UInt64) -> ([Float], [Float]) {
        guard count > 0 else { return ([], []) }
        var radius = uninitializedFloats(count)
        var angle = uninitializedFloats(count)
        var cosOut = uninitializedFloats(count)
        var sinOut = uninitializedFloats(count)
        let base = UInt64(bitPattern: startSample)
        radius.withUnsafeMutableBufferPointer { rp in
            angle.withUnsafeMutableBufferPointer { ap in
                let r = rp.baseAddress!, a = ap.baseAddress!
                for n in 0..<count {
                    let idx = base &+ UInt64(n)
                    r[n] = max(1e-7, uniform(seed &+ idx &* 0x9e3779b97f4a7c15))
                    a[n] = 2 * .pi * uniform(seed &+ idx &* 0xd1b54a32d192ed03)
                }
            }
        }
        var length = Int32(count)
        // For unit total complex power E[I^2 + Q^2] = 1, I,Q ~ N(0, 0.5),
        // so Rayleigh radius is sqrt(-ln u).
        radius.withUnsafeMutableBufferPointer { rp in
            angle.withUnsafeBufferPointer { ap in
                cosOut.withUnsafeMutableBufferPointer { cp in
                    sinOut.withUnsafeMutableBufferPointer { sp in
                        let r = rp.baseAddress!, a = ap.baseAddress!
                        let c = cp.baseAddress!, s = sp.baseAddress!
                        vvlogf(r, r, &length)
                        var negOne: Float = -1
                        vDSP_vsmul(r, 1, &negOne, r, 1, vDSP_Length(count))
                        vvsqrtf(r, r, &length)
                        vvsincosf(s, c, a, &length)
                        vDSP_vmul(r, 1, c, 1, c, 1, vDSP_Length(count))
                        vDSP_vmul(r, 1, s, 1, s, 1, vDSP_Length(count))
                    }
                }
            }
        }
        return (cosOut, sinOut)
    }

    /// Shift a complex buffer by `deltaHz` with continuous phase anchored to `startSample`.
    static func frequencyShift(i: [Float], q: [Float], deltaHz: Double, rate: Double, startSample: Int64) -> ([Float], [Float]) {
        let count = i.count
        guard count > 0, deltaHz != 0 else { return (i, q) }
        var outI = uninitializedFloats(count)
        var outQ = uninitializedFloats(count)
        let cyclesStart = (deltaHz * Double(startSample) / rate).truncatingRemainder(dividingBy: 1.0)
        let phase0 = 2 * Double.pi * cyclesStart
        let step = 2 * Double.pi * deltaHz / rate
        var x = cos(phase0), y = sin(phase0)
        let c = cos(step), s = sin(step)
        i.withUnsafeBufferPointer { ip in
            q.withUnsafeBufferPointer { qp in
                outI.withUnsafeMutableBufferPointer { oip in
                    outQ.withUnsafeMutableBufferPointer { oqp in
                        let ai = ip.baseAddress!, aq = qp.baseAddress!
                        let oi = oip.baseAddress!, oq = oqp.baseAddress!
                        for n in 0..<count {
                            let a = Double(ai[n]), b = Double(aq[n])
                            oi[n] = Float(a * x - b * y)
                            oq[n] = Float(a * y + b * x)
                            let next = x * c - y * s
                            y = x * s + y * c
                            x = next
                            if n & 1023 == 0 {
                                let norm = hypot(x, y)
                                x /= norm; y /= norm
                            }
                        }
                    }
                }
            }
        }
        return (outI, outQ)
    }
}

/// Propagation path from one TX to one RX: 1D/2D link budget, 33-tap windowed-sinc
/// fractional delay, ground two-ray reflection, optional global reflection, clutter
/// Doppler and carrier-offset projection into the RX's 768 kHz local window.
private struct ScenePath: Sendable {
    private var historyI = [Float](repeating: 0, count: 1024)
    private var historyQ = [Float](repeating: 0, count: 1024)
    private var cachedDelay = Double.nan
    private var cachedGroundDelay = Double.nan
    private var cachedEchoDelay = Double.nan
    private var cachedClutterDelay = Double.nan
    private var directKernel: [Float] = []
    private var groundKernel: [Float] = []
    private var echoKernel: [Float] = []
    private var clutterKernel: [Float] = []
    private var shiftPhase = 0.0
    private var clutterPhase = 0.0

    /// Windowed-sinc fractional delay avoids frequency-dependent attenuation of
    /// high-offset stations. All paths share the same extra 16-sample causal delay.
    private static func kernel(_ delay: Double) -> [Float] {
        let fraction = delay - floor(delay)
        var weights = (-16...16).map { n -> Float in
            let x = Double(n) - fraction
            let sinc = abs(x) < 1e-12 ? 1 : sin(Double.pi * x) / (Double.pi * x)
            return Float(sinc * (0.54 + 0.46 * cos(Double.pi * Double(n) / 16)))
        }
        let sum = weights.reduce(0, +)
        for n in weights.indices { weights[n] /= sum }
        return Array(weights.reversed())
    }

    private static func delayed(_ full: [Float], delay: Double, kernel: [Float], count: Int) -> [Float] {
        let clampedDelay = min(980.0, max(0.0, delay))
        let offset = 1024 - Int(floor(clampedDelay)) - 32
        var output = uninitializedFloats(count)
        full.withUnsafeBufferPointer { input in
            kernel.withUnsafeBufferPointer { coefficients in
                output.withUnsafeMutableBufferPointer { result in
                    vDSP_conv(input.baseAddress! + offset, 1, coefficients.baseAddress!, 1,
                              result.baseAddress!, 1, vDSP_Length(count), 33)
                }
            }
        }
        return output
    }

    mutating func clearHistory() {
        if historyI.contains(where: { $0 != 0 }) || historyQ.contains(where: { $0 != 0 }) {
            historyI = [Float](repeating: 0, count: 1024)
            historyQ = [Float](repeating: 0, count: 1024)
        }
    }

    mutating func add(i: [Float], q: [Float], tx: RadioSceneTX, rx: RadioSceneRX,
                      settings: RadioSceneSettings,
                      to outputI: inout [Float], _ outputQ: inout [Float]) {
        let rate = RadioSceneSettings.sampleRate
        let count = i.count
        let report = RadioPropagationModel.evaluate(
            txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
            rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
            frequencyHz: tx.carrierHz,
            settings: settings.propagation
        )

        let directDelay = report.directDelaySeconds * rate
        if cachedDelay != directDelay { directKernel = Self.kernel(directDelay); cachedDelay = directDelay }

        let fullI = historyI + i, fullQ = historyQ + q
        var a = Self.delayed(fullI, delay: directDelay, kernel: directKernel, count: count)
        var b = Self.delayed(fullQ, delay: directDelay, kernel: directKernel, count: count)

        // Two-ray specular ground reflection (phase inverted by pi plus path delay phase).
        if report.groundAmplitude > 1e-4 {
            let groundDelay = directDelay + report.groundDelaySeconds * rate
            if cachedGroundDelay != groundDelay { groundKernel = Self.kernel(groundDelay); cachedGroundDelay = groundDelay }
            let gi = Self.delayed(fullI, delay: groundDelay, kernel: groundKernel, count: count)
            let gq = Self.delayed(fullQ, delay: groundDelay, kernel: groundKernel, count: count)
            let cycles = (tx.carrierHz * report.groundDelaySeconds).truncatingRemainder(dividingBy: 1.0)
            let gPhase = Double.pi - 2 * Double.pi * cycles
            let gc = Float(cos(gPhase) * report.groundAmplitude)
            let gs = Float(sin(gPhase) * report.groundAmplitude)
            a.withUnsafeMutableBufferPointer { ap in
                b.withUnsafeMutableBufferPointer { bp in
                    gi.withUnsafeBufferPointer { gip in
                        gq.withUnsafeBufferPointer { gqp in
                            let ra = ap.baseAddress!, rb = bp.baseAddress!
                            let rgi = gip.baseAddress!, rgq = gqp.baseAddress!
                            for n in 0..<count {
                                ra[n] += rgi[n] * gc - rgq[n] * gs
                                rb[n] += rgi[n] * gs + rgq[n] * gc
                            }
                        }
                    }
                }
            }
        }

        // Extra user-controlled multipath reflection.
        if settings.echoGain > 0 {
            let echoDelaySeconds = settings.echoDelayMicroseconds * 1e-6
            let echoDelay = directDelay + echoDelaySeconds * rate
            if cachedEchoDelay != echoDelay { echoKernel = Self.kernel(echoDelay); cachedEchoDelay = echoDelay }
            let ei = Self.delayed(fullI, delay: echoDelay, kernel: echoKernel, count: count)
            let eq = Self.delayed(fullQ, delay: echoDelay, kernel: echoKernel, count: count)
            let cycles = (tx.carrierHz * echoDelaySeconds).truncatingRemainder(dividingBy: 1.0)
            let echoPhase = -2 * Double.pi * cycles
            let ec = Float(cos(echoPhase)) * settings.echoGain
            let es = Float(sin(echoPhase)) * settings.echoGain
            a.withUnsafeMutableBufferPointer { ap in
                b.withUnsafeMutableBufferPointer { bp in
                    ei.withUnsafeBufferPointer { eip in
                        eq.withUnsafeBufferPointer { eqp in
                            let ra = ap.baseAddress!, rb = bp.baseAddress!
                            let rei = eip.baseAddress!, req = eqp.baseAddress!
                            for n in 0..<count {
                                ra[n] += rei[n] * ec - req[n] * es
                                rb[n] += rei[n] * es + req[n] * ec
                            }
                        }
                    }
                }
            }
        }

        // Weather / foliage clutter multipath with frequency-scaled Doppler shift.
        if report.clutterAmplitude > 1e-4 {
            let clutterDelaySec = (0.8 + (report.distanceM / 1000.0) * 0.04) * 1e-6
            let clutterDelay = directDelay + clutterDelaySec * rate
            if cachedClutterDelay != clutterDelay { clutterKernel = Self.kernel(clutterDelay); cachedClutterDelay = clutterDelay }
            let ci = Self.delayed(fullI, delay: clutterDelay, kernel: clutterKernel, count: count)
            let cq = Self.delayed(fullQ, delay: clutterDelay, kernel: clutterKernel, count: count)
            let step = 2 * Double.pi * report.clutterDopplerHz / rate
            let dc = cos(step), ds = sin(step)
            var cx = cos(clutterPhase), cy = sin(clutterPhase)
            let amp = Float(report.clutterAmplitude)
            a.withUnsafeMutableBufferPointer { ap in
                b.withUnsafeMutableBufferPointer { bp in
                    ci.withUnsafeBufferPointer { cip in
                        cq.withUnsafeBufferPointer { cqp in
                            let ra = ap.baseAddress!, rb = bp.baseAddress!
                            let rci = cip.baseAddress!, rcq = cqp.baseAddress!
                            for n in 0..<count {
                                let gx = Float(cx) * amp, gy = Float(cy) * amp
                                ra[n] += rci[n] * gx - rcq[n] * gy
                                rb[n] += rci[n] * gy + rcq[n] * gx
                                let next = cx * dc - cy * ds; cy = cx * ds + cy * dc; cx = next
                            }
                        }
                    }
                }
            }
            clutterPhase = atan2(cy, cx)
        }

        // Net amplitude gain from link budget (clamped at short range to avoid blow-up).
        let gain = Float(min(4.0, pow(10, report.relativeGainDB / 20)))
        let propCycles = (tx.carrierHz * report.directDelaySeconds).truncatingRemainder(dividingBy: 1.0)
        let propPhase = -2 * Double.pi * propCycles

        // Frequency-shift TX zero-IF baseband into this RX's local 768 kHz window:
        // deltaHz = tx.carrierHz - rx.tuningHz.
        let deltaHz = tx.carrierHz - rx.tuningHz
        let step = 2 * Double.pi * deltaHz / rate
        let initialPhase = shiftPhase + propPhase
        var x = cos(initialPhase), y = sin(initialPhase)
        let c = cos(step), s = sin(step)
        a.withUnsafeBufferPointer { ap in
            b.withUnsafeBufferPointer { bp in
                outputI.withUnsafeMutableBufferPointer { oip in
                    outputQ.withUnsafeMutableBufferPointer { oqp in
                        let ra = ap.baseAddress!, rb = bp.baseAddress!
                        let oi = oip.baseAddress!, oq = oqp.baseAddress!
                        for n in 0..<count {
                            let gx = Float(x) * gain, gy = Float(y) * gain
                            oi[n] += ra[n] * gx - rb[n] * gy
                            oq[n] += ra[n] * gy + rb[n] * gx
                            let next = x * c - y * s
                            y = x * s + y * c
                            x = next
                            if n & 1023 == 0 {
                                let norm = hypot(x, y)
                                x /= norm; y /= norm
                            }
                        }
                    }
                }
            }
        }
        let endPhase = shiftPhase + step * Double(count)
        shiftPhase = atan2(sin(endPhase), cos(endPhase))
        historyI = Array(fullI.suffix(1024))
        historyQ = Array(fullQ.suffix(1024))
    }
}

private struct SceneRXState: Sendable {
    var configuration: RadioSceneRX
    var demodulator: SceneDemodulator
    var resampler: TVComplexResampler
    var rfCursor: Int64 = 0
    /// Input cursor aligned to the current `resampler` + `demodulator` epoch
    /// (resets to 0 together with `nativeCursor` whenever demodulator rebuilds).
    var resamplerRFCursor: Int64 = 0
    var nativeCursor: Int64 = 0
    var amplifier = TVReceiverAmplifier()
    var internalSeed: UInt64 = 0x5258

    init(_ rx: RadioSceneRX, seed: UInt64) throws {
        configuration = rx
        demodulator = try SceneDemodulator(rx)
        let rate = rx.parameters.sampleRate(rx.mode)
        resampler = TVComplexResampler(inputRate: RadioSceneSettings.sampleRate, outputRate: rate, radius: 128)
        internalSeed = seed
    }

    mutating func process(i: [Float], q: [Float],
                          envNoiseI: [Float], envNoiseQ: [Float],
                          rx: RadioSceneRX, settings: RadioSceneSettings,
                          measure: Bool, analyzer: TVSpectrumAnalyzer) throws -> RadioSceneReception {
        if configuration.mode != rx.mode || configuration.parameters != rx.parameters {
            let oldSeed = internalSeed
            let oldRFCursor = rfCursor
            self = try Self(rx, seed: oldSeed)
            rfCursor = oldRFCursor
            // Fresh `demodulator` & `resampler` start at cursor 0, so both
            // `resamplerRFCursor` and `nativeCursor` must remain 0 to avoid
            // `FMError.discontinuity` and sample-rate timeline mismatch.
        }
        configuration = rx
        let count = i.count
        var re = i, im = q

        // Shared external AWGN scaled by continuous ITU-R P.372 frequency slope.
        let baseNoiseAmp = pow(Float(10), settings.noiseDB / 20)
        let extScale = baseNoiseAmp * RadioPropagationModel.externalNoiseFactor(frequencyHz: rx.tuningHz)
        // Small receiver-local thermal noise floor (independent per RX).
        let thermalScale = settings.propagation.weather.enabled
            ? Float(sqrt((Double(settings.propagation.weather.temperatureC) + 273.15) / 293.15))
            : 1.0
        let localNoiseAmp = baseNoiseAmp * 0.12 * thermalScale
        let (locI, locQ) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: internalSeed)

        let gain = pow(Float(10), rx.gainDB / 20)
        re.withUnsafeMutableBufferPointer { rip in
            im.withUnsafeMutableBufferPointer { rqp in
                envNoiseI.withUnsafeBufferPointer { eni in
                    envNoiseQ.withUnsafeBufferPointer { enq in
                        locI.withUnsafeBufferPointer { li in
                            locQ.withUnsafeBufferPointer { lq in
                                let ri = rip.baseAddress!, rq = rqp.baseAddress!
                                let ei = eni.baseAddress!, eq = enq.baseAddress!
                                let ii = li.baseAddress!, iq = lq.baseAddress!
                                for n in 0..<count {
                                    ri[n] = (ri[n] + ei[n] * extScale + ii[n] * localNoiseAmp) * gain
                                    rq[n] = (rq[n] + eq[n] * extScale + iq[n] * localNoiseAmp) * gain
                                }
                            }
                        }
                    }
                }
            }
        }

        // Shared deterministic lightning impulses (frequency-rolled off at UHF/S-band)
        // and low-VHF sporadic-E anomalous co-channel carrier.
        let weather = settings.propagation.weather
        if weather.enabled {
            let rate = RadioSceneSettings.sampleRate
            let time = Double(rfCursor) / rate
            let duration = Double(count) / rate
            if weather.lightning > 0 && weather.lightningRatePerMinute > 0 {
                var tvProp = TVPropagationSettings()
                tvProp.enabled = true
                tvProp.weather = weather
                let fScale = RadioPropagationModel.lightningScale(frequencyHz: rx.tuningHz)
                for event in TVLightningTimeline.events(time: time, duration: duration, seed: settings.seed, settings: tvProp) {
                    let begin = max(0, Int(floor((event.time - time) * rate)))
                    let end = min(count, Int(ceil((event.time + TVLightningEvent.pulseDuration - time) * rate)))
                    guard begin < end else { continue }
                    let amp = 2.0 * event.intensity * fScale * gain
                    re.withUnsafeMutableBufferPointer { rp in
                        im.withUnsafeMutableBufferPointer { qp in
                            for n in begin..<end {
                                let age = time + Double(n) / rate - event.time
                                guard age >= 0 else { continue }
                                let decay = Float(exp(-age / 0.0006))
                                let key = UInt64(max(0, rfCursor + Int64(n)))
                                let h = TVLightningTimeline.hash(event.token ^ key)
                                rp[n] += amp * decay * (Float(h & 0xffff) / 32767.5 - 1)
                                qp[n] += amp * decay * (Float((h >> 16) & 0xffff) / 32767.5 - 1)
                            }
                        }
                    }
                }
            }
            let esCoupling = RadioPropagationModel.sporadicECoupling(frequencyHz: rx.tuningHz, weather: weather)
            if esCoupling > 1e-4 {
                let amp = Float(0.35 * esCoupling) * gain
                let step = 2 * Double.pi * 11_300 / rate
                let startPhase = 2 * Double.pi * (11_300 * time).truncatingRemainder(dividingBy: 1.0)
                var x = cos(startPhase), y = sin(startPhase)
                let c = cos(step), s = sin(step)
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { qp in
                        for n in 0..<count {
                            rp[n] += amp * Float(x)
                            qp[n] += amp * Float(y)
                            let next = x * c - y * s; y = x * s + y * c; x = next
                        }
                    }
                }
            }
        }

        var overloaded = false
        if rx.overloadEnabled {
            overloaded = amplifier.apply(i: &re, q: &im, saturationPower: 1, hardness: 0.5, amPMDegrees: 10)
        }

        // Wideband tap at this receiver's front end, centered at rx.tuningHz (±384 kHz).
        let environment = measure
            ? analyzer.analyze(i: re, q: im, rate: RadioSceneSettings.sampleRate, centerHz: rx.tuningHz, windows: 2)
            : nil

        // The local RF window is already centered at rx.tuningHz, so decimate directly
        // to the demodulator's native IQ sample rate without a redundant 768 kHz mix.
        let rate = rx.parameters.sampleRate(rx.mode)
        let audioCount = count / 16
        let nativeCount = audioCount * Int(rate / 48_000)
        let narrow = resampler.process(i: re, q: im, inputStart: resamplerRFCursor, outputStart: nativeCursor, outputCount: nativeCount)
        let spectrum = measure
            ? analyzer.analyze(i: narrow.0, q: narrow.1, rate: rate, centerHz: rx.tuningHz, windows: 2)
            : nil
        let iq = FMIQ(sampleRate: rate, firstSampleIndex: nativeCursor, i: narrow.0, q: narrow.1)
        let (pcmLeft, pcmRight) = try demodulator.process(iq)
        let samples = rx.enabled ? pcmLeft : [Float](repeating: 0, count: pcmLeft.count)
        let rightSamples = rx.enabled ? pcmRight : pcmRight.map { [Float](repeating: 0, count: $0.count) }
        rfCursor += Int64(count)
        resamplerRFCursor += Int64(count)
        nativeCursor += Int64(nativeCount)
        let peakDB = rightSamples.map { max(RadioSceneReception.level(of: samples), RadioSceneReception.level(of: $0)) }
            ?? RadioSceneReception.level(of: samples)
        return RadioSceneReception(
            samples: samples,
            rightSamples: rightSamples,
            spectrum: spectrum,
            environment: environment,
            overloaded: overloaded,
            levelDB: peakDB,
            cwDecode: rx.enabled ? demodulator.cwDecode : nil,
            rttyDecode: rx.enabled ? demodulator.rttyDecode : nil,
            wfmDecode: rx.enabled ? demodulator.wfmDecode : nil
        )
    }
}

public struct RadioSceneReception: Sendable {
    public let samples: [Float]
    /// Optional right-channel PCM for stereo demodulators such as WFM Stereo.
    public let rightSamples: [Float]?
    /// Narrowband I/Q after decimation, before the IF filter.
    public let spectrum: TVSpectrum?
    /// Wideband 768 kHz RF at this receiver's observation window (centered at rx.tuningHz).
    public let environment: TVSpectrum?
    public let overloaded: Bool
    /// Peak of the recovered audio in dBFS, floored at -100 dB.
    public let levelDB: Float
    /// Live adaptive Morse decode state when demodulating CW.
    public let cwDecode: CWDecodeSnapshot?
    /// Live Baudot decode state when demodulating RTTY.
    public let rttyDecode: RTTYDecodeSnapshot?
    /// Live stereo pilot & RDS decode state when demodulating WFM.
    public let wfmDecode: WFMDecodeSnapshot?
    public init(samples: [Float], rightSamples: [Float]? = nil, spectrum: TVSpectrum?, environment: TVSpectrum?,
                overloaded: Bool, levelDB: Float, cwDecode: CWDecodeSnapshot? = nil,
                rttyDecode: RTTYDecodeSnapshot? = nil, wfmDecode: WFMDecodeSnapshot? = nil) {
        self.samples = samples
        self.rightSamples = rightSamples
        self.spectrum = spectrum
        self.environment = environment
        self.overloaded = overloaded
        self.levelDB = levelDB
        self.cwDecode = cwDecode
        self.rttyDecode = rttyDecode
        self.wfmDecode = wfmDecode
    }
    public var isClipping: Bool { levelDB > -0.5 }
    static func level(of samples: [Float]) -> Float {
        var peak: Float = 0
        for sample in samples { peak = max(peak, abs(sample)) }
        return 20 * log10(max(1e-5, peak))
    }
}

public struct RadioSceneFrame: Sendable {
    public let firstAudioSample: Int64
    public let transmitSpectra: [UUID: TVSpectrum]
    public let receptions: [UUID: RadioSceneReception]
}

/// Thread-safe work item for parallel TX baseband generation.
private final class SceneTXWork: @unchecked Sendable {
    let id: UUID
    let tx: RadioSceneTX
    let pcm: [Float]
    let rightPCM: [Float]?
    let neededByAnyRX: Bool
    let measure: Bool
    var state: SceneTXState
    var baseband = SceneTXBaseband(i: [], q: [], active: false)
    var spectrum: TVSpectrum?
    var failure: Error?

    init(id: UUID, tx: RadioSceneTX, pcm: [Float], rightPCM: [Float]? = nil, neededByAnyRX: Bool, measure: Bool, state: SceneTXState) {
        self.id = id; self.tx = tx; self.pcm = pcm; self.rightPCM = rightPCM
        self.neededByAnyRX = neededByAnyRX; self.measure = measure; self.state = state
    }

    func run(analyzer: TVSpectrumAnalyzer) {
        do {
            let result = try state.process(pcm, right: rightPCM, tx: tx, neededByAnyRX: neededByAnyRX, measure: measure)
            baseband = result
            if measure && result.active && !result.i.isEmpty {
                spectrum = analyzer.analyze(i: result.i, q: result.q, rate: RadioSceneSettings.sampleRate,
                                            centerHz: tx.carrierHz, windows: 2)
            }
        } catch {
            failure = error
        }
    }
}

/// Shared 30–3000 MHz multi-station RF environment.
///
/// Each receiver observes a local 768 kHz complex window around its own absolute
/// `tuningHz`. Transmitters are band-culled per receiver before propagation and
/// projected into each matching receiver's window with continuous phase, so 16
/// stations across 30–3000 MHz never require materializing a gigahertz stream.
public struct RadioSceneEngine: Sendable {
    private var transmitters: [UUID: SceneTXState] = [:]
    private var receivers: [UUID: SceneRXState] = [:]
    private struct PathID: Hashable, Sendable { let tx: UUID, rx: UUID }
    private var paths: [PathID: ScenePath] = [:]
    private let analyzer = TVSpectrumAnalyzer(log2Size: 11)
    public private(set) var audioCursor: Int64 = 0

    public init(audioCursor: Int64 = 0) {
        precondition(audioCursor >= 0)
        self.audioCursor = audioCursor
    }

    /// True if `tx` has energy overlapping `rx`'s 768 kHz local observation window.
    public static func isVisible(tx: RadioSceneTX, to rx: RadioSceneRX) -> Bool {
        let halfWindow = RadioSceneSettings.sampleRate / 2
        let halfBW = tx.parameters.bandwidth(tx.mode) / 2
        return abs(tx.carrierHz - rx.tuningHz) <= halfWindow + halfBW
    }

    /// Missing TX input is silence. Validates the entire block before touching state.
    public mutating func process(_ inputs: [UUID: [Float]], rightInputs: [UUID: [Float]] = [:], count: Int,
                                 settings: RadioSceneSettings,
                                 measure: Bool = true) throws -> RadioSceneFrame {
        try settings.validate()
        guard (1...8192).contains(count),
              inputs.values.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }),
              rightInputs.values.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }),
              settings.transmitters.filter({ $0.mode == .cw || $0.mode == .rtty }).allSatisfy({ tx in
                  (inputs[tx.id] ?? []).allSatisfy { (0...1).contains($0) }
              }) else {
            throw FMError.invalidSignal
        }

        let txIDs = Set(settings.transmitters.map(\.id))
        let rxIDs = Set(settings.receivers.map(\.id))
        transmitters = transmitters.filter { txIDs.contains($0.key) }
        receivers = receivers.filter { rxIDs.contains($0.key) }
        paths = paths.filter { txIDs.contains($0.key.tx) && rxIDs.contains($0.key.rx) }

        let silence = [Float](repeating: 0, count: count)
        let rfCount = count * 16
        let rfStart = audioCursor * 16

        // 1. Prepare TX work items with per-RX band-culling flags.
        var works: [SceneTXWork] = []
        works.reserveCapacity(settings.transmitters.count)
        for tx in settings.transmitters {
            let state = try transmitters[tx.id] ?? SceneTXState(tx)
            let visible = settings.receivers.contains { rx in Self.isVisible(tx: tx, to: rx) }
            works.append(SceneTXWork(
                id: tx.id, tx: tx, pcm: inputs[tx.id] ?? silence, rightPCM: rightInputs[tx.id],
                neededByAnyRX: visible, measure: measure, state: state
            ))
        }

        // Run active transmitters in parallel across cores when multiple stations are on air.
        let batch = works
        let activeCount = batch.filter { $0.tx.enabled || $0.state.amplitude >= 1e-6 }.count
        if activeCount > 1 {
            let spectrumAnalyzer = analyzer
            DispatchQueue.concurrentPerform(iterations: batch.count) { idx in
                batch[idx].run(analyzer: spectrumAnalyzer)
            }
        } else {
            for work in batch { work.run(analyzer: analyzer) }
        }

        var signals: [UUID: SceneTXBaseband] = [:]
        var spectra: [UUID: TVSpectrum] = [:]
        for work in works {
            if let error = work.failure { throw error }
            transmitters[work.id] = work.state
            signals[work.id] = work.baseband
            if let spec = work.spectrum { spectra[work.id] = spec }
        }

        // 2. Shared coherent AWGN across overlapping RX windows; statistically
        // independent AWGN for non-overlapping frequency bands.
        var envNoisePerRX: [([Float], [Float])] = []
        envNoisePerRX.reserveCapacity(settings.receivers.count)
        if !settings.receivers.isEmpty {
            let rx0Freq = settings.receivers[0].tuningHz
            let baseSeed = settings.seed ^ UInt64(bitPattern: Int64((rx0Freq / RadioSceneSettings.sampleRate).rounded())) &* 0x9e3779b97f4a7c15
            let shared0 = RadioEnvironmentNoise.generate(count: rfCount, startSample: rfStart, seed: baseSeed)
            envNoisePerRX.append(shared0)

            for index in 1..<settings.receivers.count {
                let rxFreq = settings.receivers[index].tuningHz
                let delta = rx0Freq - rxFreq
                if abs(delta) < RadioSceneSettings.sampleRate {
                    // Overlapping windows share the exact same coherent noise field, frequency-shifted.
                    let shifted = RadioEnvironmentNoise.frequencyShift(
                        i: shared0.0, q: shared0.1,
                        deltaHz: delta, rate: RadioSceneSettings.sampleRate, startSample: rfStart
                    )
                    envNoisePerRX.append(shifted)
                } else {
                    // Disjoint frequency bands have independent white Gaussian noise.
                    let bandTile = Int64((rxFreq / RadioSceneSettings.sampleRate).rounded())
                    let tileSeed = settings.seed ^ UInt64(bitPattern: bandTile) &* 0x9e3779b97f4a7c15 ^ UInt64(index + 1) &* 0x517cc1b727220a95
                    envNoisePerRX.append(RadioEnvironmentNoise.generate(count: rfCount, startSample: rfStart, seed: tileSeed))
                }
            }
        }

        // 3. Project visible TX paths into each RX window and demodulate.
        var receptions: [UUID: RadioSceneReception] = [:]
        for (index, rx) in settings.receivers.enumerated() {
            var i = [Float](repeating: 0, count: rfCount)
            var q = [Float](repeating: 0, count: rfCount)
            for tx in settings.transmitters {
                let id = PathID(tx: tx.id, rx: rx.id)
                var path = paths[id] ?? ScenePath()
                if let signal = signals[tx.id], signal.active, Self.isVisible(tx: tx, to: rx) {
                    path.add(i: signal.i, q: signal.q, tx: tx, rx: rx, settings: settings, to: &i, &q)
                } else {
                    path.clearHistory()
                }
                paths[id] = path
            }
            var state = try receivers[rx.id] ?? SceneRXState(rx, seed: settings.seed ^ UInt64(index + 1) &* 0x5258_9e37)
            let (noiseI, noiseQ) = envNoisePerRX[index]
            receptions[rx.id] = try state.process(
                i: i, q: q,
                envNoiseI: noiseI, envNoiseQ: noiseQ,
                rx: rx, settings: settings,
                measure: measure, analyzer: analyzer
            )
            receivers[rx.id] = state
        }

        let result = RadioSceneFrame(firstAudioSample: audioCursor, transmitSpectra: spectra, receptions: receptions)
        audioCursor += Int64(count)
        return result
    }
}
