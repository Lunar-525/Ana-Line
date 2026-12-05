import Foundation
import Accelerate

public enum LoRaSpreadingFactor: Int, CaseIterable, Codable, Sendable {
    case sf7 = 7
    case sf8 = 8
    case sf9 = 9
    case sf10 = 10

    public var label: String { "SF\(rawValue)" }
    public var symbolCount: Int { 1 << rawValue }
}

public enum LoRaBandwidth: Int, CaseIterable, Codable, Sendable {
    case bw64k = 64_000
    case bw128k = 128_000

    public var label: String { "\(rawValue / 1000) kHz" }
    public var hz: Double { Double(rawValue) }
}

public struct LoRaSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 8 // 384 kHz IQ sample rate
    public var spreadingFactor: LoRaSpreadingFactor = .sf7
    public var bandwidth: LoRaBandwidth = .bw128k
    public var payload: String = "ANA-LINE LORA CSS 73"
    public var repeatIntervalSeconds: Double = 2.5
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              oversampling == 8,
              payload.count <= 64,
              repeatIntervalSeconds.isFinite, (0.8...30.0).contains(repeatIntervalSeconds),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + bandwidth.hz * 0.55 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...4).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public enum LoRaDecodePhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case preamble = "PRE"
    case sfd = "SFD"
    case payload = "RX"
}

public struct LoRaSymbolEvent: Sendable, Equatable, Identifiable {
    public let id: Int
    public let index: Int
    public let kind: String // "PRE", "SFD", "SYM"
    public let symbol: Int
    public let snrDB: Float

    public init(id: Int, index: Int, kind: String, symbol: Int, snrDB: Float) {
        self.id = id
        self.index = index
        self.kind = kind
        self.symbol = symbol
        self.snrDB = snrDB
    }
}

public struct LoRaPacket: Sendable, Equatable, Identifiable {
    public let id: Int
    public let payload: String
    public let snrDB: Float
    public let crcValid: Bool
    public let spreadingFactor: Int

    public var summary: String {
        let snrStr = String(format: "%+.1f dB", snrDB)
        return "[\(snrStr)] \(payload)"
    }

    public init(id: Int, payload: String, snrDB: Float, crcValid: Bool, spreadingFactor: Int) {
        self.id = id
        self.payload = payload
        self.snrDB = snrDB
        self.crcValid = crcValid
        self.spreadingFactor = spreadingFactor
    }
}

public struct LoRaDecodeSnapshot: Sendable, Equatable {
    public let packets: [LoRaPacket]
    public let latestSummary: String
    public let phase: LoRaDecodePhase
    public let snrDB: Float
    public let preambleCount: Int
    public let validPacketCount: Int
    public let crcErrorCount: Int
    public let recentSymbols: [LoRaSymbolEvent]

    public init(packets: [LoRaPacket] = [], latestSummary: String = "", phase: LoRaDecodePhase = .idle,
                snrDB: Float = -20, preambleCount: Int = 0, validPacketCount: Int = 0,
                crcErrorCount: Int = 0, recentSymbols: [LoRaSymbolEvent] = []) {
        self.packets = packets
        self.latestSummary = latestSummary
        self.phase = phase
        self.snrDB = snrDB
        self.preambleCount = preambleCount
        self.validPacketCount = validPacketCount
        self.crcErrorCount = crcErrorCount
        self.recentSymbols = recentSymbols
    }
}

/// LoRa Chirp Spread Spectrum (CSS) packet packer, CRC-8, and reference chirp generator.
public enum LoRaCodec {
    public static let preambleSymbols = 8
    public static let sfdSymbols = 2

    public static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 {
                if (crc & 0x80) != 0 {
                    crc = (crc << 1) ^ 0x07
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    /// Encode UTF-8 payload into [len, bytes..., crc8] packed into `sf`-bit CSS symbols.
    public static func encodePayloadSymbols(_ payload: String, sf: Int) -> [Int] {
        let utf8 = Array(payload.utf8.prefix(64))
        var frame: [UInt8] = [UInt8(utf8.count)]
        frame.append(contentsOf: utf8)
        frame.append(crc8(frame))

        var bits: [UInt8] = []
        bits.reserveCapacity(frame.count * 8 + sf)
        for byte in frame {
            for shift in stride(from: 7, through: 0, by: -1) {
                bits.append((byte >> shift) & 1)
            }
        }
        while bits.count % sf != 0 { bits.append(0) }

        var symbols: [Int] = []
        symbols.reserveCapacity(bits.count / sf)
        for start in stride(from: 0, to: bits.count, by: sf) {
            var val = 0
            for i in 0..<sf {
                val = (val << 1) | Int(bits[start + i])
            }
            symbols.append(val)
        }
        return symbols
    }

    /// Decode `sf`-bit CSS symbols back into payload bytes and verify CRC-8.
    public static func decodePayloadSymbols(_ symbols: [Int], sf: Int) -> (payload: String, crcValid: Bool)? {
        var bits: [UInt8] = []
        bits.reserveCapacity(symbols.count * sf)
        for sym in symbols {
            for shift in stride(from: sf - 1, through: 0, by: -1) {
                bits.append(UInt8((sym >> shift) & 1))
            }
        }
        guard bits.count >= 16 else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(bits.count / 8)
        for start in stride(from: 0, to: (bits.count / 8) * 8, by: 8) {
            var b: UInt8 = 0
            for i in 0..<8 {
                b = (b << 1) | bits[start + i]
            }
            bytes.append(b)
        }
        let len = Int(bytes[0])
        guard len <= 64, bytes.count >= len + 2 else { return nil }
        let body = Array(bytes[0..<(len + 1)])
        let rxCRC = bytes[len + 1]
        let calcCRC = crc8(body)
        let textBytes = bytes[1..<(len + 1)]
        let text = String(bytes: textBytes, encoding: .utf8)
            ?? String(textBytes.map { Character(UnicodeScalar($0)) })
        return (text, rxCRC == calcCRC)
    }

    /// Generate exact discrete-time base up-chirp or down-chirp at chip rate (M samples).
    public static func referenceChirp(sf: Int, down: Bool) -> (i: [Float], q: [Float]) {
        let m = 1 << sf
        var outI = [Float](repeating: 0, count: m)
        var outQ = [Float](repeating: 0, count: m)
        let mD = Double(m)
        for k in 0..<m {
            let kf = Double(k)
            // Exact quadratic phase whose discrete instantaneous frequency sweeps -0.5 -> +0.5
            let phase = Double.pi * (kf * kf / mD - kf) * (down ? -1.0 : 1.0)
            outI[k] = Float(cos(phase))
            outQ[k] = Float(sin(phase))
        }
        return (outI, outQ)
    }

    /// Synthesize one oversampled CSS symbol at `iqSampleRate = 384 kHz` (`osr = iqRate / BW`).
    public static func synthesizeSymbolIQ(symbol: Int, sf: Int, osr: Int, down: Bool) -> (i: [Float], q: [Float]) {
        let m = 1 << sf
        let count = m * osr
        var outI = [Float](repeating: 0, count: count)
        var outQ = [Float](repeating: 0, count: count)
        let mD = Double(m)
        let sD = Double(symbol % m)
        let osrD = Double(osr)
        for n in 0..<count {
            let u = Double(n) / osrD // continuous chip index in [0, M)
            let phase: Double
            if down {
                phase = -Double.pi * (u * u / mD - u)
            } else {
                // Up-chirp cyclically shifted by `symbol`: frequency = ((s + u) mod M)/M - 0.5
                let wrapped = (sD + u).truncatingRemainder(dividingBy: mD)
                // Continuous phase integral: pi*(u^2/M - u) + 2*pi*s*u/M (mod 2*pi matches exact chip samples!)
                _ = wrapped
                phase = Double.pi * (u * u / mD - u) + 2.0 * Double.pi * sD * u / mD
            }
            outI[n] = Float(cos(phase))
            outQ[n] = Float(sin(phase))
        }
        return (outI, outQ)
    }
}

/// LoRa Chirp Spread Spectrum (CSS) transmitter operating at 384 kHz IQ.
public struct LoRaTransmitter: Sendable {
    public let settings: LoRaSettings
    private let frameI: [Float]
    private let frameQ: [Float]
    private let loopLength: Int
    private var loopCursor = 0
    private var cursor: Int64 = 0

    public init(settings: LoRaSettings = LoRaSettings()) throws {
        try settings.validate()
        self.settings = settings
        let sf = settings.spreadingFactor.rawValue
        let osr = max(1, Int((settings.iqSampleRate / settings.bandwidth.hz).rounded()))
        let payloadSyms = LoRaCodec.encodePayloadSymbols(settings.payload, sf: sf)

        var iBuf: [Float] = []
        var qBuf: [Float] = []
        let symLen = (1 << sf) * osr
        iBuf.reserveCapacity((LoRaCodec.preambleSymbols + LoRaCodec.sfdSymbols + payloadSyms.count) * symLen)
        qBuf.reserveCapacity(iBuf.capacity)

        // 8 up-chirp preamble symbols
        let up0 = LoRaCodec.synthesizeSymbolIQ(symbol: 0, sf: sf, osr: osr, down: false)
        for _ in 0..<LoRaCodec.preambleSymbols {
            iBuf.append(contentsOf: up0.i)
            qBuf.append(contentsOf: up0.q)
        }
        // 2 down-chirp SFD symbols
        let down0 = LoRaCodec.synthesizeSymbolIQ(symbol: 0, sf: sf, osr: osr, down: true)
        for _ in 0..<LoRaCodec.sfdSymbols {
            iBuf.append(contentsOf: down0.i)
            qBuf.append(contentsOf: down0.q)
        }
        // Payload CSS symbols
        for sym in payloadSyms {
            let s = LoRaCodec.synthesizeSymbolIQ(symbol: sym, sf: sf, osr: osr, down: false)
            iBuf.append(contentsOf: s.i)
            qBuf.append(contentsOf: s.q)
        }
        self.frameI = iBuf
        self.frameQ = qBuf
        let desiredLoop = Int((settings.repeatIntervalSeconds * settings.iqSampleRate).rounded())
        self.loopLength = max(iBuf.count + symLen * 4, desiredLoop)
    }

    public mutating func transmit(_ pcm: [Float]) throws -> FMIQ {
        guard pcm.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let iqCount = pcm.count * settings.oversampling
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)
        let activeLen = frameI.count
        for idx in 0..<iqCount {
            if loopCursor < activeLen {
                outI[idx] = frameI[loopCursor]
                outQ[idx] = frameQ[loopCursor]
            }
            loopCursor += 1
            if loopCursor >= loopLength { loopCursor = 0 }
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time LoRa CSS FFT de-chirping decoder (Accelerate vDSP radix-2 complex FFT).
public final class LoRaDecoder: @unchecked Sendable {
    public let settings: LoRaSettings
    private let sf: Int
    private let m: Int
    private let log2M: vDSP_Length
    private let fftSetup: FFTSetup
    private let refUpI: [Float]
    private let refUpQ: [Float]
    private let refDownI: [Float]
    private let refDownQ: [Float]

    // Incoming chip-rate buffer
    private var chipI: [Float] = []
    private var chipQ: [Float] = []

    private enum State {
        case search
        case preambleAligned(upCount: Int)
        case sfdSeen(downCount: Int)
        case payload(symbols: [Int], expectedSymbols: Int?, snrAccum: Float)
    }
    private var state: State = .search
    private var lastSearchBin = -1
    private var searchMatchCount = 0

    // Telemetry & decoded packets
    private var phase: LoRaDecodePhase = .idle
    private var latestSNRDB: Float = -20
    private var preambleCount = 0
    private var nextPacketID = 1
    private var nextSymEventID = 1
    private var packets: [LoRaPacket] = []
    private var recentSymbols: [LoRaSymbolEvent] = []
    private var validPacketCount = 0
    private var crcErrorCount = 0

    public init(settings: LoRaSettings) {
        self.settings = settings
        self.sf = settings.spreadingFactor.rawValue
        self.m = 1 << sf
        self.log2M = vDSP_Length(sf)
        self.fftSetup = vDSP_create_fftsetup(self.log2M, FFTRadix(kFFTRadix2))!
        let up = LoRaCodec.referenceChirp(sf: sf, down: false)
        let down = LoRaCodec.referenceChirp(sf: sf, down: true)
        self.refUpI = up.i
        self.refUpQ = up.q
        self.refDownI = down.i
        self.refDownQ = down.q
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    public var snapshot: LoRaDecodeSnapshot {
        LoRaDecodeSnapshot(
            packets: packets,
            latestSummary: packets.last?.summary ?? "",
            phase: phase,
            snrDB: latestSNRDB,
            preambleCount: preambleCount,
            validPacketCount: validPacketCount,
            crcErrorCount: crcErrorCount,
            recentSymbols: recentSymbols
        )
    }

    private func dechirpPeak(offset: Int, down: Bool) -> (bin: Int, ratio: Float, snrDB: Float) {
        var real = [Float](repeating: 0, count: m)
        var imag = [Float](repeating: 0, count: m)
        let rI = down ? refDownI : refUpI
        let rQ = down ? refDownQ : refUpQ
        for k in 0..<m {
            let xI = chipI[offset + k]
            let xQ = chipQ[offset + k]
            // Multiply by conj(ref): (xI + j xQ) * (rI - j rQ)
            real[k] = xI * rI[k] + xQ * rQ[k]
            imag[k] = xQ * rI[k] - xI * rQ[k]
        }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zip(fftSetup, &split, 1, log2M, FFTDirection(kFFTDirection_Forward))
            }
        }
        var maxPow: Float = 0
        var maxBin = 0
        var totalPow: Float = 0
        for k in 0..<m {
            let p = real[k] * real[k] + imag[k] * imag[k]
            totalPow += p
            if p > maxPow {
                maxPow = p
                maxBin = k
            }
        }
        let noisePow = max(1e-12, (totalPow - maxPow) / Float(max(1, m - 1)))
        let ratio = maxPow / noisePow
        // Processing gain of M-point FFT is M -> chip-rate SNR = ratio / M
        let chipSNR = max(1e-4, (ratio - 1.0) / Float(m))
        let snrDB = 10.0 * log10(chipSNR)
        return (maxBin, ratio, snrDB)
    }

    private func recordSymbol(index: Int, kind: String, symbol: Int, snrDB: Float) {
        recentSymbols.append(LoRaSymbolEvent(id: nextSymEventID, index: index, kind: kind, symbol: symbol, snrDB: snrDB))
        nextSymEventID += 1
        if recentSymbols.count > 24 {
            recentSymbols.removeFirst(recentSymbols.count - 24)
        }
    }

    public func processChips(i: [Float], q: [Float]) {
        chipI.append(contentsOf: i)
        chipQ.append(contentsOf: q)

        var consumed = 0
        let threshold: Float = 14.0

        decodeLoop: while chipI.count - consumed >= m {
            switch state {
            case .search:
                let up = dechirpPeak(offset: consumed, down: false)
                if up.ratio > threshold {
                    let diff = min((up.bin - lastSearchBin + m) % m, (lastSearchBin - up.bin + m) % m)
                    if lastSearchBin >= 0 && diff <= 1 {
                        searchMatchCount += 1
                        if searchMatchCount >= 2 {
                            // Align exactly to next symbol boundary!
                            let skip = (m - up.bin) % m
                            let advance = skip == 0 ? m : skip
                            if chipI.count - consumed < advance + m {
                                // Wait for more chips before aligning
                                break decodeLoop
                            }
                            consumed += advance
                            state = .preambleAligned(upCount: 2)
                            phase = .preamble
                            preambleCount = 2
                            latestSNRDB = up.snrDB
                            lastSearchBin = -1
                            searchMatchCount = 0
                            recordSymbol(index: 0, kind: "PRE", symbol: 0, snrDB: up.snrDB)
                            continue
                        }
                    } else {
                        lastSearchBin = up.bin
                        searchMatchCount = 1
                    }
                    consumed += m
                } else {
                    lastSearchBin = -1
                    searchMatchCount = 0
                    phase = .idle
                    consumed += m / 2
                }

            case .preambleAligned(let upCount):
                let up = dechirpPeak(offset: consumed, down: false)
                let down = dechirpPeak(offset: consumed, down: true)
                consumed += m

                if down.ratio > threshold && down.ratio > up.ratio {
                    state = .sfdSeen(downCount: 1)
                    phase = .sfd
                    latestSNRDB = down.snrDB
                    recordSymbol(index: 0, kind: "SFD", symbol: down.bin, snrDB: down.snrDB)
                } else if up.ratio > threshold && (up.bin <= 1 || up.bin >= m - 1) && upCount < 16 {
                    let nextCount = upCount + 1
                    state = .preambleAligned(upCount: nextCount)
                    preambleCount = nextCount
                    latestSNRDB = up.snrDB
                    recordSymbol(index: nextCount, kind: "PRE", symbol: up.bin, snrDB: up.snrDB)
                } else {
                    state = .search
                    phase = .idle
                    preambleCount = 0
                }

            case .sfdSeen(let downCount):
                let down = dechirpPeak(offset: consumed, down: true)
                if downCount < LoRaCodec.sfdSymbols && down.ratio > threshold {
                    consumed += m
                    let nextDown = downCount + 1
                    latestSNRDB = down.snrDB
                    recordSymbol(index: nextDown - 1, kind: "SFD", symbol: down.bin, snrDB: down.snrDB)
                    if nextDown >= LoRaCodec.sfdSymbols {
                        state = .payload(symbols: [], expectedSymbols: nil, snrAccum: down.snrDB)
                        phase = .payload
                    } else {
                        state = .sfdSeen(downCount: nextDown)
                    }
                } else {
                    // Already at payload start
                    state = .payload(symbols: [], expectedSymbols: nil, snrAccum: latestSNRDB)
                    phase = .payload
                }

            case .payload(var symbols, var expectedSymbols, var snrAccum):
                let up = dechirpPeak(offset: consumed, down: false)
                consumed += m
                symbols.append(up.bin)
                snrAccum += up.snrDB
                latestSNRDB = up.snrDB
                recordSymbol(index: symbols.count - 1, kind: "SYM", symbol: up.bin, snrDB: up.snrDB)

                // Once we have >= 8 bits, extract header byte 0 (payload length)
                if expectedSymbols == nil && symbols.count * sf >= 8 {
                    var firstByte = 0
                    var collected = 0
                    for sym in symbols {
                        for shift in stride(from: sf - 1, through: 0, by: -1) {
                            firstByte = (firstByte << 1) | ((sym >> shift) & 1)
                            collected += 1
                            if collected == 8 { break }
                        }
                        if collected == 8 { break }
                    }
                    if firstByte <= 64 {
                        let totalBits = (firstByte + 2) * 8
                        expectedSymbols = (totalBits + sf - 1) / sf
                    } else {
                        // Invalid length header -> abort
                        crcErrorCount += 1
                        state = .search
                        phase = .idle
                        continue
                    }
                }

                if let target = expectedSymbols, symbols.count >= target {
                    let avgSNR = snrAccum / Float(symbols.count + 1)
                    if let decoded = LoRaCodec.decodePayloadSymbols(symbols, sf: sf) {
                        if decoded.crcValid {
                            validPacketCount += 1
                            let pkt = LoRaPacket(
                                id: nextPacketID,
                                payload: decoded.payload,
                                snrDB: avgSNR,
                                crcValid: true,
                                spreadingFactor: sf
                            )
                            nextPacketID += 1
                            packets.append(pkt)
                            if packets.count > 8 { packets.removeFirst(packets.count - 8) }
                        } else {
                            crcErrorCount += 1
                        }
                    } else {
                        crcErrorCount += 1
                    }
                    state = .search
                    phase = .idle
                } else if symbols.count > 120 {
                    state = .search
                    phase = .idle
                } else {
                    state = .payload(symbols: symbols, expectedSymbols: expectedSymbols, snrAccum: snrAccum)
                }
            }
        }

        if consumed > 0 {
            chipI.removeFirst(consumed)
            chipQ.removeFirst(consumed)
        }
    }
}

/// Complete LoRa / CSS receiver at 384 kHz IQ with FFT de-chirp decoder & audible chirp monitor.
public struct LoRaReceiver: Sendable {
    public let settings: LoRaSettings
    private let osr: Int
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var audioPhase = 0.0
    private var cursor: Int64 = 0
    private let decoder: LoRaDecoder

    public var decoded: LoRaDecodeSnapshot { decoder.snapshot }

    public init(settings: LoRaSettings = LoRaSettings()) throws {
        try settings.validate()
        self.settings = settings
        self.osr = max(1, Int((settings.iqSampleRate / settings.bandwidth.hz).rounded()))
        let ifCutoff = min(settings.iqSampleRate * 0.46, settings.bandwidth.hz * 0.56)
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 64)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(6_000, rate: settings.iqSampleRate, radius: 64))
        self.decoder = LoRaDecoder(settings: settings)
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

        // Decimate to chip rate (BW) for FFT de-chirping
        let osr64 = Int64(osr)
        var cI: [Float] = []
        var cQ: [Float] = []
        cI.reserveCapacity(fi.count / osr + 1)
        cQ.reserveCapacity(fi.count / osr + 1)
        for idx in fi.indices where (cursor + Int64(idx)) % osr64 == 0 {
            cI.append(fi[idx])
            cQ.append(fq[idx])
        }
        decoder.processChips(i: cI, q: cQ)

        // Mix low-frequency slice to 1.5 kHz for iconic audible LoRa chirp sweeps
        var audioIQ = [Float](repeating: 0, count: fi.count)
        let bfoStep = 2.0 * Double.pi * 1_500.0 / iqRate
        for n in fi.indices {
            audioIQ[n] = 0.32 * (fi[n] * Float(cos(audioPhase)) - fq[n] * Float(sin(audioPhase)))
            audioPhase = (audioPhase + bfoStep).remainder(dividingBy: 2.0 * .pi)
        }
        let filtered = audioFilter.process(audioIQ)
        let ratio = Int64(settings.oversampling)
        let pcm = filtered.indices.compactMap { (cursor + Int64($0)) % ratio == 0 ? filtered[$0] : nil }
        cursor += Int64(fi.count)
        return pcm
    }
}

public struct LoRaEngine: Sendable {
    public private(set) var transmitter: LoRaTransmitter
    public private(set) var receiver: LoRaReceiver

    public var decoded: LoRaDecodeSnapshot { receiver.decoded }

    public init(settings: LoRaSettings = LoRaSettings()) throws {
        transmitter = try LoRaTransmitter(settings: settings)
        receiver = try LoRaReceiver(settings: settings)
    }

    public mutating func process(_ pcm: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(pcm)
        return try receiver.receive(iq)
    }
}
