import Foundation
import Accelerate
import Dispatch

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
    public static let powerRangeDBm: ClosedRange<Float> = RadioRFCalibration.txPowerRangeDBm

    public var id: UUID
    public var enabled = true
    public var mode: RadioSceneMode = .am
    /// Absolute carrier frequency in Hz (1.8 MHz – 3000 MHz).
    public var carrierHz = RadioSceneSettings.defaultFrequencyHz
    /// Physical transmitter output power in dBm (0...70 dBm = 1 mW – 10 kW, default 40 dBm = 10 W).
    public var powerDBm: Float = RadioRFCalibration.defaultTXPowerDBm
    /// Convenience view of `powerDBm` in Watts (clamped to 1 mW – 10 kW).
    public var powerWatts: Double {
        get { RadioRFCalibration.dBmToWatts(Double(powerDBm)) }
        set {
            let dbm = Float(RadioRFCalibration.wattsToDBm(newValue))
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, dbm))
        }
    }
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        mode = try c.decodeIfPresent(RadioSceneMode.self, forKey: .mode) ?? .am
        carrierHz = try c.decodeIfPresent(Double.self, forKey: .carrierHz) ?? RadioSceneSettings.defaultFrequencyHz
        if let dbm = try c.decodeIfPresent(Float.self, forKey: .powerDBm) {
            powerDBm = dbm
        } else if let legacyDB = try c.decodeIfPresent(Float.self, forKey: .legacyPowerDB) {
            // Migrate v1 relative powerDB (-60...+12 dB, 0 dB nominal) -> 10 W (+40 dBm) reference.
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, legacyDB + RadioRFCalibration.defaultTXPowerDBm))
        } else {
            powerDBm = RadioRFCalibration.defaultTXPowerDBm
        }
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 1.0
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? 0.0
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 40.0
        toneHz = try c.decodeIfPresent(Double.self, forKey: .toneHz) ?? 440.0
        morseText = try c.decodeIfPresent(String.self, forKey: .morseText) ?? "CQ DE ANA LINE"
        wordsPerMinute = try c.decodeIfPresent(Double.self, forKey: .wordsPerMinute) ?? 20.0
        rttyText = try c.decodeIfPresent(String.self, forKey: .rttyText) ?? "RYRYRY CQ DE ANA LINE 73"
        parameters = try c.decodeIfPresent(RadioStationParameters.self, forKey: .parameters) ?? RadioStationParameters()
        antennaConfiguration = try c.decodeIfPresent(RadioAntennaSettings.self, forKey: .antennaConfiguration)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(mode, forKey: .mode)
        try c.encode(carrierHz, forKey: .carrierHz)
        try c.encode(powerDBm, forKey: .powerDBm)
        try c.encode(positionKm, forKey: .positionKm)
        try c.encode(positionYKm, forKey: .positionYKm)
        try c.encode(heightM, forKey: .heightM)
        try c.encode(toneHz, forKey: .toneHz)
        try c.encode(morseText, forKey: .morseText)
        try c.encode(wordsPerMinute, forKey: .wordsPerMinute)
        try c.encode(rttyText, forKey: .rttyText)
        try c.encode(parameters, forKey: .parameters)
        try c.encodeIfPresent(antennaConfiguration, forKey: .antennaConfiguration)
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, mode, carrierHz, powerDBm, positionKm, positionYKm, heightM
        case toneHz, morseText, wordsPerMinute, rttyText, parameters
        case antennaConfiguration = "antenna"
        case legacyPowerDB = "powerDB"
    }
}

public struct RadioSceneRX: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var enabled = true
    public var mode: RadioSceneMode = .am
    /// Absolute tuning frequency in Hz (1.8 MHz – 3000 MHz).
    public var tuningHz = RadioSceneSettings.defaultFrequencyHz
    /// Receiver RF/IF front-end gain in dB (-20...+80 dB, default +30 dB).
    public var gainDB: Float = RadioRFCalibration.defaultRXGainDB
    /// Receiver noise figure in dB (0...30 dB, default 6 dB).
    public var noiseFigureDB: Float = RadioRFCalibration.defaultRXNoiseFigureDB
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        mode = try c.decodeIfPresent(RadioSceneMode.self, forKey: .mode) ?? .am
        tuningHz = try c.decodeIfPresent(Double.self, forKey: .tuningHz) ?? RadioSceneSettings.defaultFrequencyHz
        if let nf = try c.decodeIfPresent(Float.self, forKey: .noiseFigureDB) {
            noiseFigureDB = nf
            gainDB = try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? RadioRFCalibration.defaultRXGainDB
        } else {
            // Migrate v1 RX (uncalibrated gainDB centered at 0 dB) -> +30 dB default LNA gain.
            noiseFigureDB = RadioRFCalibration.defaultRXNoiseFigureDB
            let legacyGain = try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? 0
            gainDB = min(RadioRFCalibration.rxGainRangeDB.upperBound,
                         max(RadioRFCalibration.rxGainRangeDB.lowerBound, legacyGain + RadioRFCalibration.defaultRXGainDB))
        }
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 0.0
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? 0.0
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 15.0
        overloadEnabled = try c.decodeIfPresent(Bool.self, forKey: .overloadEnabled) ?? false
        parameters = try c.decodeIfPresent(RadioStationParameters.self, forKey: .parameters) ?? RadioStationParameters()
        antennaConfiguration = try c.decodeIfPresent(RadioAntennaSettings.self, forKey: .antennaConfiguration)
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, mode, tuningHz, gainDB, noiseFigureDB, positionKm, positionYKm, heightM
        case overloadEnabled, parameters
        case antennaConfiguration = "antenna"
    }
}

public enum RadioInterfererCategory: String, CaseIterable, Codable, Sendable {
    case ewJamming = "EW & Broadcast Jammers"
    case radarAndUtility = "Radar & Utility"
    case emcAndHousehold = "EMC & Household RFI"
}

public enum RadioInterfererSweepMode: String, CaseIterable, Codable, Sendable {
    case up = "Up"
    case down = "Down"
    case triangle = "Triangle"
    case random = "Random"
}

public enum RadioInterfererKind: String, CaseIterable, Codable, Sendable {
    // EW & Broadcast Jammers
    case cwTone = "CW Tone"
    case bandNoise = "Band Noise"
    case sweepChirp = "Sweep Chirp"
    case freqHopper = "Freq Hopper"
    case multiToneJam = "Multi-Tone Jam"
    case bubbleJammer = "Bubble Jammer"
    case combNoise = "Comb Noise"
    // Radar & Utility
    case pulseRadar = "Pulse / Radar"
    case othrWoodpecker = "OTHR Radar"
    case ionosonde = "Ionosonde"
    // EMC & Household RFI
    case combSpurs = "Comb Spurs"
    case smpsHum = "SMPS Charger"
    case powerLineArc = "Powerline Arc"
    case plcBroadband = "PLC / HomePlug"
    case ignitionSpark = "Ignition Spark"
    case microwaveOven = "Microwave Oven"
    case broadbandImpulse = "Impulse Arc"

    public var category: RadioInterfererCategory {
        switch self {
        case .cwTone, .bandNoise, .sweepChirp, .freqHopper, .multiToneJam, .bubbleJammer, .combNoise:
            return .ewJamming
        case .pulseRadar, .othrWoodpecker, .ionosonde:
            return .radarAndUtility
        case .combSpurs, .smpsHum, .powerLineArc, .plcBroadband, .ignitionSpark, .microwaveOven, .broadbandImpulse:
            return .emcAndHousehold
        }
    }

    public static func kinds(in category: RadioInterfererCategory) -> [RadioInterfererKind] {
        allCases.filter { $0.category == category }
    }

    public var shortCode: String {
        switch self {
        case .cwTone: "CW"
        case .bandNoise: "NOISE"
        case .sweepChirp: "CHIRP"
        case .freqHopper: "FHSS"
        case .multiToneJam: "MTONE"
        case .bubbleJammer: "BUBBL"
        case .combNoise: "CNOIS"
        case .pulseRadar: "PULSE"
        case .othrWoodpecker: "OTHR"
        case .ionosonde: "IONO"
        case .combSpurs: "SPURS"
        case .smpsHum: "SMPS"
        case .powerLineArc: "PLARC"
        case .plcBroadband: "PLC"
        case .ignitionSpark: "SPARK"
        case .microwaveOven: "MWAVE"
        case .broadbandImpulse: "ARC"
        }
    }

    public var usesLineCount: Bool {
        switch self {
        case .combSpurs, .combNoise, .multiToneJam, .freqHopper, .smpsHum, .plcBroadband:
            return true
        default:
            return false
        }
    }

    public var usesSweepMode: Bool {
        switch self {
        case .sweepChirp, .freqHopper, .othrWoodpecker, .ionosonde, .microwaveOven:
            return true
        default:
            return false
        }
    }

    public var usesDutyCycle: Bool {
        switch self {
        case .pulseRadar, .othrWoodpecker, .ionosonde, .freqHopper, .bubbleJammer,
             .powerLineArc, .plcBroadband, .ignitionSpark, .microwaveOven, .broadbandImpulse:
            return true
        default:
            return false
        }
    }
}

/// Real-world RFI and electronic-warfare interferer scenario preset.
public struct RadioInterfererPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let category: RadioInterfererCategory
    public let kind: RadioInterfererKind
    public let suggestedFrequencyHz: Double?
    /// Physical transmitter/emitter power in dBm (0...70 dBm = 1 mW – 10 kW).
    public let powerDBm: Float
    public let bandwidthHz: Double
    public let rateHz: Double
    public let dutyCycle: Double
    public let lineCount: Int
    public let sweepMode: RadioInterfererSweepMode
    public let driftHz: Double
    public let fmDeviationHz: Double
    public let amDepth: Double
    public let modRateHz: Double
    public let jitter: Double
    public let spectralTiltDB: Float

    public static let catalog: [RadioInterfererPreset] = [
        .init(id: "smps-charger", title: "Cheap SMPS Wall Charger", category: .emcAndHousehold,
              kind: .smpsHum, suggestedFrequencyHz: 7_100_000, powerDBm: 10, // 10 mW
              bandwidthHz: 200_000, rateHz: 2.0, dutyCycle: 1.0, lineCount: 9,
              sweepMode: .up, driftHz: 3_200, fmDeviationHz: 450, amDepth: 0.70, modRateHz: 100, jitter: 0.18, spectralTiltDB: -4),
        .init(id: "plarc-50hz", title: "HV Powerline Corona (50 Hz)", category: .emcAndHousehold,
              kind: .powerLineArc, suggestedFrequencyHz: 14_150_000, powerDBm: 30, // 1 W
              bandwidthHz: 420_000, rateHz: 50.0, dutyCycle: 0.30, lineCount: 7,
              sweepMode: .random, driftHz: 0, fmDeviationHz: 0, amDepth: 0.85, modRateHz: 50, jitter: 0.45, spectralTiltDB: -3),
        .init(id: "plarc-60hz", title: "HV Powerline Corona (60 Hz)", category: .emcAndHousehold,
              kind: .powerLineArc, suggestedFrequencyHz: 14_150_000, powerDBm: 30, // 1 W
              bandwidthHz: 420_000, rateHz: 60.0, dutyCycle: 0.30, lineCount: 7,
              sweepMode: .random, driftHz: 0, fmDeviationHz: 0, amDepth: 0.85, modRateHz: 60, jitter: 0.45, spectralTiltDB: -3),
        .init(id: "plc-homeplug", title: "HomePlug AV Powerline (PLC)", category: .emcAndHousehold,
              kind: .plcBroadband, suggestedFrequencyHz: 7_050_000, powerDBm: 17, // 50 mW
              bandwidthHz: 460_000, rateHz: 16.0, dutyCycle: 0.88, lineCount: 9,
              sweepMode: .up, driftHz: 0, fmDeviationHz: 0, amDepth: 0.12, modRateHz: 50, jitter: 0.15, spectralTiltDB: -4),
        .init(id: "microwave-245", title: "2.45 GHz Microwave Oven", category: .emcAndHousehold,
              kind: .microwaveOven, suggestedFrequencyHz: 2_450_000_000, powerDBm: 20, // 100 mW leakage
              bandwidthHz: 340_000, rateHz: 50.0, dutyCycle: 0.46, lineCount: 7,
              sweepMode: .triangle, driftHz: 18_000, fmDeviationHz: 22_000, amDepth: 0.90, modRateHz: 50, jitter: 0.25, spectralTiltDB: 0),
        .init(id: "ignition-4cyl", title: "4-Cyl Engine Ignition Spark", category: .emcAndHousehold,
              kind: .ignitionSpark, suggestedFrequencyHz: 50_100_000, powerDBm: 23, // 200 mW
              bandwidthHz: 380_000, rateHz: 42.0, dutyCycle: 0.14, lineCount: 7,
              sweepMode: .up, driftHz: 12_000, fmDeviationHz: 0, amDepth: 0.10, modRateHz: 0.8, jitter: 0.22, spectralTiltDB: -5),
        .init(id: "othr-29b6", title: "29B6 / Woodpecker OTHR", category: .radarAndUtility,
              kind: .othrWoodpecker, suggestedFrequencyHz: 14_200_000, powerDBm: 70, // 10 kW
              bandwidthHz: 48_000, rateHz: 40.0, dutyCycle: 0.36, lineCount: 7,
              sweepMode: .up, driftHz: 0, fmDeviationHz: 8_000, amDepth: 0.20, modRateHz: 1.2, jitter: 0.06, spectralTiltDB: 0),
        .init(id: "ionosonde-hf", title: "HF Chirp Ionosonde", category: .radarAndUtility,
              kind: .ionosonde, suggestedFrequencyHz: 10_000_000, powerDBm: 60, // 1 kW
              bandwidthHz: 280_000, rateHz: 0.45, dutyCycle: 0.78, lineCount: 7,
              sweepMode: .up, driftHz: 0, fmDeviationHz: 1_500, amDepth: 0.0, modRateHz: 50, jitter: 0.02, spectralTiltDB: 0),
        .init(id: "chirp-radar", title: "Rotating Chirp Surveillance Radar", category: .radarAndUtility,
              kind: .pulseRadar, suggestedFrequencyHz: 1_280_000_000, powerDBm: 67, // 5 kW
              bandwidthHz: 120_000, rateHz: 18.0, dutyCycle: 0.12, lineCount: 7,
              sweepMode: .up, driftHz: 0, fmDeviationHz: 42_000, amDepth: 0.85, modRateHz: 0.6, jitter: 0.08, spectralTiltDB: 0),
        .init(id: "bubble-sw", title: "Shortwave Bubble Jammer", category: .ewJamming,
              kind: .bubbleJammer, suggestedFrequencyHz: 9_600_000, powerDBm: 50, // 100 W
              bandwidthHz: 14_000, rateHz: 14.0, dutyCycle: 0.72, lineCount: 7,
              sweepMode: .random, driftHz: 800, fmDeviationHz: 2_400, amDepth: 0.25, modRateHz: 7.0, jitter: 0.55, spectralTiltDB: 0),
        .init(id: "multitone-jam", title: "Broadcast Multi-Tone Jammer", category: .ewJamming,
              kind: .multiToneJam, suggestedFrequencyHz: 11_750_000, powerDBm: 47, // 50 W
              bandwidthHz: 18_000, rateHz: 2.6, dutyCycle: 1.0, lineCount: 10,
              sweepMode: .random, driftHz: 300, fmDeviationHz: 650, amDepth: 0.30, modRateHz: 5.5, jitter: 0.30, spectralTiltDB: 0),
        .init(id: "fhss-jam", title: "FHSS Tactical Hopping Jammer", category: .ewJamming,
              kind: .freqHopper, suggestedFrequencyHz: 145_500_000, powerDBm: 43, // 20 W
              bandwidthHz: 180_000, rateHz: 22.0, dutyCycle: 0.85, lineCount: 16,
              sweepMode: .random, driftHz: 0, fmDeviationHz: 4_000, amDepth: 0.0, modRateHz: 50, jitter: 0.18, spectralTiltDB: 0),
        .init(id: "comb-noise", title: "Multi-Channel Comb Noise", category: .ewJamming,
              kind: .combNoise, suggestedFrequencyHz: 433_920_000, powerDBm: 37, // 5 W
              bandwidthHz: 240_000, rateHz: 2.0, dutyCycle: 1.0, lineCount: 8,
              sweepMode: .up, driftHz: 0, fmDeviationHz: 0, amDepth: 0.15, modRateHz: 4.0, jitter: 0.10, spectralTiltDB: 0),
        .init(id: "siren-spot", title: "FM Siren Spot Jammer", category: .ewJamming,
              kind: .cwTone, suggestedFrequencyHz: 145_000_000, powerDBm: 40, // 10 W
              bandwidthHz: 12_000, rateHz: 3.5, dutyCycle: 1.0, lineCount: 7,
              sweepMode: .triangle, driftHz: 0, fmDeviationHz: 6_500, amDepth: 0.40, modRateHz: 3.5, jitter: 0.05, spectralTiltDB: 0)
    ]
}

public struct RadioSceneInterferer: Identifiable, Codable, Equatable, Sendable {
    public static let powerRangeDBm: ClosedRange<Float> = RadioRFCalibration.interfererPowerRangeDBm
    public static let bandwidthRange: ClosedRange<Double> = 200...768_000
    public static let rateRange: ClosedRange<Double> = 0.05...250.0
    public static let dutyCycleRange: ClosedRange<Double> = 0.02...1.0
    public static let lineCountRange: ClosedRange<Int> = 2...32
    public static let driftRange: ClosedRange<Double> = 0...50_000
    public static let fmDeviationRange: ClosedRange<Double> = 0...100_000
    public static let amDepthRange: ClosedRange<Double> = 0...1.0
    public static let modRateRange: ClosedRange<Double> = 0.2...500.0
    public static let jitterRange: ClosedRange<Double> = 0...1.0
    public static let spectralTiltRange: ClosedRange<Float> = -18...18

    public var id: UUID
    public var enabled = true
    public var kind: RadioInterfererKind = .bandNoise
    /// Optional user-assigned label (e.g. "Kitchen Microwave", "Neighbor SMPS").
    public var customName: String = ""
    /// Absolute center frequency in Hz (1.8 MHz – 3000 MHz).
    public var carrierHz = RadioSceneSettings.defaultFrequencyHz
    /// Physical interference output power in dBm (0...70 dBm = 1 mW – 10 kW, default 30 dBm = 1 W).
    public var powerDBm: Float = RadioRFCalibration.defaultInterfererPowerDBm
    /// Convenience view of `powerDBm` in Watts (clamped to 1 mW – 10 kW).
    public var powerWatts: Double {
        get { RadioRFCalibration.dBmToWatts(Double(powerDBm)) }
        set {
            let dbm = Float(RadioRFCalibration.wattsToDBm(newValue))
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, dbm))
        }
    }
    /// Occupied / swept bandwidth in Hz (200 Hz – 768 kHz).
    public var bandwidthHz: Double = 30_000
    /// Sweep / pulse / hop / spark repetition rate in Hz (0.05 – 250 Hz).
    public var rateHz: Double = 2.5
    /// Active duty cycle or pulse/burst fill ratio (0.02 – 1.0).
    public var dutyCycle: Double = 0.25
    /// Number of discrete lines, channels, tones, or PLC notch groups (2 – 32).
    public var lineCount: Int = 7
    /// Sweep / hopping direction or scan pattern.
    public var sweepMode: RadioInterfererSweepMode = .up
    /// Slow thermal/RPM/oscillator frequency wander in Hz (0 – 50 kHz).
    public var driftHz: Double = 0
    /// Intra-pulse chirp / FM warble / phase-noise deviation in Hz (0 – 100 kHz).
    public var fmDeviationHz: Double = 0
    /// Amplitude / mains-hum / antenna-scan modulation depth (0 – 1.0).
    public var amDepth: Double = 0
    /// AM / AC mains / scan modulation frequency in Hz (0.2 – 500 Hz).
    public var modRateHz: Double = 50.0
    /// Timing / frequency / amplitude stochastic jitter (0 – 1.0).
    public var jitter: Double = 0.15
    /// Spectral slope across passband in dB (-18 ... +18 dB).
    public var spectralTiltDB: Float = 0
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

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        kind = try c.decodeIfPresent(RadioInterfererKind.self, forKey: .kind) ?? .bandNoise
        customName = try c.decodeIfPresent(String.self, forKey: .customName) ?? ""
        carrierHz = try c.decodeIfPresent(Double.self, forKey: .carrierHz) ?? RadioSceneSettings.defaultFrequencyHz
        if let dbm = try c.decodeIfPresent(Float.self, forKey: .powerDBm) {
            powerDBm = dbm
        } else if let legacyDB = try c.decodeIfPresent(Float.self, forKey: .legacyPowerDB) {
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, legacyDB + 36.0))
        } else {
            powerDBm = RadioRFCalibration.defaultInterfererPowerDBm
        }
        bandwidthHz = try c.decodeIfPresent(Double.self, forKey: .bandwidthHz) ?? 30_000
        rateHz = try c.decodeIfPresent(Double.self, forKey: .rateHz) ?? 2.5
        dutyCycle = try c.decodeIfPresent(Double.self, forKey: .dutyCycle) ?? 0.25
        lineCount = try c.decodeIfPresent(Int.self, forKey: .lineCount) ?? 7
        sweepMode = try c.decodeIfPresent(RadioInterfererSweepMode.self, forKey: .sweepMode) ?? .up
        driftHz = try c.decodeIfPresent(Double.self, forKey: .driftHz) ?? 0
        fmDeviationHz = try c.decodeIfPresent(Double.self, forKey: .fmDeviationHz) ?? 0
        amDepth = try c.decodeIfPresent(Double.self, forKey: .amDepth) ?? 0
        modRateHz = try c.decodeIfPresent(Double.self, forKey: .modRateHz) ?? 50.0
        jitter = try c.decodeIfPresent(Double.self, forKey: .jitter) ?? 0.15
        spectralTiltDB = try c.decodeIfPresent(Float.self, forKey: .spectralTiltDB) ?? 0
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 0.8
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? -0.6
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 25.0
        antennaConfiguration = try c.decodeIfPresent(RadioAntennaSettings.self, forKey: .antennaConfiguration)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(kind, forKey: .kind)
        try c.encode(customName, forKey: .customName)
        try c.encode(carrierHz, forKey: .carrierHz)
        try c.encode(powerDBm, forKey: .powerDBm)
        try c.encode(bandwidthHz, forKey: .bandwidthHz)
        try c.encode(rateHz, forKey: .rateHz)
        try c.encode(dutyCycle, forKey: .dutyCycle)
        try c.encode(lineCount, forKey: .lineCount)
        try c.encode(sweepMode, forKey: .sweepMode)
        try c.encode(driftHz, forKey: .driftHz)
        try c.encode(fmDeviationHz, forKey: .fmDeviationHz)
        try c.encode(amDepth, forKey: .amDepth)
        try c.encode(modRateHz, forKey: .modRateHz)
        try c.encode(jitter, forKey: .jitter)
        try c.encode(spectralTiltDB, forKey: .spectralTiltDB)
        try c.encode(positionKm, forKey: .positionKm)
        try c.encode(positionYKm, forKey: .positionYKm)
        try c.encode(heightM, forKey: .heightM)
        try c.encodeIfPresent(antennaConfiguration, forKey: .antennaConfiguration)
    }

    public mutating func applyKindDefaults(_ newKind: RadioInterfererKind, preservePower: Bool = true) {
        kind = newKind
        switch newKind {
        case .cwTone:
            if !preservePower { powerDBm = 37 } // 5 W
            bandwidthHz = 2_000; rateHz = 2.0; dutyCycle = 1.0; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 50; jitter = 0.0; spectralTiltDB = 0
        case .bandNoise:
            if !preservePower { powerDBm = 30 } // 1 W
            bandwidthHz = 36_000; rateHz = 2.5; dutyCycle = 1.0; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 50; jitter = 0.1; spectralTiltDB = 0
        case .sweepChirp:
            if !preservePower { powerDBm = 40 } // 10 W
            bandwidthHz = 120_000; rateHz = 1.5; dutyCycle = 1.0; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 50; jitter = 0.05; spectralTiltDB = 0
        case .freqHopper:
            if !preservePower { powerDBm = 43 } // 20 W
            bandwidthHz = 160_000; rateHz = 18.0; dutyCycle = 0.85; lineCount = 12; sweepMode = .random
            driftHz = 0; fmDeviationHz = 3_000; amDepth = 0; modRateHz = 50; jitter = 0.15; spectralTiltDB = 0
        case .multiToneJam:
            if !preservePower { powerDBm = 47 } // 50 W
            bandwidthHz = 20_000; rateHz = 2.5; dutyCycle = 1.0; lineCount = 9; sweepMode = .random
            driftHz = 200; fmDeviationHz = 500; amDepth = 0.25; modRateHz = 5.0; jitter = 0.25; spectralTiltDB = 0
        case .bubbleJammer:
            if !preservePower { powerDBm = 50 } // 100 W
            bandwidthHz = 14_000; rateHz = 14.0; dutyCycle = 0.72; lineCount = 7; sweepMode = .random
            driftHz = 600; fmDeviationHz = 2_200; amDepth = 0.20; modRateHz = 7.0; jitter = 0.55; spectralTiltDB = 0
        case .combNoise:
            if !preservePower { powerDBm = 37 } // 5 W
            bandwidthHz = 200_000; rateHz = 2.0; dutyCycle = 1.0; lineCount = 8; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0.10; modRateHz = 4.0; jitter = 0.10; spectralTiltDB = 0
        case .pulseRadar:
            if !preservePower { powerDBm = 67 } // 5 kW
            bandwidthHz = 80_000; rateHz = 12.0; dutyCycle = 0.14; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 0.8; jitter = 0.05; spectralTiltDB = 0
        case .othrWoodpecker:
            if !preservePower { powerDBm = 70 } // 10 kW
            bandwidthHz = 48_000; rateHz = 40.0; dutyCycle = 0.36; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 8_000; amDepth = 0.18; modRateHz = 1.2; jitter = 0.06; spectralTiltDB = 0
        case .ionosonde:
            if !preservePower { powerDBm = 60 } // 1 kW
            bandwidthHz = 260_000; rateHz = 0.5; dutyCycle = 0.78; lineCount = 7; sweepMode = .up
            driftHz = 0; fmDeviationHz = 1_200; amDepth = 0; modRateHz = 50; jitter = 0.02; spectralTiltDB = 0
        case .combSpurs:
            if !preservePower { powerDBm = 13 } // 20 mW
            bandwidthHz = 150_000; rateHz = 2.0; dutyCycle = 1.0; lineCount = 9; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 50; jitter = 0.0; spectralTiltDB = 0
        case .smpsHum:
            if !preservePower { powerDBm = 10 } // 10 mW
            bandwidthHz = 180_000; rateHz = 2.0; dutyCycle = 1.0; lineCount = 9; sweepMode = .up
            driftHz = 3_000; fmDeviationHz = 400; amDepth = 0.68; modRateHz = 100; jitter = 0.18; spectralTiltDB = -4
        case .powerLineArc:
            if !preservePower { powerDBm = 30 } // 1 W
            bandwidthHz = 400_000; rateHz = 50.0; dutyCycle = 0.28; lineCount = 7; sweepMode = .random
            driftHz = 0; fmDeviationHz = 0; amDepth = 0.82; modRateHz = 50; jitter = 0.45; spectralTiltDB = -3
        case .plcBroadband:
            if !preservePower { powerDBm = 17 } // 50 mW
            bandwidthHz = 440_000; rateHz = 16.0; dutyCycle = 0.88; lineCount = 9; sweepMode = .up
            driftHz = 0; fmDeviationHz = 0; amDepth = 0.10; modRateHz = 50; jitter = 0.15; spectralTiltDB = -4
        case .ignitionSpark:
            if !preservePower { powerDBm = 23 } // 200 mW
            bandwidthHz = 360_000; rateHz = 38.0; dutyCycle = 0.14; lineCount = 7; sweepMode = .up
            driftHz = 10_000; fmDeviationHz = 0; amDepth = 0.08; modRateHz = 0.8; jitter = 0.22; spectralTiltDB = -5
        case .microwaveOven:
            if !preservePower { powerDBm = 20 } // 100 mW
            bandwidthHz = 320_000; rateHz = 50.0; dutyCycle = 0.46; lineCount = 7; sweepMode = .triangle
            driftHz = 16_000; fmDeviationHz = 20_000; amDepth = 0.88; modRateHz = 50; jitter = 0.25; spectralTiltDB = 0
        case .broadbandImpulse:
            if !preservePower { powerDBm = 30 } // 1 W
            bandwidthHz = 768_000; rateHz = 18.0; dutyCycle = 0.18; lineCount = 7; sweepMode = .random
            driftHz = 0; fmDeviationHz = 0; amDepth = 0; modRateHz = 50; jitter = 0.65; spectralTiltDB = 0
        }
    }

    public mutating func applyPreset(_ preset: RadioInterfererPreset, applySuggestedFrequency: Bool = false) {
        kind = preset.kind
        powerDBm = preset.powerDBm
        bandwidthHz = preset.bandwidthHz
        rateHz = preset.rateHz
        dutyCycle = preset.dutyCycle
        lineCount = preset.lineCount
        sweepMode = preset.sweepMode
        driftHz = preset.driftHz
        fmDeviationHz = preset.fmDeviationHz
        amDepth = preset.amDepth
        modRateHz = preset.modRateHz
        jitter = preset.jitter
        spectralTiltDB = preset.spectralTiltDB
        if applySuggestedFrequency, let freq = preset.suggestedFrequencyHz {
            carrierHz = min(RadioSceneSettings.maxFrequencyHz, max(RadioSceneSettings.minFrequencyHz, freq))
        }
    }

    public var effectiveBandwidthHz: Double {
        let base: Double
        switch kind {
        case .cwTone:
            base = max(2_000, fmDeviationHz * 2.5 + driftHz * 2.0)
        case .broadbandImpulse:
            base = max(bandwidthHz, 120_000)
        default:
            base = max(200, bandwidthHz + driftHz * 2.0)
        }
        return min(RadioSceneSettings.sampleRate, base)
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, kind, customName, carrierHz, powerDBm, bandwidthHz, rateHz
        case dutyCycle, lineCount, sweepMode, driftHz, fmDeviationHz, amDepth, modRateHz, jitter, spectralTiltDB
        case positionKm, positionYKm, heightM
        case antennaConfiguration = "antenna"
        case legacyPowerDB = "powerDB"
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
    /// Probe front-end gain (-20...+80 dB, default +30 dB).
    public var gainDB: Float = RadioRFCalibration.defaultRXGainDB
    /// Probe front-end noise figure (0...30 dB, default 6 dB).
    public var noiseFigureDB: Float = RadioRFCalibration.defaultRXNoiseFigureDB

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        centerHz = try c.decodeIfPresent(Double.self, forKey: .centerHz) ?? RadioSceneSettings.defaultFrequencyHz
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 0.0
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? 0.0
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 20.0
        if let nf = try c.decodeIfPresent(Float.self, forKey: .noiseFigureDB) {
            noiseFigureDB = nf
            gainDB = try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? RadioRFCalibration.defaultRXGainDB
        } else {
            noiseFigureDB = RadioRFCalibration.defaultRXNoiseFigureDB
            let legacyGain = try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? 0
            gainDB = min(RadioRFCalibration.rxGainRangeDB.upperBound,
                         max(RadioRFCalibration.rxGainRangeDB.lowerBound, legacyGain + RadioRFCalibration.defaultRXGainDB))
        }
    }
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
    /// Up to 2 dedicated wideband terrestrial analog TV transmitters & receivers.
    public static let tvTransmitterSlots = 2
    public static let tvReceiverSlots = 2

    public var transmitters: [RadioSceneTX] = []
    public var receivers: [RadioSceneRX] = []
    public var interferers: [RadioSceneInterferer] = []
    public var tvTransmitters: [RadioSceneTVTX] = []
    public var tvReceivers: [RadioSceneTVRX] = []
    public var panoramaProbe = RadioScenePanoramaProbe()
    /// External ambient noise power spectral density at 100 MHz reference (-200...-90 dBm/Hz).
    /// Default -164 dBm/Hz (~10 dB above kT₀, quiet rural VHF per ITU-R P.372).
    public var ambientNoiseDBmPerHz: Float = RadioRFCalibration.defaultAmbientNoiseDBmPerHz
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
        tvTransmitters = try c.decodeIfPresent([RadioSceneTVTX].self, forKey: .tvTransmitters) ?? []
        tvReceivers = try c.decodeIfPresent([RadioSceneTVRX].self, forKey: .tvReceivers) ?? []
        panoramaProbe = try c.decodeIfPresent(RadioScenePanoramaProbe.self, forKey: .panoramaProbe) ?? .init()
        if let psd = try c.decodeIfPresent(Float.self, forKey: .ambientNoiseDBmPerHz) {
            ambientNoiseDBmPerHz = psd
        } else if let legacyNoiseDB = try c.decodeIfPresent(Float.self, forKey: .legacyNoiseDB) {
            // Migrate v1 relative noiseDB (-120...-20 dB, default -80) -> -164 dBm/Hz reference.
            ambientNoiseDBmPerHz = min(RadioRFCalibration.ambientNoiseRangeDBmPerHz.upperBound,
                                       max(RadioRFCalibration.ambientNoiseRangeDBmPerHz.lowerBound, legacyNoiseDB - 84.0))
        } else {
            ambientNoiseDBmPerHz = RadioRFCalibration.defaultAmbientNoiseDBmPerHz
        }
        echoGain = try c.decodeIfPresent(Float.self, forKey: .echoGain) ?? 0
        echoDelayMicroseconds = try c.decodeIfPresent(Double.self, forKey: .echoDelayMicroseconds) ?? 30.0
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? 42
        propagation = try c.decodeIfPresent(RadioPropagationSettings.self, forKey: .propagation) ?? .init()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(transmitters, forKey: .transmitters)
        try c.encode(receivers, forKey: .receivers)
        try c.encode(interferers, forKey: .interferers)
        try c.encode(tvTransmitters, forKey: .tvTransmitters)
        try c.encode(tvReceivers, forKey: .tvReceivers)
        try c.encode(panoramaProbe, forKey: .panoramaProbe)
        try c.encode(ambientNoiseDBmPerHz, forKey: .ambientNoiseDBmPerHz)
        try c.encode(echoGain, forKey: .echoGain)
        try c.encode(echoDelayMicroseconds, forKey: .echoDelayMicroseconds)
        try c.encode(seed, forKey: .seed)
        try c.encode(propagation, forKey: .propagation)
    }

    private enum CodingKeys: String, CodingKey {
        case transmitters, receivers, interferers, tvTransmitters, tvReceivers, panoramaProbe
        case ambientNoiseDBmPerHz, echoGain, echoDelayMicroseconds, seed, propagation
        case legacyNoiseDB = "noiseDB"
    }

    public func validate() throws {
        try propagation.validate()
        guard transmitters.count <= Self.transmitterSlots,
              receivers.count <= Self.receiverSlots + Self.tvReceiverSlots,
              interferers.count <= Self.interfererSlots,
              tvTransmitters.count <= Self.tvTransmitterSlots,
              tvReceivers.count <= Self.tvReceiverSlots,
              Set(transmitters.map(\.id)).count == transmitters.count,
              Set(receivers.map(\.id)).count == receivers.count,
              Set(interferers.map(\.id)).count == interferers.count,
              Set(tvTransmitters.map(\.id)).count == tvTransmitters.count,
              Set(tvReceivers.map(\.id)).count == tvReceivers.count,
              ambientNoiseDBmPerHz.isFinite, RadioRFCalibration.ambientNoiseRangeDBmPerHz.contains(ambientNoiseDBmPerHz),
              echoGain.isFinite, (0...0.8).contains(echoGain),
              echoDelayMicroseconds.isFinite, (0...1000).contains(echoDelayMicroseconds),
              panoramaProbe.centerHz.isFinite, (Self.minFrequencyHz...Self.maxFrequencyHz).contains(panoramaProbe.centerHz),
              panoramaProbe.positionKm.isFinite, (-10...10).contains(panoramaProbe.positionKm),
              panoramaProbe.positionYKm.isFinite, (-10...10).contains(panoramaProbe.positionYKm),
              panoramaProbe.heightM.isFinite, (2...300).contains(panoramaProbe.heightM),
              panoramaProbe.gainDB.isFinite, RadioRFCalibration.rxGainRangeDB.contains(panoramaProbe.gainDB),
              panoramaProbe.noiseFigureDB.isFinite, RadioRFCalibration.rxNoiseFigureRangeDB.contains(panoramaProbe.noiseFigureDB) else {
            throw FMError.invalidSettings
        }
        for tx in transmitters {
            try tx.parameters.validate(tx.mode)
            try tx.antennaConfiguration?.validate()
            guard tx.carrierHz.isFinite,
                  (Self.minFrequencyHz...Self.maxFrequencyHz).contains(tx.carrierHz),
                  tx.powerDBm.isFinite, RadioSceneTX.powerRangeDBm.contains(tx.powerDBm),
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
                  jam.powerDBm.isFinite, RadioSceneInterferer.powerRangeDBm.contains(jam.powerDBm),
                  jam.bandwidthHz.isFinite, RadioSceneInterferer.bandwidthRange.contains(jam.bandwidthHz),
                  jam.rateHz.isFinite, RadioSceneInterferer.rateRange.contains(jam.rateHz),
                  jam.dutyCycle.isFinite, RadioSceneInterferer.dutyCycleRange.contains(jam.dutyCycle),
                  RadioSceneInterferer.lineCountRange.contains(jam.lineCount),
                  jam.driftHz.isFinite, RadioSceneInterferer.driftRange.contains(jam.driftHz),
                  jam.fmDeviationHz.isFinite, RadioSceneInterferer.fmDeviationRange.contains(jam.fmDeviationHz),
                  jam.amDepth.isFinite, RadioSceneInterferer.amDepthRange.contains(jam.amDepth),
                  jam.modRateHz.isFinite, RadioSceneInterferer.modRateRange.contains(jam.modRateHz),
                  jam.jitter.isFinite, RadioSceneInterferer.jitterRange.contains(jam.jitter),
                  jam.spectralTiltDB.isFinite, RadioSceneInterferer.spectralTiltRange.contains(jam.spectralTiltDB),
                  jam.customName.count <= 40,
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
                  rx.gainDB.isFinite, RadioRFCalibration.rxGainRangeDB.contains(rx.gainDB),
                  rx.noiseFigureDB.isFinite, RadioRFCalibration.rxNoiseFigureRangeDB.contains(rx.noiseFigureDB),
                  rx.positionKm.isFinite, (-10...10).contains(rx.positionKm),
                  rx.positionYKm.isFinite, (-10...10).contains(rx.positionYKm),
                  rx.heightM.isFinite, (2...150).contains(rx.heightM) else {
                throw FMError.invalidSettings
            }
        }
        for tv in tvTransmitters { try tv.validate() }
        for tvRX in tvReceivers { try tvRX.validate() }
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
    init(_ tx: RadioSceneTX, startTime: Double) throws {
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
        case .psk31, .psk63, .psk125: self = .psk31(try PSK31Transmitter(settings: tx.parameters.pskSettings(tx.mode)))
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: self = .amateur(try RadioAmateurTransmitter(mode: tx.mode, settings: tx.parameters.amateur, startTime: startTime))
        case .ft8:
            if tx.parameters.usesNativeAmateur(tx.mode) {
                self = .amateur(try RadioAmateurTransmitter(mode: tx.mode, settings: tx.parameters.amateur, startTime: startTime))
            } else {
                self = .ft8(try FT8Transmitter(settings: tx.parameters.ft8))
            }
        case .aprs: self = .aprs(try APRSTransmitter(settings: tx.parameters.aprs))
        case .pocsag: self = .pocsag(try POCSAGTransmitter(settings: tx.parameters.pocsag))
        case .c4fm: self = .c4fm(try C4FMTransmitter(settings: tx.parameters.c4fm))
        case .lora: self = .lora(try LoRaTransmitter(settings: tx.parameters.lora))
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
    mutating func process(_ iq: FMIQ, rssiOffsetDB: Float = 0) throws -> (left: [Float], right: [Float]?) {
        switch self {
        case .am(var x): let result = try x.receive(iq); self = .am(x); return (result, nil)
        case .dsbsc(var x): let result = try x.receive(iq); self = .dsbsc(x); return (result, nil)
        case .vsb(var x): let result = try x.receive(iq); self = .vsb(x); return (result, nil)
        case .fm(var x): let result = try x.receive(iq); self = .fm(x); return (result, nil)
        case .nbfm(var x): let result = try x.receive(iq, rssiOffsetDB: rssiOffsetDB); self = .nbfm(x); return (result, nil)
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

    init(tvVision tv: RadioSceneTVTX) {
        id = tv.id
        carrierHz = tv.carrierHz
        bandwidthHz = 600_000
        positionKm = tv.positionKm
        positionYKm = tv.positionYKm
        heightM = tv.heightM
        antennaConfiguration = tv.antenna == .init() ? nil : tv.antenna
    }

    init(tvSound tv: RadioSceneTVTX) {
        var bytes = tv.id.uuid
        bytes.15 ^= 0x53 // Derive a distinct deterministic ID for the sound carrier path
        id = UUID(uuid: bytes)
        carrierHz = tv.soundCarrierHz
        bandwidthHz = 180_000
        positionKm = tv.positionKm
        positionYKm = tv.positionYKm
        heightM = tv.heightM
        antennaConfiguration = tv.antenna == .init() ? nil : tv.antenna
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
struct SceneInterfererState: Sendable {
    var rfCursor: Int64 = 0
    var amplitude = 0.0
    var phase = 0.0
    var driftPhase = 0.0
    var lp1I: Float = 0, lp1Q: Float = 0
    var lp2I: Float = 0, lp2Q: Float = 0
    var tiltI: Float = 0, tiltQ: Float = 0
    var notch0I: Float = 0, notch0Q: Float = 0
    var notch1I: Float = 0, notch1Q: Float = 0
    var notch2I: Float = 0, notch2Q: Float = 0
    var notch3I: Float = 0, notch3Q: Float = 0
    var impulseEnv: Float = 0
    var sparkPhase = 0.99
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

    @inline(__always) private static func hashUnit(_ x: UInt64) -> Double {
        Double(hash(x) & 0x00FF_FFFF) / Double(0x0100_0000)
    }

    /// Maps normalized cycle fraction [0, 1) according to sweep direction / pattern.
    @inline(__always) private static func sweepOffset(
        frac: Double,
        cycleIndex: Int64,
        mode: RadioInterfererSweepMode,
        seed: UInt64
    ) -> Double {
        switch mode {
        case .up:
            return frac - 0.5
        case .down:
            return 0.5 - frac
        case .triangle:
            return (frac < 0.5 ? (frac * 2.0) : (2.0 - frac * 2.0)) - 0.5
        case .random:
            let a = hashUnit(seed ^ UInt64(bitPattern: cycleIndex &* 0x9E37_79B9)) - 0.5
            let b = hashUnit(seed ^ UInt64(bitPattern: (cycleIndex + 1) &* 0x9E37_79B9)) - 0.5
            return a + (b - a) * frac
        }
    }

    /// Runs a 2-pole complex low-pass filter on AWGN to synthesize band-limited complex noise.
    private mutating func fillBandNoise(
        i: inout [Float],
        q: inout [Float],
        count: Int,
        bandwidthHz: Double,
        seedXOR: UInt64,
        gainBoost: Double = 1.0
    ) {
        let rate = RadioSceneSettings.sampleRate
        let (ni, nq) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: seed ^ seedXOR)
        if bandwidthHz >= rate * 0.92 {
            var g = Float(gainBoost)
            if abs(g - 1.0) < 1e-4 {
                i = ni; q = nq
            } else {
                vDSP_vsmul(ni, 1, &g, &i, 1, vDSP_Length(count))
                vDSP_vsmul(nq, 1, &g, &q, 1, vDSP_Length(count))
            }
            return
        }
        let fc = max(120.0, min(rate * 0.46, bandwidthHz * 0.5))
        let alpha = Float(min(0.96, 1.0 - exp(-2.0 * Double.pi * fc / rate)))
        let normGain = Float(min(18.0, sqrt(rate / max(300.0, bandwidthHz * 0.785)) * gainBoost))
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
    }

    /// Synthesizes a complex oscillator whose instantaneous frequency and amplitude
    /// are evaluated once per 32-sample sub-block (~41.7 us) for real-time speed.
    private mutating func fillSubBlockCarrier(
        i: inout [Float],
        q: inout [Float],
        count: Int,
        eval: (Double) -> (freqHz: Double, amp: Float)
    ) {
        let rate = RadioSceneSettings.sampleRate
        let invRate = 1.0 / rate
        let twoPiOverRate = 2.0 * Double.pi * invRate
        var x = cos(phase)
        var y = sin(phase)
        var ph = phase
        let block = 32
        i.withUnsafeMutableBufferPointer { ip in
            q.withUnsafeMutableBufferPointer { qp in
                let ri = ip.baseAddress!, rq = qp.baseAddress!
                var n = 0
                while n < count {
                    let end = min(count, n + block)
                    let t = Double(rfCursor + Int64(n)) * invRate
                    let (freq, amp) = eval(t)
                    let dph = twoPiOverRate * freq
                    let c = cos(dph), s = sin(dph)
                    if amp == 0 {
                        for k in n..<end {
                            ri[k] = 0
                            rq[k] = 0
                        }
                        ph += dph * Double(end - n)
                        x = cos(ph); y = sin(ph)
                    } else {
                        for k in n..<end {
                            ri[k] = Float(x) * amp
                            rq[k] = Float(y) * amp
                            let nx = x * c - y * s
                            y = x * s + y * c
                            x = nx
                        }
                        ph += dph * Double(end - n)
                        let norm = hypot(x, y)
                        if norm > 1e-9 { x /= norm; y /= norm }
                    }
                    n = end
                }
            }
        }
        phase = atan2(y, x)
    }

    /// Applies one unconditionally stable 1-pole complex notch filter at `offsetHz`.
    private static func applyComplexNotch(
        i: inout [Float],
        q: inout [Float],
        count: Int,
        offsetHz: Double,
        notchWidthHz: Double,
        stateI: inout Float,
        stateQ: inout Float
    ) {
        let rate = RadioSceneSettings.sampleRate
        let r = Float(exp(-Double.pi * max(400.0, notchWidthHz) / rate))
        let oneMinusR = 1.0 - r
        let w = 2.0 * Double.pi * offsetHz / rate
        let rc = r * Float(cos(w))
        let rs = r * Float(sin(w))
        var sI = stateI, sQ = stateQ
        i.withUnsafeMutableBufferPointer { ip in
            q.withUnsafeMutableBufferPointer { qp in
                let ri = ip.baseAddress!, rq = qp.baseAddress!
                for n in 0..<count {
                    let xI = ri[n], xQ = rq[n]
                    let nI = oneMinusR * xI + rc * sI - rs * sQ
                    let nQ = oneMinusR * xQ + rs * sI + rc * sQ
                    sI = nI; sQ = nQ
                    ri[n] = xI - sI
                    rq[n] = xQ - sQ
                }
            }
        }
        stateI = sI; stateQ = sQ
    }

    mutating func process(_ jam: RadioSceneInterferer, count: Int, neededByAnyWindow: Bool) -> SceneTXBaseband {
        let rate = RadioSceneSettings.sampleRate
        let invRate = 1.0 / rate
        let target = jam.enabled ? pow(10, Double(jam.powerDBm) / 20) : 0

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

        let bw = max(200.0, min(rate * 0.96, jam.bandwidthHz))
        let halfBW = bw * 0.5
        let rateHz = max(0.05, jam.rateHz)
        let duty = min(1.0, max(0.02, jam.dutyCycle))
        let jitter = min(1.0, max(0.0, jam.jitter))
        let fmDev = max(0.0, jam.fmDeviationHz)
        let driftHz = max(0.0, jam.driftHz)
        let amDepth = min(1.0, max(0.0, jam.amDepth))
        let modRate = max(0.2, jam.modRateHz)
        var consumedAM = false
        var consumedDrift = false

        switch jam.kind {
        case .cwTone:
            if fmDev < 0.5 {
                for n in 0..<count { i[n] = 1.0 }
            } else {
                let sMode = jam.sweepMode
                let sSeed = seed ^ 0x4357_464D
                fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                    let cyc = t * rateHz
                    let idx = Int64(floor(cyc))
                    let frac = cyc - floor(cyc)
                    let mod: Double
                    switch sMode {
                    case .triangle:
                        mod = sin(2.0 * Double.pi * cyc)
                    case .up:
                        mod = frac * 2.0 - 1.0
                    case .down:
                        mod = 1.0 - frac * 2.0
                    case .random:
                        let h = Self.hashUnit(sSeed ^ UInt64(bitPattern: idx)) * 2.0 - 1.0
                        mod = h
                    }
                    let jNoise = jitter > 0.001
                        ? (Self.hashUnit(sSeed ^ UInt64(bitPattern: Int64(t * 2_000))) - 0.5) * 2.0 * jitter * 0.35
                        : 0.0
                    return (fmDev * (mod + jNoise), 1.0)
                }
            }

        case .bandNoise:
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0)

        case .sweepChirp:
            let sMode = jam.sweepMode
            let sSeed = seed ^ 0x5357_4550
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let cyc = t * rateHz
                let idx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                var f = Self.sweepOffset(frac: frac, cycleIndex: idx, mode: sMode, seed: sSeed) * bw
                if fmDev > 1.0 {
                    f += fmDev * sin(2.0 * Double.pi * max(4.0, modRate) * t)
                }
                if jitter > 0.001 {
                    let j = (Self.hashUnit(sSeed ^ UInt64(bitPattern: idx &* 17)) - 0.5) * bw * 0.12 * jitter
                    f += j
                }
                return (f, 1.0)
            }

        case .freqHopper:
            let channels = max(2, min(32, jam.lineCount))
            let stepHz = bw / Double(max(1, channels - 1))
            let sMode = jam.sweepMode
            let sSeed = seed ^ 0x4648_5353
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let hopPos = t * rateHz
                let hopIdx = Int64(floor(hopPos))
                let hopFrac = hopPos - floor(hopPos)
                let chan: Int
                switch sMode {
                case .up:
                    chan = Int(((hopIdx % Int64(channels)) + Int64(channels)) % Int64(channels))
                case .down:
                    let up = Int(((hopIdx % Int64(channels)) + Int64(channels)) % Int64(channels))
                    chan = (channels - 1) - up
                case .triangle:
                    let span = max(1, 2 * (channels - 1))
                    let p = Int(((hopIdx % Int64(span)) + Int64(span)) % Int64(span))
                    chan = p < channels ? p : (span - p)
                case .random:
                    chan = Int(Self.hash(sSeed ^ UInt64(bitPattern: hopIdx)) % UInt64(channels))
                }
                var f = -halfBW + Double(chan) * stepHz
                if jitter > 0.001 {
                    f += (Self.hashUnit(sSeed ^ UInt64(bitPattern: hopIdx &* 31)) - 0.5) * stepHz * 0.65 * jitter
                }
                if fmDev > 1.0 {
                    f += fmDev * 0.5 * sin(2.0 * Double.pi * (120.0 + Double(chan) * 19.0) * t)
                }
                let amp: Float
                if hopFrac > duty {
                    amp = 0
                } else {
                    let edge = min(0.08, duty * 0.15)
                    if hopFrac < edge { amp = Float(hopFrac / max(1e-4, edge)) }
                    else if hopFrac > duty - edge { amp = Float((duty - hopFrac) / max(1e-4, edge)) }
                    else { amp = 1.0 }
                }
                return (f, amp)
            }

        case .multiToneJam:
            let lines = max(2, min(16, jam.lineCount))
            let scale = Float(1.0 / sqrt(Double(lines)))
            let t0 = Double(rfCursor) * invRate
            let wobble = sin(2.0 * Double.pi * rateHz * t0)
            for k in 0..<lines {
                // Slightly inharmonic spacing mimics real broadcast multi-tone jammers.
                let norm = Double(k) / Double(max(1, lines - 1)) - 0.5
                let skew = (Self.hashUnit(seed ^ UInt64(k &* 7919 + 13)) - 0.5) * (0.45 * jitter + 0.15) / Double(lines)
                var freq = (norm + skew) * bw
                if fmDev > 1.0 {
                    let dir: Double = (k % 2 == 0) ? 1.0 : -1.0
                    freq += dir * fmDev * 0.45 * wobble
                }
                let toneDuty = 0.5 + 0.5 * sin(2.0 * Double.pi * rateHz * t0 + Double(k) * 1.6180339)
                let toneScale = scale * Float(0.55 + 0.45 * toneDuty)
                let step = 2.0 * Double.pi * freq * invRate
                let p0 = 2.0 * Double.pi * (freq * t0 + Double(k) * 0.273).truncatingRemainder(dividingBy: 1.0)
                var x = cos(p0), y = sin(p0)
                let c = cos(step), s = sin(step)
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        let ri = ip.baseAddress!, rq = qp.baseAddress!
                        for n in 0..<count {
                            ri[n] += Float(x) * toneScale
                            rq[n] += Float(y) * toneScale
                            let nx = x * c - y * s
                            y = x * s + y * c
                            x = nx
                            if n & 1023 == 0 {
                                let normV = hypot(x, y)
                                x /= normV; y /= normV
                            }
                        }
                    }
                }
            }

        case .bubbleJammer:
            // Classic shortwave "Bubble Jammer": rapid warbling frequency clusters + smooth bubble bursts.
            let bSeed = seed ^ 0x4255_4242
            let glideDev = max(bw * 0.22, fmDev)
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let stepPos = t * rateHz
                let stepIdx = Int64(floor(stepPos))
                let frac = stepPos - floor(stepPos)
                let u0 = Self.hashUnit(bSeed ^ UInt64(bitPattern: stepIdx &* 97)) - 0.5
                let u1 = Self.hashUnit(bSeed ^ UInt64(bitPattern: (stepIdx + 1) &* 97)) - 0.5
                // Smooth cubic glide between bubble notes + melodic warble.
                let smooth = frac * frac * (3.0 - 2.0 * frac)
                let baseFreq = (u0 + (u1 - u0) * smooth * (0.4 + 0.6 * jitter)) * bw
                let warble = glideDev * 0.4 * sin(2.0 * Double.pi * (rateHz * 2.15) * t + u0 * 6.0)
                // Raised-cosine bubble envelope creates the unmistakable gurgling audio signature.
                let env: Float
                if frac <= duty {
                    let p = frac / max(0.05, duty)
                    env = Float(0.32 + 0.68 * sin(Double.pi * p))
                } else {
                    env = 0.14
                }
                return (baseFreq + warble, env)
            }

        case .combNoise:
            // EW Comb Noise: K discrete, independent narrowband noise teeth spaced across bandwidth.
            let teeth = max(2, min(12, jam.lineCount))
            let toothBW = max(600.0, bw / (Double(teeth) * 2.4))
            var baseI = [Float](repeating: 0, count: count)
            var baseQ = [Float](repeating: 0, count: count)
            fillBandNoise(i: &baseI, q: &baseQ, count: count, bandwidthHz: toothBW, seedXOR: 0x434E_4F49)
            let spacing = max(toothBW * 1.4, bw / Double(max(1, teeth - 1)))
            let startOffset = -Double(teeth - 1) * 0.5 * spacing
            let scale = Float(1.0 / sqrt(Double(teeth)))
            let t0 = Double(rfCursor) * invRate
            for k in 0..<teeth {
                let freq = startOffset + Double(k) * spacing
                let step = 2.0 * Double.pi * freq * invRate
                let p0 = 2.0 * Double.pi * (freq * t0).truncatingRemainder(dividingBy: 1.0)
                var x = cos(p0), y = sin(p0)
                let c = cos(step), s = sin(step)
                let delay = (k * 41) % max(1, count)
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        baseI.withUnsafeBufferPointer { bip in
                            baseQ.withUnsafeBufferPointer { bqp in
                                let ri = ip.baseAddress!, rq = qp.baseAddress!
                                let rbi = bip.baseAddress!, rbq = bqp.baseAddress!
                                for n in 0..<count {
                                    let idx = (n + delay) % count
                                    let bi = rbi[idx] * scale
                                    let bq = rbq[idx] * scale
                                    let fx = Float(x), fy = Float(y)
                                    ri[n] += bi * fx - bq * fy
                                    rq[n] += bi * fy + bq * fx
                                    let nx = x * c - y * s
                                    y = x * s + y * c
                                    x = nx
                                    if n & 1023 == 0 {
                                        let normV = hypot(x, y)
                                        x /= normV; y /= normV
                                    }
                                }
                            }
                        }
                    }
                }
            }

        case .pulseRadar:
            let periodSamples = max(64.0, rate / rateHz)
            let dutySamples = max(16.0, periodSamples * duty)
            let edge = max(4.0, min(32.0, dutySamples * 0.12))
            if fmDev > 100.0 {
                // Chirped pulse radar: coherent intra-pulse LFM sweep + subtle noise skirt.
                let chirpBW = min(bw, max(fmDev * 2.0, bw * 0.7))
                let pSeed = seed ^ 0x5055_4C53
                fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                    let samplePos = t * rate
                    let pulseIdx = Int64(floor(samplePos / periodSamples))
                    let jitterOff = (Self.hashUnit(pSeed ^ UInt64(bitPattern: pulseIdx)) - 0.5) * periodSamples * 0.25 * jitter
                    let local = (samplePos - Double(pulseIdx) * periodSamples - jitterOff)
                    guard local >= 0 && local < dutySamples else { return (0, 0) }
                    let frac = local / max(1.0, dutySamples)
                    let f = (frac - 0.5) * chirpBW
                    let env: Float
                    if local < edge { env = Float(local / edge) }
                    else if local > dutySamples - edge { env = Float((dutySamples - local) / edge) }
                    else { env = 1.25 }
                    return (f, env)
                }
            } else {
                fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x5055_4C53, gainBoost: 1.35)
                let pSeed = seed ^ 0x5055_4C53
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        let ri = ip.baseAddress!, rq = qp.baseAddress!
                        for n in 0..<count {
                            let samplePos = Double(rfCursor + Int64(n))
                            let pulseIdx = Int64(floor(samplePos / periodSamples))
                            let jitterOff = jitter > 0.001
                                ? (Self.hashUnit(pSeed ^ UInt64(bitPattern: pulseIdx)) - 0.5) * periodSamples * 0.22 * jitter
                                : 0.0
                            let pos = samplePos - Double(pulseIdx) * periodSamples - jitterOff
                            let env: Float
                            if pos >= 0 && pos < dutySamples {
                                if pos < edge { env = Float(pos / edge) }
                                else if pos > dutySamples - edge { env = Float((dutySamples - pos) / edge) }
                                else { env = 1.0 }
                            } else {
                                env = 0
                            }
                            ri[n] *= env
                            rq[n] *= env
                        }
                    }
                }
            }

        case .othrWoodpecker:
            // Over-The-Horizon Radar (Duga / 29B6 Container): rhythmic FMCW bursts + BPSK phase code.
            let oSeed = seed ^ 0x4F54_4852
            let sMode = jam.sweepMode
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let cyc = t * rateHz
                let pulseIdx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                let activeFrac = max(0.05, duty)
                guard frac < activeFrac else { return (0, 0) }
                let u = frac / activeFrac
                var f = Self.sweepOffset(frac: u, cycleIndex: pulseIdx, mode: sMode, seed: oSeed) * bw
                if fmDev > 10.0 {
                    // Pseudo-random phase/frequency modulation chips inside each OTHR pulse.
                    let chip = Int(u * 13.0)
                    let sign: Double = ((Self.hash(oSeed ^ UInt64(chip &* 37) ^ UInt64(bitPattern: pulseIdx)) & 1) == 0) ? 1.0 : -1.0
                    f += sign * fmDev * 0.35
                }
                let edge = min(0.08, activeFrac * 0.15)
                let env: Float
                if frac < edge { env = Float(frac / edge) }
                else if frac > activeFrac - edge { env = Float((activeFrac - frac) / edge) }
                else { env = 1.15 }
                return (f, env)
            }

        case .ionosonde:
            // High-speed continuous/gated diagonal chirp sounder with quiet retrace.
            let iSeed = seed ^ 0x494F_4E4F
            let sMode = jam.sweepMode
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let cyc = t * rateHz
                let sweepIdx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                guard frac < duty else { return (0, 0) }
                let u = frac / max(0.02, duty)
                var f = Self.sweepOffset(frac: u, cycleIndex: sweepIdx, mode: sMode, seed: iSeed) * bw
                if fmDev > 10.0 {
                    f += fmDev * 0.5 * sin(2.0 * Double.pi * 100.0 * t)
                }
                let edge = min(0.03, duty * 0.08)
                let env: Float
                if frac < edge { env = Float(frac / edge) }
                else if frac > duty - edge { env = Float((duty - frac) / edge) }
                else { env = 1.05 }
                return (f, env)
            }

        case .combSpurs:
            let lines = max(2, min(24, jam.lineCount))
            let spacing = max(200.0, bw / Double(max(1, lines - 1)))
            let scale = Float(1.0 / sqrt(Double(lines)))
            let startOffset = -Double(lines - 1) * 0.5 * spacing
            let t0 = Double(rfCursor) * invRate
            let driftNow = driftHz * (0.65 * sin(2.0 * Double.pi * 0.17 * t0) + 0.35 * sin(2.0 * Double.pi * 0.43 * t0))
            consumedDrift = true
            for k in 0..<lines {
                let jitterOff = jitter > 0.001
                    ? (Self.hashUnit(seed ^ UInt64(k &* 131)) - 0.5) * spacing * 0.12 * jitter
                    : 0.0
                let freq = startOffset + Double(k) * spacing + driftNow + jitterOff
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
                                let normV = hypot(x, y)
                                x /= normV; y /= normV
                            }
                        }
                    }
                }
            }

        case .smpsHum:
            // Switch-mode power supply: drifting harmonic picket fence + strong 100/120 Hz rectifier AM + soft floor.
            let lines = max(2, min(16, jam.lineCount))
            let spacing = max(500.0, bw / Double(max(1, lines - 1)))
            let scale = Float(0.88 / sqrt(Double(lines)))
            let startOffset = -Double(lines - 1) * 0.5 * spacing
            let t0 = Double(rfCursor) * invRate
            // Slow organic load/thermal wander (each harmonic drifts proportionally or collectively).
            let wander = driftHz * (0.62 * sin(2.0 * Double.pi * 0.21 * t0) + 0.38 * sin(2.0 * Double.pi * 0.53 * t0))
            let fmBuzz = fmDev * sin(2.0 * Double.pi * modRate * t0)
            consumedDrift = true
            consumedAM = true
            // Soft underlying switching noise bed.
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x534D_5053, gainBoost: 0.24)
            for k in 0..<lines {
                let harmonicScale = 1.0 + 0.08 * Double(k - lines / 2)
                let freq = startOffset + Double(k) * spacing + wander * harmonicScale + fmBuzz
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
                                let normV = hypot(x, y)
                                x /= normV; y /= normV
                            }
                        }
                    }
                }
            }
            // Diode-bridge rectifier AM sidebands (fundamental + 2nd harmonic harsh buzz).
            let humDepth = max(0.15, amDepth)
            let w1 = 2.0 * Double.pi * modRate * invRate
            let p10 = 2.0 * Double.pi * (modRate * t0).truncatingRemainder(dividingBy: 1.0)
            var h1x = cos(p10), h1y = sin(p10)
            let c1 = cos(w1), s1 = sin(w1)
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        // Full-wave rectified envelope shape via |cos| approximation (cos + 0.35*cos(2x)).
                        let cos2 = 2.0 * h1x * h1x - 1.0
                        let mod = 1.0 - humDepth * (0.42 * (1.0 - h1x) + 0.16 * (1.0 - cos2))
                        let g = Float(max(0.08, mod))
                        ri[n] *= g
                        rq[n] *= g
                        let nhx = h1x * c1 - h1y * s1
                        h1y = h1x * s1 + h1y * c1
                        h1x = nhx
                        if n & 1023 == 0 {
                            let normV = hypot(h1x, h1y)
                            h1x /= normV; h1y /= normV
                        }
                    }
                }
            }

        case .powerLineArc:
            // High-voltage insulator corona/arcing locked to 2x AC mains (100 Hz or 120 Hz burst clusters).
            consumedAM = true
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x504C_4152, gainBoost: 1.2)
            let burstHz = max(10.0, modRate * 2.0)
            let periodSamples = max(64.0, rate / burstHz)
            let windowSamples = max(16.0, periodSamples * duty)
            let decay = Float(exp(-1.0 / (rate * 0.00014)))
            let pArc = min(0.04, max(0.0005, (0.003 + 0.014 * (1.0 - 0.5 * jitter))))
            let threshold = UInt64(Double(UInt64.max) * pArc)
            let aSeed = seed ^ 0x504C_4152
            var env = impulseEnv
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let samplePos = Double(rfCursor + Int64(n))
                        let burstIdx = Int64(floor(samplePos / periodSamples))
                        let pos = samplePos - Double(burstIdx) * periodSamples
                        let inWindow = pos < windowSamples
                        if inWindow {
                            let h = Self.hash(aSeed ^ UInt64(bitPattern: rfCursor + Int64(n)))
                            if h < threshold {
                                // Gusty corona peak intensity modulated by burst jitter.
                                let gust = 0.55 + 0.45 * Self.hashUnit(aSeed ^ UInt64(bitPattern: burstIdx &* 53))
                                env = max(env, Float((1.4 + 1.1 * amDepth) * (1.0 - 0.4 * jitter + 0.4 * jitter * gust)))
                            }
                        }
                        let floorBed: Float = inWindow ? Float(0.22 * (1.0 - amDepth * 0.5)) : 0.03
                        let g = env + floorBed
                        ri[n] *= g
                        rq[n] *= g
                        env *= decay
                    }
                }
            }
            impulseEnv = env

        case .plcBroadband:
            // HomePlug / Powerline Communication: dense flat OFDM brick + sharp amateur-band spectral notches + MAC frame gaps.
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x504C_4300, gainBoost: 1.05)
            // Carve 1..4 crisp spectral notches across the PLC passband.
            let notchCount = max(1, min(4, jam.lineCount / 3))
            let notchWidth = max(1_800.0, bw * 0.065)
            if notchCount >= 1 {
                let f0 = notchCount == 1 ? 0.0 : -bw * 0.28
                Self.applyComplexNotch(i: &i, q: &q, count: count, offsetHz: f0, notchWidthHz: notchWidth, stateI: &notch0I, stateQ: &notch0Q)
            }
            if notchCount >= 2 {
                Self.applyComplexNotch(i: &i, q: &q, count: count, offsetHz: bw * 0.24, notchWidthHz: notchWidth, stateI: &notch1I, stateQ: &notch1Q)
            }
            if notchCount >= 3 {
                Self.applyComplexNotch(i: &i, q: &q, count: count, offsetHz: -bw * 0.03, notchWidthHz: notchWidth * 0.85, stateI: &notch2I, stateQ: &notch2Q)
            }
            if notchCount >= 4 {
                Self.applyComplexNotch(i: &i, q: &q, count: count, offsetHz: bw * 0.38, notchWidthHz: notchWidth * 0.8, stateI: &notch3I, stateQ: &notch3Q)
            }
            // MAC burst framing gaps (when dutyCycle < 0.99).
            if duty < 0.99 {
                let periodSamples = max(128.0, rate / rateHz)
                let activeSamples = max(32.0, periodSamples * duty)
                let edge = max(8.0, min(48.0, activeSamples * 0.08))
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        let ri = ip.baseAddress!, rq = qp.baseAddress!
                        for n in 0..<count {
                            let pos = Double(rfCursor + Int64(n)).truncatingRemainder(dividingBy: periodSamples)
                            let env: Float
                            if pos < activeSamples {
                                if pos < edge { env = Float(pos / edge) }
                                else if pos > activeSamples - edge { env = Float((activeSamples - pos) / edge) }
                                else { env = 1.0 }
                            } else {
                                env = 0.06
                            }
                            ri[n] *= env
                            rq[n] *= env
                        }
                    }
                }
            }

        case .ignitionSpark:
            // Engine spark-plug / brushed motor impulse train with RPM drift & firing jitter.
            consumedDrift = true
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x5350_4152, gainBoost: 1.55)
            let t0 = Double(rfCursor) * invRate
            let rpmMod = 1.0 + min(0.45, driftHz / 40_000.0) * sin(2.0 * Double.pi * max(0.2, modRate) * t0)
            let effRate = max(1.0, rateHz * rpmMod)
            let decaySec = 0.00012 + duty * 0.0012
            let decay = Float(exp(-1.0 / (rate * decaySec)))
            let stepPerSample = effRate * invRate
            let sSeed = seed ^ 0x5350_4152
            var sp = sparkPhase
            var env = impulseEnv
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let prev = floor(sp)
                        sp += stepPerSample
                        let next = floor(sp)
                        if next > prev {
                            let fireIdx = Int64(next)
                            let ampJ = 1.0 - 0.45 * jitter + 0.45 * jitter * Self.hashUnit(sSeed ^ UInt64(bitPattern: fireIdx &* 43))
                            env = max(env, Float(2.3 * ampJ))
                        }
                        let g = env + 0.05
                        ri[n] *= g
                        rq[n] *= g
                        env *= decay
                    }
                }
            }
            sparkPhase = sp.truncatingRemainder(dividingBy: 1_000_000.0)
            impulseEnv = env

        case .microwaveOven:
            // 2.45 GHz magnetron leakage: 50/60 Hz half-wave doubler pulsing + parabolic frequency pushing + hash skirt.
            consumedAM = true
            consumedDrift = true
            let mainsHz = max(10.0, modRate)
            let mSeed = seed ^ 0x4D57_4156
            let sMode = jam.sweepMode
            fillSubBlockCarrier(i: &i, q: &q, count: count) { t in
                let cyc = t * mainsHz
                let cycIdx = Int64(floor(cyc))
                let frac = cyc - floor(cyc)
                guard frac < duty else { return (0, 0) }
                let u = frac / max(0.05, duty)
                // Half-sine magnetron anode current drives parabolic frequency pushing.
                let arch = sin(Double.pi * u)
                let push: Double
                switch sMode {
                case .triangle: push = (arch - 0.5) * bw * 0.85
                case .up: push = (u - 0.5) * bw * 0.85
                case .down: push = (0.5 - u) * bw * 0.85
                case .random: push = (Self.hashUnit(mSeed ^ UInt64(bitPattern: Int64(t * 1500))) - 0.5) * bw * 0.85
                }
                let hashNoise = (Self.hashUnit(mSeed ^ UInt64(bitPattern: Int64(t * 6000) ^ cycIdx)) - 0.5)
                    * max(12_000.0, fmDev * 2.0) * (0.4 + 0.6 * jitter)
                let wander = driftHz * 0.5 * sin(2.0 * Double.pi * 0.31 * t)
                let env = Float(max(0.05, pow(arch, 0.55) * (0.5 + 0.5 * amDepth)))
                return (push + hashNoise + wander, env)
            }
            // Add subtle magnetron broadband hash floor during active half-cycle.
            var hashI = [Float](repeating: 0, count: count)
            var hashQ = [Float](repeating: 0, count: count)
            fillBandNoise(i: &hashI, q: &hashQ, count: count, bandwidthHz: bw, seedXOR: 0x4D57_4E53, gainBoost: 0.45)
            let periodSamples = max(64.0, rate / mainsHz)
            let activeSamples = periodSamples * duty
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    hashI.withUnsafeBufferPointer { hip in
                        hashQ.withUnsafeBufferPointer { hqp in
                            let ri = ip.baseAddress!, rq = qp.baseAddress!
                            let rhi = hip.baseAddress!, rhq = hqp.baseAddress!
                            for n in 0..<count {
                                let pos = Double(rfCursor + Int64(n)).truncatingRemainder(dividingBy: periodSamples)
                                if pos < activeSamples {
                                    let env = Float(sin(Double.pi * pos / max(1.0, activeSamples)))
                                    ri[n] += rhi[n] * env
                                    rq[n] += rhq[n] * env
                                }
                            }
                        }
                    }
                }
            }

        case .broadbandImpulse:
            fillBandNoise(i: &i, q: &q, count: count, bandwidthHz: bw, seedXOR: 0x4152_4321, gainBoost: 1.0)
            let pTrigger = min(0.025, max(1e-6, rateHz * 3.0 / rate))
            let threshold = UInt64(Double(UInt64.max) * pTrigger)
            let decaySec = 0.00008 + duty * 0.00085
            let decay = Float(exp(-1.0 / (rate * decaySec)))
            var env = impulseEnv
            let bSeed = seed ^ 0x4152_4321
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let h = Self.hash(bSeed ^ UInt64(bitPattern: rfCursor + Int64(n)))
                        if h < threshold {
                            let randAmp = 1.0 - 0.5 * jitter + 0.5 * jitter * Double(h & 0xFFFF) / 65535.0
                            env = max(env, Float(2.2 * randAmp))
                        }
                        ri[n] *= env
                        rq[n] *= env
                        env *= decay
                    }
                }
            }
            impulseEnv = env
        }

        // Shared Post-Shaping 1: Spectral Tilt (-18 ... +18 dB across passband).
        if abs(jam.spectralTiltDB) > 0.25 {
            let tiltSign: Double = jam.spectralTiltDB > 0 ? 1.0 : -1.0
            let fShift = tiltSign * min(rate * 0.26, max(400.0, bw * 0.35))
            let r = Float(exp(-Double.pi * abs(fShift) / rate))
            let oneMinusR = 1.0 - r
            let w = 2.0 * Double.pi * fShift / rate
            let rc = r * Float(cos(w))
            let rs = r * Float(sin(w))
            let ratio = Float(min(4.5, pow(10.0, Double(abs(jam.spectralTiltDB)) / 20.0)))
            let boost = ratio - 1.0
            let norm = 1.0 / sqrt(ratio)
            var tI = tiltI, tQ = tiltQ
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let xI = ri[n], xQ = rq[n]
                        let nI = oneMinusR * xI + rc * tI - rs * tQ
                        let nQ = oneMinusR * xQ + rs * tI + rc * tQ
                        tI = nI; tQ = nQ
                        ri[n] = (xI + boost * tI) * norm
                        rq[n] = (xQ + boost * tQ) * norm
                    }
                }
            }
            tiltI = tI; tiltQ = tQ
        }

        // Shared Post-Shaping 2: Slow organic carrier drift (when not consumed natively).
        if !consumedDrift && driftHz > 0.5 {
            let twoPiOverRate = 2.0 * Double.pi * invRate
            var dx = cos(driftPhase), dy = sin(driftPhase)
            let block = 32
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    var n = 0
                    while n < count {
                        let end = min(count, n + block)
                        let t = Double(rfCursor + Int64(n)) * invRate
                        let df = driftHz * (0.65 * sin(2.0 * Double.pi * 0.17 * t) + 0.35 * sin(2.0 * Double.pi * 0.43 * t))
                        let dph = twoPiOverRate * df
                        let c = cos(dph), s = sin(dph)
                        for k in n..<end {
                            let xI = ri[k], xQ = rq[k]
                            let fx = Float(dx), fy = Float(dy)
                            ri[k] = xI * fx - xQ * fy
                            rq[k] = xI * fy + xQ * fx
                            let ndx = dx * c - dy * s
                            dy = dx * s + dy * c
                            dx = ndx
                        }
                        let normV = hypot(dx, dy)
                        if normV > 1e-9 { dx /= normV; dy /= normV }
                        n = end
                    }
                }
            }
            driftPhase = atan2(dy, dx)
        }

        // Shared Post-Shaping 3: Global AM / Mains Hum / Antenna Scan Modulation (when not consumed natively).
        if !consumedAM && amDepth > 0.001 {
            let t0 = Double(rfCursor) * invRate
            let step = 2.0 * Double.pi * modRate * invRate
            let p0 = 2.0 * Double.pi * (modRate * t0).truncatingRemainder(dividingBy: 1.0)
            var ax = cos(p0), ay = sin(p0)
            let c = cos(step), s = sin(step)
            let halfDepth = amDepth * 0.5
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let g = Float(1.0 - halfDepth * (1.0 - ax))
                        ri[n] *= g
                        rq[n] *= g
                        let nax = ax * c - ay * s
                        ay = ax * s + ay * c
                        ax = nax
                        if n & 1023 == 0 {
                            let normV = hypot(ax, ay)
                            ax /= normV; ay /= normV
                        }
                    }
                }
            }
        }

        let smooth = 1 - exp(-1 / (rate * 0.003))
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

        let extNoiseDBm = RadioRFCalibration.externalNoisePowerDBm(
            ambientPSDDBmPerHz: Double(settings.ambientNoiseDBmPerHz),
            frequencyHz: probe.centerHz,
            bandwidthHz: RadioSceneSettings.sampleRate
        )
        let extScale = RadioRFCalibration.amplitudeForDBm(extNoiseDBm)
        let tempC: Double? = settings.propagation.weather.enabled ? Double(settings.propagation.weather.temperatureC) : nil
        let thermalNoiseDBm = RadioRFCalibration.thermalNoisePowerDBm(
            bandwidthHz: RadioSceneSettings.sampleRate,
            temperatureC: tempC,
            noiseFigureDB: Double(probe.noiseFigureDB)
        )
        let localNoiseAmp = RadioRFCalibration.amplitudeForDBm(thermalNoiseDBm)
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
                    let amp = RadioRFCalibration.amplitudeForDBm(-25.0) * event.intensity * fScale * gain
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
                let amp = RadioRFCalibration.amplitudeForDBm(-45.0) * Float(esCoupling) * gain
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

        let specOffset = Float(RadioRFCalibration.adcFullScaleDBm) - probe.gainDB
        let spec = measure
            ? analyzer.analyze(i: re, q: im, rate: RadioSceneSettings.sampleRate, centerHz: probe.centerHz, windows: 2, offsetDB: specOffset)
            : nil
        rfCursor += Int64(count)
        return spec
    }
}

/// Zero-IF baseband output of one transmitter on the 768 kHz RF grid.
/// Decoupling modulation from carrier frequency shifting allows the same
/// baseband signal to be projected into multiple independent RX windows.
struct SceneTXBaseband: Sendable {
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
    private var lastI: Float = 0
    private var lastQ: Float = 0
    private var justRebuilt = false

    init(_ tx: RadioSceneTX, rfStart: Int64) throws {
        configuration = tx
        rfCursor = rfStart
        modulator = try SceneModulator(tx, startTime: Double(rfStart) / RadioSceneSettings.sampleRate)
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
            let prevI = lastI, prevQ = lastQ
            self = try Self(tx, rfStart: rfCursor)
            amplitude = oldAmplitude
            lastI = prevI
            lastQ = prevQ
            justRebuilt = true
            // `modulator` & `resampler` start fresh at index 0 -> keep `modulatorRFCursor = 0`.
        }
        configuration = tx
        let count = pcm.count * 16
        let target = tx.enabled ? pow(10, Double(tx.powerDBm) / 20) : 0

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

        if skippedModulation && tx.parameters.usesNativeAmateur(tx.mode) && tx.mode.amateurSlotSeconds != nil {
            let oldAmplitude = amplitude
            self = try Self(tx, rfStart: rfCursor)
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
        if justRebuilt {
            justRebuilt = false
            let fade = min(count, 512)
            if fade > 0 {
                let pI = lastI, pQ = lastQ
                i.withUnsafeMutableBufferPointer { ip in
                    q.withUnsafeMutableBufferPointer { qp in
                        let ri = ip.baseAddress!, rq = qp.baseAddress!
                        let inv = 1.0 / Float(fade)
                        for n in 0..<fade {
                            let t = Float(n) * inv
                            let w = 0.5 - 0.5 * cos(Float.pi * t)
                            ri[n] = pI * (1 - w) + ri[n] * w
                            rq[n] = pQ * (1 - w) + rq[n] * w
                        }
                    }
                }
            }
        }
        if count > 0 {
            lastI = i[count - 1]
            lastQ = q[count - 1]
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
    private var smoothedGain: Float = -1
    private var lastDeltaHz = Double.nan
    private var lastPropPhase = Double.nan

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

        // True physical isotropic path gain (FSPL + diffraction + weather, no reference offset).
        let targetGain = Float(min(1.0, pow(10, report.pathGainDB / 20))) * mixerAntenna
        let startGain = smoothedGain < 0 ? targetGain : smoothedGain
        smoothedGain = targetGain

        let propCycles = (source.carrierHz * report.directDelaySeconds).truncatingRemainder(dividingBy: 1.0)
        let propPhase = -2 * Double.pi * propCycles

        // Frequency-shift source zero-IF baseband into target's local 768 kHz window:
        // deltaHz = source.carrierHz - target.tuningHz.
        let deltaHz = source.carrierHz - target.tuningHz
        let startDeltaHz = lastDeltaHz.isNaN ? deltaHz : lastDeltaHz
        lastDeltaHz = deltaHz

        let startPropPhase = lastPropPhase.isNaN ? propPhase : lastPropPhase
        lastPropPhase = propPhase
        var propDelta = propPhase - startPropPhase
        if propDelta > Double.pi { propDelta -= 2 * Double.pi }
        else if propDelta < -Double.pi { propDelta += 2 * Double.pi }

        let gainChanged = abs(targetGain - startGain) > 1e-6
        let freqChanged = abs(deltaHz - startDeltaHz) > 0.01
        let phaseChanged = abs(propDelta) > 1e-5

        if !gainChanged && !freqChanged && !phaseChanged {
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
                                let gx = Float(x) * targetGain, gy = Float(y) * targetGain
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
        } else {
            // Smooth parameter transition: linearly ramp path gain, frequency (continuous-phase chirp),
            // and wrapped propagation phase across the block to eliminate clicks and FM discriminator spikes.
            let invN = 1.0 / Double(max(1, count))
            let propStep = propDelta * invN
            var phase = shiftPhase + startPropPhase
            let gainStep = (targetGain - startGain) * Float(invN)
            var g = startGain
            let freqSpan = deltaHz - startDeltaHz
            let twoPiOverRate = 2 * Double.pi / rate
            a.withUnsafeBufferPointer { ap in
                b.withUnsafeBufferPointer { bp in
                    outputI.withUnsafeMutableBufferPointer { oip in
                        outputQ.withUnsafeMutableBufferPointer { oqp in
                            let ra = ap.baseAddress!, rb = bp.baseAddress!
                            let oi = oip.baseAddress!, oq = oqp.baseAddress!
                            for n in 0..<count {
                                let instHz = startDeltaHz + freqSpan * (Double(n) * invN)
                                let cx = Float(cos(phase)) * g
                                let cy = Float(sin(phase)) * g
                                oi[n] += ra[n] * cx - rb[n] * cy
                                oq[n] += ra[n] * cy + rb[n] * cx
                                phase += twoPiOverRate * instHz + propStep
                                g += gainStep
                            }
                        }
                    }
                }
            }
            let endShift = phase - propPhase
            shiftPhase = atan2(sin(endShift), cos(endShift))
        }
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

    func analyze(centerHz: Double, analyzer: TVSpectrumAnalyzer, offsetDB: Float = 0) -> TVSpectrum? {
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
        return analyzer.analyze(i: orderedI, q: orderedQ, rate: outputRate, centerHz: centerHz, windows: 1, offsetDB: offsetDB)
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
    private var smoothedGain: Float = -1
    private var smoothedEnable: Float = -1
    private var lastOutL: Float = 0
    private var lastOutR: Float = 0
    private var justRebuilt = false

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
            let prevGain = smoothedGain
            let prevEnable = smoothedEnable
            let prevL = lastOutL, prevR = lastOutR
            var next = try Self(rx, seed: oldSeed, rfStart: rfCursor)
            next.paths = paths
            next.smoothedGain = prevGain
            next.smoothedEnable = prevEnable
            next.lastOutL = prevL
            next.lastOutR = prevR
            next.justRebuilt = true
            self = next
            // Fresh `demodulator` & `resampler` start at cursor 0, so both
            // `resamplerRFCursor` and `nativeCursor` must remain 0 to avoid
            // `FMError.discontinuity` and sample-rate timeline mismatch.
        }
        configuration = rx
        let count = i.count
        var re = i, im = q

        // Shared external AWGN (dBm/Hz at 100 MHz scaled by continuous ITU-R P.372 slope,
        // integrated over the 768 kHz observation bandwidth).
        let extNoiseDBm = RadioRFCalibration.externalNoisePowerDBm(
            ambientPSDDBmPerHz: Double(settings.ambientNoiseDBmPerHz),
            frequencyHz: rx.tuningHz,
            bandwidthHz: RadioSceneSettings.sampleRate
        )
        let extScale = RadioRFCalibration.amplitudeForDBm(extNoiseDBm)
        // Receiver-local thermal noise floor: k*T*B + rx.noiseFigureDB (independent per RX).
        let tempC: Double? = settings.propagation.weather.enabled ? Double(settings.propagation.weather.temperatureC) : nil
        let thermalNoiseDBm = RadioRFCalibration.thermalNoisePowerDBm(
            bandwidthHz: RadioSceneSettings.sampleRate,
            temperatureC: tempC,
            noiseFigureDB: Double(rx.noiseFigureDB)
        )
        let localNoiseAmp = RadioRFCalibration.amplitudeForDBm(thermalNoiseDBm)
        let (locI, locQ) = RadioEnvironmentNoise.generate(count: count, startSample: rfCursor, seed: internalSeed)

        let targetGain = pow(Float(10), rx.gainDB / 20)
        let startGain = smoothedGain < 0 ? targetGain : smoothedGain
        let gain = targetGain
        let smoothAlpha = Float(1.0 - exp(-1.0 / (RadioSceneSettings.sampleRate * 0.003)))
        var curGain = startGain
        let rampGain = abs(targetGain - startGain) > 1e-5
        re.withUnsafeMutableBufferPointer { rip in
            im.withUnsafeMutableBufferPointer { rqp in
                envNoiseI.withUnsafeBufferPointer { eni in
                    envNoiseQ.withUnsafeBufferPointer { enq in
                        locI.withUnsafeBufferPointer { li in
                            locQ.withUnsafeBufferPointer { lq in
                                let ri = rip.baseAddress!, rq = rqp.baseAddress!
                                let ei = eni.baseAddress!, eq = enq.baseAddress!
                                let ii = li.baseAddress!, iq = lq.baseAddress!
                                if rampGain {
                                    for n in 0..<count {
                                        curGain += smoothAlpha * (targetGain - curGain)
                                        ri[n] = (ri[n] + ei[n] * extScale + ii[n] * localNoiseAmp) * curGain
                                        rq[n] = (rq[n] + eq[n] * extScale + iq[n] * localNoiseAmp) * curGain
                                    }
                                } else {
                                    for n in 0..<count {
                                        ri[n] = (ri[n] + ei[n] * extScale + ii[n] * localNoiseAmp) * targetGain
                                        rq[n] = (rq[n] + eq[n] * extScale + iq[n] * localNoiseAmp) * targetGain
                                    }
                                    curGain = targetGain
                                }
                            }
                        }
                    }
                }
            }
        }
        smoothedGain = curGain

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
                    let amp = RadioRFCalibration.amplitudeForDBm(-25.0) * event.intensity * fScale * gain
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
                let amp = RadioRFCalibration.amplitudeForDBm(-45.0) * Float(esCoupling) * gain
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
        let gain = pow(Float(10), (rx.gainDB - RadioRFCalibration.defaultRXGainDB) / 20)
        if abs(gain - 1) > 1e-6 {
            var g = gain
            vDSP_vsmul(re, 1, &g, &re, 1, vDSP_Length(count))
            vDSP_vsmul(im, 1, &g, &im, 1, vDSP_Length(count))
        }
        var envOverride: TVSpectrum?
        if measure,
           let ni = chunk.nativeI, let nq = chunk.nativeQ,
           let nativeRate = chunk.nativeSampleRateHz,
           ni.count >= 2048, nq.count >= 2048, nativeRate >= 4_000, nativeRate < RadioSceneSettings.sampleRate {
            envOverride = analyzer.analyze(i: ni, q: nq, rate: nativeRate, centerHz: chunk.centerHz, windows: 1, offsetDB: -40)
        }
        return try finalizeReception(
            re: &re, im: &im,
            rx: rx, count: count, measure: measure, analyzer: analyzer,
            environmentOverride: envOverride,
            spectrumOffsetDB: -40
        )
    }

    private mutating func finalizeReception(
        re: inout [Float], im: inout [Float],
        rx: RadioSceneRX, count: Int,
        measure: Bool, analyzer: TVSpectrumAnalyzer,
        environmentOverride: TVSpectrum? = nil,
        spectrumOffsetDB: Float? = nil
    ) throws -> RadioSceneReception {
        var overloaded = false
        if rx.overloadEnabled {
            overloaded = amplifier.apply(i: &re, q: &im, saturationPower: 1, hardness: 0.5, amPMDegrees: 10)
        }

        // Convert ADC dBFS to calibrated antenna-port dBm (unless overridden for external WebSDR).
        let specOffset = spectrumOffsetDB ?? (Float(RadioRFCalibration.adcFullScaleDBm) - rx.gainDB)

        // Wideband tap at this receiver's front end, centered at rx.tuningHz (±384 kHz,
        // or the exact native IQ bandwidth for external WebSDR streams).
        let environment: TVSpectrum?
        if let environmentOverride {
            environment = environmentOverride
        } else {
            environment = measure
                ? analyzer.analyze(i: re, q: im, rate: RadioSceneSettings.sampleRate, centerHz: rx.tuningHz, windows: 2, offsetDB: specOffset)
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
            ? analyzer.analyze(i: narrow.0, q: narrow.1, rate: rate, centerHz: rx.tuningHz, windows: 2, offsetDB: specOffset)
            : nil
        let zoomSpectrum = measure
            ? zoomTap?.analyze(centerHz: rx.tuningHz, analyzer: analyzer, offsetDB: specOffset)
            : nil
        let iq = FMIQ(sampleRate: rate, firstSampleIndex: nativeCursor, i: narrow.0, q: narrow.1)
        let (pcmLeft, pcmRight) = try demodulator.process(iq, rssiOffsetDB: specOffset)
        var samples = pcmLeft
        var rightSamples = pcmRight

        // Click-free cosine crossfade when demodulator/resampler was rebuilt after mode or parameter change.
        if justRebuilt {
            justRebuilt = false
            let fade = min(samples.count, 64)
            if fade > 0 {
                let pL = lastOutL, pR = lastOutR
                let inv = 1.0 / Float(fade)
                for n in 0..<fade {
                    let w = 0.5 - 0.5 * cos(Float.pi * Float(n) * inv)
                    samples[n] = pL * (1 - w) + samples[n] * w
                }
                if var right = rightSamples {
                    let rFade = min(right.count, fade)
                    for n in 0..<rFade {
                        let w = 0.5 - 0.5 * cos(Float.pi * Float(n) * inv)
                        right[n] = pR * (1 - w) + right[n] * w
                    }
                    rightSamples = right
                }
            }
        }

        // Smooth RX power enable/disable ramp (3 ms @ 48 kHz) to avoid hard mute clicks.
        let targetEnable: Float = rx.enabled ? 1.0 : 0.0
        var curEnable = smoothedEnable < 0 ? targetEnable : smoothedEnable
        if abs(targetEnable - curEnable) > 1e-5 {
            let enAlpha = Float(1.0 - exp(-1.0 / (48_000.0 * 0.003)))
            if var right = rightSamples {
                let nCount = min(samples.count, right.count)
                for n in 0..<nCount {
                    curEnable += enAlpha * (targetEnable - curEnable)
                    samples[n] *= curEnable
                    right[n] *= curEnable
                }
                rightSamples = right
            } else {
                for n in 0..<samples.count {
                    curEnable += enAlpha * (targetEnable - curEnable)
                    samples[n] *= curEnable
                }
            }
            smoothedEnable = curEnable
        } else {
            smoothedEnable = targetEnable
            if !rx.enabled {
                samples = [Float](repeating: 0, count: pcmLeft.count)
                rightSamples = pcmRight.map { [Float](repeating: 0, count: $0.count) }
            }
        }

        if let last = samples.last {
            lastOutL = last
            lastOutR = rightSamples?.last ?? last
        }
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
    private var tvSoundPhases: [UUID: Double] = [:]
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

        let probeEnabled = settings.panoramaProbe.enabled
        let probeCenter = settings.panoramaProbe.centerHz
        let silence = [Float](repeating: 0, count: count)
        let rfCount = count * 16
        let rfStart = audioCursor * 16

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
            let state = try transmitters[tx.id] ?? SceneTXState(tx, rfStart: rfStart)
            let visible = settings.receivers.contains { rx in Self.isVisible(tx: tx, to: rx) }
                || (probeEnabled && Self.isVisible(carrierHz: tx.carrierHz, bandwidthHz: tx.parameters.bandwidth(tx.mode), toCenterHz: probeCenter))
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

        // 1c. Inject narrowband RF footprints (Vision sync-carrier + FM Sound carrier) for
        // any enabled terrestrial TV transmitters overlapping an RX or probe 768 kHz window.
        if !settings.tvTransmitters.isEmpty {
            let rate = RadioSceneSettings.sampleRate
            let invRate = 1.0 / rate
            let twoPi = 2.0 * Double.pi
            for tv in settings.tvTransmitters where tv.enabled {
                let amp = Float(pow(10.0, Double(tv.powerDBm) / 20.0))
                let visionVisible = settings.receivers.contains {
                    Self.isVisible(carrierHz: tv.carrierHz, bandwidthHz: 600_000, toCenterHz: $0.tuningHz)
                } || (probeEnabled && Self.isVisible(carrierHz: tv.carrierHz, bandwidthHz: 600_000, toCenterHz: probeCenter))
                if visionVisible {
                    var vi = [Float](repeating: 0, count: rfCount)
                    let vq = [Float](repeating: 0, count: rfCount)
                    let lineHz = 1.0 / tv.system.video.lineDuration
                    let fieldHz = tv.system.video.frameRate * 2.0
                    let t0 = Double(rfStart) * invRate
                    let wLine = twoPi * lineHz * invRate
                    let wField = twoPi * fieldHz * invRate
                    var lx = cos(twoPi * (lineHz * t0).truncatingRemainder(dividingBy: 1.0))
                    var ly = sin(twoPi * (lineHz * t0).truncatingRemainder(dividingBy: 1.0))
                    let cl = cos(wLine), sl = sin(wLine)
                    var fx = cos(twoPi * (fieldHz * t0).truncatingRemainder(dividingBy: 1.0))
                    var fy = sin(twoPi * (fieldHz * t0).truncatingRemainder(dividingBy: 1.0))
                    let cf = cos(wField), sf = sin(wField)
                    vi.withUnsafeMutableBufferPointer { ip in
                        let ri = ip.baseAddress!
                        for n in 0..<rfCount {
                            // Negative-modulated TV vision carrier: strong sync tips at line & field rates.
                            let hSync: Double = lx > 0.86 ? 0.35 : 0.0
                            let vSync: Double = fx > 0.94 ? 0.25 : 0.0
                            let luma = 0.58 + 0.14 * lx + hSync + vSync
                            ri[n] = Float(min(1.0, luma)) * amp
                            let nlx = lx * cl - ly * sl; ly = lx * sl + ly * cl; lx = nlx
                            let nfx = fx * cf - fy * sf; fy = fx * sf + fy * cf; fx = nfx
                            if n & 1023 == 0 {
                                let nl = hypot(lx, ly); lx /= nl; ly /= nl
                                let nf = hypot(fx, fy); fx /= nf; fy /= nf
                            }
                        }
                    }
                    rfSources.append((SceneRFSource(tvVision: tv), SceneTXBaseband(i: vi, q: vq, active: true)))
                }

                let soundVisible = settings.receivers.contains {
                    Self.isVisible(carrierHz: tv.soundCarrierHz, bandwidthHz: 180_000, toCenterHz: $0.tuningHz)
                } || (probeEnabled && Self.isVisible(carrierHz: tv.soundCarrierHz, bandwidthHz: 180_000, toCenterHz: probeCenter))
                if soundVisible {
                    // Broadcast FM sound carrier at -10 dB relative to vision carrier peak.
                    let soundAmp = amp * 0.316
                    var si = [Float](repeating: 0, count: rfCount)
                    var sq = [Float](repeating: 0, count: rfCount)
                    let devHz = tv.system.soundDeviationHz
                    if let pcm = inputs[tv.id], pcm.count == count {
                        // Real video audio track (48 kHz -> 768 kHz linear interp -> continuous FM phase integration).
                        let dphScale = twoPi * devHz * invRate
                        var ph = tvSoundPhases[tv.id] ?? 0.0
                        si.withUnsafeMutableBufferPointer { ip in
                            sq.withUnsafeMutableBufferPointer { qp in
                                pcm.withUnsafeBufferPointer { pp in
                                    let ri = ip.baseAddress!, rq = qp.baseAddress!, rp = pp.baseAddress!
                                    let last = count - 1
                                    for aIdx in 0..<count {
                                        let s0 = Double(rp[aIdx])
                                        let s1 = Double(rp[aIdx < last ? aIdx + 1 : last])
                                        let ds = (s1 - s0) * (1.0 / 16.0)
                                        let base = aIdx * 16
                                        var sVal = s0
                                        for k in 0..<16 {
                                            let clamped = max(-1.2, min(1.2, sVal))
                                            ph += dphScale * clamped
                                            ri[base + k] = Float(cos(ph)) * soundAmp
                                            rq[base + k] = Float(sin(ph)) * soundAmp
                                            sVal += ds
                                        }
                                    }
                                }
                            }
                        }
                        tvSoundPhases[tv.id] = atan2(sin(ph), cos(ph))
                    } else {
                        let toneHz = max(100.0, tv.toneHz)
                        let beta = devHz / toneHz
                        let wTone = twoPi * toneHz * invRate
                        let t0 = Double(rfStart) * invRate
                        let p0 = twoPi * (toneHz * t0).truncatingRemainder(dividingBy: 1.0)
                        var tx = cos(p0), ty = sin(p0)
                        let ct = cos(wTone), st = sin(wTone)
                        si.withUnsafeMutableBufferPointer { ip in
                            sq.withUnsafeMutableBufferPointer { qp in
                                let ri = ip.baseAddress!, rq = qp.baseAddress!
                                for n in 0..<rfCount {
                                    // Instantaneous FM phase = beta * sin(2*pi*toneHz*t) = beta * ty
                                    let ph = beta * ty
                                    ri[n] = Float(cos(ph)) * soundAmp
                                    rq[n] = Float(sin(ph)) * soundAmp
                                    let ntx = tx * ct - ty * st
                                    ty = tx * st + ty * ct
                                    tx = ntx
                                    if n & 1023 == 0 {
                                        let norm = hypot(tx, ty); tx /= norm; ty /= norm
                                    }
                                }
                            }
                        }
                    }
                    rfSources.append((SceneRFSource(tvSound: tv), SceneTXBaseband(i: si, q: sq, active: true)))
                }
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
