import Foundation
import Dispatch
#if os(Windows)
import CRadioHam
#else
import Accelerate
#endif

private func scaleRadioSamples(_ samples: inout [Float], by gain: Float) {
    samples.withUnsafeMutableBufferPointer { buffer in
        guard let data = buffer.baseAddress else { return }
        #if os(Windows)
        for index in buffer.indices { buffer[index] *= gain }
        #else
        var gain = gain
        vDSP_vsmul(data, 1, &gain, data, 1, vDSP_Length(buffer.count))
        #endif
    }
}

public enum RadioSceneMode: String, CaseIterable, Codable, Sendable {
    case am = "AM", dsbsc = "DSB-SC", vsb = "VSB", fm = "FM", nbfm = "NBFM", wfm = "WFM", usb = "USB", lsb = "LSB", pm = "PM", pwm = "PWM", ppm = "PPM", cw = "CW", rtty = "RTTY", psk31 = "PSK31", psk63 = "PSK63", psk125 = "PSK125", ft8 = "FT8", aprs = "APRS", pocsag = "POCSAG", c4fm = "C4FM", lora = "LoRa", sstv = "SSTV"
    case ft4 = "FT4", wspr = "WSPR", jt65 = "JT65", jt9 = "JT9", js8 = "JS8"
    case olivia = "Olivia", contestia = "Contestia", mfsk16 = "MFSK16", mt63 = "MT63"
    case hellschreiber = "Hellschreiber", thor = "THOR", dominoex = "DominoEX"

    public var isDifferentialPSK: Bool { self == .psk31 || self == .psk63 || self == .psk125 }
}

public struct RadioStationParameters: Codable, Equatable, Sendable {
    public var am = AMSettings()
    public var dsbsc = DSBSCSettings()
    public var vsb = VSBSettings()
    public var fm = FMSettings()
    public var nbfm = NBFMSettings()
    public var wfm = WFMSettings()
    public var ssb = SSBSettings()
    public var cw = CWSettings()
    public var rtty = RTTYSettings()
    public var psk31 = PSK31Settings()
    public var amateur = RadioAmateurSettings()
    public var ft8 = FT8Settings.sceneDefault
    public var aprs = APRSSettings()
    public var pocsag = POCSAGSettings()
    public var c4fm = C4FMSettings()
    public var lora = LoRaSettings()
    public var sstv = RadioSSTVSettings()
    public var pm = PMSettings()
    public var pwm = PWMSettings()
    public var ppm = PPMSettings()
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        am = try c.decodeIfPresent(AMSettings.self, forKey: .am) ?? AMSettings()
        dsbsc = try c.decodeIfPresent(DSBSCSettings.self, forKey: .dsbsc) ?? DSBSCSettings()
        vsb = try c.decodeIfPresent(VSBSettings.self, forKey: .vsb) ?? VSBSettings()
        fm = try c.decodeIfPresent(FMSettings.self, forKey: .fm) ?? FMSettings()
        nbfm = try c.decodeIfPresent(NBFMSettings.self, forKey: .nbfm) ?? NBFMSettings()
        wfm = try c.decodeIfPresent(WFMSettings.self, forKey: .wfm) ?? WFMSettings()
        ssb = try c.decodeIfPresent(SSBSettings.self, forKey: .ssb) ?? SSBSettings()
        cw = try c.decodeIfPresent(CWSettings.self, forKey: .cw) ?? CWSettings()
        rtty = try c.decodeIfPresent(RTTYSettings.self, forKey: .rtty) ?? RTTYSettings()
        psk31 = try c.decodeIfPresent(PSK31Settings.self, forKey: .psk31) ?? PSK31Settings()
        amateur = try c.decodeIfPresent(RadioAmateurSettings.self, forKey: .amateur) ?? RadioAmateurSettings()
        ft8 = try c.decodeIfPresent(FT8Settings.self, forKey: .ft8) ?? FT8Settings.sceneDefault
        aprs = try c.decodeIfPresent(APRSSettings.self, forKey: .aprs) ?? APRSSettings()
        pocsag = try c.decodeIfPresent(POCSAGSettings.self, forKey: .pocsag) ?? POCSAGSettings()
        c4fm = try c.decodeIfPresent(C4FMSettings.self, forKey: .c4fm) ?? C4FMSettings()
        lora = try c.decodeIfPresent(LoRaSettings.self, forKey: .lora) ?? LoRaSettings()
        sstv = try c.decodeIfPresent(RadioSSTVSettings.self, forKey: .sstv) ?? RadioSSTVSettings()
        pm = try c.decodeIfPresent(PMSettings.self, forKey: .pm) ?? PMSettings()
        pwm = try c.decodeIfPresent(PWMSettings.self, forKey: .pwm) ?? PWMSettings()
        ppm = try c.decodeIfPresent(PPMSettings.self, forKey: .ppm) ?? PPMSettings()
    }
    public func pskSettings(_ mode: RadioSceneMode) -> PSK31Settings {
        var settings = psk31
        if mode == .psk63 { settings.baudRate = .psk63 }
        if mode == .psk125 { settings.baudRate = .psk125 }
        return settings
    }

    public func usesNativeAmateur(_ mode: RadioSceneMode) -> Bool {
        mode.isAmateurData || (mode == .ft8 && ft8.speedMode == .wsjt)
    }

    public func sampleRate(_ mode: RadioSceneMode) -> Double {
        switch mode {
        case .am: am.iqSampleRate
        case .dsbsc: dsbsc.iqSampleRate
        case .vsb: vsb.iqSampleRate
        case .fm: fm.iqSampleRate
        case .nbfm: nbfm.iqSampleRate
        case .wfm: wfm.iqSampleRate
        case .usb, .lsb: ssb.iqSampleRate
        case .cw: cw.iqSampleRate
        case .rtty: rtty.iqSampleRate
        case .psk31, .psk63, .psk125: psk31.iqSampleRate
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: RadioAmateurModem.ssbSettings().iqSampleRate
        case .ft8: ft8.speedMode == .wsjt ? RadioAmateurModem.ssbSettings().iqSampleRate : ft8.iqSampleRate
        case .aprs: aprs.iqSampleRate
        case .pocsag: pocsag.iqSampleRate
        case .c4fm: c4fm.iqSampleRate
        case .lora: lora.iqSampleRate
        case .sstv: sstv.iqSampleRate
        case .pm: pm.iqSampleRate
        case .pwm: pwm.iqSampleRate
        case .ppm: ppm.iqSampleRate
        }
    }
    public func bandwidth(_ mode: RadioSceneMode) -> Double {
        switch mode {
        case .am: am.audioBandwidthHz * 3
        case .dsbsc: dsbsc.audioBandwidthHz * 2
        case .vsb: vsb.audioBandwidthHz + vsb.vestigeBandwidthHz
        case .fm: (fm.deviationHz + fm.audioBandwidthHz) * 2
        case .nbfm: (nbfm.deviationHz + nbfm.audioBandwidthHz) * 2
        case .wfm: (wfm.deviationHz + 57_000) * 2
        case .usb, .lsb: ssb.audioBandwidthHz
        case .cw: cw.receiveBandwidthHz
        case .rtty: rtty.shiftHz + max(240, rtty.baudRate * 3)
        case .psk31, .psk63, .psk125: pskSettings(mode).baudRate.rawValue * 7.68
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: 7_000
        case .ft8: ft8.speedMode == .wsjt ? 7_000 : max(200, ft8.speedMode.bandwidthHz * 2)
        case .aprs: (aprs.deviationHz + 3_000) * 2
        case .pocsag: (pocsag.deviationHz + pocsag.baudRate.rateHz * 1.5) * 2
        case .c4fm: (c4fm.peakDeviationHz + c4fm.symbolRate.rateHz * 0.8) * 2
        case .lora: lora.bandwidth.hz
        case .sstv: (sstv.deviationHz + 3_000) * 2
        case .pm: (pm.phaseDeviationRadians + 1) * pm.audioBandwidthHz * 2
        case .pwm: min(pwm.iqSampleRate * 0.44, pwm.pulseRateHz * 3.5) * 2
        case .ppm: min(ppm.iqSampleRate * 0.44, ppm.pulseRateHz * 4.2) * 2
        }
    }
    func validate(_ mode: RadioSceneMode) throws {
        let audioRate: Int
        switch mode {
        case .am: try am.validate(); audioRate = am.audioSampleRate
        case .dsbsc: try dsbsc.validate(); audioRate = dsbsc.audioSampleRate
        case .vsb: try vsb.validate(); audioRate = vsb.audioSampleRate
        case .fm: try fm.validate(); audioRate = fm.audioSampleRate
        case .nbfm: try nbfm.validate(); audioRate = nbfm.audioSampleRate
        case .wfm: try wfm.validate(); audioRate = wfm.audioSampleRate
        case .usb, .lsb: try ssb.validate(); audioRate = ssb.audioSampleRate
        case .cw: try cw.validate(); audioRate = cw.audioSampleRate
        case .rtty: try rtty.validate(); audioRate = rtty.audioSampleRate
        case .psk31, .psk63, .psk125: try pskSettings(mode).validate(); audioRate = psk31.audioSampleRate
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex:
            guard amateur.isValid(for: mode) else { throw FMError.invalidSettings }
            audioRate = 48_000
        case .ft8:
            if ft8.speedMode == .wsjt {
                guard amateur.isValid(for: mode) else { throw FMError.invalidSettings }
                audioRate = 48_000
            } else {
                try ft8.validate()
                audioRate = ft8.audioSampleRate
            }
        case .aprs: try aprs.validate(); audioRate = aprs.audioSampleRate
        case .pocsag: try pocsag.validate(); audioRate = pocsag.audioSampleRate
        case .c4fm: try c4fm.validate(); audioRate = c4fm.audioSampleRate
        case .lora: try lora.validate(); audioRate = lora.audioSampleRate
        case .sstv: try sstv.validate(); audioRate = sstv.audioSampleRate
        case .pm: try pm.validate(); audioRate = pm.audioSampleRate
        case .pwm: try pwm.validate(); audioRate = pwm.audioSampleRate
        case .ppm: try ppm.validate(); audioRate = ppm.audioSampleRate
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
    /// Absolute carrier frequency in Hz (1.8 MHz – 3000 MHz).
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
    private(set) var antennaConfiguration: RadioAntennaSettings?
    public var antenna: RadioAntennaSettings {
        get { antennaConfiguration ?? .init() }
        set { antennaConfiguration = newValue == .init() ? nil : newValue }
    }
    public init(id: UUID = UUID()) { self.id = id }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, mode, carrierHz, powerDB, positionKm, positionYKm, heightM
        case toneHz, morseText, wordsPerMinute, rttyText, parameters
        case antennaConfiguration = "antenna"
    }
}

public struct RadioSceneRX: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var enabled = true
    public var mode: RadioSceneMode = .am
    /// Absolute tuning frequency in Hz (1.8 MHz – 3000 MHz).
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
    private(set) var antennaConfiguration: RadioAntennaSettings?
    public var antenna: RadioAntennaSettings {
        get { antennaConfiguration ?? .init() }
        set { antennaConfiguration = newValue == .init() ? nil : newValue }
    }
    public init(id: UUID = UUID()) { self.id = id }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, mode, tuningHz, gainDB, positionKm, positionYKm, heightM
        case overloadEnabled, parameters
        case antennaConfiguration = "antenna"
    }
}

public enum RadioInterfererKind: String, CaseIterable, Codable, Sendable {
    case cwTone = "CW Tone"
    case bandNoise = "Band Noise"
    case sweepChirp = "Sweep Chirp"
    case pulseRadar = "Pulse / Radar"
    case combSpurs = "Comb Spurs"
    case broadbandImpulse = "Impulse Arc"
}

public struct RadioSceneInterferer: Identifiable, Codable, Equatable, Sendable {
    public static let powerRange: ClosedRange<Float> = -60...24
    public static let bandwidthRange: ClosedRange<Double> = 1_000...600_000
    public static let rateRange: ClosedRange<Double> = 0.2...80.0

    public var id: UUID
    public var enabled = true
    public var kind: RadioInterfererKind = .bandNoise
    /// Absolute center frequency in Hz (1.8 MHz – 3000 MHz).
    public var carrierHz = RadioSceneSettings.defaultFrequencyHz
    /// Relative interference drive (-60...+24 dB before propagation).
    public var powerDB: Float = -6
    /// Occupied / swept bandwidth in Hz (1 kHz – 600 kHz).
    public var bandwidthHz: Double = 30_000
    /// Sweep / pulse / impulse repetition rate in Hz (0.2 – 80 Hz).
    public var rateHz: Double = 2.5
    /// Horizontal X position in km (-10...10).
    public var positionKm = 0.8
    /// Horizontal Y position in km (-10...10).
    public var positionYKm = -0.6
    /// Antenna height above ground in meters (2...300).
    public var heightM = 25.0
    private(set) var antennaConfiguration: RadioAntennaSettings?
    public var antenna: RadioAntennaSettings {
        get { antennaConfiguration ?? .init() }
        set { antennaConfiguration = newValue == .init() ? nil : newValue }
    }

    public init(id: UUID = UUID()) { self.id = id }

    public var effectiveBandwidthHz: Double {
        switch kind {
        case .cwTone: 2_000
        case .broadbandImpulse: RadioSceneSettings.sampleRate
        default: bandwidthHz
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, kind, carrierHz, powerDB, bandwidthHz, rateHz
        case positionKm, positionYKm, heightM
        case antennaConfiguration = "antenna"
    }
}

/// Receiver-independent wideband 768 kHz RF spectrum observation probe.
public struct RadioScenePanoramaProbe: Codable, Equatable, Sendable {
    public var enabled = false
    /// Absolute center frequency in Hz (1.8 MHz – 3000 MHz).
    public var centerHz = RadioSceneSettings.defaultFrequencyHz
    /// Horizontal X position in km (-10...10).
    public var positionKm = 0.0
    /// Horizontal Y position in km (-10...10).
    public var positionYKm = 0.0
    /// Probe antenna height above ground in meters (2...300).
    public var heightM = 20.0
    /// Probe front-end gain (-24...+24 dB).
    public var gainDB: Float = 0

    public init() {}
}

public struct RadioSceneSettings: Codable, Equatable, Sendable {
    /// Per-receiver local RF observation window sample rate (768 kHz = ±384 kHz).
    public static let sampleRate = 768_000.0
    public static let minFrequencyHz = 1_800_000.0
    public static let maxFrequencyHz = 3_000_000_000.0
    public static let defaultFrequencyHz = 100_000_000.0
    /// Fixed 16-channel mixer rack: stations are muted/powered rather than added/removed.
    public static let transmitterSlots = 16
    public static let defaultEnabledTransmitters = 4
    public static let receiverSlots = 4
    /// Up to 8 independent RF interferers / jammers on top of the 16 transmitters.
    public static let interfererSlots = 8

    public var transmitters: [RadioSceneTX] = []
    public var receivers: [RadioSceneRX] = []
    public var interferers: [RadioSceneInterferer] = []
    public var panoramaProbe = RadioScenePanoramaProbe()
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        transmitters = try c.decodeIfPresent([RadioSceneTX].self, forKey: .transmitters) ?? []
        receivers = try c.decodeIfPresent([RadioSceneRX].self, forKey: .receivers) ?? []
        interferers = try c.decodeIfPresent([RadioSceneInterferer].self, forKey: .interferers) ?? []
        panoramaProbe = try c.decodeIfPresent(RadioScenePanoramaProbe.self, forKey: .panoramaProbe) ?? .init()
        noiseDB = try c.decodeIfPresent(Float.self, forKey: .noiseDB) ?? -80
        echoGain = try c.decodeIfPresent(Float.self, forKey: .echoGain) ?? 0
        echoDelayMicroseconds = try c.decodeIfPresent(Double.self, forKey: .echoDelayMicroseconds) ?? 30.0
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? 42
        propagation = try c.decodeIfPresent(RadioPropagationSettings.self, forKey: .propagation) ?? .init()
    }

    public func validate() throws {
        try propagation.validate()
        guard transmitters.count <= Self.transmitterSlots,
              receivers.count <= Self.receiverSlots,
              interferers.count <= Self.interfererSlots,
              Set(transmitters.map(\.id)).count == transmitters.count,
              Set(receivers.map(\.id)).count == receivers.count,
              Set(interferers.map(\.id)).count == interferers.count,
              noiseDB.isFinite, (-120...(-20)).contains(noiseDB),
              echoGain.isFinite, (0...0.8).contains(echoGain),
              echoDelayMicroseconds.isFinite, (0...1000).contains(echoDelayMicroseconds),
              panoramaProbe.centerHz.isFinite, (Self.minFrequencyHz...Self.maxFrequencyHz).contains(panoramaProbe.centerHz),
              panoramaProbe.positionKm.isFinite, (-10...10).contains(panoramaProbe.positionKm),
              panoramaProbe.positionYKm.isFinite, (-10...10).contains(panoramaProbe.positionYKm),
              panoramaProbe.heightM.isFinite, (2...300).contains(panoramaProbe.heightM),
              panoramaProbe.gainDB.isFinite, (-24...24).contains(panoramaProbe.gainDB) else {
            throw FMError.invalidSettings
        }
        for tx in transmitters {
            try tx.parameters.validate(tx.mode)
            try tx.antennaConfiguration?.validate()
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
        for jam in interferers {
            try jam.antennaConfiguration?.validate()
            guard jam.carrierHz.isFinite,
                  (Self.minFrequencyHz...Self.maxFrequencyHz).contains(jam.carrierHz),
                  jam.powerDB.isFinite, RadioSceneInterferer.powerRange.contains(jam.powerDB),
                  jam.bandwidthHz.isFinite, RadioSceneInterferer.bandwidthRange.contains(jam.bandwidthHz),
                  jam.rateHz.isFinite, RadioSceneInterferer.rateRange.contains(jam.rateHz),
                  jam.positionKm.isFinite, (-10...10).contains(jam.positionKm),
                  jam.positionYKm.isFinite, (-10...10).contains(jam.positionYKm),
                  jam.heightM.isFinite, (2...300).contains(jam.heightM) else {
                throw FMError.invalidSettings
            }
        }
        for rx in receivers {
            try rx.parameters.validate(rx.mode)
            try rx.antennaConfiguration?.validate()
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
    case am(AMTransmitter), dsbsc(DSBSCTransmitter), vsb(VSBTransmitter), fm(FMTransmitter), nbfm(NBFMTransmitter), wfm(WFMTransmitter), ssb(SSBTransmitter), cw(CWTransmitter), rtty(RTTYTransmitter), psk31(PSK31Transmitter), ft8(FT8Transmitter), aprs(APRSTransmitter), pocsag(POCSAGTransmitter), c4fm(C4FMTransmitter), lora(LoRaTransmitter), sstv(RadioSSTVTransmitter), pm(PMTransmitter), pwm(PWMTransmitter), ppm(PPMTransmitter)
    case amateur(RadioAmateurTransmitter)
    init(_ tx: RadioSceneTX, startTime: Double, elapsedAudioSamples: Int64) throws {
        switch tx.mode {
        case .am: self = .am(try AMTransmitter(settings: tx.parameters.am))
        case .dsbsc: self = .dsbsc(try DSBSCTransmitter(settings: tx.parameters.dsbsc))
        case .vsb: self = .vsb(try VSBTransmitter(settings: tx.parameters.vsb))
        case .fm: self = .fm(try FMTransmitter(settings: tx.parameters.fm))
        case .nbfm: self = .nbfm(try NBFMTransmitter(settings: tx.parameters.nbfm))
        case .wfm: self = .wfm(try WFMTransmitter(settings: tx.parameters.wfm))
        case .usb, .lsb:
            var s = tx.parameters.ssb; s.sideband = tx.mode == .usb ? .usb : .lsb
            self = .ssb(try SSBTransmitter(settings: s))
        case .cw: self = .cw(try CWTransmitter(settings: tx.parameters.cw))
        case .rtty: self = .rtty(try RTTYTransmitter(settings: tx.parameters.rtty))
        case .psk31, .psk63, .psk125: self = .psk31(try PSK31Transmitter(settings: tx.parameters.pskSettings(tx.mode), elapsedAudioSamples: elapsedAudioSamples))
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: self = .amateur(try RadioAmateurTransmitter(mode: tx.mode, settings: tx.parameters.amateur, startTime: startTime))
        case .ft8:
            if tx.parameters.usesNativeAmateur(tx.mode) {
                self = .amateur(try RadioAmateurTransmitter(mode: tx.mode, settings: tx.parameters.amateur, startTime: startTime))
            } else {
                self = .ft8(try FT8Transmitter(settings: tx.parameters.ft8, elapsedAudioSamples: elapsedAudioSamples))
            }
        case .aprs: self = .aprs(try APRSTransmitter(settings: tx.parameters.aprs))
        case .pocsag: self = .pocsag(try POCSAGTransmitter(settings: tx.parameters.pocsag))
        case .c4fm: self = .c4fm(try C4FMTransmitter(settings: tx.parameters.c4fm))
        case .lora: self = .lora(try LoRaTransmitter(settings: tx.parameters.lora, elapsedAudioSamples: elapsedAudioSamples))
        case .sstv: self = .sstv(try RadioSSTVTransmitter(settings: tx.parameters.sstv))
        case .pm: self = .pm(try PMTransmitter(settings: tx.parameters.pm))
        case .pwm: self = .pwm(try PWMTransmitter(settings: tx.parameters.pwm))
        case .ppm: self = .ppm(try PPMTransmitter(settings: tx.parameters.ppm))
        }
    }
    mutating func process(_ pcm: [Float], right: [Float]? = nil) throws -> FMIQ {
        switch self {
        case .am(var x): let result = try x.transmit(pcm); self = .am(x); return result
        case .dsbsc(var x): let result = try x.transmit(pcm); self = .dsbsc(x); return result
        case .vsb(var x): let result = try x.transmit(pcm); self = .vsb(x); return result
        case .fm(var x): let result = try x.transmit(pcm); self = .fm(x); return result
        case .nbfm(var x): let result = try x.transmit(pcm); self = .nbfm(x); return result
        case .wfm(var x):
            let result = try x.transmit(left: pcm, right: right ?? pcm)
            self = .wfm(x)
            return result
        case .ssb(var x): let result = try x.transmit(pcm); self = .ssb(x); return result
        case .cw(var x): let result = try x.transmit(pcm); self = .cw(x); return result
        case .rtty(var x): let result = try x.transmit(pcm); self = .rtty(x); return result
        case .psk31(var x): let result = try x.transmit(pcm); self = .psk31(x); return result
        case .amateur(var transmitter):
            let result = try transmitter.transmit(count: pcm.count)
            self = .amateur(transmitter)
            return result
        case .ft8(var x): let result = try x.transmit(pcm); self = .ft8(x); return result
        case .aprs(var x): let result = try x.transmit(pcm); self = .aprs(x); return result
        case .pocsag(var x): let result = try x.transmit(pcm); self = .pocsag(x); return result
        case .c4fm(var x): let result = try x.transmit(pcm); self = .c4fm(x); return result
        case .lora(var x): let result = try x.transmit(pcm); self = .lora(x); return result
        case .sstv(var x): let result = try x.transmit(pcm); self = .sstv(x); return result
        case .pm(var x): let result = try x.transmit(pcm); self = .pm(x); return result
        case .pwm(var x): let result = try x.transmit(pcm); self = .pwm(x); return result
        case .ppm(var x): let result = try x.transmit(pcm); self = .ppm(x); return result
        }
    }
}

private enum SceneDemodulator: Sendable {
    case am(AMReceiver), dsbsc(DSBSCReceiver), vsb(VSBReceiver), fm(FMReceiver), nbfm(NBFMReceiver), wfm(WFMReceiver), ssb(SSBReceiver), cw(CWReceiver), rtty(RTTYReceiver), psk31(PSK31Receiver), ft8(FT8Receiver), aprs(APRSReceiver), pocsag(POCSAGReceiver), c4fm(C4FMReceiver), lora(LoRaReceiver), sstv(RadioSSTVReceiver), pm(PMReceiver), pwm(PWMReceiver), ppm(PPMReceiver)
    case amateur(RadioAmateurReceiver)
    init(_ rx: RadioSceneRX, startTime: Double) throws {
        switch rx.mode {
        case .am: var s = rx.parameters.am; s.tuningOffsetHz = 0; self = .am(try AMReceiver(settings: s))
        case .dsbsc: var s = rx.parameters.dsbsc; s.tuningOffsetHz = 0; self = .dsbsc(try DSBSCReceiver(settings: s))
        case .vsb: var s = rx.parameters.vsb; s.tuningOffsetHz = 0; self = .vsb(try VSBReceiver(settings: s))
        case .fm: var s = rx.parameters.fm; s.tuningOffsetHz = 0; self = .fm(try FMReceiver(settings: s))
        case .nbfm: var s = rx.parameters.nbfm; s.tuningOffsetHz = 0; self = .nbfm(try NBFMReceiver(settings: s))
        case .wfm: var s = rx.parameters.wfm; s.tuningOffsetHz = 0; self = .wfm(try WFMReceiver(settings: s))
        case .usb, .lsb:
            var s = rx.parameters.ssb; s.sideband = rx.mode == .usb ? .usb : .lsb; s.tuningOffsetHz = 0
            self = .ssb(try SSBReceiver(settings: s))
        case .cw: var s = rx.parameters.cw; s.tuningOffsetHz = 0; self = .cw(try CWReceiver(settings: s))
        case .rtty: var s = rx.parameters.rtty; s.tuningOffsetHz = 0; self = .rtty(try RTTYReceiver(settings: s))
        case .psk31, .psk63, .psk125: var s = rx.parameters.pskSettings(rx.mode); s.tuningOffsetHz = 0; self = .psk31(try PSK31Receiver(settings: s))
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: self = .amateur(try RadioAmateurReceiver(mode: rx.mode, startTime: startTime))
        case .ft8:
            if rx.parameters.usesNativeAmateur(rx.mode) {
                self = .amateur(try RadioAmateurReceiver(mode: rx.mode, startTime: startTime))
            } else {
                var settings = rx.parameters.ft8
                settings.tuningOffsetHz = 0
                self = .ft8(try FT8Receiver(settings: settings))
            }
        case .aprs: var s = rx.parameters.aprs; s.tuningOffsetHz = 0; self = .aprs(try APRSReceiver(settings: s))
        case .pocsag: var s = rx.parameters.pocsag; s.tuningOffsetHz = 0; self = .pocsag(try POCSAGReceiver(settings: s))
        case .c4fm: var s = rx.parameters.c4fm; s.tuningOffsetHz = 0; self = .c4fm(try C4FMReceiver(settings: s))
        case .lora: var s = rx.parameters.lora; s.tuningOffsetHz = 0; self = .lora(try LoRaReceiver(settings: s))
        case .sstv: var s = rx.parameters.sstv; s.tuningOffsetHz = 0; self = .sstv(try RadioSSTVReceiver(settings: s))
        case .pm: var s = rx.parameters.pm; s.tuningOffsetHz = 0; self = .pm(try PMReceiver(settings: s))
        case .pwm: var s = rx.parameters.pwm; s.tuningOffsetHz = 0; self = .pwm(try PWMReceiver(settings: s))
        case .ppm: var s = rx.parameters.ppm; s.tuningOffsetHz = 0; self = .ppm(try PPMReceiver(settings: s))
        }
    }
    mutating func process(_ iq: FMIQ) throws -> (left: [Float], right: [Float]?) {
        switch self {
        case .am(var x): let result = try x.receive(iq); self = .am(x); return (result, nil)
        case .dsbsc(var x): let result = try x.receive(iq); self = .dsbsc(x); return (result, nil)
        case .vsb(var x): let result = try x.receive(iq); self = .vsb(x); return (result, nil)
        case .fm(var x): let result = try x.receive(iq); self = .fm(x); return (result, nil)
        case .nbfm(var x): let result = try x.receive(iq); self = .nbfm(x); return (result, nil)
        case .wfm(var x): let result = try x.receiveStereo(iq); self = .wfm(x); return (result.left, result.right)
        case .ssb(var x): let result = try x.receive(iq); self = .ssb(x); return (result, nil)
        case .cw(var x): let result = try x.receive(iq); self = .cw(x); return (result, nil)
        case .rtty(var x): let result = try x.receive(iq); self = .rtty(x); return (result, nil)
        case .psk31(var x): let result = try x.receive(iq); self = .psk31(x); return (result, nil)
        case .amateur(var receiver):
            let result = try receiver.receive(iq)
            self = .amateur(receiver)
            return (result, nil)
        case .ft8(var x): let result = try x.receive(iq); self = .ft8(x); return (result, nil)
        case .aprs(var x): let result = try x.receive(iq); self = .aprs(x); return (result, nil)
        case .pocsag(var x): let result = try x.receive(iq); self = .pocsag(x); return (result, nil)
        case .c4fm(var x): let result = try x.receive(iq); self = .c4fm(x); return (result, nil)
        case .lora(var x): let result = try x.receive(iq); self = .lora(x); return (result, nil)
        case .sstv(var x): let result = try x.receive(iq); self = .sstv(x); return (result, nil)
        case .pm(var x): let result = try x.receive(iq); self = .pm(x); return (result, nil)
        case .pwm(var x): let result = try x.receive(iq); self = .pwm(x); return (result, nil)
        case .ppm(var x): let result = try x.receive(iq); self = .ppm(x); return (result, nil)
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
    var aprsDecode: APRSDecodeSnapshot? {
        if case .aprs(let x) = self { return x.decoded }
        return nil
    }
    var pocsagDecode: POCSAGDecodeSnapshot? {
        if case .pocsag(let x) = self { return x.decoded }
        return nil
    }
    var amateurDecode: RadioAmateurSnapshot? {
        if case .amateur(let receiver) = self { return receiver.decoded }
        return nil
    }
    var psk31Decode: PSK31DecodeSnapshot? {
        if case .psk31(let x) = self { return x.decoded }
        return nil
    }
    var loraDecode: LoRaDecodeSnapshot? {
        if case .lora(let x) = self { return x.decoded }
        return nil
    }
    var dsbscDecode: DSBSCDecodeSnapshot? {
        if case .dsbsc(let x) = self { return x.decoded }
        return nil
    }
    var sstvDecode: RadioSSTVDecodeSnapshot? {
        if case .sstv(let x) = self { return x.decoded }
        return nil
    }
    var ft8Decode: FT8DecodeSnapshot? {
        if case .ft8(let x) = self { return x.decoded }
        return nil
    }
    var c4fmDecode: C4FMDecodeSnapshot? {
        if case .c4fm(let x) = self { return x.decoded }
        return nil
    }
    var nbfmDecode: NBFMDecodeSnapshot? {
        if case .nbfm(let x) = self { return x.decodeSnapshot }
        return nil
    }
}

private struct SceneRFSource: Sendable {
    let id: UUID
    let carrierHz: Double
    let bandwidthHz: Double
    let positionKm: Double
    let positionYKm: Double
    let heightM: Double
    let antennaConfiguration: RadioAntennaSettings?

    init(_ tx: RadioSceneTX) {
        id = tx.id
        carrierHz = tx.carrierHz
        bandwidthHz = tx.parameters.bandwidth(tx.mode)
        positionKm = tx.positionKm
        positionYKm = tx.positionYKm
        heightM = tx.heightM
        antennaConfiguration = tx.antennaConfiguration
    }

    init(_ jam: RadioSceneInterferer) {
        id = jam.id
        carrierHz = jam.carrierHz
        bandwidthHz = jam.effectiveBandwidthHz
        positionKm = jam.positionKm
        positionYKm = jam.positionYKm
        heightM = jam.heightM
        antennaConfiguration = jam.antennaConfiguration
    }
}

private struct SceneRFTarget: Sendable {
    let tuningHz: Double
    let positionKm: Double
    let positionYKm: Double
    let heightM: Double
    let antennaConfiguration: RadioAntennaSettings?

    init(_ rx: RadioSceneRX) {
        tuningHz = rx.tuningHz
        positionKm = rx.positionKm
        positionYKm = rx.positionYKm
        heightM = rx.heightM
        antennaConfiguration = rx.antennaConfiguration
    }

    init(_ probe: RadioScenePanoramaProbe) {
        tuningHz = probe.centerHz
        positionKm = probe.positionKm
        positionYKm = probe.positionYKm
        heightM = probe.heightM
        antennaConfiguration = nil
    }
}

/// Zero-IF 768 kHz complex baseband generator for one RF interferer / jammer.
private struct SceneInterfererState: Sendable {
    var rfCursor: Int64 = 0
    var amplitude = 0.0
    var phase = 0.0
    var lp1I: Float = 0, lp1Q: Float = 0
    var lp2I: Float = 0, lp2Q: Float = 0
    var impulseEnv: Float = 0
    let seed: UInt64

    init(rfStart: Int64, seed: UInt64) {
        self.rfCursor = rfStart
        self.seed = seed
    }

    @inline(__always) private static func hash(_ x: UInt64) -> UInt64 {
        var z = x
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }

    mutating func process(_ jam: RadioSceneInterferer, count: Int, neededByAnyWindow: Bool) -> SceneTXBaseband {
        let rate = RadioSceneSettings.sampleRate
        let target = jam.enabled ? pow(10, Double(jam.powerDB) / 20) : 0

        if !jam.enabled && amplitude < 1e-6 {
            amplitude = 0
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }
        if !neededByAnyWindow {
            let decay = exp(-Double(count) / (rate * 0.003))
            amplitude = target + (amplitude - target) * decay
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }

        var i = [Float](repeating: 0, count: count)
        var q = [Float](repeating: 0, count: count)

        switch jam.kind {
        case .cwTone:
            for n in 0..<count { i[n] = 1.0 }

        case .bandNoise:
            let (ni, nq) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: seed)
            let fc = max(500.0, min(rate * 0.45, jam.bandwidthHz * 0.5))
            let alpha = Float(min(0.95, 1.0 - exp(-2.0 * Double.pi * fc / rate)))
            // Two cascaded one-pole LPFs have noise-equivalent bandwidth ~(pi/4)*2*fc.
            let normGain = Float(min(12.0, sqrt(rate / max(1_000.0, jam.bandwidthHz * 0.785))))
            var s1I = lp1I, s1Q = lp1Q, s2I = lp2I, s2Q = lp2Q
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    ni.withUnsafeBufferPointer { nip in
                        nq.withUnsafeBufferPointer { nqp in
                            let ri = ip.baseAddress!, rq = qp.baseAddress!
                            let rni = nip.baseAddress!, rnq = nqp.baseAddress!
                            for n in 0..<count {
                                s1I += alpha * (rni[n] - s1I)
                                s1Q += alpha * (rnq[n] - s1Q)
                                s2I += alpha * (s1I - s2I)
                                s2Q += alpha * (s1Q - s2Q)
                                ri[n] = s2I * normGain
                                rq[n] = s2Q * normGain
                            }
                        }
                    }
                }
            }
            lp1I = s1I; lp1Q = s1Q; lp2I = s2I; lp2Q = s2Q

        case .sweepChirp:
            let bw = jam.bandwidthHz
            let halfBW = bw * 0.5
            let period = max(0.01, 1.0 / jam.rateHz)
            var ph = phase
            let invRate = 1.0 / rate
            let twoPiOverRate = 2.0 * Double.pi * invRate
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let t = Double(rfCursor + Int64(n)) * invRate
                        let frac = (t / period).truncatingRemainder(dividingBy: 1.0)
                        let f = -halfBW + frac * bw
                        ph += twoPiOverRate * f
                        ri[n] = Float(cos(ph))
                        rq[n] = Float(sin(ph))
                    }
                }
            }
            phase = atan2(sin(ph), cos(ph))

        case .pulseRadar:
            let (ni, nq) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: seed ^ 0x5055_4c53)
            let fc = max(500.0, min(rate * 0.45, jam.bandwidthHz * 0.5))
            let alpha = Float(min(0.95, 1.0 - exp(-2.0 * Double.pi * fc / rate)))
            let normGain = Float(min(14.0, sqrt(rate / max(1_000.0, jam.bandwidthHz * 0.785)) * 1.35))
            let periodSamples = max(64.0, rate / jam.rateHz)
            let dutySamples = max(16.0, periodSamples * 0.14)
            let edge = max(4.0, min(24.0, dutySamples * 0.12))
            var s1I = lp1I, s1Q = lp1Q
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    ni.withUnsafeBufferPointer { nip in
                        nq.withUnsafeBufferPointer { nqp in
                            let ri = ip.baseAddress!, rq = qp.baseAddress!
                            let rni = nip.baseAddress!, rnq = nqp.baseAddress!
                            for n in 0..<count {
                                s1I += alpha * (rni[n] - s1I)
                                s1Q += alpha * (rnq[n] - s1Q)
                                let pos = Double(rfCursor + Int64(n)).truncatingRemainder(dividingBy: periodSamples)
                                let env: Float
                                if pos < dutySamples {
                                    if pos < edge { env = Float(pos / edge) }
                                    else if pos > dutySamples - edge { env = Float((dutySamples - pos) / edge) }
                                    else { env = 1.0 }
                                } else {
                                    env = 0
                                }
                                ri[n] = s1I * normGain * env
                                rq[n] = s1Q * normGain * env
                            }
                        }
                    }
                }
            }
            lp1I = s1I; lp1Q = s1Q

        case .combSpurs:
            let lines = 7
            let spacing = max(500.0, jam.bandwidthHz / Double(lines - 1))
            let scale = Float(1.0 / sqrt(Double(lines)))
            let startOffset = -Double(lines - 1) * 0.5 * spacing
            let invRate = 1.0 / rate
            let t0 = Double(rfCursor) * invRate
            for k in 0..<lines {
                let freq = startOffset + Double(k) * spacing
                let step = 2.0 * Double.pi * freq * invRate
                let p0 = 2.0 * Double.pi * (freq * t0).truncatingRemainder(dividingBy: 1.0)
                var x = cos(p0), y = sin(p0)
                let c = cos(step), s = sin(step)
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        let ri = ip.baseAddress!, rq = qp.baseAddress!
                        for n in 0..<count {
                            ri[n] += Float(x) * scale
                            rq[n] += Float(y) * scale
                            let nx = x * c - y * s
                            y = x * s + y * c
                            x = nx
                            if n & 1023 == 0 {
                                let norm = hypot(x, y)
                                x /= norm; y /= norm
                            }
                        }
                    }
                }
            }

        case .broadbandImpulse:
            let (ni, nq) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: seed ^ 0x4152_4321)
            let pTrigger = min(0.02, max(1e-6, jam.rateHz * 3.0 / rate))
            let threshold = UInt64(Double(UInt64.max) * pTrigger)
            let decay = Float(exp(-1.0 / (rate * 0.00022)))
            var env = impulseEnv
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    ni.withUnsafeBufferPointer { nip in
                        nq.withUnsafeBufferPointer { nqp in
                            let ri = ip.baseAddress!, rq = qp.baseAddress!
                            let rni = nip.baseAddress!, rnq = nqp.baseAddress!
                            for n in 0..<count {
                                let h = Self.hash(seed ^ UInt64(bitPattern: rfCursor + Int64(n)))
                                if h < threshold {
                                    env = max(env, 2.2)
                                }
                                ri[n] = rni[n] * env
                                rq[n] = rnq[n] * env
                                env *= decay
                            }
                        }
                    }
                }
            }
            impulseEnv = env
        }

        let smooth = 1 - exp(-1 / (rate * 0.003))
        if abs(target - amplitude) < 1e-6 {
            amplitude = target
            scaleRadioSamples(&i, by: Float(target))
            scaleRadioSamples(&q, by: Float(target))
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

/// Lightweight receiver-independent wideband RF probe state (no demodulator or
/// narrowband resampler — runs only when free panorama mode is active).
private struct SceneProbeState: Sendable {
    var paths: [UUID: ScenePath] = [:]
    var rfCursor: Int64 = 0
    let internalSeed: UInt64

    init(rfStart: Int64, seed: UInt64) {
        self.rfCursor = rfStart
        self.internalSeed = seed
    }

    mutating func process(
        sources: [(source: SceneRFSource, baseband: SceneTXBaseband)],
        sourceIDs: Set<UUID>,
        envNoiseI: [Float], envNoiseQ: [Float],
        probe: RadioScenePanoramaProbe,
        settings: RadioSceneSettings,
        count: Int,
        measure: Bool,
        analyzer: TVSpectrumAnalyzer
    ) -> TVSpectrum? {
        if !paths.keys.allSatisfy(sourceIDs.contains) {
            paths = paths.filter { sourceIDs.contains($0.key) }
        }
        let target = SceneRFTarget(probe)
        var re = [Float](repeating: 0, count: count)
        var im = [Float](repeating: 0, count: count)
        for (source, signal) in sources {
            if signal.active, RadioSceneEngine.isVisible(carrierHz: source.carrierHz, bandwidthHz: source.bandwidthHz, toCenterHz: probe.centerHz) {
                paths[source.id, default: ScenePath()].add(
                    i: signal.i, q: signal.q, source: source, target: target, settings: settings, to: &re, &im
                )
            } else {
                paths[source.id]?.clearHistory()
            }
        }

        let baseNoiseAmp = pow(Float(10), settings.noiseDB / 20)
        let extScale = baseNoiseAmp * RadioPropagationModel.externalNoiseFactor(frequencyHz: probe.centerHz)
        let thermalScale = settings.propagation.weather.enabled
            ? Float(sqrt((Double(settings.propagation.weather.temperatureC) + 273.15) / 293.15))
            : 1.0
        let localNoiseAmp = baseNoiseAmp * 0.12 * thermalScale
        let (locI, locQ) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: internalSeed)
        let gain = pow(Float(10), probe.gainDB / 20)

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

        let weather = settings.propagation.weather
        if weather.enabled {
            let rate = RadioSceneSettings.sampleRate
            let time = Double(rfCursor) / rate
            let duration = Double(count) / rate
            if weather.lightning > 0 && weather.lightningRatePerMinute > 0 {
                var tvProp = TVPropagationSettings()
                tvProp.enabled = true
                tvProp.weather = weather
                let fScale = RadioPropagationModel.lightningScale(frequencyHz: probe.centerHz)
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
            let esCoupling = RadioPropagationModel.sporadicECoupling(frequencyHz: probe.centerHz, weather: weather)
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

        let spec = measure
            ? analyzer.analyze(i: re, q: im, rate: RadioSceneSettings.sampleRate, centerHz: probe.centerHz, windows: 2)
            : nil
        rfCursor += Int64(count)
        return spec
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
    private var skippedModulation = false
    private let sourceStart: Int64?

    init(_ tx: RadioSceneTX, rfStart: Int64, sourceStart: Int64?) throws {
        configuration = tx
        rfCursor = rfStart
        self.sourceStart = sourceStart
        let elapsed = sourceStart.map { rfStart / 16 - $0 } ?? 0
        modulator = try SceneModulator(tx, startTime: Double(rfStart) / RadioSceneSettings.sampleRate, elapsedAudioSamples: elapsed)
        resampler = TVComplexResampler(
            inputRate: tx.parameters.sampleRate(tx.mode),
            outputRate: RadioSceneSettings.sampleRate,
            radius: 16
        )
    }

    /// Produce zero-IF 768 kHz baseband with smooth power ramping.
    /// When the station is powered off and its ramp has settled, returns an
    /// inactive marker without running modulation or resampling.
    mutating func process(_ pcm: [Float], right: [Float]? = nil, tx: RadioSceneTX, neededByAnyRX: Bool,
                          measure: Bool, sourceStart: Int64?) throws -> SceneTXBaseband {
        if configuration.mode != tx.mode || configuration.parameters != tx.parameters || self.sourceStart != sourceStart {
            let oldAmplitude = amplitude
            self = try Self(tx, rfStart: rfCursor, sourceStart: sourceStart)
            amplitude = oldAmplitude
            // `modulator` & `resampler` start fresh at index 0 -> keep `modulatorRFCursor = 0`.
        }
        configuration = tx
        let count = pcm.count * 16
        let target = tx.enabled ? pow(10, Double(tx.powerDB) / 20) : 0

        // Fast cull: powered off and ramp settled -> zero DSP cost.
        if !tx.enabled && amplitude < 1e-6 {
            amplitude = 0
            skippedModulation = true
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }

        // Fast cull: no receiver window observes this frequency and no spectrum is needed.
        if !neededByAnyRX && !measure {
            let decay = exp(-Double(count) / (RadioSceneSettings.sampleRate * 0.003))
            amplitude = target + (amplitude - target) * decay
            skippedModulation = true
            rfCursor += Int64(count)
            return SceneTXBaseband(i: [], q: [], active: false)
        }

        let slotSynchronized = tx.parameters.usesNativeAmateur(tx.mode) && tx.mode.amateurSlotSeconds != nil
        let loopSynchronized = sourceStart != nil && (tx.mode.isDifferentialPSK || tx.mode == .lora || tx.mode == .ft8)
        if skippedModulation && (slotSynchronized || loopSynchronized) {
            let oldAmplitude = amplitude
            self = try Self(tx, rfStart: rfCursor, sourceStart: sourceStart)
            amplitude = oldAmplitude
        }
        skippedModulation = false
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
            scaleRadioSamples(&i, by: Float(target))
            scaleRadioSamples(&q, by: Float(target))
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
/// Box-Muller indexed by absolute RF sample so overlapping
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
        var cosOut = uninitializedFloats(count)
        var sinOut = uninitializedFloats(count)
        let base = UInt64(bitPattern: startSample)
        #if os(Windows)
        for n in 0..<count {
            let idx = base &+ UInt64(n)
            let u = max(1e-7, uniform(seed &+ idx &* 0x9e3779b97f4a7c15))
            let angle = 2 * Float.pi * uniform(seed &+ idx &* 0xd1b54a32d192ed03)
            let radius = sqrt(-log(u))
            cosOut[n] = radius * cos(angle)
            sinOut[n] = radius * sin(angle)
        }
        #else
        var radius = uninitializedFloats(count)
        var angle = uninitializedFloats(count)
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
        #endif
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
                    #if os(Windows)
                    radio_dsp_fir33(input.baseAddress! + offset, coefficients.baseAddress!, result.baseAddress!, count)
                    #else
                    vDSP_conv(input.baseAddress! + offset, 1, coefficients.baseAddress!, 1,
                              result.baseAddress!, 1, vDSP_Length(count), 33)
                    #endif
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

    mutating func add(i: [Float], q: [Float], source: SceneRFSource, target: SceneRFTarget,
                      settings: RadioSceneSettings,
                      to outputI: inout [Float], _ outputQ: inout [Float]) {
        let rate = RadioSceneSettings.sampleRate
        let count = i.count
        let report = RadioPropagationModel.evaluate(
            txXKm: source.positionKm, txYKm: source.positionYKm, txHeightM: source.heightM,
            rxXKm: target.positionKm, rxYKm: target.positionYKm, rxHeightM: target.heightM,
            frequencyHz: source.carrierHz,
            settings: settings.propagation
        )

        let directDelay = report.directDelaySeconds * rate
        if cachedDelay != directDelay { directKernel = Self.kernel(directDelay); cachedDelay = directDelay }

        let fullI = historyI + i, fullQ = historyQ + q
        var a = Self.delayed(fullI, delay: directDelay, kernel: directKernel, count: count)
        var b = Self.delayed(fullQ, delay: directDelay, kernel: directKernel, count: count)
        let directAntennaDB = RadioPropagationModel.antennaGainDB(
            txAntenna: source.antennaConfiguration, txHeightM: source.heightM,
            rxAntenna: target.antennaConfiguration, rxHeightM: target.heightM,
            frequencyHz: source.carrierHz, path: report
        )
        let directAntenna = directAntennaDB == 0 ? 1 : Float(pow(10, directAntennaDB / 20))
        var mixerAntenna = directAntenna

        // Two-ray specular ground reflection (phase inverted by pi plus path delay phase).
        if report.groundAmplitude > 1e-4 {
            let groundDelay = directDelay + report.groundDelaySeconds * rate
            if cachedGroundDelay != groundDelay { groundKernel = Self.kernel(groundDelay); cachedGroundDelay = groundDelay }
            let gi = Self.delayed(fullI, delay: groundDelay, kernel: groundKernel, count: count)
            let gq = Self.delayed(fullQ, delay: groundDelay, kernel: groundKernel, count: count)
            let cycles = (source.carrierHz * report.groundDelaySeconds).truncatingRemainder(dividingBy: 1.0)
            let gPhase = Double.pi - 2 * Double.pi * cycles
            let groundAntennaDB = RadioPropagationModel.antennaGainDB(
                txAntenna: source.antennaConfiguration, txHeightM: source.heightM,
                rxAntenna: target.antennaConfiguration, rxHeightM: target.heightM,
                frequencyHz: source.carrierHz, path: report, groundReflection: true
            )
            let groundAmplitude = report.groundAmplitude * (groundAntennaDB == 0 ? 1 : pow(10, groundAntennaDB / 20))
            let gc = Float(cos(gPhase) * groundAmplitude)
            let gs = Float(sin(gPhase) * groundAmplitude)
            a.withUnsafeMutableBufferPointer { ap in
                b.withUnsafeMutableBufferPointer { bp in
                    gi.withUnsafeBufferPointer { gip in
                        gq.withUnsafeBufferPointer { gqp in
                            let ra = ap.baseAddress!, rb = bp.baseAddress!
                            let rgi = gip.baseAddress!, rgq = gqp.baseAddress!
                            for n in 0..<count {
                                ra[n] = ra[n] * directAntenna + (rgi[n] * gc - rgq[n] * gs)
                                rb[n] = rb[n] * directAntenna + (rgi[n] * gs + rgq[n] * gc)
                            }
                        }
                    }
                }
            }
            mixerAntenna = 1
        }

        // The synthetic echo and clutter have no independent ray bearings.
        let syntheticPathAntenna = report.groundAmplitude > 1e-4 ? directAntenna : 1

        // Extra user-controlled multipath reflection.
        if settings.echoGain > 0 {
            let echoDelaySeconds = settings.echoDelayMicroseconds * 1e-6
            let echoDelay = directDelay + echoDelaySeconds * rate
            if cachedEchoDelay != echoDelay { echoKernel = Self.kernel(echoDelay); cachedEchoDelay = echoDelay }
            let ei = Self.delayed(fullI, delay: echoDelay, kernel: echoKernel, count: count)
            let eq = Self.delayed(fullQ, delay: echoDelay, kernel: echoKernel, count: count)
            let cycles = (source.carrierHz * echoDelaySeconds).truncatingRemainder(dividingBy: 1.0)
            let echoPhase = -2 * Double.pi * cycles
            let ec = Float(cos(echoPhase)) * settings.echoGain * syntheticPathAntenna
            let es = Float(sin(echoPhase)) * settings.echoGain * syntheticPathAntenna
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
            let amp = Float(report.clutterAmplitude) * syntheticPathAntenna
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
        let gain = Float(min(4.0, pow(10, report.relativeGainDB / 20))) * mixerAntenna
        let propCycles = (source.carrierHz * report.directDelaySeconds).truncatingRemainder(dividingBy: 1.0)
        let propPhase = -2 * Double.pi * propCycles

        // Frequency-shift source zero-IF baseband into target's local 768 kHz window:
        // deltaHz = source.carrierHz - target.tuningHz.
        let deltaHz = source.carrierHz - target.tuningHz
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

/// High-resolution decimated FFT tap for narrowband RX waterfall zoom
/// (gives ~2.9 Hz RBW for FT8/PSK31/RTTY/CW and ~15.6 Hz RBW for SSB/AM/C4FM/APRS).
private struct SceneZoomSpectrumTap: Sendable {
    let decimation: Int
    let outputRate: Double
    private var ringI: [Float]
    private var ringQ: [Float]
    private var writePos = 0
    private var accI: Float = 0
    private var accQ: Float = 0
    private var accCount = 0
    private var lpfI: Float = 0
    private var lpfQ: Float = 0
    private let lpfAlpha: Float

    init?(inputRate: Double, bandwidthHz: Double) {
        let dec: Int
        if inputRate == 96_000 && bandwidthHz <= 2_500 {
            dec = 16 // 6,000 Hz -> 2.93 Hz/bin at 2048-pt FFT
        } else if inputRate == 96_000 && bandwidthHz <= 24_000 {
            dec = 3 // 32,000 Hz -> 15.6 Hz/bin at 2048-pt FFT
        } else {
            return nil
        }
        self.decimation = dec
        self.outputRate = inputRate / Double(dec)
        self.ringI = [Float](repeating: 0, count: 2048)
        self.ringQ = [Float](repeating: 0, count: 2048)
        let cutoff = self.outputRate * 0.42
        self.lpfAlpha = Float(min(0.9, 1.0 - exp(-2.0 * Double.pi * cutoff / inputRate)))
    }

    mutating func push(i: [Float], q: [Float]) {
        let invD = 1.0 / Float(decimation)
        let a = lpfAlpha
        let nRing = ringI.count
        for idx in i.indices {
            lpfI += a * (i[idx] - lpfI)
            lpfQ += a * (q[idx] - lpfQ)
            accI += lpfI
            accQ += lpfQ
            accCount += 1
            if accCount == decimation {
                ringI[writePos] = accI * invD
                ringQ[writePos] = accQ * invD
                writePos += 1
                if writePos == nRing { writePos = 0 }
                accI = 0; accQ = 0; accCount = 0
            }
        }
    }

    func analyze(centerHz: Double, analyzer: TVSpectrumAnalyzer) -> TVSpectrum? {
        let n = ringI.count
        var orderedI = [Float](repeating: 0, count: n)
        var orderedQ = [Float](repeating: 0, count: n)
        let tail = n - writePos
        for k in 0..<tail {
            orderedI[k] = ringI[writePos + k]
            orderedQ[k] = ringQ[writePos + k]
        }
        for k in 0..<writePos {
            orderedI[tail + k] = ringI[k]
            orderedQ[tail + k] = ringQ[k]
        }
        return analyzer.analyze(i: orderedI, q: orderedQ, rate: outputRate, centerHz: centerHz, windows: 1)
    }
}

private struct SceneRXState: Sendable {
    var configuration: RadioSceneRX
    var paths: [UUID: ScenePath] = [:]
    var demodulator: SceneDemodulator
    var resampler: TVComplexResampler
    var zoomTap: SceneZoomSpectrumTap?
    var rfCursor: Int64 = 0
    /// Input cursor aligned to the current `resampler` + `demodulator` epoch
    /// (resets to 0 together with `nativeCursor` whenever demodulator rebuilds).
    var resamplerRFCursor: Int64 = 0
    var nativeCursor: Int64 = 0
    var amplifier = TVReceiverAmplifier()
    var internalSeed: UInt64 = 0x5258

    init(_ rx: RadioSceneRX, seed: UInt64, rfStart: Int64) throws {
        configuration = rx
        rfCursor = rfStart
        demodulator = try SceneDemodulator(rx, startTime: Double(rfStart) / RadioSceneSettings.sampleRate)
        let rate = rx.parameters.sampleRate(rx.mode)
        resampler = TVComplexResampler(inputRate: RadioSceneSettings.sampleRate, outputRate: rate, radius: 128)
        zoomTap = SceneZoomSpectrumTap(inputRate: rate, bandwidthHz: rx.parameters.bandwidth(rx.mode))
        internalSeed = seed
    }

    mutating func process(i: [Float], q: [Float],
                          envNoiseI: [Float], envNoiseQ: [Float],
                          rx: RadioSceneRX, settings: RadioSceneSettings,
                          measure: Bool, analyzer: TVSpectrumAnalyzer) throws -> RadioSceneReception {
        if configuration.mode != rx.mode || configuration.parameters != rx.parameters {
            let oldSeed = internalSeed
            var next = try Self(rx, seed: oldSeed, rfStart: rfCursor)
            next.paths = paths
            self = next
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

        return try finalizeReception(
            re: &re, im: &im,
            rx: rx, count: count, measure: measure, analyzer: analyzer
        )
    }

    mutating func processExternalIQ(chunk: RadioExternalIQChunk,
                                    rx: RadioSceneRX,
                                    measure: Bool, analyzer: TVSpectrumAnalyzer) throws -> RadioSceneReception {
        if configuration.mode != rx.mode || configuration.parameters != rx.parameters {
            let oldSeed = internalSeed
            var next = try Self(rx, seed: oldSeed, rfStart: rfCursor)
            next.paths = paths
            self = next
        }
        configuration = rx
        let count = chunk.i.count
        let deltaHz = chunk.centerHz - rx.tuningHz
        var re: [Float]
        var im: [Float]
        if abs(deltaHz) > RadioSceneSettings.sampleRate {
            // Receiver is tuned completely outside the external IQ window.
            re = [Float](repeating: 0, count: count)
            im = [Float](repeating: 0, count: count)
        } else if abs(deltaHz) > 0.5 {
            let shifted = RadioEnvironmentNoise.frequencyShift(
                i: chunk.i, q: chunk.q,
                deltaHz: deltaHz, rate: RadioSceneSettings.sampleRate, startSample: rfCursor
            )
            re = shifted.0
            im = shifted.1
        } else {
            re = chunk.i
            im = chunk.q
        }
        let gain = pow(Float(10), rx.gainDB / 20)
        if abs(gain - 1) > 1e-6 {
            scaleRadioSamples(&re, by: gain)
            scaleRadioSamples(&im, by: gain)
        }
        var envOverride: TVSpectrum?
        if measure,
           let ni = chunk.nativeI, let nq = chunk.nativeQ,
           let nativeRate = chunk.nativeSampleRateHz,
           ni.count >= 2048, nq.count >= 2048, nativeRate >= 4_000, nativeRate < RadioSceneSettings.sampleRate {
            envOverride = analyzer.analyze(i: ni, q: nq, rate: nativeRate, centerHz: chunk.centerHz, windows: 1)
        }
        return try finalizeReception(
            re: &re, im: &im,
            rx: rx, count: count, measure: measure, analyzer: analyzer,
            environmentOverride: envOverride
        )
    }

    private mutating func finalizeReception(
        re: inout [Float], im: inout [Float],
        rx: RadioSceneRX, count: Int,
        measure: Bool, analyzer: TVSpectrumAnalyzer,
        environmentOverride: TVSpectrum? = nil
    ) throws -> RadioSceneReception {
        var overloaded = false
        if rx.overloadEnabled {
            overloaded = amplifier.apply(i: &re, q: &im, saturationPower: 1, hardness: 0.5, amPMDegrees: 10)
        }

        // Wideband tap at this receiver's front end, centered at rx.tuningHz (±384 kHz,
        // or the exact native IQ bandwidth for external WebSDR streams).
        let environment: TVSpectrum?
        if let environmentOverride {
            environment = environmentOverride
        } else {
            environment = measure
                ? analyzer.analyze(i: re, q: im, rate: RadioSceneSettings.sampleRate, centerHz: rx.tuningHz, windows: 2)
                : nil
        }

        // The local RF window is already centered at rx.tuningHz, so decimate directly
        // to the demodulator's native IQ sample rate without a redundant 768 kHz mix.
        let rate = rx.parameters.sampleRate(rx.mode)
        let audioCount = count / 16
        let nativeCount = audioCount * Int(rate / 48_000)
        let narrow = resampler.process(i: re, q: im, inputStart: resamplerRFCursor, outputStart: nativeCursor, outputCount: nativeCount)
        zoomTap?.push(i: narrow.0, q: narrow.1)
        let spectrum = measure
            ? analyzer.analyze(i: narrow.0, q: narrow.1, rate: rate, centerHz: rx.tuningHz, windows: 2)
            : nil
        let zoomSpectrum = measure
            ? zoomTap?.analyze(centerHz: rx.tuningHz, analyzer: analyzer)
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
            zoomSpectrum: zoomSpectrum,
            environment: environment,
            overloaded: overloaded,
            levelDB: peakDB,
            cwDecode: rx.enabled ? demodulator.cwDecode : nil,
            rttyDecode: rx.enabled ? demodulator.rttyDecode : nil,
            wfmDecode: rx.enabled ? demodulator.wfmDecode : nil,
            aprsDecode: rx.enabled ? demodulator.aprsDecode : nil,
            pocsagDecode: rx.enabled ? demodulator.pocsagDecode : nil,
            psk31Decode: rx.enabled ? demodulator.psk31Decode : nil,
            loraDecode: rx.enabled ? demodulator.loraDecode : nil,
            dsbscDecode: rx.enabled ? demodulator.dsbscDecode : nil,
            sstvDecode: rx.enabled ? demodulator.sstvDecode : nil,
            ft8Decode: rx.enabled ? demodulator.ft8Decode : nil,
            c4fmDecode: rx.enabled ? demodulator.c4fmDecode : nil,
            nbfmDecode: rx.enabled ? demodulator.nbfmDecode : nil,
            amateurDecode: rx.enabled ? demodulator.amateurDecode : nil
        )
    }
}

public struct RadioSceneReception: Sendable {
    public let samples: [Float]
    /// Optional right-channel PCM for stereo demodulators such as WFM Stereo.
    public let rightSamples: [Float]?
    /// Narrowband I/Q after decimation, before the IF filter.
    public let spectrum: TVSpectrum?
    /// High-resolution decimated narrowband spectrum for zoomed RX waterfall display.
    public let zoomSpectrum: TVSpectrum?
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
    /// Live Bell 202 AFSK / AX.25 APRS decode state.
    public let aprsDecode: APRSDecodeSnapshot?
    /// Live POCSAG pager decode state.
    public let pocsagDecode: POCSAGDecodeSnapshot?
    /// Live BPSK31 / BPSK63 Varicode decode state.
    public let psk31Decode: PSK31DecodeSnapshot?
    /// Live LoRa / CSS FFT de-chirp decode state.
    public let loraDecode: LoRaDecodeSnapshot?
    /// Live DSB-SC Costas Loop carrier recovery state.
    public let dsbscDecode: DSBSCDecodeSnapshot?
    /// Live streaming SSTV image decode state.
    public let sstvDecode: RadioSSTVDecodeSnapshot?
    /// Live FT8 8-FSK Costas/Hamming decode state.
    public let ft8Decode: FT8DecodeSnapshot?
    /// Live 4-FSK / C4FM eye & frame decode state.
    public let c4fmDecode: C4FMDecodeSnapshot?
    /// Live NBFM RSSI & carrier squelch state.
    public let nbfmDecode: NBFMDecodeSnapshot?
    public let amateurDecode: RadioAmateurSnapshot?
    public init(samples: [Float], rightSamples: [Float]? = nil, spectrum: TVSpectrum?, zoomSpectrum: TVSpectrum? = nil,
                environment: TVSpectrum?,
                overloaded: Bool, levelDB: Float, cwDecode: CWDecodeSnapshot? = nil,
                rttyDecode: RTTYDecodeSnapshot? = nil, wfmDecode: WFMDecodeSnapshot? = nil,
                aprsDecode: APRSDecodeSnapshot? = nil, pocsagDecode: POCSAGDecodeSnapshot? = nil,
                psk31Decode: PSK31DecodeSnapshot? = nil, loraDecode: LoRaDecodeSnapshot? = nil,
                dsbscDecode: DSBSCDecodeSnapshot? = nil, sstvDecode: RadioSSTVDecodeSnapshot? = nil,
                ft8Decode: FT8DecodeSnapshot? = nil, c4fmDecode: C4FMDecodeSnapshot? = nil,
                nbfmDecode: NBFMDecodeSnapshot? = nil, amateurDecode: RadioAmateurSnapshot? = nil) {
        self.samples = samples
        self.rightSamples = rightSamples
        self.spectrum = spectrum
        self.zoomSpectrum = zoomSpectrum
        self.environment = environment
        self.overloaded = overloaded
        self.levelDB = levelDB
        self.cwDecode = cwDecode
        self.rttyDecode = rttyDecode
        self.wfmDecode = wfmDecode
        self.aprsDecode = aprsDecode
        self.pocsagDecode = pocsagDecode
        self.psk31Decode = psk31Decode
        self.loraDecode = loraDecode
        self.dsbscDecode = dsbscDecode
        self.sstvDecode = sstvDecode
        self.ft8Decode = ft8Decode
        self.c4fmDecode = c4fmDecode
        self.nbfmDecode = nbfmDecode
        self.amateurDecode = amateurDecode
    }
    public var isClipping: Bool { levelDB > -0.5 }
    static func level(of samples: [Float]) -> Float {
        var peak: Float = 0
        for sample in samples { peak = max(peak, abs(sample)) }
        return 20 * log10(max(1e-5, peak))
    }
}

/// External complex baseband I/Q block injected into a receiver from an online
/// WebSDR / SpyServer / RTL-TCP stream instead of the local simulated RF field.
/// Samples are resampled onto the 768 kHz receiver front-end grid (`count * 16`).
public struct RadioExternalIQChunk: Sendable {
    public let i: [Float]
    public let q: [Float]
    public let centerHz: Double
    public let nativeI: [Float]?
    public let nativeQ: [Float]?
    public let nativeSampleRateHz: Double?

    public init(i: [Float], q: [Float], centerHz: Double,
                nativeI: [Float]? = nil, nativeQ: [Float]? = nil, nativeSampleRateHz: Double? = nil) {
        self.i = i
        self.q = q
        self.centerHz = centerHz
        self.nativeI = nativeI
        self.nativeQ = nativeQ
        self.nativeSampleRateHz = nativeSampleRateHz
    }
}

public struct RadioSceneFrame: Sendable {
    public let firstAudioSample: Int64
    public let transmitSpectra: [UUID: TVSpectrum]
    public let receptions: [UUID: RadioSceneReception]
    /// Wideband 768 kHz RF spectrum at the independent panorama probe when enabled.
    public let freePanorama: TVSpectrum?

    public init(
        firstAudioSample: Int64,
        transmitSpectra: [UUID: TVSpectrum],
        receptions: [UUID: RadioSceneReception],
        freePanorama: TVSpectrum? = nil
    ) {
        self.firstAudioSample = firstAudioSample
        self.transmitSpectra = transmitSpectra
        self.receptions = receptions
        self.freePanorama = freePanorama
    }
}

/// Thread-safe work item for parallel TX baseband generation.
private final class SceneTXWork: @unchecked Sendable {
    let id: UUID
    let tx: RadioSceneTX
    let pcm: [Float]
    let rightPCM: [Float]?
    let neededByAnyRX: Bool
    let measure: Bool
    let sourceStart: Int64?
    var state: SceneTXState
    var baseband = SceneTXBaseband(i: [], q: [], active: false)
    var spectrum: TVSpectrum?
    var failure: Error?

    init(id: UUID, tx: RadioSceneTX, pcm: [Float], rightPCM: [Float]? = nil, neededByAnyRX: Bool, measure: Bool,
         state: SceneTXState, sourceStart: Int64?) {
        self.id = id; self.tx = tx; self.pcm = pcm; self.rightPCM = rightPCM
        self.neededByAnyRX = neededByAnyRX; self.measure = measure; self.state = state
        self.sourceStart = sourceStart
    }

    func run(analyzer: TVSpectrumAnalyzer) {
        do {
            let result = try state.process(pcm, right: rightPCM, tx: tx, neededByAnyRX: neededByAnyRX,
                                           measure: measure, sourceStart: sourceStart)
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

/// One worker owns a receiver's demodulator and propagation histories for the
/// duration of the block. The engine reads its state after all workers join.
private final class SceneRXWork: @unchecked Sendable {
    let rx: RadioSceneRX
    private(set) var state: SceneRXState
    private(set) var result: Result<RadioSceneReception, Error>?

    init(rx: RadioSceneRX, state: SceneRXState) {
        self.rx = rx
        self.state = state
    }

    func run(sources: [(source: SceneRFSource, baseband: SceneTXBaseband)], sourceIDs: Set<UUID>,
             settings: RadioSceneSettings, noise: (i: [Float], q: [Float]),
             externalIQ: RadioExternalIQChunk?, count: Int,
             measure: Bool, analyzer: TVSpectrumAnalyzer) {
        result = Result {
            if let externalIQ, externalIQ.i.count == count, externalIQ.q.count == count {
                return try state.processExternalIQ(chunk: externalIQ, rx: rx, measure: measure, analyzer: analyzer)
            }
            if !state.paths.keys.allSatisfy(sourceIDs.contains) {
                state.paths = state.paths.filter { sourceIDs.contains($0.key) }
            }
            let target = SceneRFTarget(rx)
            var i = [Float](repeating: 0, count: count)
            var q = [Float](repeating: 0, count: count)
            // Preserve summing order and phase continuity inside each receiver.
            for (source, signal) in sources {
                if signal.active, RadioSceneEngine.isVisible(carrierHz: source.carrierHz, bandwidthHz: source.bandwidthHz, toCenterHz: rx.tuningHz) {
                    state.paths[source.id, default: ScenePath()].add(
                        i: signal.i, q: signal.q, source: source, target: target, settings: settings, to: &i, &q
                    )
                } else {
                    state.paths[source.id]?.clearHistory()
                }
            }
            return try state.process(i: i, q: q, envNoiseI: noise.i, envNoiseQ: noise.q,
                                     rx: rx, settings: settings, measure: measure, analyzer: analyzer)
        }
    }
}

/// Shared 1.8–3000 MHz multi-station RF environment.
///
/// Each receiver (plus optional independent panorama probe) observes a local
/// 768 kHz complex window around its absolute frequency. Up to 16 transmitters
/// and 8 independent interferers are band-culled per window before propagation.
public struct RadioSceneEngine: Sendable {
    private var transmitters: [UUID: SceneTXState] = [:]
    private var interfererStates: [UUID: SceneInterfererState] = [:]
    private var receivers: [UUID: SceneRXState] = [:]
    private var probeState: SceneProbeState?
    private let analyzer = TVSpectrumAnalyzer(log2Size: 11)
    public private(set) var audioCursor: Int64 = 0

    public init(audioCursor: Int64 = 0) {
        precondition(audioCursor >= 0)
        self.audioCursor = audioCursor
    }

    public static func isVisible(carrierHz: Double, bandwidthHz: Double, toCenterHz centerHz: Double) -> Bool {
        let halfWindow = RadioSceneSettings.sampleRate / 2
        return abs(carrierHz - centerHz) <= halfWindow + bandwidthHz / 2
    }

    /// True if `tx` has energy overlapping `rx`'s 768 kHz local observation window.
    public static func isVisible(tx: RadioSceneTX, to rx: RadioSceneRX) -> Bool {
        isVisible(carrierHz: tx.carrierHz, bandwidthHz: tx.parameters.bandwidth(tx.mode), toCenterHz: rx.tuningHz)
    }

    /// Missing TX input is silence. Validates the entire block before touching state.
    public mutating func process(_ inputs: [UUID: [Float]], rightInputs: [UUID: [Float]] = [:], count: Int,
                                 settings: RadioSceneSettings,
                                 externalEnvironmentIQ: RadioExternalIQChunk? = nil,
                                 externalReceiverIQ: [UUID: RadioExternalIQChunk] = [:],
                                 measure: Bool = true, timelineOffset: Int64 = 0,
                                 sourceStarts: [UUID: Int64] = [:]) throws -> RadioSceneFrame {
        try settings.validate()
        let clockBounds: ClosedRange<Int64> = -1_000_000_000_000_000...1_000_000_000_000_000
        guard (1...8192).contains(count),
              clockBounds.contains(timelineOffset), clockBounds.contains(audioCursor),
              sourceStarts.values.allSatisfy(clockBounds.contains),
              inputs.values.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }),
              rightInputs.values.allSatisfy({ $0.count == count && $0.allSatisfy(\.isFinite) }),
              settings.transmitters.filter({ $0.mode == .cw || $0.mode == .rtty }).allSatisfy({ tx in
                  (inputs[tx.id] ?? []).allSatisfy { (0...1).contains($0) }
              }) else {
            throw FMError.invalidSignal
        }

        let probeEnabled = settings.panoramaProbe.enabled
        let probeCenter = settings.panoramaProbe.centerHz
        let silence = [Float](repeating: 0, count: count)
        let rfCount = count * 16
        let rfStart = (audioCursor + timelineOffset) * 16

        // Whole-environment external IQ mode (e.g. online WebSDR): bypasses all local
        // transmitters, interferers, propagation, and simulated AWGN so every RX and
        // the panorama observe the exact same live external electromagnetic environment.
        if let envIQ = externalEnvironmentIQ, envIQ.i.count == rfCount, envIQ.q.count == rfCount {
            let rxWork = try settings.receivers.enumerated().map { index, rx in
                let state = try receivers[rx.id] ?? SceneRXState(rx, seed: settings.seed ^ UInt64(index + 1) &* 0x5258_9e37, rfStart: rfStart)
                return SceneRXWork(rx: rx, state: state)
            }
            let emptyNoise = ([Float](), [Float]())
            let spectrumAnalyzer = analyzer
            let receive: @Sendable (Int) -> Void = { index in
                rxWork[index].run(sources: [], sourceIDs: [], settings: settings, noise: emptyNoise,
                                  externalIQ: envIQ, count: rfCount, measure: measure, analyzer: spectrumAnalyzer)
            }
            if rxWork.count > 1 {
                DispatchQueue.concurrentPerform(iterations: rxWork.count, execute: receive)
            } else if !rxWork.isEmpty {
                receive(0)
            }
            var receptions: [UUID: RadioSceneReception] = [:]
            for work in rxWork {
                guard let reception = work.result else { preconditionFailure("Receiver worker did not finish") }
                receptions[work.rx.id] = try reception.get()
            }
            var freePanorama: TVSpectrum?
            if probeEnabled && measure {
                if let ni = envIQ.nativeI, let nq = envIQ.nativeQ,
                   let nativeRate = envIQ.nativeSampleRateHz,
                   ni.count >= 2048, nq.count >= 2048, nativeRate >= 4_000, nativeRate < RadioSceneSettings.sampleRate {
                    freePanorama = analyzer.analyze(i: ni, q: nq, rate: nativeRate, centerHz: envIQ.centerHz, windows: 1)
                } else {
                    let deltaHz = envIQ.centerHz - probeCenter
                    let (pi, pq): ([Float], [Float])
                    if abs(deltaHz) > RadioSceneSettings.sampleRate {
                        pi = [Float](repeating: 0, count: rfCount)
                        pq = [Float](repeating: 0, count: rfCount)
                    } else if abs(deltaHz) > 0.5 {
                        let shifted = RadioEnvironmentNoise.frequencyShift(
                            i: envIQ.i, q: envIQ.q,
                            deltaHz: deltaHz, rate: RadioSceneSettings.sampleRate, startSample: rfStart
                        )
                        pi = shifted.0; pq = shifted.1
                    } else {
                        pi = envIQ.i; pq = envIQ.q
                    }
                    freePanorama = analyzer.analyze(i: pi, q: pq, rate: RadioSceneSettings.sampleRate, centerHz: probeCenter, windows: 2)
                }
            }
            receivers = Dictionary(uniqueKeysWithValues: rxWork.map { ($0.rx.id, $0.state) })
            let result = RadioSceneFrame(
                firstAudioSample: audioCursor,
                transmitSpectra: [:],
                receptions: receptions,
                freePanorama: freePanorama
            )
            audioCursor += Int64(count)
            return result
        }

        // 1. Prepare TX work items with per-RX and free-probe band-culling flags.
        var works: [SceneTXWork] = []
        works.reserveCapacity(settings.transmitters.count)
        for tx in settings.transmitters {
            let sourceStart = sourceStarts[tx.id]
            let state = try transmitters[tx.id] ?? SceneTXState(tx, rfStart: rfStart, sourceStart: sourceStart)
            let visible = settings.receivers.contains { rx in Self.isVisible(tx: tx, to: rx) }
                || (probeEnabled && Self.isVisible(carrierHz: tx.carrierHz, bandwidthHz: tx.parameters.bandwidth(tx.mode), toCenterHz: probeCenter))
            works.append(SceneTXWork(
                id: tx.id, tx: tx, pcm: inputs[tx.id] ?? silence, rightPCM: rightInputs[tx.id],
                neededByAnyRX: visible, measure: measure, state: state, sourceStart: sourceStart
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

        var spectra: [UUID: TVSpectrum] = [:]
        var rfSources: [(source: SceneRFSource, baseband: SceneTXBaseband)] = []
        rfSources.reserveCapacity(works.count + settings.interferers.count)
        for work in works {
            if let error = work.failure { throw error }
            if let spec = work.spectrum { spectra[work.id] = spec }
            rfSources.append((SceneRFSource(work.tx), work.baseband))
        }

        // 1b. Synthesize up to 8 independent RF interferers (zero cost when empty).
        var nextInterfererStates: [UUID: SceneInterfererState] = [:]
        if !settings.interferers.isEmpty {
            nextInterfererStates.reserveCapacity(settings.interferers.count)
            for (idx, jam) in settings.interferers.enumerated() {
                var jamState = interfererStates[jam.id] ?? SceneInterfererState(
                    rfStart: rfStart,
                    seed: settings.seed ^ UInt64(idx + 1) &* 0x4a41_4d52_9e37 ^ UInt64(jam.id.hashValue & 0x7fff_ffff)
                )
                let visible = settings.receivers.contains { rx in
                    Self.isVisible(carrierHz: jam.carrierHz, bandwidthHz: jam.effectiveBandwidthHz, toCenterHz: rx.tuningHz)
                } || (probeEnabled && Self.isVisible(carrierHz: jam.carrierHz, bandwidthHz: jam.effectiveBandwidthHz, toCenterHz: probeCenter))
                let baseband = jamState.process(jam, count: rfCount, neededByAnyWindow: visible)
                nextInterfererStates[jam.id] = jamState
                rfSources.append((SceneRFSource(jam), baseband))
            }
        }
        let sourceIDs = Set(rfSources.map(\.source.id))

        // 2. Shared coherent AWGN across overlapping RX windows (and optional free probe);
        // statistically independent AWGN for disjoint frequency bands.
        var windowFreqs = settings.receivers.map(\.tuningHz)
        if probeEnabled { windowFreqs.append(probeCenter) }

        var envNoisePerWindow: [([Float], [Float])] = []
        envNoisePerWindow.reserveCapacity(windowFreqs.count)
        if !windowFreqs.isEmpty {
            let f0 = windowFreqs[0]
            let baseSeed = settings.seed ^ UInt64(bitPattern: Int64((f0 / RadioSceneSettings.sampleRate).rounded())) &* 0x9e3779b97f4a7c15
            let shared0 = RadioEnvironmentNoise.generate(count: rfCount, startSample: rfStart, seed: baseSeed)
            envNoisePerWindow.append(shared0)

            for index in 1..<windowFreqs.count {
                let freq = windowFreqs[index]
                if let reference = (0..<index).first(where: {
                    abs(windowFreqs[$0] - freq) < RadioSceneSettings.sampleRate
                }) {
                    let noise = envNoisePerWindow[reference]
                    let shifted = RadioEnvironmentNoise.frequencyShift(
                        i: noise.0, q: noise.1,
                        deltaHz: windowFreqs[reference] - freq, rate: RadioSceneSettings.sampleRate, startSample: rfStart
                    )
                    envNoisePerWindow.append(shifted)
                } else {
                    let bandTile = Int64((freq / RadioSceneSettings.sampleRate).rounded())
                    let tileSeed = settings.seed ^ UInt64(bitPattern: bandTile) &* 0x9e3779b97f4a7c15 ^ UInt64(index + 1) &* 0x517cc1b727220a95
                    envNoisePerWindow.append(RadioEnvironmentNoise.generate(count: rfCount, startSample: rfStart, seed: tileSeed))
                }
            }
        }

        // 3. Compute independent RX windows in parallel, then commit the block.
        let rxWork = try settings.receivers.enumerated().map { index, rx in
            let state = try receivers[rx.id] ?? SceneRXState(rx, seed: settings.seed ^ UInt64(index + 1) &* 0x5258_9e37, rfStart: rfStart)
            return SceneRXWork(rx: rx, state: state)
        }
        let sourcesSnapshot = rfSources
        let noise = envNoisePerWindow
        let spectrumAnalyzer = analyzer
        let externalMap = externalReceiverIQ
        let receive: @Sendable (Int) -> Void = { index in
            let rxID = rxWork[index].rx.id
            rxWork[index].run(sources: sourcesSnapshot, sourceIDs: sourceIDs, settings: settings, noise: noise[index],
                              externalIQ: externalMap[rxID], count: rfCount, measure: measure, analyzer: spectrumAnalyzer)
        }
        if rxWork.count > 1 {
            DispatchQueue.concurrentPerform(iterations: rxWork.count, execute: receive)
        } else if !rxWork.isEmpty {
            receive(0)
        }

        var receptions: [UUID: RadioSceneReception] = [:]
        for work in rxWork {
            guard let reception = work.result else { preconditionFailure("Receiver worker did not finish") }
            receptions[work.rx.id] = try reception.get()
        }

        // 4. Optional receiver-independent free panorama probe.
        var freePanorama: TVSpectrum?
        if probeEnabled {
            var pState = probeState ?? SceneProbeState(rfStart: rfStart, seed: settings.seed ^ 0x5052_4f42_9e37)
            let pNoise = envNoisePerWindow[settings.receivers.count]
            freePanorama = pState.process(
                sources: sourcesSnapshot,
                sourceIDs: sourceIDs,
                envNoiseI: pNoise.0,
                envNoiseQ: pNoise.1,
                probe: settings.panoramaProbe,
                settings: settings,
                count: rfCount,
                measure: measure,
                analyzer: analyzer
            )
            probeState = pState
        } else {
            probeState = nil
        }

        transmitters = Dictionary(uniqueKeysWithValues: works.map { ($0.id, $0.state) })
        interfererStates = nextInterfererStates
        receivers = Dictionary(uniqueKeysWithValues: rxWork.map { ($0.rx.id, $0.state) })
        let result = RadioSceneFrame(
            firstAudioSample: audioCursor,
            transmitSpectra: spectra,
            receptions: receptions,
            freePanorama: freePanorama
        )
        audioCursor += Int64(count)
        return result
    }
}
