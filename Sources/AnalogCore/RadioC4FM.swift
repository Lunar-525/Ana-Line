import Foundation

public enum C4FMSymbolRate: Int, CaseIterable, Codable, Sendable {
    case baud2400 = 2400 // 4800 bps
    case baud4800 = 4800 // 9600 bps (standard C4FM / DMR / P25)

    public var label: String { "\(rawValue * 2) bps" }
    public var rateHz: Double { Double(rawValue) }
}

public struct C4FMSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    public var symbolRate: C4FMSymbolRate = .baud4800
    public var peakDeviationHz: Double = 2_700.0 // ±2.7 kHz outer (+3/-3), ±0.9 kHz inner (+1/-1)
    public var callsign: String = "BG1ANA"
    public var message: String = "C4FM 9600 BPS 4-FSK DIGITAL TEST"
    public var repeatIntervalSeconds: Double = 2.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              oversampling == 2,
              peakDeviationHz.isFinite, (1_500...5_000).contains(peakDeviationHz),
              callsign.count <= 10,
              message.count <= 120,
              repeatIntervalSeconds.isFinite, (0.8...30.0).contains(repeatIntervalSeconds),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + peakDeviationHz + symbolRate.rateHz * 1.5 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public enum C4FMDecodePhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case synced = "SYNC"
    case receiving = "4FSK"
}

public struct C4FMFrame: Sendable, Equatable, Identifiable {
    public let id: Int
    public let callsign: String
    public let message: String
    public let evmPercent: Float
    public let crcValid: Bool

    public var summary: String {
        "\(callsign): \(message)"
    }

    public init(id: Int, callsign: String, message: String, evmPercent: Float, crcValid: Bool) {
        self.id = id
        self.callsign = callsign
        self.message = message
        self.evmPercent = evmPercent
        self.crcValid = crcValid
    }
}

public struct C4FMDecodeSnapshot: Sendable, Equatable {
    public let frames: [C4FMFrame]
    public let latestSummary: String
    public let phase: C4FMDecodePhase
    public let synced: Bool
    public let evmPercent: Float
    public let recentSoftLevels: [Float] // Last 64 sliced soft symbol levels in ~[-1.3, +1.3]
    public let validFrameCount: Int
    public let crcErrorCount: Int

    public init(frames: [C4FMFrame] = [], latestSummary: String = "", phase: C4FMDecodePhase = .idle,
                synced: Bool = false, evmPercent: Float = 0, recentSoftLevels: [Float] = [],
                validFrameCount: Int = 0, crcErrorCount: Int = 0) {
        self.frames = frames
        self.latestSummary = latestSummary
        self.phase = phase
        self.synced = synced
        self.evmPercent = evmPercent
        self.recentSoftLevels = recentSoftLevels
        self.validFrameCount = validFrameCount
        self.crcErrorCount = crcErrorCount
    }
}

/// 4-FSK / C4FM Gray-coded dibit mapper, 24-symbol frame sync, and CRC-16/CCITT codec.
/// Normalized levels: +3 -> +1.0 (01), +1 -> +1/3 (00), -1 -> -1/3 (10), -3 -> -1.0 (11).
public enum C4FMCodec {
    public static let preambleSymbols: [Int8] = [3, -3, 3, -3, 3, -3, 3, -3, 3, -3, 3, -3, 3, -3, 3, -3]
    /// 20-symbol high-autocorrelation C4FM / P25-inspired 4-FSK frame sync word.
    public static let frameSyncSymbols: [Int8] = [3, 3, 3, 3, 3, -3, 3, 3, -3, -3, 3, 3, -3, -3, -3, -3, 3, -3, 3, -3]

    public static func levelForDibit(_ dibit: UInt8) -> Int8 {
        switch dibit & 0x3 {
        case 0b01:  3
        case 0b00:  1
        case 0b10: -1
        default:   -3 // 0b11
        }
    }

    public static func dibitForLevel(_ soft: Float) -> (dibit: UInt8, ideal: Float) {
        if soft >= 2.0 / 3.0 { return (0b01, 1.0) }
        if soft >= 0.0 { return (0b00, 1.0 / 3.0) }
        if soft >= -2.0 / 3.0 { return (0b10, -1.0 / 3.0) }
        return (0b11, -1.0)
    }

    public static func encodeFrameSymbols(callsign: String, message: String) -> [Int8] {
        var callBytes = Array(callsign.uppercased().utf8.prefix(8))
        while callBytes.count < 8 { callBytes.append(0x20) }
        let msgBytes = Array(message.utf8.prefix(120))
        var bytes: [UInt8] = callBytes
        bytes.append(UInt8(msgBytes.count))
        bytes.append(contentsOf: msgBytes)
        let fcs = APRSAX25Codec.crc16CCITT(bytes)
        bytes.append(UInt8(fcs & 0xFF))
        bytes.append(UInt8((fcs >> 8) & 0xFF))

        var symbols: [Int8] = []
        symbols.reserveCapacity(preambleSymbols.count + frameSyncSymbols.count + bytes.count * 4)
        symbols.append(contentsOf: preambleSymbols)
        symbols.append(contentsOf: frameSyncSymbols)
        for byte in bytes {
            // 4 dibits per byte, MSB first
            symbols.append(levelForDibit((byte >> 6) & 3))
            symbols.append(levelForDibit((byte >> 4) & 3))
            symbols.append(levelForDibit((byte >> 2) & 3))
            symbols.append(levelForDibit(byte & 3))
        }
        return symbols
    }

    public static func decodeFrameBytes(_ bytes: [UInt8], id: Int, evmPercent: Float) -> C4FMFrame? {
        guard bytes.count >= 11 else { return nil }
        let len = Int(bytes[8])
        guard bytes.count == 9 + len + 2 else { return nil }
        let body = Array(bytes[0..<(9 + len)])
        let rxFCS = UInt16(bytes[9 + len]) | (UInt16(bytes[10 + len]) << 8)
        let calcFCS = APRSAX25Codec.crc16CCITT(body)
        guard rxFCS == calcFCS else { return nil }

        let call = (String(bytes: bytes[0..<8], encoding: .utf8) ?? "").trimmingCharacters(in: .whitespaces)
        let msg = String(bytes: bytes[9..<(9 + len)], encoding: .utf8)
            ?? String(bytes[9..<(9 + len)].map { Character(UnicodeScalar($0)) })
        return C4FMFrame(id: id, callsign: call.isEmpty ? "N0CALL" : call, message: msg, evmPercent: evmPercent, crcValid: true)
    }

    /// Synthesize 48 kHz 4-level baseband symbol stream (`±1.0`, `±1/3`, `0` during inter-frame idle).
    public static func synthesizeLoopBaseband(settings: C4FMSettings) -> [Float] {
        let fs = Double(settings.audioSampleRate)
        let samplesPerSym = fs / settings.symbolRate.rateHz // 10.0 at 4800 sym/s, 20.0 at 2400 sym/s
        let syms = encodeFrameSymbols(callsign: settings.callsign, message: settings.message)
        let burstSamples = Int((Double(syms.count) * samplesPerSym).rounded())
        let totalSamples = max(burstSamples + Int(fs * 0.25), Int((settings.repeatIntervalSeconds * fs).rounded()))

        var pcm = [Float](repeating: 0, count: totalSamples)
        for n in 0..<burstSamples {
            let symIdx = min(syms.count - 1, Int(Double(n) / samplesPerSym))
            pcm[n] = Float(syms[symIdx]) / 3.0
        }
        return pcm
    }
}

/// 4-FSK / C4FM pulse-shaped FM transmitter at 96 kHz IQ.
public struct C4FMTransmitter: Sendable {
    public let settings: C4FMSettings
    private var shapeFilter: TelevisionFIR
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: C4FMSettings = C4FMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        // Nyquist-like pulse shaping filter for crisp 4-level eye opening
        let cutoff = min(Double(settings.audioSampleRate) * 0.42, settings.symbolRate.rateHz * 0.95)
        let k = TVSoundFilterDesign.lowpass(cutoff, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.shapeFilter = TelevisionFIR(k)
    }

    public mutating func transmit(_ basebandPCM: [Float]) throws -> FMIQ {
        guard basebandPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = basebandPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in basebandPCM.indices { up[n * ratio] = basebandPCM[n] }
        let shaped = shapeFilter.process(up)
        let iqRate = settings.iqSampleRate
        let kf = 2.0 * Double.pi * settings.peakDeviationHz / iqRate
        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)
        for idx in 0..<iqCount {
            let clamped = max(-1.4, min(1.4, Double(shaped[idx])))
            phase = (phase + kf * clamped).remainder(dividingBy: 2.0 * .pi)
            outI[idx] = Float(cos(phase))
            outQ[idx] = Float(sin(phase))
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: iqRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time 4-FSK / C4FM DPLL + 20-symbol frame sync + 4-level eye/EVM + CRC-16 decoder.
public final class C4FMDecoder: @unchecked Sendable {
    public let settings: C4FMSettings
    private let samplesPerSymbol: Double

    // DPLL symbol timing recovery
    private var pllPhase = 0.0
    private var prevSample: Float = 0
    private var env: Float = 0

    // Frame sync & payload assembly
    private var syncWindow: [Float] = []
    private var synced = false
    private var currentByte: UInt8 = 0
    private var dibitPos = 0
    private var frameBytes: [UInt8] = []
    private var expectedBytes: Int?

    // Eye-diagram & EVM telemetry
    private var recentSoftLevels: [Float] = []
    private var evmSqSmooth: Float = 0
    private var nextFrameID = 1
    private var frames: [C4FMFrame] = []
    private var validFrameCount = 0
    private var crcErrorCount = 0

    public init(settings: C4FMSettings) {
        self.settings = settings
        self.samplesPerSymbol = Double(settings.audioSampleRate) / settings.symbolRate.rateHz
    }

    public var snapshot: C4FMDecodeSnapshot {
        let phase: C4FMDecodePhase = synced ? .receiving : (env > 0.18 ? .synced : .idle)
        let evmPct = min(100, sqrt(max(0, evmSqSmooth)) * 100.0)
        return C4FMDecodeSnapshot(
            frames: frames,
            latestSummary: frames.last?.summary ?? "",
            phase: phase,
            synced: synced,
            evmPercent: evmPct,
            recentSoftLevels: recentSoftLevels,
            validFrameCount: validFrameCount,
            crcErrorCount: crcErrorCount
        )
    }

    public func processBaseband(_ baseband: [Float]) {
        let phaseStep = 1.0 / samplesPerSymbol

        for x in baseband {
            env += (abs(x) - env) * 0.015

            // Zero-crossing DPLL lock (works cleanly on outer +3/-3 preamble and data zero-crossings)
            if env > 0.15 && ((prevSample < 0 && x >= 0) || (prevSample >= 0 && x < 0)) {
                if pllPhase < 0 {
                    pllPhase -= 0.22 * (pllPhase + 0.5)
                } else {
                    pllPhase += 0.22 * (0.5 - pllPhase)
                }
            }
            prevSample = x

            let prevPll = pllPhase
            pllPhase += phaseStep
            if prevPll < 0 && pllPhase >= 0 {
                if env > 0.15 {
                    consumeSymbol(x)
                } else if synced {
                    synced = false
                    frameBytes.removeAll(keepingCapacity: true)
                    expectedBytes = nil
                }
            }
            if pllPhase >= 0.5 {
                pllPhase -= 1.0
            }
        }
    }

    private func consumeSymbol(_ soft: Float) {
        let (dibit, ideal) = C4FMCodec.dibitForLevel(soft)
        let err = soft - ideal
        evmSqSmooth += (err * err - evmSqSmooth) * 0.05

        recentSoftLevels.append(max(-1.4, min(1.4, soft)))
        if recentSoftLevels.count > 64 {
            recentSoftLevels.removeFirst(recentSoftLevels.count - 64)
        }

        if !synced {
            syncWindow.append(soft)
            let syncLen = C4FMCodec.frameSyncSymbols.count
            if syncWindow.count > syncLen {
                syncWindow.removeFirst(syncWindow.count - syncLen)
            }
            if syncWindow.count == syncLen {
                var corr: Float = 0
                for i in 0..<syncLen {
                    let target = Float(C4FMCodec.frameSyncSymbols[i]) / 3.0
                    corr += syncWindow[i] * target
                }
                // Perfect correlation = 20.0; trigger above 14.5
                if corr > 14.5 {
                    synced = true
                    currentByte = 0
                    dibitPos = 0
                    frameBytes.removeAll(keepingCapacity: true)
                    expectedBytes = nil
                    syncWindow.removeAll(keepingCapacity: true)
                }
            }
            return
        }

        currentByte = (currentByte << 2) | dibit
        dibitPos += 1
        if dibitPos == 4 {
            frameBytes.append(currentByte)
            currentByte = 0
            dibitPos = 0

            if frameBytes.count == 9 {
                let len = Int(frameBytes[8])
                if len <= 120 {
                    expectedBytes = 9 + len + 2
                } else {
                    crcErrorCount += 1
                    synced = false
                    frameBytes.removeAll(keepingCapacity: true)
                    expectedBytes = nil
                    return
                }
            }

            if let target = expectedBytes, frameBytes.count >= target {
                let evmPct = min(100, sqrt(max(0, evmSqSmooth)) * 100.0)
                if let frame = C4FMCodec.decodeFrameBytes(frameBytes, id: nextFrameID, evmPercent: evmPct) {
                    nextFrameID += 1
                    validFrameCount += 1
                    frames.append(frame)
                    if frames.count > 8 { frames.removeFirst(frames.count - 8) }
                } else {
                    crcErrorCount += 1
                }
                synced = false
                frameBytes.removeAll(keepingCapacity: true)
                expectedBytes = nil
            }
        }
    }
}

public struct C4FMReceiver: Sendable {
    public let settings: C4FMSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var matchedFilter: TelevisionFIR
    private var prevI: Float = 1
    private var prevQ: Float = 0
    private var tunerPhase = 0.0
    private var cursor: Int64 = 0
    private let decoder: C4FMDecoder

    public var decoded: C4FMDecodeSnapshot { decoder.snapshot }

    public init(settings: C4FMSettings = C4FMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, max(6_250, settings.peakDeviationHz + settings.symbolRate.rateHz * 1.1))
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 96)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        let matchCutoff = min(Double(settings.audioSampleRate) * 0.42, settings.symbolRate.rateHz * 0.95)
        self.matchedFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            matchCutoff,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = C4FMDecoder(settings: settings)
    }

    public mutating func receive(_ iq: FMIQ) throws -> [Float] {
        guard iq.sampleRate == settings.iqSampleRate, iq.i.count == iq.q.count,
              iq.i.allSatisfy(\.isFinite), iq.q.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        guard iq.firstSampleIndex == cursor else { throw FMError.discontinuity }
        guard !iq.i.isEmpty else { return [] }

        var tunedI = iq.i, tunedQ = iq.q
        let iqRate = settings.iqSampleRate
        let shiftInc = -2.0 * Double.pi * settings.tuningOffsetHz / iqRate
        if settings.tuningOffsetHz != 0 {
            for idx in tunedI.indices {
                let a = Double(tunedI[idx]), b = Double(tunedQ[idx])
                let c = cos(tunerPhase), sn = sin(tunerPhase)
                tunedI[idx] = Float(a * c - b * sn)
                tunedQ[idx] = Float(a * sn + b * c)
                tunerPhase = (tunerPhase + shiftInc).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let fi = ifI.process(tunedI)
        let fq = ifQ.process(tunedQ)
        let scale = Float(iqRate / (2.0 * Double.pi * settings.peakDeviationHz))
        var baseband = [Float](repeating: 0, count: fi.count)
        for idx in fi.indices {
            let ci = fi[idx], cq = fq[idx]
            let re = ci * prevI + cq * prevQ
            let im = cq * prevI - ci * prevQ
            if ci * ci + cq * cq > 1e-12 {
                prevI = ci; prevQ = cq
            } else {
                prevI = 1; prevQ = 0
            }
            baseband[idx] = max(-2.0, min(2.0, atan2(im, re) * scale))
        }

        let filtered = matchedFilter.process(baseband)
        let ratio = Int64(settings.oversampling)
        var decimated: [Float] = []
        decimated.reserveCapacity(filtered.count / settings.oversampling + 1)
        for idx in filtered.indices where (cursor + Int64(idx)) % ratio == 0 {
            decimated.append(filtered[idx])
        }
        cursor += Int64(fi.count)
        decoder.processBaseband(decimated)
        return decimated.map { $0 * 0.42 }
    }
}

public struct C4FMEngine: Sendable {
    public private(set) var transmitter: C4FMTransmitter
    public private(set) var receiver: C4FMReceiver

    public var decoded: C4FMDecodeSnapshot { receiver.decoded }

    public init(settings: C4FMSettings = C4FMSettings()) throws {
        transmitter = try C4FMTransmitter(settings: settings)
        receiver = try C4FMReceiver(settings: settings)
    }

    public mutating func process(_ basebandPCM: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(basebandPCM)
        return try receiver.receive(iq)
    }
}
