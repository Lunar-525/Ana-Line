import Foundation
import Accelerate

public enum FT8SpeedMode: String, CaseIterable, Codable, Sendable {
    case wsjt = "WSJT-X FT8 (6.25 Bd)"
    case standard = "Standard (6.25 Bd)"
    case fast = "Fast Lab (25 Bd)"

    public var shortLabel: String {
        switch self {
        case .wsjt: "FT8"
        case .standard: "Lab 1×"
        case .fast: "Lab 4×"
        }
    }

    public var baudRate: Double {
        switch self {
        case .wsjt, .standard: 6.25
        case .fast: 25.0
        }
    }

    public var toneSpacingHz: Double { baudRate }
    public var bandwidthHz: Double { baudRate * 8.0 }
}

public struct FT8Settings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2 // 96 kHz IQ
    public var speedMode: FT8SpeedMode = .fast
    public var message: String = "CQ BG1ANA OM89"
    public var pitchHz: Double = 1_500.0
    public var repeatIntervalSeconds: Double = 4.5
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    static var sceneDefault: Self {
        var settings = Self()
        settings.speedMode = .wsjt
        return settings
    }

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              oversampling == 2,
              pitchHz.isFinite, (400...2_600).contains(pitchHz),
              message.count <= 16,
              repeatIntervalSeconds.isFinite, (3.5...30.0).contains(repeatIntervalSeconds),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + 400 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...4).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public enum FT8DecodePhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case synced = "COSTAS"
    case decoded = "QSO"
}

public struct FT8Message: Sendable, Equatable, Identifiable {
    public let id: Int
    public let text: String
    public let snrDB: Float
    public let freqOffsetHz: Float
    public let crcValid: Bool

    public var summary: String {
        String(format: "[%+.0f dB] %@", snrDB, text)
    }

    public init(id: Int, text: String, snrDB: Float, freqOffsetHz: Float, crcValid: Bool) {
        self.id = id
        self.text = text
        self.snrDB = snrDB
        self.freqOffsetHz = freqOffsetHz
        self.crcValid = crcValid
    }
}

public struct FT8DecodeSnapshot: Sendable, Equatable {
    public let messages: [FT8Message]
    public let latestSummary: String
    public let phase: FT8DecodePhase
    public let snrDB: Float
    public let toneLevels: [Float] // 8 normalized tone magnitudes T0..T7
    public let validCount: Int
    public let crcErrorCount: Int

    public init(messages: [FT8Message] = [], latestSummary: String = "", phase: FT8DecodePhase = .idle,
                snrDB: Float = -24, toneLevels: [Float] = Array(repeating: 0, count: 8),
                validCount: Int = 0, crcErrorCount: Int = 0) {
        self.messages = messages
        self.latestSummary = latestSummary
        self.phase = phase
        self.snrDB = snrDB
        self.toneLevels = toneLevels
        self.validCount = validCount
        self.crcErrorCount = crcErrorCount
    }
}

/// WSJT-X 79-symbol 8-FSK FT8 framing: 3×7 Costas arrays + 58 Gray-coded data symbols (174 bits w/ Hamming(7,4) FEC + CRC-12).
public enum FT8Codec {
    public static let costas: [Int] = [3, 1, 4, 0, 6, 5, 2]
    public static let totalSymbols = 79
    public static let dataSymbols = 58
    private static let grayEncode: [Int] = [0, 1, 3, 2, 5, 6, 4, 7]
    private static let grayDecode: [Int] = [0, 1, 3, 2, 6, 4, 5, 7]

    public static func crc12(_ bits: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0
        for b in bits {
            let feedback = ((crc >> 11) ^ UInt16(b)) & 1
            crc = (crc << 1) & 0x0FFF
            if feedback != 0 { crc ^= 0x080F }
        }
        return crc
    }

    private static func hamming74Encode(_ nibble: UInt8) -> [UInt8] {
        let d0 = (nibble >> 3) & 1
        let d1 = (nibble >> 2) & 1
        let d2 = (nibble >> 1) & 1
        let d3 = nibble & 1
        let p0 = d0 ^ d1 ^ d3
        let p1 = d0 ^ d2 ^ d3
        let p2 = d1 ^ d2 ^ d3
        return [p0, p1, d0, p2, d1, d2, d3]
    }

    private static func hamming74Decode(_ bits: ArraySlice<UInt8>) -> UInt8 {
        var b = Array(bits)
        guard b.count == 7 else { return 0 }
        let s0 = b[0] ^ b[2] ^ b[4] ^ b[6]
        let s1 = b[1] ^ b[2] ^ b[5] ^ b[6]
        let s2 = b[3] ^ b[4] ^ b[5] ^ b[6]
        let syndrome = Int(s0) | (Int(s1) << 1) | (Int(s2) << 2)
        if syndrome >= 1 && syndrome <= 7 {
            b[syndrome - 1] ^= 1
        }
        return (b[2] << 3) | (b[4] << 2) | (b[5] << 1) | b[6]
    }

    /// Encode up to 14 ASCII characters into the 79 FT8 8-FSK tones (0..7).
    public static func encodeFrame(message: String) -> [Int] {
        let cleaned = message.uppercased()
        var ascii: [UInt8] = cleaned.unicodeScalars.prefix(14).map { s in
            (s.value >= 32 && s.value < 127) ? UInt8(s.value) : 32
        }
        while ascii.count < 14 { ascii.append(32) }

        // Pack 14 × 6-bit (ASCII 32..95) = 84 bits + 12-bit CRC = 96 bits (24 exact nibbles)
        var rawBits: [UInt8] = []
        rawBits.reserveCapacity(96)
        for ch in ascii {
            let v = ch >= 32 && ch <= 95 ? (ch - 32) : 0
            for shift in stride(from: 5, through: 0, by: -1) {
                rawBits.append((v >> shift) & 1)
            }
        }
        let crc = crc12(rawBits)
        for shift in stride(from: 11, through: 0, by: -1) {
            rawBits.append(UInt8((crc >> shift) & 1))
        }
        // 96 bits = 24 nibbles -> Hamming(7,4) -> 168 coded bits -> pad to 174 bits (58 × 3)
        var coded: [UInt8] = []
        coded.reserveCapacity(174)
        for start in stride(from: 0, to: 96, by: 4) {
            let nib = (rawBits[start] << 3) | (rawBits[start + 1] << 2) | (rawBits[start + 2] << 1) | rawBits[start + 3]
            coded.append(contentsOf: hamming74Encode(nib))
        }
        while coded.count < 174 { coded.append(0) }

        // Map 58 × 3-bit groups via Gray code into 8-FSK tones
        var dataTones: [Int] = []
        dataTones.reserveCapacity(58)
        for s in 0..<58 {
            let idx = (Int(coded[s * 3]) << 2) | (Int(coded[s * 3 + 1]) << 1) | Int(coded[s * 3 + 2])
            dataTones.append(grayEncode[idx])
        }

        // Assemble 79-symbol FT8 frame: Costas(7) + Data(29) + Costas(7) + Data(29) + Costas(7)
        var frame: [Int] = []
        frame.reserveCapacity(79)
        frame.append(contentsOf: costas)
        frame.append(contentsOf: dataTones[0..<29])
        frame.append(contentsOf: costas)
        frame.append(contentsOf: dataTones[29..<58])
        frame.append(contentsOf: costas)
        return frame
    }

    /// Decode 58 data tones (0..7) back to 14-char FT8 message and verify CRC-12.
    public static func decodeDataTones(_ dataTones: [Int]) -> (text: String, crcValid: Bool)? {
        guard dataTones.count == 58 else { return nil }
        var coded: [UInt8] = []
        coded.reserveCapacity(174)
        for t in dataTones {
            let v = grayDecode[t & 7]
            coded.append(UInt8((v >> 2) & 1))
            coded.append(UInt8((v >> 1) & 1))
            coded.append(UInt8(v & 1))
        }
        var rawBits: [UInt8] = []
        rawBits.reserveCapacity(96)
        for n in 0..<24 {
            let nib = hamming74Decode(coded[(n * 7)..<(n * 7 + 7)])
            rawBits.append((nib >> 3) & 1)
            rawBits.append((nib >> 2) & 1)
            rawBits.append((nib >> 1) & 1)
            rawBits.append(nib & 1)
        }
        let body = Array(rawBits[0..<84])
        var rxCRC: UInt16 = 0
        for i in 84..<96 {
            rxCRC = (rxCRC << 1) | UInt16(rawBits[i])
        }
        let calcCRC = crc12(body)
        guard rxCRC == calcCRC else { return ("", false) }

        var chars: [Character] = []
        chars.reserveCapacity(14)
        for c in 0..<14 {
            var v: UInt8 = 0
            for b in 0..<6 { v = (v << 1) | body[c * 6 + b] }
            chars.append(Character(UnicodeScalar(32 + v)))
        }
        return (String(chars).trimmingCharacters(in: .whitespaces), true)
    }
}

/// Smooth continuous-phase 8-FSK FT8 transmitter at 96 kHz IQ.
public struct FT8Transmitter: Sendable {
    public let settings: FT8Settings
    private let tones: [Int]
    private let samplesPerSymbol: Int
    private let frameSamples: Int
    private let loopSamples: Int
    private var loopCursor = 0
    private var phase = 0.0
    private var freqSmooth = 0.0
    private var cursor: Int64 = 0

    public init(settings: FT8Settings = FT8Settings()) throws {
        try settings.validate()
        guard settings.speedMode != .wsjt else { throw FMError.invalidSettings }
        self.settings = settings
        self.tones = FT8Codec.encodeFrame(message: settings.message)
        self.samplesPerSymbol = max(1, Int((settings.iqSampleRate / settings.speedMode.baudRate).rounded()))
        self.frameSamples = self.tones.count * self.samplesPerSymbol
        let minLoop = self.frameSamples + self.samplesPerSymbol * 6
        self.loopSamples = max(minLoop, Int((settings.repeatIntervalSeconds * settings.iqSampleRate).rounded()))
    }

    public mutating func transmit(_ pcm: [Float]) throws -> FMIQ {
        guard pcm.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let iqCount = pcm.count * settings.oversampling
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        let iqRate = settings.iqSampleRate
        let spacing = settings.speedMode.toneSpacingHz
        let alpha = min(0.5, 2.0 * Double.pi * (settings.speedMode.baudRate * 2.5) / iqRate)
        let ramp = min(samplesPerSymbol / 4, 480)

        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)
        for idx in 0..<iqCount {
            if loopCursor < frameSamples {
                let symIdx = loopCursor / samplesPerSymbol
                let targetHz = (Double(tones[symIdx]) - 3.5) * spacing
                freqSmooth += (targetHz - freqSmooth) * alpha
                phase = (phase + 2.0 * Double.pi * freqSmooth / iqRate).remainder(dividingBy: 2.0 * .pi)
                var env: Float = 1.0
                if loopCursor < ramp { env = Float(loopCursor) / Float(max(1, ramp)) }
                else if loopCursor >= frameSamples - ramp { env = Float(frameSamples - 1 - loopCursor) / Float(max(1, ramp)) }
                outI[idx] = env * Float(cos(phase))
                outQ[idx] = env * Float(sin(phase))
            }
            loopCursor += 1
            if loopCursor >= loopSamples { loopCursor = 0 }
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: iqRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time FT8 8-FSK FFT spectrogram + 3×7 Costas correlator + Hamming/CRC-12 decoder.
public final class FT8Decoder: @unchecked Sendable {
    public let settings: FT8Settings
    private let decimFactor: Int
    private let fftSize = 32 // exact bin width = baudRate (6.25 Hz or 25 Hz)!
    private let log2N: vDSP_Length = 5
    private let fftSetup: FFTSetup

    // Decimation accumulator (exact boxcar pre-decimation to 32 * baudRate)
    private var accI: Float = 0
    private var accQ: Float = 0
    private var accCount = 0

    // Low-rate complex buffer (2× oversampled in time: hop = 16 samples = 0.5 symbol)
    private var lowI: [Float] = []
    private var lowQ: [Float] = []

    // Sliding half-symbol FFT magnitude history (each entry is 32 bins, bin 0 = DC, centered bins)
    private var specHistory: [[Float]] = []
    private var lastDecodedStep = -1000
    private var stepCounter = 0

    // Telemetry
    private var phase: FT8DecodePhase = .idle
    private var latestSNRDB: Float = -24
    private var latestTones: [Float] = Array(repeating: 0, count: 8)
    private var nextMsgID = 1
    private var messages: [FT8Message] = []
    private var validCount = 0
    private var crcErrorCount = 0

    public init(settings: FT8Settings) {
        self.settings = settings
        // Low rate = 32 * baudRate -> 200 Hz (standard) or 800 Hz (fast).
        // 96_000 / 200 = 480 exact; 96_000 / 800 = 120 exact!
        let lowRate = 32.0 * settings.speedMode.baudRate
        self.decimFactor = max(1, Int((settings.iqSampleRate / lowRate).rounded()))
        self.fftSetup = vDSP_create_fftsetup(self.log2N, FFTRadix(kFFTRadix2))!
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    public var snapshot: FT8DecodeSnapshot {
        FT8DecodeSnapshot(
            messages: messages,
            latestSummary: messages.last?.summary ?? "",
            phase: phase,
            snrDB: latestSNRDB,
            toneLevels: latestTones,
            validCount: validCount,
            crcErrorCount: crcErrorCount
        )
    }

    public func processBasebandIQ(i: [Float], q: [Float]) {
        let invD = 1.0 / Float(decimFactor)
        for n in i.indices {
            accI += i[n]
            accQ += q[n]
            accCount += 1
            if accCount == decimFactor {
                lowI.append(accI * invD)
                lowQ.append(accQ * invD)
                accI = 0; accQ = 0; accCount = 0
            }
        }

        let hop = fftSize / 2 // 0.5 symbol step for crisp time alignment
        while lowI.count >= fftSize {
            let mags = computeCenteredSpectrum()
            lowI.removeFirst(hop)
            lowQ.removeFirst(hop)

            // Center 8 bins (indices 12..19) correspond to tones 0..7 around 0 Hz
            let centerSlice = Array(mags[12..<20])
            let peak = centerSlice.max() ?? 1e-6
            latestTones = centerSlice.map { min(1, $0 / max(1e-4, peak)) }

            specHistory.append(mags)
            stepCounter += 1
            let neededSteps = (FT8Codec.totalSymbols - 1) * 2 + 1 // 157 half-symbol frames
            if specHistory.count > neededSteps {
                specHistory.removeFirst(specHistory.count - neededSteps)
            }
            if specHistory.count == neededSteps && (stepCounter - lastDecodedStep) >= 40 {
                tryDecodeLatestWindow()
            }
        }
    }

    private func computeCenteredSpectrum() -> [Float] {
        var real = [Float](repeating: 0, count: fftSize)
        var imag = [Float](repeating: 0, count: fftSize)
        // Shift by +0.5 bin (exp(j*pi*n/N)) so the 8 symmetric tones (-3.5..+3.5 bins) land cleanly on integer bins!
        for n in 0..<fftSize {
            let angle = Double.pi * Double(n) / Double(fftSize)
            let c = Float(cos(angle)), s = Float(sin(angle))
            let x = lowI[n], y = lowQ[n]
            real[n] = x * c - y * s
            imag[n] = x * s + y * c
        }
        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                vDSP_fft_zip(fftSetup, &split, 1, log2N, FFTDirection(kFFTDirection_Forward))
            }
        }
        // FFT shift so bin 16 is DC, and tones 0..7 (-3.5..+3.5 + 0.5 = -3..+4) sit at bins 13..20
        var shifted = [Float](repeating: 0, count: fftSize)
        let half = fftSize / 2
        for k in 0..<fftSize {
            let src = (k + half) % fftSize
            shifted[k] = hypot(real[src], imag[src])
        }
        return shifted
    }

    private func tryDecodeLatestWindow() {
        // Search frequency base bin around nominal 13 (allow ±4 bins tuning tolerance!)
        var bestScore: Float = 0
        var bestBaseBin = 13
        var bestNoise: Float = 1e-6

        let costasOffsets = [0, 36, 72]
        for baseBin in 9...17 {
            var sigSum: Float = 0
            var noiseSum: Float = 0
            var noiseCount = 0
            for startSym in costasOffsets {
                for j in 0..<7 {
                    let row = specHistory[(startSym + j) * 2]
                    let target = baseBin + FT8Codec.costas[j]
                    sigSum += row[target]
                    for t in 0..<8 where t != FT8Codec.costas[j] {
                        noiseSum += row[baseBin + t]
                        noiseCount += 1
                    }
                }
            }
            let avgSig = sigSum / 21.0
            let avgNoise = max(1e-6, noiseSum / Float(max(1, noiseCount)))
            let ratio = avgSig / avgNoise
            if ratio > bestScore {
                bestScore = ratio
                bestBaseBin = baseBin
                bestNoise = avgNoise
            }
        }

        guard bestScore > 2.4 else {
            if phase != .decoded { phase = .idle }
            return
        }
        phase = .synced

        // Extract 58 data symbols (symbols 7..35 and 43..71)
        var dataTones: [Int] = []
        dataTones.reserveCapacity(58)
        var dataSigSum: Float = 0
        for sym in 0..<FT8Codec.totalSymbols {
            if (sym >= 0 && sym < 7) || (sym >= 36 && sym < 43) || (sym >= 72 && sym < 79) { continue }
            let row = specHistory[sym * 2]
            var bestT = 0
            var bestMag: Float = -1
            for t in 0..<8 {
                let m = row[bestBaseBin + t]
                if m > bestMag { bestMag = m; bestT = t }
            }
            dataTones.append(bestT)
            dataSigSum += bestMag
        }

        let avgSig = dataSigSum / 58.0
        let snrLinear = max(1e-3, (avgSig * avgSig) / max(1e-10, bestNoise * bestNoise) - 1.0)
        // Reference SNR scaled to 2500 Hz audio bandwidth
        let snrDB = 10.0 * log10(snrLinear * Float(settings.speedMode.toneSpacingHz / 2500.0))
        latestSNRDB = snrDB
        let offsetHz = Float(bestBaseBin - 13) * Float(settings.speedMode.toneSpacingHz)

        if let decoded = FT8Codec.decodeDataTones(dataTones) {
            if decoded.crcValid {
                lastDecodedStep = stepCounter
                validCount += 1
                phase = .decoded
                let msg = FT8Message(id: nextMsgID, text: decoded.text, snrDB: snrDB, freqOffsetHz: offsetHz, crcValid: true)
                nextMsgID += 1
                messages.append(msg)
                if messages.count > 8 { messages.removeFirst(messages.count - 8) }
            } else {
                crcErrorCount += 1
            }
        }
    }
}

public struct FT8Receiver: Sendable {
    public let settings: FT8Settings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var bfoPhase = 0.0
    private var cursor: Int64 = 0
    private let decoder: FT8Decoder

    public var decoded: FT8DecodeSnapshot { decoder.snapshot }

    public init(settings: FT8Settings = FT8Settings()) throws {
        try settings.validate()
        guard settings.speedMode != .wsjt else { throw FMError.invalidSettings }
        self.settings = settings
        let ifHalfBW = max(180.0, settings.speedMode.bandwidthHz * 1.6)
        let k = TVSoundFilterDesign.lowpass(ifHalfBW, rate: settings.iqSampleRate, radius: 192)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            settings.pitchHz + ifHalfBW + 200,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = FT8Decoder(settings: settings)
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

        let fi = ifI.process(tunedI)
        let fq = ifQ.process(tunedQ)
        decoder.processBasebandIQ(i: fi, q: fq)

        var audioIQ = [Float](repeating: 0, count: fi.count)
        let bfoStep = 2.0 * Double.pi * settings.pitchHz / settings.iqSampleRate
        for n in fi.indices {
            audioIQ[n] = 0.35 * (fi[n] * Float(cos(bfoPhase)) - fq[n] * Float(sin(bfoPhase)))
            bfoPhase = (bfoPhase + bfoStep).remainder(dividingBy: 2.0 * .pi)
        }
        let filtered = audioFilter.process(audioIQ)
        let ratio = Int64(settings.oversampling)
        let pcm = filtered.indices.compactMap { (cursor + Int64($0)) % ratio == 0 ? filtered[$0] : nil }
        cursor += Int64(fi.count)
        return pcm
    }
}

public struct FT8Engine: Sendable {
    public private(set) var transmitter: FT8Transmitter
    public private(set) var receiver: FT8Receiver

    public var decoded: FT8DecodeSnapshot { receiver.decoded }

    public init(settings: FT8Settings = FT8Settings()) throws {
        transmitter = try FT8Transmitter(settings: settings)
        receiver = try FT8Receiver(settings: settings)
    }

    public mutating func process(_ pcm: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(pcm)
        return try receiver.receive(iq)
    }
}
