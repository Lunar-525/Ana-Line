import Foundation

public enum PSK31BaudRate: Double, CaseIterable, Codable, Sendable {
    case psk31 = 31.25
    case psk63 = 62.5
    case psk125 = 125.0

    public var label: String {
        switch self {
        case .psk31: "PSK31"
        case .psk63: "PSK63"
        case .psk125: "PSK125"
        }
    }
}

public struct PSK31Settings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var baudRate: PSK31BaudRate = .psk31
    public var pitchHz: Double = 1_000.0
    public var text: String = "CQ CQ DE ANA-LINE PSK31 K "
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              pitchHz.isFinite, (300...2_400).contains(pitchHz),
              text.count <= 200,
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + 500 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct PSK31DecodeSnapshot: Sendable, Equatable {
    public let text: String
    public let phaseQuality: Float
    public let signalLocked: Bool
    public let totalEmittedCharacters: Int

    public init(text: String = "", phaseQuality: Float = 0, signalLocked: Bool = false, totalEmittedCharacters: Int = 0) {
        self.text = text
        self.phaseQuality = phaseQuality
        self.signalLocked = signalLocked
        self.totalEmittedCharacters = totalEmittedCharacters
    }
}

/// Standard G3PLX PSK31 Varicode table & bit-stream codec.
public enum PSK31Varicode {
    private static let encodeTable: [UInt8: String] = [
        0x0A: "11101",      // LF
        0x0D: "11111",      // CR
        0x20: "1",          // Space
        0x21: "111111111",  // !
        0x22: "101011111",  // "
        0x23: "111110101",  // #
        0x24: "111011011",  // $
        0x25: "1011010101", // %
        0x26: "1010111011", // &
        0x27: "101111111",  // '
        0x28: "11111011",   // (
        0x29: "11110111",   // )
        0x2A: "101101111",  // *
        0x2B: "111011111",  // +
        0x2C: "1110101",    // ,
        0x2D: "110101",     // -
        0x2E: "1010111",    // .
        0x2F: "110101111",  // /
        0x30: "10110111",   // 0
        0x31: "10111101",   // 1
        0x32: "11101101",   // 2
        0x33: "11111111",   // 3
        0x34: "101110111",  // 4
        0x35: "101011011",  // 5
        0x36: "101101011",  // 6
        0x37: "110101101",  // 7
        0x38: "110101011",  // 8
        0x39: "110110111",  // 9
        0x3A: "11110101",   // :
        0x3B: "110111101",  // ;
        0x3C: "111101101",  // <
        0x3D: "1010101",    // =
        0x3E: "111010111",  // >
        0x3F: "1010101111", // ?
        0x40: "1010111101", // @
        0x41: "1111101",    // A
        0x42: "11101011",   // B
        0x43: "10101101",   // C
        0x44: "10110101",   // D
        0x45: "1110111",    // E
        0x46: "11011011",   // F
        0x47: "11111101",   // G
        0x48: "101010101",  // H
        0x49: "1111111",    // I
        0x4A: "111111101",  // J
        0x4B: "101111101",  // K
        0x4C: "11010111",   // L
        0x4D: "10111011",   // M
        0x4E: "11011101",   // N
        0x4F: "10101011",   // O
        0x50: "11010101",   // P
        0x51: "111011101",  // Q
        0x52: "10101111",   // R
        0x53: "1101111",    // S
        0x54: "1101101",    // T
        0x55: "101010111",  // U
        0x56: "110110101",  // V
        0x57: "101011101",  // W
        0x58: "101110101",  // X
        0x59: "101111011",  // Y
        0x5A: "1010101101", // Z
        0x5B: "111110111",  // [
        0x5C: "111101111",  // \
        0x5D: "111111011",  // ]
        0x5E: "1010111111", // ^
        0x5F: "101101101",  // _
        0x61: "1011",       // a
        0x62: "1011111",    // b
        0x63: "101111",     // c
        0x64: "101101",     // d
        0x65: "11",         // e
        0x66: "111101",     // f
        0x67: "1011011",    // g
        0x68: "101011",     // h
        0x69: "1101",       // i
        0x6A: "111101011",  // j
        0x6B: "10111111",   // k
        0x6C: "11011",      // l
        0x6D: "111011",     // m
        0x6E: "1111",       // n
        0x6F: "111",        // o
        0x70: "111111",     // p
        0x71: "110111111",  // q
        0x72: "10101",      // r
        0x73: "10111",      // s
        0x74: "101",        // t
        0x75: "110111",     // u
        0x76: "1111011",    // v
        0x77: "1101011",    // w
        0x78: "11011111",   // x
        0x79: "1011101",    // y
        0x7A: "111010101"   // z
    ]

    private static let decodeTable: [String: Character] = {
        var map: [String: Character] = [:]
        for (byte, bits) in encodeTable {
            if byte == 0x0A || byte == 0x0D {
                map[bits] = " "
            } else {
                map[bits] = Character(UnicodeScalar(byte))
            }
        }
        return map
    }()

    public static func encodeBits(_ text: String) -> [UInt8] {
        var bits: [UInt8] = []
        // Leading preamble of 16 zero-reversals (classic PSK31 idle idle/preamble)
        bits.append(contentsOf: repeatElement(0, count: 16))
        let src = text.isEmpty ? "CQ DE ANA-LINE " : text
        for scalar in src.unicodeScalars {
            let code = scalar.value < 128 ? UInt8(scalar.value) : UInt8(ascii: " ")
            let pattern = encodeTable[code] ?? encodeTable[UInt8(ascii: " ")]!
            for ch in pattern {
                bits.append(ch == "1" ? 1 : 0)
            }
            bits.append(0)
            bits.append(0)
        }
        bits.append(contentsOf: repeatElement(1, count: 8))
        return bits
    }

    public static func decode(_ pattern: String) -> Character? {
        decodeTable[pattern]
    }
}

/// Cosine-tapered differential BPSK31 / BPSK63 transmitter (ultra-narrow ~60 Hz RF spectrum).
public struct PSK31Transmitter: Sendable {
    public let settings: PSK31Settings
    private let bits: [UInt8]
    private var bitCursor = 0
    private var sampleInBit = 0
    private var currentSign: Double = 1.0
    private var nextSign: Double = 1.0
    private var cursor: Int64 = 0

    public init(settings: PSK31Settings = PSK31Settings(), elapsedAudioSamples: Int64 = 0) throws {
        try settings.validate()
        self.settings = settings
        self.bits = PSK31Varicode.encodeBits(settings.text)
        let samplesPerBit = max(1, Int((settings.iqSampleRate / settings.baudRate.rawValue).rounded()))
        let period = samplesPerBit * bits.count
        let offset = Int((elapsedAudioSamples % Int64(period)) * Int64(settings.oversampling) % Int64(period))
        let position = (offset + period) % period
        bitCursor = position / samplesPerBit
        sampleInBit = position % samplesPerBit
        if sampleInBit > 0 {
            nextSign = bits[bitCursor] == 0 ? -1 : 1
            bitCursor = (bitCursor + 1) % bits.count
        }
    }

    public mutating func transmit(_ pcm: [Float]) throws -> FMIQ {
        guard pcm.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let iqCount = pcm.count * settings.oversampling
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        let samplesPerBit = max(1, Int((settings.iqSampleRate / settings.baudRate.rawValue).rounded()))
        var outI = [Float](repeating: 0, count: iqCount)
        let outQ = [Float](repeating: 0, count: iqCount)

        for idx in 0..<iqCount {
            if sampleInBit == 0 {
                let bit = bits[bitCursor]
                bitCursor = (bitCursor + 1) % bits.count
                currentSign = nextSign
                // Differential BPSK: 0 -> phase reversal, 1 -> hold phase
                nextSign = bit == 0 ? -currentSign : currentSign
            }
            let amp: Double
            if currentSign == nextSign {
                amp = currentSign
            } else {
                // Smooth raised-cosine phase reversal passing through zero at bit midpoint
                let t = Double(sampleInBit) / Double(samplesPerBit)
                amp = currentSign * cos(Double.pi * t)
            }
            outI[idx] = Float(amp)
            sampleInBit += 1
            if sampleInBit >= samplesPerBit {
                sampleInBit = 0
            }
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time differential BPSK31 / BPSK63 decoder with symbol timing & Varicode decoding.
public struct PSK31Decoder: Sendable {
    public let settings: PSK31Settings
    private let sampleRate: Double
    private let samplesPerBit: Int
    private var delayI: [Float]
    private var delayQ: [Float]
    private var delayIdx = 0

    // Symbol timing DPLL
    private var pllPhase = 0.0
    private var prevDot = 0.0
    private var env: Float = 0
    private var qualitySmooth: Float = 0

    // Varicode state
    private var currentPattern = ""
    private var prevZero = false
    private var decodedBuffer = ""
    private var totalEmitted = 0

    public init(settings: PSK31Settings) {
        self.settings = settings
        self.sampleRate = Double(settings.audioSampleRate)
        self.samplesPerBit = max(1, Int((sampleRate / settings.baudRate.rawValue).rounded()))
        self.delayI = [Float](repeating: 0, count: self.samplesPerBit)
        self.delayQ = [Float](repeating: 0, count: self.samplesPerBit)
    }

    public var snapshot: PSK31DecodeSnapshot {
        PSK31DecodeSnapshot(
            text: decodedBuffer,
            phaseQuality: min(1, max(0, qualitySmooth)),
            signalLocked: env > 0.04 && qualitySmooth > 0.35,
            totalEmittedCharacters: totalEmitted
        )
    }

    public mutating func process(i: [Float], q: [Float]) {
        let phaseStep = 1.0 / Double(samplesPerBit)
        for n in i.indices {
            let ci = i[n], cq = q[n]
            let pi = delayI[delayIdx], pq = delayQ[delayIdx]
            delayI[delayIdx] = ci
            delayQ[delayIdx] = cq
            delayIdx += 1
            if delayIdx == samplesPerBit { delayIdx = 0 }

            let mag = hypot(ci, cq)
            env += (mag - env) * 0.005

            // Differential dot product: Re(z[n] * conj(z[n - T]))
            let dot = Double(ci * pi + cq * pq)
            let cross = Double(cq * pi - ci * pq)
            let normDenom = max(1e-9, hypot(dot, cross))
            let coherence = Float(abs(dot) / normDenom)
            if mag > 0.03 {
                qualitySmooth += (coherence - qualitySmooth) * 0.004
            } else {
                qualitySmooth *= 0.999
            }

            // Nudge DPLL on differential polarity transitions (bit boundary at ±0.5)
            if env > 0.04 && ((prevDot < 0 && dot >= 0) || (prevDot >= 0 && dot < 0)) {
                if pllPhase < 0 {
                    pllPhase -= 0.18 * (pllPhase + 0.5)
                } else {
                    pllPhase += 0.18 * (0.5 - pllPhase)
                }
            }
            prevDot = dot

            let prevPll = pllPhase
            pllPhase += phaseStep
            if prevPll < 0 && pllPhase >= 0 {
                if env > 0.04 {
                    let bit: UInt8 = dot >= 0 ? 1 : 0
                    consumeVaricodeBit(bit)
                } else {
                    currentPattern.removeAll(keepingCapacity: true)
                    prevZero = false
                }
            }
            if pllPhase >= 0.5 {
                pllPhase -= 1.0
            }
        }
    }

    private mutating func consumeVaricodeBit(_ bit: UInt8) {
        if bit == 0 {
            if prevZero {
                if !currentPattern.isEmpty {
                    // Trim trailing single 0 appended before this 00 boundary
                    if currentPattern.last == "0" { currentPattern.removeLast() }
                    if let ch = PSK31Varicode.decode(currentPattern) {
                        if !(ch == " " && (decodedBuffer.isEmpty || decodedBuffer.last == " ")) {
                            decodedBuffer.append(ch)
                            totalEmitted += 1
                            if decodedBuffer.count > 120 {
                                decodedBuffer.removeFirst(decodedBuffer.count - 120)
                            }
                        }
                    }
                    currentPattern.removeAll(keepingCapacity: true)
                }
                prevZero = false
            } else {
                if !currentPattern.isEmpty {
                    currentPattern.append("0")
                }
                prevZero = true
            }
        } else {
            prevZero = false
            if currentPattern.count < 12 {
                currentPattern.append("1")
            } else {
                currentPattern.removeAll(keepingCapacity: true)
            }
        }
    }
}

public struct PSK31Receiver: Sendable {
    public let settings: PSK31Settings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var bfoPhase = 0.0
    private var cursor: Int64 = 0
    private var decoder: PSK31Decoder

    public var decoded: PSK31DecodeSnapshot { decoder.snapshot }

    public init(settings: PSK31Settings = PSK31Settings()) throws {
        try settings.validate()
        self.settings = settings
        let ifHalfBW = settings.baudRate.rawValue * 3.84
        let k = TVSoundFilterDesign.lowpass(ifHalfBW, rate: settings.iqSampleRate, radius: 192)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            settings.pitchHz + ifHalfBW + 200,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = PSK31Decoder(settings: settings)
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

        // Decimate baseband I/Q to 48 kHz for differential BPSK31 decoding
        let ratio = Int64(settings.oversampling)
        var bbI: [Float] = []
        var bbQ: [Float] = []
        bbI.reserveCapacity(fi.count / settings.oversampling + 1)
        bbQ.reserveCapacity(fi.count / settings.oversampling + 1)
        for idx in fi.indices where (cursor + Int64(idx)) % ratio == 0 {
            bbI.append(fi[idx])
            bbQ.append(fq[idx])
        }
        decoder.process(i: bbI, q: bbQ)

        // BFO audio monitor
        var audioIQ = [Float](repeating: 0, count: fi.count)
        let bfoStep = 2.0 * Double.pi * settings.pitchHz / settings.iqSampleRate
        for n in fi.indices {
            audioIQ[n] = 0.35 * (fi[n] * Float(cos(bfoPhase)) - fq[n] * Float(sin(bfoPhase)))
            bfoPhase = (bfoPhase + bfoStep).remainder(dividingBy: 2.0 * .pi)
        }
        let filtered = audioFilter.process(audioIQ)
        let pcm = filtered.indices.compactMap { (cursor + Int64($0)) % ratio == 0 ? filtered[$0] : nil }
        cursor += Int64(fi.count)
        return pcm
    }
}

public struct PSK31Engine: Sendable {
    public private(set) var transmitter: PSK31Transmitter
    public private(set) var receiver: PSK31Receiver

    public var decoded: PSK31DecodeSnapshot { receiver.decoded }

    public init(settings: PSK31Settings = PSK31Settings()) throws {
        transmitter = try PSK31Transmitter(settings: settings)
        receiver = try PSK31Receiver(settings: settings)
    }

    public mutating func process(_ pcm: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(pcm)
        return try receiver.receive(iq)
    }
}
