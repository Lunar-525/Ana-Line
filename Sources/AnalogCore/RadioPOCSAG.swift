import Foundation

public enum POCSAGBaudRate: Int, CaseIterable, Codable, Sendable {
    case baud512 = 512
    case baud1200 = 1200
    case baud2400 = 2400

    public var label: String { "\(rawValue)" }
    public var rateHz: Double { Double(rawValue) }
}

public enum POCSAGPolarity: String, CaseIterable, Codable, Sendable {
    case normal = "Normal"
    case inverted = "Inverted"
}

public enum POCSAGEncoding: String, CaseIterable, Codable, Sendable {
    case alphanumeric = "Alpha"
    case numeric = "Numeric"
}

public struct POCSAGSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var baudRate: POCSAGBaudRate = .baud1200
    public var deviationHz: Double = 4_500.0
    public var polarity: POCSAGPolarity = .normal
    public var encoding: POCSAGEncoding = .alphanumeric
    public var ric: Int = 1_234_560
    public var functionBits: Int = 3
    public var message: String = "ANA-LINE PAGER TEST 73"
    public var repeatIntervalSeconds: Double = 3.5
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              deviationHz.isFinite, (2_000...6_500).contains(deviationHz),
              (0...2_097_151).contains(ric),
              (0...3).contains(functionBits),
              message.count <= 160,
              repeatIntervalSeconds.isFinite, (1.0...30.0).contains(repeatIntervalSeconds),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + deviationHz + baudRate.rateHz * 2 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct POCSAGMessage: Sendable, Equatable, Identifiable {
    public let id: Int
    public let ric: Int
    public let functionBits: Int
    public let encoding: POCSAGEncoding
    public let text: String
    public let correctedBitErrors: Int

    public var summary: String {
        let formattedRIC = String(format: "%07d", ric)
        return "[\(formattedRIC) F\(functionBits)] \(text)"
    }

    public init(id: Int, ric: Int, functionBits: Int, encoding: POCSAGEncoding, text: String, correctedBitErrors: Int = 0) {
        self.id = id
        self.ric = ric
        self.functionBits = functionBits
        self.encoding = encoding
        self.text = text
        self.correctedBitErrors = correctedBitErrors
    }
}

public enum POCSAGDecodePhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case preamble = "PRE"
    case synced = "SYNC"
    case receiving = "MSG"
}

public enum POCSAGCodewordKind: String, Sendable, Equatable {
    case sync = "FSC"
    case address = "ADDR"
    case message = "MSG"
    case idle = "IDLE"
    case error = "ERR"
}

public struct POCSAGCodewordEvent: Sendable, Equatable, Identifiable {
    public let id: Int
    public let batchIndex: Int
    public let slot: Int // -1 for FSC, 0...15 for batch codeword slot
    public let rawHex: UInt32
    public let kind: POCSAGCodewordKind
    public let correctedBits: Int
    public let valid: Bool
    public let detail: String

    public var slotLabel: String {
        if slot < 0 { return "FSC" }
        return "F\(slot >> 1).\(slot & 1)"
    }

    public init(id: Int, batchIndex: Int, slot: Int, rawHex: UInt32,
                kind: POCSAGCodewordKind, correctedBits: Int, valid: Bool, detail: String) {
        self.id = id
        self.batchIndex = batchIndex
        self.slot = slot
        self.rawHex = rawHex
        self.kind = kind
        self.correctedBits = correctedBits
        self.valid = valid
        self.detail = detail
    }
}

public struct POCSAGDecodeSnapshot: Sendable, Equatable {
    public let messages: [POCSAGMessage]
    public let latestSummary: String
    public let synced: Bool
    public let signalActive: Bool
    public let totalMessages: Int
    public let totalCorrectedErrors: Int
    public let phase: POCSAGDecodePhase
    public let preambleBits: Int
    public let currentBatch: Int
    public let currentSlot: Int
    public let batchSlots: [POCSAGCodewordKind?]
    public let livePartialText: String
    public let recentCodewords: [POCSAGCodewordEvent]
    public let uncorrectableWords: Int

    public init(messages: [POCSAGMessage] = [], latestSummary: String = "", synced: Bool = false,
                signalActive: Bool = false, totalMessages: Int = 0, totalCorrectedErrors: Int = 0,
                phase: POCSAGDecodePhase = .idle, preambleBits: Int = 0, currentBatch: Int = 0,
                currentSlot: Int = 0, batchSlots: [POCSAGCodewordKind?] = Array(repeating: nil, count: 16),
                livePartialText: String = "", recentCodewords: [POCSAGCodewordEvent] = [],
                uncorrectableWords: Int = 0) {
        self.messages = messages
        self.latestSummary = latestSummary
        self.synced = synced
        self.signalActive = signalActive
        self.totalMessages = totalMessages
        self.totalCorrectedErrors = totalCorrectedErrors
        self.phase = phase
        self.preambleBits = preambleBits
        self.currentBatch = currentBatch
        self.currentSlot = currentSlot
        self.batchSlots = batchSlots
        self.livePartialText = livePartialText
        self.recentCodewords = recentCodewords
        self.uncorrectableWords = uncorrectableWords
    }
}

/// ITU-R M.584 POCSAG BCH(31,21) + even parity codec, batch framing, and NRZ waveform synthesizer.
public enum POCSAGCodec {
    public static let preambleWord: UInt32 = 0xAAAA_AAAA
    public static let preambleWords = 18 // 576 bits
    public static let frameSyncWord: UInt32 = 0x7CD2_15D8
    public static let idleWord: UInt32 = 0x7A89_C197
    private static let bchGenerator: UInt32 = 0x769 // x^10 + x^9 + x^8 + x^6 + x^5 + x^3 + 1

    private static let numericAlphabet: [Character] = [
        "0", "1", "2", "3", "4", "5", "6", "7",
        "8", "9", "*", "U", " ", "-", "]", "["
    ]

    /// Precomputed 10-bit BCH syndrome -> bit position (1...31) for 1-bit error correction.
    private static let syndromeToBitPosition: [Int] = {
        var table = [Int](repeating: -1, count: 1024)
        for bit in 1...31 {
            let errWord: UInt32 = 1 << bit
            let syn = Int(bchSyndrome(errWord))
            if syn > 0 && syn < 1024 {
                table[syn] = bit
            }
        }
        return table
    }()

    public static func bchSyndrome(_ codeword: UInt32) -> UInt32 {
        var reg = codeword >> 1 // top 31 bits (bits 31..1)
        for shift in stride(from: 20, through: 0, by: -1) {
            if (reg & (1 << (shift + 10))) != 0 {
                reg ^= (bchGenerator << shift)
            }
        }
        return reg & 0x3FF
    }

    public static func encodeCodeword(data21: UInt32) -> UInt32 {
        let shifted = (data21 & 0x1F_FFFF) << 11
        let rem = bchSyndrome(shifted)
        var word = shifted | (rem << 1)
        let parity: UInt32 = (word.nonzeroBitCount & 1) == 0 ? 0 : 1
        word |= parity
        return word
    }

    /// Correct up to 1 bit error in a 32-bit POCSAG codeword using BCH(31,21) + even parity.
    public static func decodeCodeword(_ raw: UInt32) -> (word: UInt32, correctedErrors: Int, valid: Bool) {
        let syn = Int(bchSyndrome(raw))
        let evenParity = (raw.nonzeroBitCount & 1) == 0
        if syn == 0 {
            if evenParity {
                return (raw, 0, true)
            } else {
                // Single-bit error in the LSB parity bit itself
                return (raw ^ 1, 1, true)
            }
        }
        let bitPos = syndromeToBitPosition[syn]
        if bitPos >= 1 {
            let corrected = raw ^ (UInt32(1) << bitPos)
            if (corrected.nonzeroBitCount & 1) == 0 {
                return (corrected, 1, true)
            }
        }
        return (raw, 0, false)
    }

    public static func encodeAddressCodeword(ric: Int, functionBits: Int) -> UInt32 {
        let top18 = UInt32((ric >> 3) & 0x3FFFF)
        let fn = UInt32(functionBits & 0x3)
        let data21 = (top18 << 2) | fn // bit 20 == 0 -> Address
        return encodeCodeword(data21: data21)
    }

    public static func encodeMessageCodewords(text: String, encoding: POCSAGEncoding) -> [UInt32] {
        var bits: [UInt8] = []
        switch encoding {
        case .alphanumeric:
            let asciiChars = text.unicodeScalars.map { scalar -> UInt8 in
                scalar.value < 128 ? UInt8(scalar.value) : UInt8(ascii: "?")
            }
            bits.reserveCapacity(asciiChars.count * 7 + 20)
            for ch in asciiChars {
                // 7-bit ASCII transmitted LSB first
                for b in 0..<7 {
                    bits.append((ch >> b) & 1)
                }
            }
        case .numeric:
            let upper = text.uppercased()
            bits.reserveCapacity(upper.count * 4 + 20)
            for ch in upper {
                let nibble: UInt8
                switch ch {
                case "0"..."9": nibble = UInt8(ch.asciiValue! - UInt8(ascii: "0"))
                case "*": nibble = 10
                case "U": nibble = 11
                case " ": nibble = 12
                case "-": nibble = 13
                case "]": nibble = 14
                case "[": nibble = 15
                default: nibble = 12
                }
                for b in 0..<4 {
                    bits.append((nibble >> b) & 1)
                }
            }
            // Pad numeric to 20-bit boundary with spaces (0xC)
            while bits.count % 20 != 0 {
                let spaceNibble: UInt8 = 12
                for b in 0..<4 {
                    bits.append((spaceNibble >> b) & 1)
                }
            }
        }

        guard !bits.isEmpty else { return [] }
        while bits.count % 20 != 0 {
            bits.append(0)
        }

        var words: [UInt32] = []
        words.reserveCapacity(bits.count / 20)
        for chunkStart in stride(from: 0, to: bits.count, by: 20) {
            var payload20: UInt32 = 0
            for i in 0..<20 {
                payload20 = (payload20 << 1) | UInt32(bits[chunkStart + i])
            }
            let data21: UInt32 = (1 << 20) | payload20 // bit 20 == 1 -> Message
            words.append(encodeCodeword(data21: data21))
        }
        return words
    }

    public static func decodeMessageBits(_ bits: [UInt8], encoding: POCSAGEncoding) -> String {
        switch encoding {
        case .alphanumeric:
            var chars: [Character] = []
            chars.reserveCapacity(bits.count / 7)
            var idx = 0
            while idx + 7 <= bits.count {
                var val: UInt8 = 0
                for b in 0..<7 {
                    val |= (bits[idx + b] << b)
                }
                idx += 7
                if val == 0x00 || val == 0x04 { continue } // NUL / EOT padding
                if val >= 0x20 && val <= 0x7E {
                    chars.append(Character(UnicodeScalar(val)))
                } else if val == 0x0A || val == 0x0D {
                    chars.append(" ")
                }
            }
            return String(chars).trimmingCharacters(in: .whitespaces)
        case .numeric:
            var chars: [Character] = []
            chars.reserveCapacity(bits.count / 4)
            var idx = 0
            while idx + 4 <= bits.count {
                var val = 0
                for b in 0..<4 {
                    val |= Int(bits[idx + b]) << b
                }
                idx += 4
                chars.append(numericAlphabet[val & 0x0F])
            }
            return String(chars).trimmingCharacters(in: .whitespaces)
        }
    }

    /// Assemble full POCSAG transmission word stream: 576-bit preamble + 1..N batches (each FSC + 16 codewords).
    public static func encodeTransmissionWords(settings: POCSAGSettings) -> [UInt32] {
        var words: [UInt32] = []
        words.reserveCapacity(preambleWords + 34)
        for _ in 0..<preambleWords {
            words.append(preambleWord)
        }

        let frameIndex = settings.ric & 0x7
        let startSlot = frameIndex * 2
        let addrWord = encodeAddressCodeword(ric: settings.ric, functionBits: settings.functionBits)
        let msgWords = encodeMessageCodewords(text: settings.message, encoding: settings.encoding)
        let payloadWords = [addrWord] + msgWords

        // Pack into batches of 16 codewords, starting at `startSlot` in the first batch.
        var slotQueue: [UInt32] = Array(repeating: idleWord, count: startSlot)
        slotQueue.append(contentsOf: payloadWords)
        // Always trail with at least one Idle codeword so receiver flushes cleanly
        slotQueue.append(idleWord)
        while slotQueue.count % 16 != 0 {
            slotQueue.append(idleWord)
        }

        for batchStart in stride(from: 0, to: slotQueue.count, by: 16) {
            words.append(frameSyncWord)
            words.append(contentsOf: slotQueue[batchStart..<(batchStart + 16)])
        }
        return words
    }

    /// Synthesize 48 kHz baseband NRZ stream (`+1` = bit 1, `-1` = bit 0, `0` = inter-burst idle).
    public static func synthesizeLoopNRZ(settings: POCSAGSettings) -> [Float] {
        let fs = Double(settings.audioSampleRate)
        let samplesPerBit = fs / settings.baudRate.rateHz
        let words = encodeTransmissionWords(settings: settings)
        let totalBits = words.count * 32
        let burstSamples = Int((Double(totalBits) * samplesPerBit).rounded())
        let totalSamples = max(burstSamples + Int(fs * 0.35), Int((settings.repeatIntervalSeconds * fs).rounded()))

        var pcm = [Float](repeating: 0, count: totalSamples)
        for n in 0..<burstSamples {
            let bitIdx = min(totalBits - 1, Int(Double(n) / samplesPerBit))
            let word = words[bitIdx >> 5]
            let bitPos = 31 - (bitIdx & 31) // MSB transmitted first
            let bit = (word >> bitPos) & 1
            pcm[n] = bit == 1 ? 1.0 : -1.0
        }
        return pcm
    }
}

/// 2-FSK POCSAG transmitter (±4.5 kHz deviation, Normal/Inverted polarity, 512/1200/2400 bps).
public struct POCSAGTransmitter: Sendable {
    public let settings: POCSAGSettings
    private var interpFilter: TelevisionFIR
    private var shapeState: Float = 0
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: POCSAGSettings = POCSAGSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let shapeCutoff = min(Double(settings.audioSampleRate) * 0.42, max(1_400, settings.baudRate.rateHz * 1.6))
        let k = TVSoundFilterDesign.lowpass(shapeCutoff, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(k)
    }

    public mutating func transmit(_ nrzPCM: [Float]) throws -> FMIQ {
        guard nrzPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = nrzPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        let alpha = Float(min(0.85, 2.0 * Double.pi * (settings.baudRate.rateHz * 1.25) / Double(settings.audioSampleRate)))
        var up = [Float](repeating: 0, count: iqCount)
        for i in nrzPCM.indices {
            shapeState += (nrzPCM[i] - shapeState) * alpha
            up[i * ratio] = shapeState
        }

        let shaped = interpFilter.process(up)
        let iqRate = settings.iqSampleRate
        // ITU-R M.584 Normal polarity: bit 1 (+1) -> -4.5 kHz, bit 0 (-1) -> +4.5 kHz
        let polaritySign = settings.polarity == .normal ? -1.0 : 1.0
        let kf = polaritySign * 2.0 * Double.pi * settings.deviationHz / iqRate

        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)
        for idx in 0..<iqCount {
            let clamped = max(-1.2, min(1.2, Double(shaped[idx])))
            phase = (phase + kf * clamped).remainder(dividingBy: 2.0 * .pi)
            outI[idx] = Float(cos(phase))
            outQ[idx] = Float(sin(phase))
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: iqRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time POCSAG 512/1200/2400 bps DPLL + frame sync + BCH(31,21) batch decoder.
public struct POCSAGDecoder: Sendable {
    public let settings: POCSAGSettings
    private let sampleRate: Double
    private let samplesPerBit: Double
    private let lpfAlpha: Double

    // Baseband data filter & DPLL
    private var filt = 0.0
    private var prevFilt = 0.0
    private var env = 0.0
    private var pllPhase = 0.0

    // Framing state
    private var bitReg: UInt32 = 0
    private var synced = false
    private var bitCounter = 0
    private var slotInBatch = 0 // 0...15, 16 expects next FSC
    private var lastBit: UInt32 = 0
    private var preambleBits = 0
    private var currentBatch = 0
    private var batchSlots: [POCSAGCodewordKind?] = Array(repeating: nil, count: 16)
    private var nextEventID = 1
    private var recentCodewords: [POCSAGCodewordEvent] = []
    private var uncorrectableWords = 0

    // Active message assembly
    private var activeRIC: Int?
    private var activeFunction = 0
    private var activeBits: [UInt8] = []
    private var activeCorrected = 0
    private var livePartialText = ""

    // Decoded message history
    private var nextMsgID = 1
    public private(set) var messages: [POCSAGMessage] = []
    public private(set) var totalMessages = 0
    public private(set) var totalCorrectedErrors = 0

    public init(settings: POCSAGSettings) {
        self.settings = settings
        self.sampleRate = Double(settings.audioSampleRate)
        self.samplesPerBit = sampleRate / settings.baudRate.rateHz
        let fc = settings.baudRate.rateHz * 0.95
        self.lpfAlpha = min(0.9, 2.0 * Double.pi * fc / sampleRate)
    }

    public var snapshot: POCSAGDecodeSnapshot {
        let phase: POCSAGDecodePhase
        if synced {
            phase = activeRIC != nil ? .receiving : .synced
        } else if env > 0.18 && preambleBits >= 16 {
            phase = .preamble
        } else {
            phase = .idle
        }
        return POCSAGDecodeSnapshot(
            messages: messages,
            latestSummary: messages.last?.summary ?? "",
            synced: synced,
            signalActive: env > 0.18,
            totalMessages: totalMessages,
            totalCorrectedErrors: totalCorrectedErrors,
            phase: phase,
            preambleBits: min(576, preambleBits),
            currentBatch: currentBatch,
            currentSlot: min(15, slotInBatch),
            batchSlots: batchSlots,
            livePartialText: livePartialText,
            recentCodewords: recentCodewords,
            uncorrectableWords: uncorrectableWords
        )
    }

    public mutating func reset() {
        filt = 0
        prevFilt = 0
        env = 0
        pllPhase = 0
        bitReg = 0
        synced = false
        bitCounter = 0
        slotInBatch = 0
        lastBit = 0
        preambleBits = 0
        currentBatch = 0
        batchSlots = Array(repeating: nil, count: 16)
        recentCodewords.removeAll(keepingCapacity: true)
        uncorrectableWords = 0
        activeRIC = nil
        activeBits.removeAll(keepingCapacity: true)
        activeCorrected = 0
        livePartialText = ""
        messages.removeAll(keepingCapacity: true)
        totalMessages = 0
        totalCorrectedErrors = 0
    }

    private mutating func recordCodeword(slot: Int, raw: UInt32, kind: POCSAGCodewordKind,
                                         corrected: Int, valid: Bool, detail: String) {
        if slot >= 0 && slot < 16 {
            batchSlots[slot] = kind
        }
        recentCodewords.append(POCSAGCodewordEvent(
            id: nextEventID,
            batchIndex: currentBatch,
            slot: slot,
            rawHex: raw,
            kind: kind,
            correctedBits: corrected,
            valid: valid,
            detail: detail
        ))
        nextEventID += 1
        if recentCodewords.count > 24 {
            recentCodewords.removeFirst(recentCodewords.count - 24)
        }
    }

    public mutating func process(_ baseband: [Float]) {
        let phaseStep = 1.0 / samplesPerBit
        let polaritySign = settings.polarity == .normal ? -1.0 : 1.0

        for raw in baseband {
            let x = Double(raw) * polaritySign
            filt += (x - filt) * lpfAlpha
            env += (abs(filt) - env) * 0.01

            // DPLL zero-crossing lock
            if env > 0.15 && ((prevFilt < 0 && filt >= 0) || (prevFilt >= 0 && filt < 0)) {
                if pllPhase < 0 {
                    pllPhase -= 0.25 * (pllPhase + 0.5)
                } else {
                    pllPhase += 0.25 * (0.5 - pllPhase)
                }
            }
            prevFilt = filt

            let prevPll = pllPhase
            pllPhase += phaseStep

            if prevPll < 0 && pllPhase >= 0 {
                let bit: UInt32 = filt >= 0 ? 1 : 0
                if env > 0.15 {
                    consumeBit(bit)
                } else {
                    if synced {
                        flushActiveMessage()
                        synced = false
                        bitCounter = 0
                        slotInBatch = 0
                    }
                    preambleBits = 0
                }
            }

            if pllPhase >= 0.5 {
                pllPhase -= 1.0
            }
        }
    }

    private mutating func consumeBit(_ bit: UInt32) {
        bitReg = (bitReg << 1) | bit

        if !synced {
            if bit != lastBit {
                preambleBits = min(576, preambleBits + 1)
            } else {
                preambleBits = max(0, preambleBits - 4)
            }
            lastBit = bit
            if (bitReg ^ POCSAGCodec.frameSyncWord).nonzeroBitCount <= 1 {
                synced = true
                bitCounter = 0
                slotInBatch = 0
                currentBatch += 1
                batchSlots = Array(repeating: nil, count: 16)
                recordCodeword(slot: -1, raw: bitReg, kind: .sync,
                               corrected: (bitReg ^ POCSAGCodec.frameSyncWord).nonzeroBitCount,
                               valid: true, detail: "SYNC 0x7CD215D8")
            }
            return
        }

        bitCounter += 1
        guard bitCounter == 32 else { return }
        bitCounter = 0

        if slotInBatch == 16 {
            // Expect another FSC to continue consecutive batch
            let fscErr = (bitReg ^ POCSAGCodec.frameSyncWord).nonzeroBitCount
            if fscErr <= 2 {
                slotInBatch = 0
                currentBatch += 1
                batchSlots = Array(repeating: nil, count: 16)
                recordCodeword(slot: -1, raw: bitReg, kind: .sync,
                               corrected: fscErr, valid: true, detail: "SYNC 0x7CD215D8")
            } else {
                flushActiveMessage()
                synced = false
                slotInBatch = 0
                preambleBits = 0
            }
            return
        }

        let currentSlot = slotInBatch
        slotInBatch += 1

        let decoded = POCSAGCodec.decodeCodeword(bitReg)
        guard decoded.valid else {
            uncorrectableWords += 1
            recordCodeword(slot: currentSlot, raw: bitReg, kind: .error,
                           corrected: 0, valid: false, detail: "BCH UNCORR")
            return
        }
        let word = decoded.word

        if word == POCSAGCodec.idleWord {
            recordCodeword(slot: currentSlot, raw: word, kind: .idle,
                           corrected: decoded.correctedErrors, valid: true, detail: "IDLE")
            flushActiveMessage()
            return
        }

        if (word & 0x8000_0000) == 0 {
            // Address codeword
            flushActiveMessage()
            let frame = currentSlot >> 1
            let top18 = Int((word >> 13) & 0x3FFFF)
            let ric = (top18 << 3) | frame
            let fn = Int((word >> 11) & 0x3)
            activeRIC = ric
            activeFunction = fn
            activeBits.removeAll(keepingCapacity: true)
            activeCorrected = decoded.correctedErrors
            let formattedRIC = String(format: "%07d", ric)
            livePartialText = "[\(formattedRIC) F\(fn)] "
            recordCodeword(slot: currentSlot, raw: word, kind: .address,
                           corrected: decoded.correctedErrors, valid: true,
                           detail: "RIC \(formattedRIC) · F\(fn)")
        } else if let ric = activeRIC {
            // Message codeword: extract 20 bits (bits 30..11) MSB first
            activeCorrected += decoded.correctedErrors
            let beforeCount = activeBits.count
            for shift in stride(from: 19, through: 0, by: -1) {
                activeBits.append(UInt8((word >> (shift + 11)) & 1))
            }
            let partial = POCSAGCodec.decodeMessageBits(activeBits, encoding: settings.encoding)
            let formattedRIC = String(format: "%07d", ric)
            livePartialText = "[\(formattedRIC) F\(activeFunction)] \(partial)"
            let prevPartial = POCSAGCodec.decodeMessageBits(Array(activeBits.prefix(beforeCount)), encoding: settings.encoding)
            let delta = partial.count > prevPartial.count ? String(partial.dropFirst(prevPartial.count)) : partial
            recordCodeword(slot: currentSlot, raw: word, kind: .message,
                           corrected: decoded.correctedErrors, valid: true,
                           detail: delta.isEmpty ? "20b DATA" : "\"\(delta)\"")
        } else {
            recordCodeword(slot: currentSlot, raw: word, kind: .message,
                           corrected: decoded.correctedErrors, valid: true, detail: "ORPHAN DATA")
        }
    }

    private mutating func flushActiveMessage() {
        guard let ric = activeRIC else { return }
        let enc: POCSAGEncoding = settings.encoding
        let text = activeBits.isEmpty
            ? "(TONE ONLY)"
            : POCSAGCodec.decodeMessageBits(activeBits, encoding: enc)
        let msg = POCSAGMessage(
            id: nextMsgID,
            ric: ric,
            functionBits: activeFunction,
            encoding: enc,
            text: text.isEmpty ? "(EMPTY)" : text,
            correctedBitErrors: activeCorrected
        )
        nextMsgID += 1
        totalMessages += 1
        totalCorrectedErrors += activeCorrected
        messages.append(msg)
        if messages.count > 8 {
            messages.removeFirst(messages.count - 8)
        }
        activeRIC = nil
        activeBits.removeAll(keepingCapacity: true)
        activeCorrected = 0
        livePartialText = ""
    }
}

/// Complete POCSAG receiver: wideband 2-FSK IF filter + polar discriminator + POCSAGDecoder.
public struct POCSAGReceiver: Sendable {
    public let settings: POCSAGSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var prevI: Float = 1
    private var prevQ: Float = 0
    private var tunerPhase = 0.0
    private var cursor: Int64 = 0
    private var decoder: POCSAGDecoder

    public var decoded: POCSAGDecodeSnapshot { decoder.snapshot }

    public init(settings: POCSAGSettings = POCSAGSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, max(8_500, settings.deviationHz + settings.baudRate.rateHz * 2))
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 96)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        let audioCutoff = min(Double(settings.audioSampleRate) * 0.42, max(2_800, settings.baudRate.rateHz * 2.0))
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            audioCutoff,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = POCSAGDecoder(settings: settings)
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
        let scale = Float(iqRate / (2.0 * Double.pi * settings.deviationHz))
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

        let filtered = audioFilter.process(baseband)
        let ratio = Int64(settings.oversampling)
        var decimated: [Float] = []
        decimated.reserveCapacity(filtered.count / settings.oversampling + 1)
        for idx in filtered.indices where (cursor + Int64(idx)) % ratio == 0 {
            decimated.append(filtered[idx])
        }
        cursor += Int64(fi.count)
        decoder.process(decimated)
        return decimated.map { $0 * 0.45 }
    }

    public mutating func resetDecoder() {
        decoder.reset()
    }
}

public struct POCSAGEngine: Sendable {
    public private(set) var transmitter: POCSAGTransmitter
    public private(set) var receiver: POCSAGReceiver

    public var decoded: POCSAGDecodeSnapshot { receiver.decoded }

    public init(settings: POCSAGSettings = POCSAGSettings()) throws {
        transmitter = try POCSAGTransmitter(settings: settings)
        receiver = try POCSAGReceiver(settings: settings)
    }

    public mutating func process(_ nrzPCM: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(nrzPCM)
        return try receiver.receive(iq)
    }
}
