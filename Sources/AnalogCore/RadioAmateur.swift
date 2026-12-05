import CRadioHam
import Foundation

public struct RadioAmateurSettings: Codable, Equatable, Sendable {
    private var messages: [String: String] = [:]
    public init() {}

    /// An empty message selects the protocol's sample message.
    public subscript(mode: RadioSceneMode) -> String {
        get { messages[mode.rawValue] ?? "" }
        set { messages[mode.rawValue] = newValue.isEmpty ? nil : newValue }
    }

    func isValid(for mode: RadioSceneMode) -> Bool {
        let message = self[mode]
        return message.utf8.count <= 200 && message.utf8.allSatisfy { (32...126).contains($0) }
    }

    public static func accepts(_ message: String, for mode: RadioSceneMode) -> Bool {
        var settings = Self()
        settings[mode] = message
        guard RadioAmateurModem.nativeMode(mode) != nil, settings.isValid(for: mode) else { return false }
        return (try? AmateurTXCodec(mode: mode, settings: settings)) != nil
    }
}

public struct RadioAmateurSnapshot: Sendable, Equatable {
    public let text: String
    /// Feld Hell columns, each containing fourteen intensity samples.
    public let raster: [UInt8]
    public let isDecoding: Bool
    public let completedSlots: UInt64
    public let secondsToNextSlot: Int?
    public init(text: String = "", raster: [UInt8] = [], isDecoding: Bool = false,
                completedSlots: UInt64 = 0, secondsToNextSlot: Int? = nil) {
        self.text = text
        self.raster = raster
        self.isDecoding = isDecoding
        self.completedSlots = completedSlots
        self.secondsToNextSlot = secondsToNextSlot
    }
}

enum RadioAmateurModem {
    static let audioRate = 8_000.0
    static let complexRate = 24_000.0

    static func nativeMode(_ mode: RadioSceneMode) -> Int32? {
        switch mode {
        case .ft8: Int32(RADIO_HAM_FT8)
        case .ft4: Int32(RADIO_HAM_FT4)
        case .wspr: Int32(RADIO_HAM_WSPR)
        case .jt65: Int32(RADIO_HAM_JT65)
        case .jt9: Int32(RADIO_HAM_JT9)
        case .js8: Int32(RADIO_HAM_JS8)
        case .olivia: Int32(RADIO_HAM_OLIVIA)
        case .contestia: Int32(RADIO_HAM_CONTESTIA)
        case .mfsk16: Int32(RADIO_HAM_MFSK16)
        case .mt63: Int32(RADIO_HAM_MT63)
        case .hellschreiber: Int32(RADIO_HAM_HELL)
        case .thor: Int32(RADIO_HAM_THOR)
        case .dominoex: Int32(RADIO_HAM_DOMINOEX)
        default: nil
        }
    }

    static func usesComplexInput(_ mode: RadioSceneMode) -> Bool { mode == .js8 || mode == .mt63 }

    static func ssbSettings() -> SSBSettings {
        var settings = SSBSettings()
        settings.oversampling = 2
        settings.audioBandwidthHz = 3_500
        return settings
    }
}

public extension RadioSceneMode {
    var amateurSlotSeconds: Double? {
        switch self {
        case .ft4: 7.5
        case .ft8, .js8: 15
        case .jt65, .jt9: 60
        case .wspr: 120
        default: nil
        }
    }

    var isAmateurData: Bool { self != .ft8 && RadioAmateurModem.nativeMode(self) != nil }

    var defaultAmateurMessage: String {
        switch self {
        case .wspr: "K1ABC FN42 30"
        case .ft8, .ft4, .jt65, .jt9: "CQ K1ABC FN42"
        case .js8: "ANA LINE TEST"
        default: "CQ DE ANA LINE 73"
        }
    }
}

// Opaque states are owned by an individual station and used by its DSP work item.
private final class AmateurTXCodec: @unchecked Sendable {
    let handle: OpaquePointer
    init(mode: RadioSceneMode, settings: RadioAmateurSettings, startTime: Double = 0) throws {
        let text = settings[mode].isEmpty ? mode.defaultAmateurMessage : settings[mode]
        guard let native = RadioAmateurModem.nativeMode(mode),
              let handle = text.withCString({ radio_ham_tx_create(native, $0, startTime) }) else {
            throw FMError.invalidSettings
        }
        self.handle = handle
    }
    deinit { radio_ham_tx_destroy(handle) }
}

private final class AmateurRXCodec: @unchecked Sendable {
    let handle: OpaquePointer
    init(mode: RadioSceneMode, startTime: Double = 0) throws {
        guard let native = RadioAmateurModem.nativeMode(mode),
              let handle = radio_ham_rx_create(native, startTime) else { throw FMError.invalidSettings }
        self.handle = handle
    }
    deinit { radio_ham_rx_destroy(handle) }

    func snapshot(includeRaster: Bool, secondsToNextSlot: Int?) -> RadioAmateurSnapshot {
        if includeRaster {
            var pixels = [UInt8](repeating: 0, count: 14 * 300)
            let written = radio_ham_rx_raster(handle, &pixels, Int32(pixels.count))
            return RadioAmateurSnapshot(raster: Array(pixels.prefix(Int(written))))
        }
        var bytes = [UInt8](repeating: 0, count: 8192)
        var status = RadioHamStatus()
        let count = bytes.withUnsafeMutableBytes {
            radio_ham_rx_text(handle, $0.bindMemory(to: CChar.self).baseAddress, Int32($0.count), &status)
        }
        return RadioAmateurSnapshot(text: String(decoding: bytes.prefix(Int(count)), as: UTF8.self),
                                    isDecoding: status.pending > 0, completedSlots: status.completedSlots,
                                    secondsToNextSlot: secondsToNextSlot)
    }
}

struct RadioAmateurTransmitter: Sendable {
    private let codec: AmateurTXCodec
    private var ssb: SSBTransmitter
    private static let resamplingRadius = 24
    private var resampler = TVComplexResampler(inputRate: RadioAmateurModem.audioRate,
                                               outputRate: 48_000, radius: Self.resamplingRadius)
    private var generated: Int64 = 0
    private var buffered: [Float] = []
    private var offset = 0

    init(mode: RadioSceneMode, settings: RadioAmateurSettings, startTime: Double = 0) throws {
        codec = try AmateurTXCodec(mode: mode, settings: settings, startTime: startTime)
        ssb = try SSBTransmitter(settings: RadioAmateurModem.ssbSettings())
    }

    mutating func transmit(count: Int) throws -> FMIQ {
        var audio: [Float] = []
        audio.reserveCapacity(count)
        while audio.count < count {
            if offset == buffered.count {
                var native = [Float](repeating: 0, count: 256)
                guard radio_ham_tx_generate(codec.handle, &native, Int32(native.count)) == Int32(native.count) else {
                    throw FMError.invalidSignal
                }
                // Keep the FIR's right wing within the samples already generated.
                buffered = resampler.process(i: native, q: native, inputStart: generated,
                                             outputStart: (generated - Int64(Self.resamplingRadius)) * 6,
                                             outputCount: native.count * 6).0
                generated += Int64(native.count)
                offset = 0
            }
            let take = min(buffered.count - offset, count - audio.count)
            audio.append(contentsOf: buffered[offset..<(offset + take)])
            offset += take
        }
        return try ssb.transmit(audio)
    }
}

/// Decimates blocks of arbitrary length while retaining a partial input group.
private struct AmateurDecimator: Sendable {
    private var resampler: TVComplexResampler
    private let ratio: Int
    private let delay: Int64
    private var pendingI: [Float] = []
    private var pendingQ: [Float] = []
    private var cursor: Int64 = 0

    init(inputRate: Double, outputRate: Double, radius: Int) {
        ratio = Int(inputRate / outputRate)
        delay = Int64(radius / ratio)
        resampler = TVComplexResampler(inputRate: inputRate, outputRate: outputRate, radius: radius)
    }

    mutating func process(_ i: [Float], _ q: [Float]) -> ([Float], [Float]) {
        pendingI.append(contentsOf: i)
        pendingQ.append(contentsOf: q)
        let count = pendingI.count / ratio
        guard count > 0 else { return ([], []) }
        let used = count * ratio
        // Both radii are exact multiples of the decimation ratio. The offset
        // preserves the complete FIR across input boundaries.
        let result = resampler.process(i: Array(pendingI.prefix(used)), q: Array(pendingQ.prefix(used)),
                                       inputStart: cursor, outputStart: cursor / Int64(ratio) - delay,
                                       outputCount: count)
        pendingI.removeFirst(used)
        pendingQ.removeFirst(used)
        cursor += Int64(used)
        return result
    }
}

struct RadioAmateurReceiver: Sendable {
    private let codec: AmateurRXCodec
    private let mode: RadioSceneMode
    private let startTime: Double
    private var elapsed: Double = 0
    private var ssb: SSBReceiver
    private var decimator: AmateurDecimator
    private let usesComplexInput: Bool
    private var nextSnapshot: Int64 = 0
    private(set) var decoded = RadioAmateurSnapshot()

    init(mode: RadioSceneMode, startTime: Double = 0) throws {
        self.mode = mode
        self.startTime = startTime
        codec = try AmateurRXCodec(mode: mode, startTime: startTime)
        let settings = RadioAmateurModem.ssbSettings()
        ssb = try SSBReceiver(settings: settings)
        usesComplexInput = RadioAmateurModem.usesComplexInput(mode)
        if usesComplexInput {
            decimator = AmateurDecimator(inputRate: settings.iqSampleRate,
                                         outputRate: RadioAmateurModem.complexRate, radius: 8)
        } else {
            decimator = AmateurDecimator(inputRate: 48_000,
                                         outputRate: RadioAmateurModem.audioRate, radius: 48)
        }
    }

    mutating func receive(_ iq: FMIQ) throws -> [Float] {
        let audio = try ssb.receive(iq)
        if usesComplexInput {
            let (i, q) = decimator.process(iq.i, iq.q)
            i.withUnsafeBufferPointer { i in
                q.withUnsafeBufferPointer { q in
                    radio_ham_rx_iq(codec.handle, i.baseAddress, q.baseAddress, Int32(i.count))
                }
            }
        } else {
            let (samples, _) = decimator.process(audio, audio)
            samples.withUnsafeBufferPointer { samples in
                radio_ham_rx_audio(codec.handle, samples.baseAddress, Int32(samples.count))
            }
        }
        elapsed = Double(iq.firstSampleIndex + Int64(iq.i.count)) / iq.sampleRate
        if iq.firstSampleIndex >= nextSnapshot {
            updateSnapshot()
            nextSnapshot = iq.firstSampleIndex + Int64(iq.sampleRate / 10)
        }
        return audio
    }

    mutating func finishDecoding() {
        radio_ham_rx_wait(codec.handle)
        updateSnapshot()
    }

    private mutating func updateSnapshot() {
        let seconds = mode.amateurSlotSeconds.map { period in
            Int(ceil(period - (startTime + elapsed).truncatingRemainder(dividingBy: period)))
        }
        decoded = codec.snapshot(includeRaster: mode == .hellschreiber, secondsToNextSlot: seconds)
    }
}
