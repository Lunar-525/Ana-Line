import Foundation

/// Protocol version and wire constants for `analine-radio-mp/1`.
public enum RadioMultiplayerProtocol {
    public static let version: Int = 1
    public static let subprotocol = "analine-radio-mp.v1"
    public static let defaultPort: UInt16 = 19840
    public static let sampleRateHz: Double = 48_000.0
    public static let defaultMaxAssetBytes = 32 * 1024 * 1024
    public static let maxLiveAudioPayloadBytes = 65_536

    /// Returns the authoritative UTC-aligned 48 kHz sample timeline index.
    public static func utcServerSample(date: Date = Date()) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000.0).rounded(.down)) * 48
    }

    public static func unixTimeMs(date: Date = Date()) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000.0).rounded(.down))
    }
}

public enum RadioMultiplayerRole: String, Codable, Equatable, Sendable {
    case host
    case participant
}

public enum RadioMultiplayerPlatform: String, Codable, Equatable, Sendable {
    case macos
    case windows
    case ios
    case other
}

public enum RadioMultiplayerSourceKind: String, Codable, Equatable, Sendable {
    case tone
    case text
    case assetAudio = "asset_audio"
    case assetImage = "asset_image"
    case liveAudio = "live_audio"
}

public enum RadioMultiplayerLiveCodec: String, Codable, Equatable, Sendable {
    case mp3
    case opus
    case pcm16

    public var wireByte: UInt8 {
        switch self {
        case .mp3: 1
        case .opus: 2
        case .pcm16: 3
        }
    }

    public init?(wireByte: UInt8) {
        switch wireByte {
        case 1: self = .mp3
        case 2: self = .opus
        case 3: self = .pcm16
        default: return nil
        }
    }
}

public struct RadioMultiplayerLimits: Codable, Equatable, Sendable {
    public var maxTransmittersTotal: Int
    public var maxTransmittersPerClient: Int
    public var maxInterferersTotal: Int
    public var maxAssetBytes: Int
    public var supportedLiveCodecs: [RadioMultiplayerLiveCodec]

    public init(
        maxTransmittersTotal: Int = 32,
        maxTransmittersPerClient: Int = 4,
        maxInterferersTotal: Int = RadioSceneSettings.interfererSlots,
        maxAssetBytes: Int = RadioMultiplayerProtocol.defaultMaxAssetBytes,
        supportedLiveCodecs: [RadioMultiplayerLiveCodec] = [.mp3, .opus, .pcm16]
    ) {
        self.maxTransmittersTotal = maxTransmittersTotal
        self.maxTransmittersPerClient = maxTransmittersPerClient
        self.maxInterferersTotal = maxInterferersTotal
        self.maxAssetBytes = maxAssetBytes
        self.supportedLiveCodecs = supportedLiveCodecs
    }
}

public struct RadioMultiplayerEnvironmentState: Codable, Equatable, Sendable {
    public var ambientNoiseDBmPerHz: Float
    public var echoGain: Float
    public var echoDelayMicroseconds: Double
    public var seed: UInt64
    public var propagation: RadioPropagationSettings

    public init(
        ambientNoiseDBmPerHz: Float = RadioRFCalibration.defaultAmbientNoiseDBmPerHz,
        echoGain: Float = 0,
        echoDelayMicroseconds: Double = 30.0,
        seed: UInt64 = 42,
        propagation: RadioPropagationSettings = RadioPropagationSettings()
    ) {
        self.ambientNoiseDBmPerHz = ambientNoiseDBmPerHz
        self.echoGain = echoGain
        self.echoDelayMicroseconds = echoDelayMicroseconds
        self.seed = seed
        self.propagation = propagation
    }

    public init(from settings: RadioSceneSettings) {
        self.ambientNoiseDBmPerHz = settings.ambientNoiseDBmPerHz
        self.echoGain = settings.echoGain
        self.echoDelayMicroseconds = settings.echoDelayMicroseconds
        self.seed = settings.seed
        self.propagation = settings.propagation
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let psd = try c.decodeIfPresent(Float.self, forKey: .ambientNoiseDBmPerHz) {
            ambientNoiseDBmPerHz = psd
        } else if let legacyNoiseDB = try c.decodeIfPresent(Float.self, forKey: .legacyNoiseDB) {
            ambientNoiseDBmPerHz = min(RadioRFCalibration.ambientNoiseRangeDBmPerHz.upperBound,
                                       max(RadioRFCalibration.ambientNoiseRangeDBmPerHz.lowerBound, legacyNoiseDB - 84.0))
        } else {
            ambientNoiseDBmPerHz = RadioRFCalibration.defaultAmbientNoiseDBmPerHz
        }
        echoGain = try c.decodeIfPresent(Float.self, forKey: .echoGain) ?? 0
        echoDelayMicroseconds = try c.decodeIfPresent(Double.self, forKey: .echoDelayMicroseconds) ?? 30.0
        seed = try c.decodeIfPresent(UInt64.self, forKey: .seed) ?? 42
        propagation = try c.decodeIfPresent(RadioPropagationSettings.self, forKey: .propagation) ?? RadioPropagationSettings()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(ambientNoiseDBmPerHz, forKey: .ambientNoiseDBmPerHz)
        try c.encode(echoGain, forKey: .echoGain)
        try c.encode(echoDelayMicroseconds, forKey: .echoDelayMicroseconds)
        try c.encode(seed, forKey: .seed)
        try c.encode(propagation, forKey: .propagation)
    }

    private enum CodingKeys: String, CodingKey {
        case ambientNoiseDBmPerHz, echoGain, echoDelayMicroseconds, seed, propagation
        case legacyNoiseDB = "noiseDB"
    }

    public func apply(to settings: inout RadioSceneSettings) {
        settings.ambientNoiseDBmPerHz = ambientNoiseDBmPerHz
        settings.echoGain = echoGain
        settings.echoDelayMicroseconds = echoDelayMicroseconds
        settings.seed = seed
        settings.propagation = propagation
    }

    public func validate() throws {
        guard ambientNoiseDBmPerHz.isFinite, RadioRFCalibration.ambientNoiseRangeDBmPerHz.contains(ambientNoiseDBmPerHz),
              echoGain.isFinite, (0...0.8).contains(echoGain),
              echoDelayMicroseconds.isFinite, (0...2000).contains(echoDelayMicroseconds) else {
            throw FMError.invalidSettings
        }
        try propagation.validate()
    }
}

public struct RadioMultiplayerTxSourceDescriptor: Codable, Equatable, Sendable {
    public var kind: RadioMultiplayerSourceKind
    public var revision: UInt64
    public var startSample: Int64

    // Static asset fields (asset_audio / asset_image)
    public var assetId: String?
    public var mime: String?
    public var loop: Bool?
    public var durationSeconds: Double?
    public var seekOffsetSeconds: Double?

    // Live audio stream fields (live_audio)
    public var codec: RadioMultiplayerLiveCodec?
    public var sampleRate: Int?
    public var channels: Int?
    public var bitrateKbps: Int?

    public init(
        kind: RadioMultiplayerSourceKind = .tone,
        revision: UInt64 = 1,
        startSample: Int64 = 0,
        assetId: String? = nil,
        mime: String? = nil,
        loop: Bool? = nil,
        durationSeconds: Double? = nil,
        seekOffsetSeconds: Double? = nil,
        codec: RadioMultiplayerLiveCodec? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        bitrateKbps: Int? = nil
    ) {
        self.kind = kind
        self.revision = revision
        self.startSample = startSample
        self.assetId = assetId
        self.mime = mime
        self.loop = loop
        self.durationSeconds = durationSeconds
        self.seekOffsetSeconds = seekOffsetSeconds
        self.codec = codec
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitrateKbps = bitrateKbps
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(RadioMultiplayerSourceKind.self, forKey: .kind) ?? .tone
        revision = try c.decodeIfPresent(UInt64.self, forKey: .revision) ?? 1
        startSample = try c.decodeIfPresent(Int64.self, forKey: .startSample) ?? 0
        assetId = try c.decodeIfPresent(String.self, forKey: .assetId)
        mime = try c.decodeIfPresent(String.self, forKey: .mime)
        loop = try c.decodeIfPresent(Bool.self, forKey: .loop)
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        seekOffsetSeconds = try c.decodeIfPresent(Double.self, forKey: .seekOffsetSeconds)
        codec = try c.decodeIfPresent(RadioMultiplayerLiveCodec.self, forKey: .codec)
        sampleRate = try c.decodeIfPresent(Int.self, forKey: .sampleRate)
        channels = try c.decodeIfPresent(Int.self, forKey: .channels)
        bitrateKbps = try c.decodeIfPresent(Int.self, forKey: .bitrateKbps)
    }
}

public struct RadioMultiplayerTransmitterDescriptor: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var ownerClientId: UUID
    public var label: String
    public var revision: UInt64
    public var tx: RadioSceneTX
    public var source: RadioMultiplayerTxSourceDescriptor

    public init(
        id: UUID,
        ownerClientId: UUID,
        label: String = "",
        revision: UInt64 = 1,
        tx: RadioSceneTX,
        source: RadioMultiplayerTxSourceDescriptor = .init()
    ) {
        self.id = id
        self.ownerClientId = ownerClientId
        self.label = label
        self.revision = revision
        var aligned = tx
        aligned.id = id
        self.tx = aligned
        self.source = source
    }
}

public struct RadioMultiplayerInterfererDescriptor: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var ownerClientId: UUID
    public var revision: UInt64
    public var interferer: RadioSceneInterferer

    public init(
        id: UUID,
        ownerClientId: UUID,
        revision: UInt64 = 1,
        interferer: RadioSceneInterferer
    ) {
        self.id = id
        self.ownerClientId = ownerClientId
        self.revision = revision
        var aligned = interferer
        aligned.id = id
        self.interferer = aligned
    }
}

public struct RadioMultiplayerRxInterestWindow: Codable, Equatable, Sendable {
    public var centerHz: Double
    public var halfSpanHz: Double

    public init(centerHz: Double, halfSpanHz: Double = 420_000.0) {
        self.centerHz = centerHz
        self.halfSpanHz = halfSpanHz
    }

    public func contains(_ frequencyHz: Double) -> Bool {
        abs(frequencyHz - centerHz) <= max(0, halfSpanHz)
    }
}

public struct RadioMultiplayerClientInfo: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID { clientId }
    public var clientId: UUID
    public var clientName: String
    public var platform: RadioMultiplayerPlatform
    public var role: RadioMultiplayerRole

    public init(
        clientId: UUID,
        clientName: String,
        platform: RadioMultiplayerPlatform,
        role: RadioMultiplayerRole
    ) {
        self.clientId = clientId
        self.clientName = clientName
        self.platform = platform
        self.role = role
    }
}

public struct RadioMultiplayerRoomInfo: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var roomName: String
    public var requiresPassword: Bool
    public var clientCount: Int
    public var transmitterCount: Int
    public var limits: RadioMultiplayerLimits

    public init(
        protocolVersion: Int = RadioMultiplayerProtocol.version,
        roomName: String,
        requiresPassword: Bool,
        clientCount: Int,
        transmitterCount: Int,
        limits: RadioMultiplayerLimits
    ) {
        self.protocolVersion = protocolVersion
        self.roomName = roomName
        self.requiresPassword = requiresPassword
        self.clientCount = clientCount
        self.transmitterCount = transmitterCount
        self.limits = limits
    }
}

public struct RadioMultiplayerAssetUploadResponse: Codable, Equatable, Sendable {
    public var assetId: String
    public var bytes: Int
    public var mime: String

    public init(assetId: String, bytes: Int, mime: String) {
        self.assetId = assetId
        self.bytes = bytes
        self.mime = mime
    }
}

// MARK: - Control-Plane Envelopes & Payloads

public struct RadioMultiplayerEnvelope<Payload: Codable & Sendable>: Codable, Sendable {
    public var type: String
    public var reqId: String?
    public var ts: Int64
    public var payload: Payload

    public init(type: String, reqId: String? = nil, ts: Int64 = RadioMultiplayerProtocol.unixTimeMs(), payload: Payload) {
        self.type = type
        self.reqId = reqId
        self.ts = ts
        self.payload = payload
    }
}

public struct RadioMultiplayerEnvelopeHeader: Decodable, Sendable {
    public var type: String
    public var reqId: String?
    public var ts: Int64?
}

public struct RadioMultiplayerHelloPayload: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var clientName: String
    public var platform: RadioMultiplayerPlatform
    public var roomPassword: String?

    public init(
        protocolVersion: Int = RadioMultiplayerProtocol.version,
        clientName: String,
        platform: RadioMultiplayerPlatform = .macos,
        roomPassword: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.clientName = clientName
        self.platform = platform
        self.roomPassword = roomPassword
    }
}

public struct RadioMultiplayerWelcomePayload: Codable, Equatable, Sendable {
    public var clientId: UUID
    public var role: RadioMultiplayerRole
    public var sessionToken: String
    public var roomName: String
    public var limits: RadioMultiplayerLimits
    public var serverSample: Int64
    public var environment: RadioMultiplayerEnvironmentState
    public var transmitters: [RadioMultiplayerTransmitterDescriptor]
    public var interferers: [RadioMultiplayerInterfererDescriptor]
    public var clients: [RadioMultiplayerClientInfo]

    public init(
        clientId: UUID,
        role: RadioMultiplayerRole,
        sessionToken: String,
        roomName: String,
        limits: RadioMultiplayerLimits,
        serverSample: Int64,
        environment: RadioMultiplayerEnvironmentState,
        transmitters: [RadioMultiplayerTransmitterDescriptor],
        interferers: [RadioMultiplayerInterfererDescriptor],
        clients: [RadioMultiplayerClientInfo]
    ) {
        self.clientId = clientId
        self.role = role
        self.sessionToken = sessionToken
        self.roomName = roomName
        self.limits = limits
        self.serverSample = serverSample
        self.environment = environment
        self.transmitters = transmitters
        self.interferers = interferers
        self.clients = clients
    }
}

public struct RadioMultiplayerClockPingPayload: Codable, Equatable, Sendable {
    public var t0: Int64
    public init(t0: Int64) { self.t0 = t0 }
}

public struct RadioMultiplayerClockPongPayload: Codable, Equatable, Sendable {
    public var t0: Int64
    public var t1: Int64
    public var t2: Int64
    public var serverSample: Int64

    public init(t0: Int64, t1: Int64, t2: Int64, serverSample: Int64) {
        self.t0 = t0
        self.t1 = t1
        self.t2 = t2
        self.serverSample = serverSample
    }
}

public struct RadioMultiplayerTxUpsertRequest: Codable, Equatable, Sendable {
    public var id: UUID?
    public var label: String?
    public var tx: RadioSceneTX
    public var source: RadioMultiplayerTxSourceDescriptor?

    public init(
        id: UUID? = nil,
        label: String? = nil,
        tx: RadioSceneTX,
        source: RadioMultiplayerTxSourceDescriptor? = nil
    ) {
        self.id = id
        self.label = label
        self.tx = tx
        self.source = source
    }
}

public struct RadioMultiplayerTxFieldsPatch: Codable, Equatable, Sendable {
    public var enabled: Bool?
    public var mode: RadioSceneMode?
    public var carrierHz: Double?
    public var powerDBm: Float?
    public var positionKm: Double?
    public var positionYKm: Double?
    public var heightM: Double?
    public var toneHz: Double?
    public var morseText: String?
    public var wordsPerMinute: Double?
    public var rttyText: String?
    public var parameters: RadioStationParameters?
    public var antenna: RadioAntennaSettings?

    public init(
        enabled: Bool? = nil,
        mode: RadioSceneMode? = nil,
        carrierHz: Double? = nil,
        powerDBm: Float? = nil,
        positionKm: Double? = nil,
        positionYKm: Double? = nil,
        heightM: Double? = nil,
        toneHz: Double? = nil,
        morseText: String? = nil,
        wordsPerMinute: Double? = nil,
        rttyText: String? = nil,
        parameters: RadioStationParameters? = nil,
        antenna: RadioAntennaSettings? = nil
    ) {
        self.enabled = enabled
        self.mode = mode
        self.carrierHz = carrierHz
        self.powerDBm = powerDBm
        self.positionKm = positionKm
        self.positionYKm = positionYKm
        self.heightM = heightM
        self.toneHz = toneHz
        self.morseText = morseText
        self.wordsPerMinute = wordsPerMinute
        self.rttyText = rttyText
        self.parameters = parameters
        self.antenna = antenna
    }

    public func apply(to tx: inout RadioSceneTX) {
        if let enabled { tx.enabled = enabled }
        if let mode { tx.mode = mode }
        if let carrierHz { tx.carrierHz = carrierHz }
        if let powerDBm { tx.powerDBm = powerDBm }
        if let positionKm { tx.positionKm = positionKm }
        if let positionYKm { tx.positionYKm = positionYKm }
        if let heightM { tx.heightM = heightM }
        if let toneHz { tx.toneHz = toneHz }
        if let morseText { tx.morseText = morseText }
        if let wordsPerMinute { tx.wordsPerMinute = wordsPerMinute }
        if let rttyText { tx.rttyText = rttyText }
        if let parameters { tx.parameters = parameters }
        if let antenna { tx.antenna = antenna }
    }
}

public struct RadioMultiplayerSourcePatch: Codable, Equatable, Sendable {
    public var kind: RadioMultiplayerSourceKind?
    public var revision: UInt64?
    public var startSample: Int64?
    public var assetId: String?
    public var mime: String?
    public var loop: Bool?
    public var durationSeconds: Double?
    public var seekOffsetSeconds: Double?
    public var codec: RadioMultiplayerLiveCodec?
    public var sampleRate: Int?
    public var channels: Int?
    public var bitrateKbps: Int?

    public init(
        kind: RadioMultiplayerSourceKind? = nil,
        revision: UInt64? = nil,
        startSample: Int64? = nil,
        assetId: String? = nil,
        mime: String? = nil,
        loop: Bool? = nil,
        durationSeconds: Double? = nil,
        seekOffsetSeconds: Double? = nil,
        codec: RadioMultiplayerLiveCodec? = nil,
        sampleRate: Int? = nil,
        channels: Int? = nil,
        bitrateKbps: Int? = nil
    ) {
        self.kind = kind
        self.revision = revision
        self.startSample = startSample
        self.assetId = assetId
        self.mime = mime
        self.loop = loop
        self.durationSeconds = durationSeconds
        self.seekOffsetSeconds = seekOffsetSeconds
        self.codec = codec
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitrateKbps = bitrateKbps
    }

    public func apply(to source: inout RadioMultiplayerTxSourceDescriptor) {
        if let kind { source.kind = kind }
        if let revision { source.revision = revision }
        if let startSample { source.startSample = startSample }
        if let assetId { source.assetId = assetId }
        if let mime { source.mime = mime }
        if let loop { source.loop = loop }
        if let durationSeconds { source.durationSeconds = durationSeconds }
        if let seekOffsetSeconds { source.seekOffsetSeconds = seekOffsetSeconds }
        if let codec { source.codec = codec }
        if let sampleRate { source.sampleRate = sampleRate }
        if let channels { source.channels = channels }
        if let bitrateKbps { source.bitrateKbps = bitrateKbps }
    }
}

public struct RadioMultiplayerTxPatchBody: Codable, Equatable, Sendable {
    public var label: String?
    public var tx: RadioMultiplayerTxFieldsPatch?
    public var source: RadioMultiplayerSourcePatch?

    public init(
        label: String? = nil,
        tx: RadioMultiplayerTxFieldsPatch? = nil,
        source: RadioMultiplayerSourcePatch? = nil
    ) {
        self.label = label
        self.tx = tx
        self.source = source
    }
}

public struct RadioMultiplayerTxPatchRequest: Codable, Equatable, Sendable {
    public var id: UUID
    public var revision: UInt64?
    public var patch: RadioMultiplayerTxPatchBody

    public init(id: UUID, revision: UInt64? = nil, patch: RadioMultiplayerTxPatchBody) {
        self.id = id
        self.revision = revision
        self.patch = patch
    }
}

public struct RadioMultiplayerTxRemovePayload: Codable, Equatable, Sendable {
    public var id: UUID
    public init(id: UUID) { self.id = id }
}

public struct RadioMultiplayerInterfererUpsertRequest: Codable, Equatable, Sendable {
    public var id: UUID?
    public var interferer: RadioSceneInterferer

    public init(id: UUID? = nil, interferer: RadioSceneInterferer) {
        self.id = id
        self.interferer = interferer
    }
}

public struct RadioMultiplayerInterfererRemovePayload: Codable, Equatable, Sendable {
    public var id: UUID
    public init(id: UUID) { self.id = id }
}

public struct RadioMultiplayerRxInterestPayload: Codable, Equatable, Sendable {
    public var windows: [RadioMultiplayerRxInterestWindow]
    public init(windows: [RadioMultiplayerRxInterestWindow]) { self.windows = windows }
}

public struct RadioMultiplayerClientJoinedPayload: Codable, Equatable, Sendable {
    public var client: RadioMultiplayerClientInfo
    public init(client: RadioMultiplayerClientInfo) { self.client = client }
}

public struct RadioMultiplayerClientLeftPayload: Codable, Equatable, Sendable {
    public var clientId: UUID
    public var clientName: String
    public var removedTxIds: [UUID]
    public var removedInterfererIds: [UUID]
    public var hostClientId: UUID?

    public init(
        clientId: UUID,
        clientName: String,
        removedTxIds: [UUID],
        removedInterfererIds: [UUID] = [],
        hostClientId: UUID? = nil
    ) {
        self.clientId = clientId
        self.clientName = clientName
        self.removedTxIds = removedTxIds
        self.removedInterfererIds = removedInterfererIds
        self.hostClientId = hostClientId
    }
}

public enum RadioMultiplayerErrorCode: String, Codable, Equatable, Sendable {
    case authFailed = "AUTH_FAILED"
    case forbidden = "FORBIDDEN"
    case invalidTx = "INVALID_TX"
    case invalidMessage = "INVALID_MESSAGE"
    case limitExceeded = "LIMIT_EXCEEDED"
    case notFound = "NOT_FOUND"
    case protocolMismatch = "PROTOCOL_MISMATCH"
}

public struct RadioMultiplayerErrorPayload: Codable, Equatable, Sendable {
    public var code: RadioMultiplayerErrorCode
    public var message: String

    public init(code: RadioMultiplayerErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

public struct RadioMultiplayerEmptyPayload: Codable, Equatable, Sendable {
    public init() {}
}

// MARK: - Media-Plane 40-byte ALMP Binary Frame

public struct RadioMultiplayerLiveAudioFlags: OptionSet, Equatable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let stereo = RadioMultiplayerLiveAudioFlags(rawValue: 1 << 0)
    public static let discontinuity = RadioMultiplayerLiveAudioFlags(rawValue: 1 << 1)
    public static let endOfStream = RadioMultiplayerLiveAudioFlags(rawValue: 1 << 2)
}

/// 40-byte little-endian ALMP live audio binary frame defined in `Docs/Radio-Multiplayer-Protocol.md`.
public struct RadioMultiplayerLiveAudioFrame: Equatable, Sendable {
    public static let headerSize = 40
    public static let magic: (UInt8, UInt8, UInt8, UInt8) = (0x41, 0x4C, 0x4D, 0x50) // "ALMP"
    public static let frameTypeLiveAudio: UInt8 = 1

    public var codec: RadioMultiplayerLiveCodec
    public var flags: RadioMultiplayerLiveAudioFlags
    public var txId: UUID
    public var seq: UInt32
    public var serverSample: Int64
    public var payload: Data

    public init(
        codec: RadioMultiplayerLiveCodec,
        flags: RadioMultiplayerLiveAudioFlags = [],
        txId: UUID,
        seq: UInt32,
        serverSample: Int64,
        payload: Data
    ) {
        self.codec = codec
        self.flags = flags
        self.txId = txId
        self.seq = seq
        self.serverSample = serverSample
        self.payload = payload
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.headerSize + payload.count)
        data.append(contentsOf: [Self.magic.0, Self.magic.1, Self.magic.2, Self.magic.3])
        data.append(UInt8(RadioMultiplayerProtocol.version))
        data.append(Self.frameTypeLiveAudio)
        data.append(codec.wireByte)
        data.append(flags.rawValue)

        let uuidBytes = txId.uuid
        data.append(contentsOf: [
            uuidBytes.0, uuidBytes.1, uuidBytes.2, uuidBytes.3,
            uuidBytes.4, uuidBytes.5, uuidBytes.6, uuidBytes.7,
            uuidBytes.8, uuidBytes.9, uuidBytes.10, uuidBytes.11,
            uuidBytes.12, uuidBytes.13, uuidBytes.14, uuidBytes.15
        ])

        var seqLE = seq.littleEndian
        withUnsafeBytes(of: &seqLE) { data.append(contentsOf: $0) }
        var sampleLE = serverSample.littleEndian
        withUnsafeBytes(of: &sampleLE) { data.append(contentsOf: $0) }
        var lenLE = UInt32(payload.count).littleEndian
        withUnsafeBytes(of: &lenLE) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }

    public static func decode(_ data: Data) -> RadioMultiplayerLiveAudioFrame? {
        guard data.count >= headerSize else { return nil }
        return data.withUnsafeBytes { raw -> RadioMultiplayerLiveAudioFrame? in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard bytes[0] == magic.0, bytes[1] == magic.1, bytes[2] == magic.2, bytes[3] == magic.3,
                  bytes[4] == UInt8(RadioMultiplayerProtocol.version),
                  bytes[5] == frameTypeLiveAudio,
                  let codec = RadioMultiplayerLiveCodec(wireByte: bytes[6]) else {
                return nil
            }
            let flags = RadioMultiplayerLiveAudioFlags(rawValue: bytes[7])
            let uuidTuple: uuid_t = (
                bytes[8], bytes[9], bytes[10], bytes[11],
                bytes[12], bytes[13], bytes[14], bytes[15],
                bytes[16], bytes[17], bytes[18], bytes[19],
                bytes[20], bytes[21], bytes[22], bytes[23]
            )
            let txId = UUID(uuid: uuidTuple)
            let seq = UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 24, as: UInt32.self))
            let serverSample = Int64(littleEndian: raw.loadUnaligned(fromByteOffset: 28, as: Int64.self))
            let payloadLen = Int(UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 36, as: UInt32.self)))
            guard payloadLen <= RadioMultiplayerProtocol.maxLiveAudioPayloadBytes,
                  data.count == headerSize + payloadLen else {
                return nil
            }
            let payload = data.subdata(in: headerSize..<(headerSize + payloadLen))
            return RadioMultiplayerLiveAudioFrame(
                codec: codec,
                flags: flags,
                txId: txId,
                seq: seq,
                serverSample: serverSample,
                payload: payload
            )
        }
    }
}

// MARK: - 16-Slot Client Mapping Helper

public enum RadioMultiplayerSlotMapper {
    /// Selects up to `maxSlots` (default 16) transmitters for local DSP simulation:
    /// 1. Locally owned transmitters first.
    /// 2. Remote enabled transmitters falling inside any local RX ±384 kHz window,
    ///    ordered by rough estimated received field strength.
    /// 3. Remaining remote transmitters if slots are still available.
    public static func selectActiveTransmitters(
        from all: [RadioMultiplayerTransmitterDescriptor],
        ownedBy localClientId: UUID,
        receivers: [RadioSceneRX],
        halfSpanHz: Double = RadioSceneSettings.sampleRate * 0.5,
        maxSlots: Int = RadioSceneSettings.transmitterSlots
    ) -> [RadioMultiplayerTransmitterDescriptor] {
        guard all.count > maxSlots else { return all }
        let owned = all.filter { $0.ownerClientId == localClientId }
        if owned.count >= maxSlots {
            return Array(owned.prefix(maxSlots))
        }
        let remote = all.filter { $0.ownerClientId != localClientId }
        let enabledReceivers = receivers.filter(\.enabled)
        let refReceivers = enabledReceivers.isEmpty ? receivers : enabledReceivers

        func score(_ desc: RadioMultiplayerTransmitterDescriptor) -> (inBand: Int, enabled: Int, estDB: Double) {
            let isInBand = refReceivers.contains { abs(desc.tx.carrierHz - $0.tuningHz) <= halfSpanHz }
            let bestDB: Double = refReceivers.map { rx in
                let dx = desc.tx.positionKm - rx.positionKm
                let dy = desc.tx.positionYKm - rx.positionYKm
                let dist = max(0.25, hypot(dx, dy))
                return Double(desc.tx.powerDBm) - 20.0 * log10(dist)
            }.max() ?? Double(desc.tx.powerDBm)
            return (isInBand ? 1 : 0, desc.tx.enabled ? 1 : 0, bestDB)
        }

        let rankedRemote = remote.sorted { lhs, rhs in
            let a = score(lhs), b = score(rhs)
            if a.inBand != b.inBand { return a.inBand > b.inBand }
            if a.enabled != b.enabled { return a.enabled > b.enabled }
            if a.estDB != b.estDB { return a.estDB > b.estDB }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        return owned + rankedRemote.prefix(maxSlots - owned.count)
    }
}
