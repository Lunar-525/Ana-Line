import Foundation
import Accelerate
import Dispatch

/// Source programme fed into a broadcast terrestrial television transmitter in a Radio Scene.
public enum RadioSceneTVSourceKind: String, CaseIterable, Codable, Sendable {
    case colorBars = "Color Bars"
    case image = "Image"
    case video = "Video"
}

/// Standard broadcast VHF/UHF analog television channel presets.
public struct RadioSceneTVChannelPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let system: TerrestrialSystem
    public let visionHz: Double

    public var soundHz: Double { visionHz + system.soundCarrierHz }

    public static let catalog: [RadioSceneTVChannelPreset] = [
        .init(id: "pal-ch1", title: "PAL-D/K VHF Ch 1 (49.75 MHz)", system: .palDK, visionHz: 49_750_000),
        .init(id: "pal-ch6", title: "PAL-D/K VHF Ch 6 (168.25 MHz)", system: .palDK, visionHz: 168_250_000),
        .init(id: "pal-ch12", title: "PAL-D/K VHF Ch 12 (216.25 MHz)", system: .palDK, visionHz: 216_250_000),
        .init(id: "pal-ch24", title: "PAL-D/K UHF Ch 24 (495.25 MHz)", system: .palDK, visionHz: 495_250_000),
        .init(id: "pal-ch38", title: "PAL-D/K UHF Ch 38 (711.25 MHz)", system: .palDK, visionHz: 711_250_000),
        .init(id: "ntsc-ch2", title: "NTSC-M VHF Ch 2 (55.25 MHz)", system: .ntscM, visionHz: 55_250_000),
        .init(id: "ntsc-ch6", title: "NTSC-M VHF Ch 6 (83.25 MHz)", system: .ntscM, visionHz: 83_250_000),
        .init(id: "ntsc-ch7", title: "NTSC-M VHF Ch 7 (175.25 MHz)", system: .ntscM, visionHz: 175_250_000),
        .init(id: "ntsc-ch14", title: "NTSC-M UHF Ch 14 (471.25 MHz)", system: .ntscM, visionHz: 471_250_000),
        .init(id: "ntsc-ch36", title: "NTSC-M UHF Ch 36 (603.25 MHz)", system: .ntscM, visionHz: 603_250_000)
    ]
}

/// Dedicated wideband terrestrial analog television transmitter (PAL-D/K 8 MHz or NTSC-M 6 MHz)
/// sharing the Radio Scene's 1.8–3000 MHz propagation field, antennas, weather, and waterfall.
public struct RadioSceneTVTX: Identifiable, Codable, Equatable, Sendable {
    public static let powerRangeDBm: ClosedRange<Float> = RadioRFCalibration.tvTXPowerRangeDBm
    public static let toneRange: ClosedRange<Double> = 100...5_000

    public var id: UUID
    public var enabled = true
    public var system: TerrestrialSystem = .palDK
    public var customName: String = ""
    /// Vision carrier frequency in Hz (1.8 MHz – 3000 MHz).
    public var carrierHz: Double = 495_250_000
    /// Physical transmitter ERP/output power in dBm (30...80 dBm = 1 W – 100 kW, default 60 dBm = 1 kW).
    public var powerDBm: Float = RadioRFCalibration.defaultTVTXPowerDBm
    /// Convenience view of `powerDBm` in Watts (clamped to 1 W – 100 kW).
    public var powerWatts: Double {
        get { RadioRFCalibration.dBmToWatts(Double(powerDBm)) }
        set {
            let dbm = Float(RadioRFCalibration.wattsToDBm(newValue))
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, dbm))
        }
    }
    /// Horizontal X position in km (-10...10).
    public var positionKm: Double = 2.0
    /// Horizontal Y position in km (-10...10).
    public var positionYKm: Double = 0.0
    /// Broadcast tower antenna height above ground in meters (2...300).
    public var heightM: Double = 120.0
    public var sourceKind: RadioSceneTVSourceKind = .colorBars
    /// Test audio tone frequency (Hz) used when broadcasting Color Bars or a still Image.
    public var toneHz: Double = 1_000.0
    /// Full terrestrial television transmitter settings (PA nonlinearity, VSB filter, encoder).
    public var transmitter = TVTransmitterSettings()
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
        system = try c.decodeIfPresent(TerrestrialSystem.self, forKey: .system) ?? .palDK
        customName = try c.decodeIfPresent(String.self, forKey: .customName) ?? ""
        carrierHz = try c.decodeIfPresent(Double.self, forKey: .carrierHz) ?? 495_250_000
        if let dbm = try c.decodeIfPresent(Float.self, forKey: .powerDBm) {
            powerDBm = dbm
        } else if let legacyDB = try c.decodeIfPresent(Float.self, forKey: .legacyPowerDB) {
            powerDBm = min(Self.powerRangeDBm.upperBound, max(Self.powerRangeDBm.lowerBound, legacyDB + RadioRFCalibration.defaultTVTXPowerDBm))
        } else {
            powerDBm = RadioRFCalibration.defaultTVTXPowerDBm
        }
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 2.0
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? 0.0
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 120.0
        sourceKind = try c.decodeIfPresent(RadioSceneTVSourceKind.self, forKey: .sourceKind) ?? .colorBars
        toneHz = try c.decodeIfPresent(Double.self, forKey: .toneHz) ?? 1_000.0
        transmitter = try c.decodeIfPresent(TVTransmitterSettings.self, forKey: .transmitter) ?? TVTransmitterSettings()
        antennaConfiguration = try c.decodeIfPresent(RadioAntennaSettings.self, forKey: .antennaConfiguration)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(system, forKey: .system)
        try c.encode(customName, forKey: .customName)
        try c.encode(carrierHz, forKey: .carrierHz)
        try c.encode(powerDBm, forKey: .powerDBm)
        try c.encode(positionKm, forKey: .positionKm)
        try c.encode(positionYKm, forKey: .positionYKm)
        try c.encode(heightM, forKey: .heightM)
        try c.encode(sourceKind, forKey: .sourceKind)
        try c.encode(toneHz, forKey: .toneHz)
        try c.encode(transmitter, forKey: .transmitter)
        try c.encodeIfPresent(antennaConfiguration, forKey: .antennaConfiguration)
    }

    public var soundCarrierHz: Double { carrierHz + system.soundCarrierHz }
    public var chromaSubcarrierHz: Double { carrierHz + system.video.subcarrierHz }
    public var channelWidthHz: Double { Double(system.channelMHz) * 1_000_000.0 }
    public var channelLowerHz: Double { carrierHz - system.vestigeMHz * 1_000_000.0 }
    public var channelUpperHz: Double { channelLowerHz + channelWidthHz }

    public func validate() throws {
        try transmitter.validate()
        try antennaConfiguration?.validate()
        guard carrierHz.isFinite,
              (RadioSceneSettings.minFrequencyHz...RadioSceneSettings.maxFrequencyHz).contains(carrierHz),
              powerDBm.isFinite, Self.powerRangeDBm.contains(powerDBm),
              positionKm.isFinite, (-10...10).contains(positionKm),
              positionYKm.isFinite, (-10...10).contains(positionYKm),
              heightM.isFinite, (2...300).contains(heightM),
              toneHz.isFinite, Self.toneRange.contains(toneHz),
              customName.count <= 40 else {
            throw FMError.invalidSettings
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, system, customName, carrierHz, powerDBm
        case positionKm, positionYKm, heightM, sourceKind, toneHz, transmitter
        case antennaConfiguration = "antenna"
        case legacyPowerDB = "powerDB"
    }
}

/// Dedicated wideband terrestrial analog television receiver (PAL-D/K or NTSC-M)
/// driven by the Radio Scene's real propagation model and the full TVUnifiedChannelEngine.
public struct RadioSceneTVRX: Identifiable, Codable, Equatable, Sendable {
    public static let gainRange: ClosedRange<Float> = -24...24
    public static let rfBandwidthRange: ClosedRange<Float> = 0.5...10.0

    public var id: UUID
    public var enabled = true
    public var system: TerrestrialSystem = .palDK
    /// Tuned vision carrier frequency in Hz (1.8 MHz – 3000 MHz).
    public var tuningHz: Double = 495_250_000
    /// Front-end preamplifier / attenuator gain (-24...+24 dB).
    public var gainDB: Float = 0
    /// Tuner noise figure in dB (0...30 dB, default 6 dB).
    public var noiseFigureDB: Float = RadioRFCalibration.defaultRXNoiseFigureDB
    /// Horizontal X position in km (-10...10).
    public var positionKm: Double = 0.0
    /// Horizontal Y position in km (-10...10).
    public var positionYKm: Double = 0.0
    /// Receiver antenna height above ground in meters (2...150).
    public var heightM: Double = 15.0
    public var automaticFineTuning = true
    public var automaticGain = true
    public var manualGainDB: Float = 0
    public var rfBandwidthMHz: Float = 8.0
    public var decoder = TVDecoderSettings()
    public var receiverDamage = TVReceiverDamageSettings()
    public var frontEnd = TVFrontEndSettings()
    public var performance = TVChainProfile.mobile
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
        system = try c.decodeIfPresent(TerrestrialSystem.self, forKey: .system) ?? .palDK
        tuningHz = try c.decodeIfPresent(Double.self, forKey: .tuningHz) ?? 495_250_000
        gainDB = try c.decodeIfPresent(Float.self, forKey: .gainDB) ?? 0
        noiseFigureDB = try c.decodeIfPresent(Float.self, forKey: .noiseFigureDB) ?? RadioRFCalibration.defaultRXNoiseFigureDB
        positionKm = try c.decodeIfPresent(Double.self, forKey: .positionKm) ?? 0.0
        positionYKm = try c.decodeIfPresent(Double.self, forKey: .positionYKm) ?? 0.0
        heightM = try c.decodeIfPresent(Double.self, forKey: .heightM) ?? 15.0
        automaticFineTuning = try c.decodeIfPresent(Bool.self, forKey: .automaticFineTuning) ?? true
        automaticGain = try c.decodeIfPresent(Bool.self, forKey: .automaticGain) ?? true
        manualGainDB = try c.decodeIfPresent(Float.self, forKey: .manualGainDB) ?? 0
        rfBandwidthMHz = try c.decodeIfPresent(Float.self, forKey: .rfBandwidthMHz) ?? 8.0
        self.decoder = try c.decodeIfPresent(TVDecoderSettings.self, forKey: .decoder) ?? TVDecoderSettings()
        receiverDamage = try c.decodeIfPresent(TVReceiverDamageSettings.self, forKey: .receiverDamage) ?? TVReceiverDamageSettings()
        frontEnd = try c.decodeIfPresent(TVFrontEndSettings.self, forKey: .frontEnd) ?? TVFrontEndSettings()
        performance = try c.decodeIfPresent(TVChainProfile.self, forKey: .performance) ?? .mobile
        antennaConfiguration = try c.decodeIfPresent(RadioAntennaSettings.self, forKey: .antennaConfiguration)
    }

    public var channelWidthHz: Double { Double(system.channelMHz) * 1_000_000.0 }
    public var channelLowerHz: Double { tuningHz - system.vestigeMHz * 1_000_000.0 }
    public var channelUpperHz: Double { channelLowerHz + channelWidthHz }

    public func validate() throws {
        try decoder.validate()
        try receiverDamage.validate()
        try frontEnd.validate()
        try performance.validate()
        try antennaConfiguration?.validate()
        guard tuningHz.isFinite,
              (RadioSceneSettings.minFrequencyHz...RadioSceneSettings.maxFrequencyHz).contains(tuningHz),
              gainDB.isFinite, Self.gainRange.contains(gainDB),
              noiseFigureDB.isFinite, RadioRFCalibration.rxNoiseFigureRangeDB.contains(noiseFigureDB),
              positionKm.isFinite, (-10...10).contains(positionKm),
              positionYKm.isFinite, (-10...10).contains(positionYKm),
              heightM.isFinite, (2...150).contains(heightM),
              manualGainDB.isFinite, (-20...80).contains(manualGainDB),
              rfBandwidthMHz.isFinite, Self.rfBandwidthRange.contains(rfBandwidthMHz) else {
            throw FMError.invalidSettings
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, enabled, system, tuningHz, gainDB, noiseFigureDB, positionKm, positionYKm, heightM
        case automaticFineTuning, automaticGain, manualGainDB, rfBandwidthMHz
        case decoder, receiverDamage, frontEnd, performance
        case antennaConfiguration = "antenna"
    }
}

/// Snapshot of how the Radio Scene's shared RF propagation field couples into one TV receiver.
public struct RadioTVLinkReport: Equatable, Sendable {
    public let matchedTXID: UUID?
    public let matchedTXIndex: Int?
    public let systemMismatch: Bool
    public let distanceKm: Double
    public let pathGainDB: Double
    public let antennaGainDB: Double
    public let receivedSignalDB: Double
    public let interferenceDB: Double
    public let carrierToNoiseDB: Double
    public let tuningOffsetKHz: Float
    public let settings: TerrestrialSettings
}

/// Pure physics coupler translating Radio Scene 1D/2D propagation, weather, antennas,
/// tuning offset, and co-channel transmitters/interferers into `TerrestrialSettings`.
public enum RadioTVLinkEvaluator {
    /// Maximum vision-carrier detuning still considered within capture range (±2 MHz).
    public static let captureHalfSpanHz: Double = 2_000_000.0

    public static func evaluate(
        rx: RadioSceneTVRX,
        in scene: RadioSceneSettings,
        soloedTX: Set<UUID> = [],
        includeCoChannelAsAWGN: Bool = true
    ) -> RadioTVLinkReport {
        var tvSettings = TerrestrialSettings(system: rx.system)
        tvSettings.execution = .accelerated
        tvSettings.rfBandwidthMHz = rx.rfBandwidthMHz
        tvSettings.automaticFineTuning = rx.automaticFineTuning
        tvSettings.automaticGain = rx.automaticGain
        tvSettings.manualGainDB = rx.manualGainDB
        tvSettings.seed = scene.seed ^ UInt64(rx.id.uuid.0)
        tvSettings.decoder = rx.decoder
        tvSettings.receiverDamage = rx.receiverDamage
        tvSettings.frontEnd = rx.frontEnd
        tvSettings.performance = rx.performance
        // Propagation loss & echoes are already computed from RadioPropagationModel below;
        // pass weather (including lightning streaks!) through while disabling double path loss.
        tvSettings.propagation.enabled = scene.propagation.weather.enabled
        tvSettings.propagation.distanceKm = 10.0
        tvSettings.propagation.frequencyMHz = Float(min(860.0, max(50.0, rx.tuningHz / 1_000_000.0)))
        tvSettings.propagation.ridgeEnabled = false
        tvSettings.propagation.groundReflection = 0
        tvSettings.propagation.weather = scene.propagation.weather
        // Keep rain/snow attenuation inside RadioPropagationModel to avoid double-counting,
        // while preserving real lightning strikes and clutter shimmer in the TV channel.
        tvSettings.propagation.weather.rainMMHour = 0
        tvSettings.propagation.weather.snowMMHour = 0
        tvSettings.propagation.weather.fogGramsM3 = 0

        // 1. Find strongest enabled TV transmitter whose vision carrier is within ±2 MHz.
        var bestMatch: (index: Int, tx: RadioSceneTVTX, rxLevelDB: Double, report: RadioPropagationReport, antGainDB: Double)?
        for (idx, tx) in scene.tvTransmitters.enumerated() where tx.enabled {
            let deltaHz = rx.tuningHz - tx.carrierHz
            guard abs(deltaHz) <= captureHalfSpanHz else { continue }
            let report = RadioPropagationModel.evaluate(
                txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, settings: scene.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: tx.antenna, txHeightM: tx.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, path: report
            )
            // True physical received power at RX antenna port in dBm (before tuner gain).
            let rxLevelDB = Double(tx.powerDBm) + report.pathGainDB + antGain
            if bestMatch == nil || rxLevelDB > bestMatch!.rxLevelDB {
                bestMatch = (idx, tx, rxLevelDB, report, antGain)
            }
        }

        // 2. Accumulate physical external AWGN + thermal k*T*B*NF + in-channel interference
        // from TX1–16, JAM1–8, and competing TV TXs, all referenced to the antenna port in dBm.
        let channelBW = Double(rx.system.channelMHz) * 1_000_000.0
        let tempC: Double? = scene.propagation.weather.enabled ? Double(scene.propagation.weather.temperatureC) : nil
        let awgnDB = RadioRFCalibration.totalNoisePowerDBm(
            ambientPSDDBmPerHz: Double(scene.ambientNoiseDBmPerHz),
            frequencyHz: rx.tuningHz,
            bandwidthHz: channelBW,
            temperatureC: tempC,
            noiseFigureDB: Double(rx.noiseFigureDB)
        )
        var interferenceLin = pow(10.0, awgnDB / 10.0)
        var coChannelLin = 0.0
        let chLo = rx.tuningHz - 1_500_000.0
        let chHi = rx.tuningHz + channelBW

        for tx in scene.transmitters {
            let onAir = soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
            guard onAir, tx.carrierHz >= chLo && tx.carrierHz <= chHi else { continue }
            let r = RadioPropagationModel.evaluate(
                txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, settings: scene.propagation
            )
            let ag = RadioPropagationModel.antennaGainDB(
                txAntenna: tx.antenna, txHeightM: tx.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, path: r
            )
            let pDB = Double(tx.powerDBm) + r.pathGainDB + ag
            let lin = pow(10.0, pDB / 10.0)
            interferenceLin += lin
            coChannelLin += lin
        }

        for jam in scene.interferers where jam.enabled {
            let half = jam.effectiveBandwidthHz * 0.5
            guard jam.carrierHz + half >= chLo && jam.carrierHz - half <= chHi else { continue }
            let r = RadioPropagationModel.evaluate(
                txXKm: jam.positionKm, txYKm: jam.positionYKm, txHeightM: jam.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: jam.carrierHz, settings: scene.propagation
            )
            let ag = RadioPropagationModel.antennaGainDB(
                txAntenna: jam.antenna, txHeightM: jam.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: jam.carrierHz, path: r
            )
            let pDB = Double(jam.powerDBm) + r.pathGainDB + ag
            let lin = pow(10.0, pDB / 10.0)
            interferenceLin += lin
            coChannelLin += lin
        }

        for otherTV in scene.tvTransmitters where otherTV.enabled && otherTV.id != bestMatch?.tx.id {
            guard otherTV.channelUpperHz >= chLo && otherTV.channelLowerHz <= chHi else { continue }
            let r = RadioPropagationModel.evaluate(
                txXKm: otherTV.positionKm, txYKm: otherTV.positionYKm, txHeightM: otherTV.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: otherTV.carrierHz, settings: scene.propagation
            )
            let ag = RadioPropagationModel.antennaGainDB(
                txAntenna: otherTV.antenna, txHeightM: otherTV.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: otherTV.carrierHz, path: r
            )
            let pDB = Double(otherTV.powerDBm) + r.pathGainDB + ag
            let lin = pow(10.0, pDB / 10.0)
            interferenceLin += lin
            coChannelLin += lin
        }

        let totalNoiseDB = 10.0 * log10(max(1e-24, includeCoChannelAsAWGN ? interferenceLin : pow(10.0, awgnDB / 10.0)))
        let coChannelDB = coChannelLin > 0 ? 10.0 * log10(coChannelLin) : -140.0

        guard rx.enabled, let match = bestMatch else {
            // No matching TV broadcast on this frequency -> authentic analog snow & unlocked sync.
            tvSettings.signalDB = -68
            tvSettings.carrierToNoiseDB = 0
            tvSettings.tuningOffsetKHz = 0
            return RadioTVLinkReport(
                matchedTXID: nil,
                matchedTXIndex: nil,
                systemMismatch: false,
                distanceKm: 0,
                pathGainDB: -140,
                antennaGainDB: 0,
                receivedSignalDB: -140,
                interferenceDB: coChannelDB,
                carrierToNoiseDB: 0,
                tuningOffsetKHz: 0,
                settings: tvSettings
            )
        }

        let systemMismatch = match.tx.system != rx.system
        let tuningOffsetKHz = Float(min(2_000.0, max(-2_000.0, (rx.tuningHz - match.tx.carrierHz) / 1_000.0)))
        let cnDB = min(70.0, max(0.0, match.rxLevelDB - totalNoiseDB))
        // Broadcast TV tuner nominal 0 dB input reference = -50 dBm (~1 mVrms into 75 Ω).
        let clampedSigDB = Float(min(20.0, max(-80.0, match.rxLevelDB + Double(rx.gainDB) + 50.0)))

        tvSettings.transmitter = match.tx.transmitter
        tvSettings.signalDB = clampedSigDB
        tvSettings.carrierToNoiseDB = Float(cnDB)
        tvSettings.tuningOffsetKHz = tuningOffsetKHz

        // Combine scene multipath echo and ground reflection ghosting into the TV channel.
        let groundGhost = match.report.groundAmplitude
        let sceneEcho = Double(scene.echoGain)
        let combinedEcho = min(0.95, max(sceneEcho, groundGhost * 0.55))
        if combinedEcho > 0.01 {
            tvSettings.echoGain = Float(combinedEcho)
            let delayUS = sceneEcho >= groundGhost * 0.55
                ? scene.echoDelayMicroseconds
                : max(0.35, match.report.groundDelaySeconds * 1_000_000.0)
            tvSettings.echoDelayMicroseconds = Float(min(40.0, max(0.2, delayUS)))
        }

        return RadioTVLinkReport(
            matchedTXID: match.tx.id,
            matchedTXIndex: match.index,
            systemMismatch: systemMismatch,
            distanceKm: match.report.distanceM / 1_000.0,
            pathGainDB: match.report.pathGainDB,
            antennaGainDB: match.antGainDB,
            receivedSignalDB: match.rxLevelDB,
            interferenceDB: coChannelDB,
            carrierToNoiseDB: cnDB,
            tuningOffsetKHz: tuningOffsetKHz,
            settings: tvSettings
        )
    }
}

/// Real-time on-demand waveform injector (Smart Hybrid 768 kHz -> 17.734 / 14.318 MHz).
///
/// Only transmitters and interferers whose frequencies actually overlap the TV receiver's
/// 6/8 MHz passband are synthesized at 768 kHz, upsampled via polyphase FIR, and NCO-shifted
/// directly into `TVChannelIQ` with exact propagated amplitudes. Zero cost when the TV channel
/// is clear; produces authentic herringbone beats, radar horizontal bars, chirp streaks,
/// chroma beats, and FM sound-carrier capture when narrowband stations enter the TV band.
public final class RadioTVCoChannelInjector: @unchecked Sendable {
    private let lock = NSLock()
    private var interfererStates: [UUID: SceneInterfererState] = [:]
    private var resamplers: [UUID: (rate: Double, resampler: TVComplexResampler)] = [:]

    public init() {}

    public func reset() {
        lock.lock()
        interfererStates.removeAll()
        resamplers.removeAll()
        lock.unlock()
    }

    /// Fast O(N) check whether any interferer, transmitter, or competing TV TX overlaps this TV channel.
    public func hasInBandSources(
        rx: RadioSceneTVRX,
        matchedTXID: UUID?,
        visionCarrierHz: Double,
        scene: RadioSceneSettings,
        soloedTX: Set<UUID> = []
    ) -> Bool {
        guard rx.enabled else { return false }
        let chLo = visionCarrierHz - 1_500_000.0
        let chHi = visionCarrierHz + Double(rx.system.channelMHz) * 1_000_000.0 + 500_000.0
        if scene.interferers.contains(where: { jam in
            guard jam.enabled else { return false }
            let half = jam.effectiveBandwidthHz * 0.5
            return jam.carrierHz + half >= chLo && jam.carrierHz - half <= chHi
        }) { return true }
        if scene.transmitters.contains(where: { tx in
            let onAir = soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
            return onAir && tx.carrierHz >= chLo && tx.carrierHz <= chHi
        }) { return true }
        if scene.tvTransmitters.contains(where: { other in
            other.enabled && other.id != matchedTXID && other.channelUpperHz >= chLo && other.channelLowerHz <= chHi
        }) { return true }
        return false
    }

    /// Injects all in-band narrowband interferers (`J1–J8`), narrowband transmitters (`T1–T16`),
    /// and competing TV transmitters directly into `channel` as real complex RF waveforms.
    @discardableResult
    public func inject(
        into channel: inout TVChannelIQ,
        rx: RadioSceneTVRX,
        matchedTXID: UUID?,
        visionCarrierHz: Double,
        scene: RadioSceneSettings,
        soloedTX: Set<UUID> = []
    ) -> Int {
        guard rx.enabled, !channel.i.isEmpty else { return 0 }
        let chLo = visionCarrierHz - 1_500_000.0
        let chHi = visionCarrierHz + Double(rx.system.channelMHz) * 1_000_000.0 + 500_000.0
        let outRate = channel.sampleRate
        let outCount = channel.i.count
        let outStart = channel.firstSampleIndex
        let nbRate = RadioSceneSettings.sampleRate
        let nbStart = Int64((Double(outStart) * nbRate / outRate).rounded(.down))
        let nbEnd = Int64((Double(outStart + Int64(outCount)) * nbRate / outRate).rounded(.up))
        let nbCount = max(1, Int(nbEnd - nbStart))

        // 1. Collect in-band interferers & transmitters first so an empty channel returns in < 1 us.
        let activeJams = scene.interferers.enumerated().filter { _, jam in
            guard jam.enabled else { return false }
            let half = jam.effectiveBandwidthHz * 0.5
            return jam.carrierHz + half >= chLo && jam.carrierHz - half <= chHi
        }
        let activeTXs = scene.transmitters.filter { tx in
            let onAir = soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
            return onAir && tx.carrierHz >= chLo && tx.carrierHz <= chHi
        }
        let competingTVs = scene.tvTransmitters.filter { other in
            other.enabled && other.id != matchedTXID && other.channelUpperHz >= chLo && other.channelLowerHz <= chHi
        }
        let totalSources = activeJams.count + activeTXs.count + competingTVs.count
        guard totalSources > 0 else { return 0 }

        lock.lock()
        defer { lock.unlock() }

        var injectedCount = 0

        // 2. Inject all 17 real interferer waveforms via `SceneInterfererState` -> upsample -> NCO shift.
        for (idx, jam) in activeJams {
            let report = RadioPropagationModel.evaluate(
                txXKm: jam.positionKm, txYKm: jam.positionYKm, txHeightM: jam.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: jam.carrierHz, settings: scene.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: jam.antenna, txHeightM: jam.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: jam.carrierHz, path: report
            )
            // SceneInterfererState already applies jam.powerDBm; scale by path + antenna + RX gain
            // referenced to TVChannelIQ's 0.7375 nominal vision carrier amplitude (-50 dBm = 0 dB).
            let pathScale = Float(0.7375 * pow(10.0, (report.pathGainDB + antGain + Double(rx.gainDB) + 50.0) / 20.0))
            guard pathScale.isFinite && pathScale > 1e-6 else { continue }

            var state = interfererStates[jam.id] ?? SceneInterfererState(
                rfStart: nbStart,
                seed: scene.seed ^ UInt64(idx + 1) &* 0x4A41_4D52 ^ UInt64(jam.id.hashValue & 0x7FFF_FFFF)
            )
            state.rfCursor = nbStart
            let bb = state.process(jam, count: nbCount, neededByAnyWindow: true)
            interfererStates[jam.id] = state
            guard bb.active, bb.i.count == nbCount else { continue }

            var resampler = takeResampler(for: jam.id, outRate: outRate)
            let (ui, uq) = resampler.process(i: bb.i, q: bb.q, inputStart: nbStart, outputStart: outStart, outputCount: outCount)
            resamplers[jam.id] = (outRate, resampler)

            let offsetHz = jam.carrierHz - visionCarrierHz
            Self.shiftAndAccumulate(
                srcI: ui, srcQ: uq,
                dstI: &channel.i, dstQ: &channel.q,
                offsetHz: offsetHz,
                sampleRate: outRate,
                firstSample: outStart,
                scale: pathScale
            )
            injectedCount += 1
        }

        // 3. Inject in-band narrowband transmitters (AM/FM/WFM/CW/SSB/Digital modulated carriers).
        for tx in activeTXs {
            let report = RadioPropagationModel.evaluate(
                txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, settings: scene.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: tx.antenna, txHeightM: tx.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: tx.carrierHz, path: report
            )
            let rxLevelDB = Double(tx.powerDBm) + report.pathGainDB + antGain + Double(rx.gainDB) + 50.0
            let ampScale = Float(0.7375 * pow(10.0, rxLevelDB / 20.0))
            guard ampScale.isFinite && ampScale > 1e-6 else { continue }

            let (nbI, nbQ) = Self.synthesizeNarrowbandTXBaseband(tx: tx, startSample: nbStart, count: nbCount)
            var resampler = takeResampler(for: tx.id, outRate: outRate)
            let (ui, uq) = resampler.process(i: nbI, q: nbQ, inputStart: nbStart, outputStart: outStart, outputCount: outCount)
            resamplers[tx.id] = (outRate, resampler)

            let offsetHz = tx.carrierHz - visionCarrierHz
            Self.shiftAndAccumulate(
                srcI: ui, srcQ: uq,
                dstI: &channel.i, dstQ: &channel.q,
                offsetHz: offsetHz,
                sampleRate: outRate,
                firstSample: outStart,
                scale: ampScale
            )
            injectedCount += 1
        }

        // 4. Inject competing co-channel / adjacent-channel TV transmitters as real sync-modulated carriers.
        for other in competingTVs {
            let report = RadioPropagationModel.evaluate(
                txXKm: other.positionKm, txYKm: other.positionYKm, txHeightM: other.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: other.carrierHz, settings: scene.propagation
            )
            let antGain = RadioPropagationModel.antennaGainDB(
                txAntenna: other.antenna, txHeightM: other.heightM,
                rxAntenna: rx.antenna, rxHeightM: rx.heightM,
                frequencyHz: other.carrierHz, path: report
            )
            let rxLevelDB = Double(other.powerDBm) + report.pathGainDB + antGain + Double(rx.gainDB) + 50.0
            let ampScale = Float(0.7375 * pow(10.0, rxLevelDB / 20.0))
            guard ampScale.isFinite && ampScale > 1e-6 else { continue }

            let (nbI, nbQ) = Self.synthesizeCompetingTVBaseband(tv: other, startSample: nbStart, count: nbCount)
            var resampler = takeResampler(for: other.id, outRate: outRate)
            let (ui, uq) = resampler.process(i: nbI, q: nbQ, inputStart: nbStart, outputStart: outStart, outputCount: outCount)
            resamplers[other.id] = (outRate, resampler)

            let offsetHz = other.carrierHz - visionCarrierHz
            Self.shiftAndAccumulate(
                srcI: ui, srcQ: uq,
                dstI: &channel.i, dstQ: &channel.q,
                offsetHz: offsetHz,
                sampleRate: outRate,
                firstSample: outStart,
                scale: ampScale
            )
            injectedCount += 1
        }

        return injectedCount
    }

    private func takeResampler(for id: UUID, outRate: Double) -> TVComplexResampler {
        if let existing = resamplers[id], existing.rate == outRate {
            return existing.resampler
        }
        return TVComplexResampler(
            inputRate: RadioSceneSettings.sampleRate,
            outputRate: outRate,
            radius: 4,
            phases: 256,
            singlePrecisionAccumulation: true
        )
    }

    /// Synthesizes a fast 768 kHz unit-amplitude complex baseband for an in-band narrowband TX.
    private static func synthesizeNarrowbandTXBaseband(tx: RadioSceneTX, startSample: Int64, count: Int) -> ([Float], [Float]) {
        let rate = RadioSceneSettings.sampleRate
        let invRate = 1.0 / rate
        let twoPi = 2.0 * Double.pi
        let toneHz = max(100.0, tx.toneHz)
        let t0 = Double(startSample) * invRate
        var i = [Float](repeating: 0, count: count)
        var q = [Float](repeating: 0, count: count)

        switch tx.mode {
        case .fm, .nbfm, .wfm, .aprs, .pocsag, .sstv:
            let devHz: Double = switch tx.mode {
            case .wfm: tx.parameters.wfm.deviationHz
            case .nbfm: tx.parameters.nbfm.deviationHz
            case .fm: tx.parameters.fm.deviationHz
            default: 5_000
            }
            let beta = devHz / toneHz
            let step = twoPi * toneHz * invRate
            let p0 = twoPi * (toneHz * t0).truncatingRemainder(dividingBy: 1.0)
            var x = cos(p0), y = sin(p0)
            let c = cos(step), s = sin(step)
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        let ph = beta * y
                        ri[n] = Float(cos(ph))
                        rq[n] = Float(sin(ph))
                        let nx = x * c - y * s; y = x * s + y * c; x = nx
                        if n & 1023 == 0 { let inv = 1.0 / hypot(x, y); x *= inv; y *= inv }
                    }
                }
            }

        case .cw:
            let dotHz = max(2.0, tx.wordsPerMinute * 0.4)
            let step = twoPi * dotHz * invRate
            let p0 = twoPi * (dotHz * t0).truncatingRemainder(dividingBy: 1.0)
            var x = cos(p0), y = sin(p0)
            let c = cos(step), s = sin(step)
            i.withUnsafeMutableBufferPointer { ip in
                let ri = ip.baseAddress!
                for n in 0..<count {
                    ri[n] = x > -0.15 ? 1.0 : 0.0
                    let nx = x * c - y * s; y = x * s + y * c; x = nx
                    if n & 1023 == 0 { let inv = 1.0 / hypot(x, y); x *= inv; y *= inv }
                }
            }

        case .usb, .lsb:
            let sign: Double = tx.mode == .usb ? 1.0 : -1.0
            let step = twoPi * sign * toneHz * invRate
            let p0 = twoPi * (sign * toneHz * t0).truncatingRemainder(dividingBy: 1.0)
            var x = cos(p0), y = sin(p0)
            let c = cos(step), s = sin(step)
            i.withUnsafeMutableBufferPointer { ip in
                q.withUnsafeMutableBufferPointer { qp in
                    let ri = ip.baseAddress!, rq = qp.baseAddress!
                    for n in 0..<count {
                        ri[n] = Float(x); rq[n] = Float(y)
                        let nx = x * c - y * s; y = x * s + y * c; x = nx
                        if n & 1023 == 0 { let inv = 1.0 / hypot(x, y); x *= inv; y *= inv }
                    }
                }
            }

        default:
            // AM / DSB / VSB / Digital carriers: carrier + tone envelope
            let step = twoPi * toneHz * invRate
            let p0 = twoPi * (toneHz * t0).truncatingRemainder(dividingBy: 1.0)
            var x = cos(p0), y = sin(p0)
            let c = cos(step), s = sin(step)
            let depth = tx.mode == .am ? Double(tx.parameters.am.modulationIndex) : 0.6
            i.withUnsafeMutableBufferPointer { ip in
                let ri = ip.baseAddress!
                for n in 0..<count {
                    ri[n] = Float(0.75 + 0.25 * depth * y)
                    let nx = x * c - y * s; y = x * s + y * c; x = nx
                    if n & 1023 == 0 { let inv = 1.0 / hypot(x, y); x *= inv; y *= inv }
                }
            }
        }
        return (i, q)
    }

    private static func synthesizeCompetingTVBaseband(tv: RadioSceneTVTX, startSample: Int64, count: Int) -> ([Float], [Float]) {
        let rate = RadioSceneSettings.sampleRate
        let invRate = 1.0 / rate
        let twoPi = 2.0 * Double.pi
        let lineHz = 1.0 / tv.system.video.lineDuration
        let fieldHz = tv.system.video.frameRate * 2.0
        let t0 = Double(startSample) * invRate
        let wLine = twoPi * lineHz * invRate
        let wField = twoPi * fieldHz * invRate
        var lx = cos(twoPi * (lineHz * t0).truncatingRemainder(dividingBy: 1.0))
        var ly = sin(twoPi * (lineHz * t0).truncatingRemainder(dividingBy: 1.0))
        let cl = cos(wLine), sl = sin(wLine)
        var fx = cos(twoPi * (fieldHz * t0).truncatingRemainder(dividingBy: 1.0))
        var fy = sin(twoPi * (fieldHz * t0).truncatingRemainder(dividingBy: 1.0))
        let cf = cos(wField), sf = sin(wField)
        var vi = [Float](repeating: 0, count: count)
        let vq = [Float](repeating: 0, count: count)
        vi.withUnsafeMutableBufferPointer { ip in
            let ri = ip.baseAddress!
            for n in 0..<count {
                let hSync: Double = lx > 0.86 ? 0.35 : 0.0
                let vSync: Double = fx > 0.94 ? 0.25 : 0.0
                ri[n] = Float(min(1.0, 0.58 + 0.14 * lx + hSync + vSync))
                let nlx = lx * cl - ly * sl; ly = lx * sl + ly * cl; lx = nlx
                let nfx = fx * cf - fy * sf; fy = fx * sf + fy * cf; fx = nfx
                if n & 1023 == 0 {
                    let nl = hypot(lx, ly); lx /= nl; ly /= nl
                    let nf = hypot(fx, fy); fx /= nf; fy /= nf
                }
            }
        }
        return (vi, vq)
    }

    /// Parallel NCO frequency shift + scale + accumulate into `TVChannelIQ`.
    private static func shiftAndAccumulate(
        srcI: [Float], srcQ: [Float],
        dstI: inout [Float], dstQ: inout [Float],
        offsetHz: Double,
        sampleRate: Double,
        firstSample: Int64,
        scale: Float
    ) {
        let count = min(srcI.count, dstI.count)
        guard count > 0 else { return }
        let step = 2.0 * Double.pi * offsetHz / sampleRate
        let basePhase = 2.0 * Double.pi * ((offsetHz * Double(firstSample) / sampleRate).truncatingRemainder(dividingBy: 1.0))
        let workers = min(12, max(1, count / 65_536))
        srcI.withUnsafeBufferPointer { si in
            srcQ.withUnsafeBufferPointer { sq in
                dstI.withUnsafeMutableBufferPointer { di in
                    dstQ.withUnsafeMutableBufferPointer { dq in
                        nonisolated(unsafe) let a = si.baseAddress!, b = sq.baseAddress!
                        nonisolated(unsafe) let x = di.baseAddress!, y = dq.baseAddress!
                        DispatchQueue.concurrentPerform(iterations: workers) { w in
                            let lo = w * count / workers
                            let hi = (w + 1) * count / workers
                            let p0 = basePhase + step * Double(lo)
                            var c = cos(p0), s = sin(p0)
                            let dc = cos(step), ds = sin(step)
                            let g = Double(scale)
                            for n in lo..<hi {
                                let ra = Double(a[n]) * g
                                let rb = Double(b[n]) * g
                                x[n] += Float(ra * c - rb * s)
                                y[n] += Float(ra * s + rb * c)
                                let nc = c * dc - s * ds
                                s = c * ds + s * dc
                                c = nc
                                if n & 1023 == 0 {
                                    let inv = 1.0 / hypot(c, s)
                                    c *= inv; s *= inv
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
