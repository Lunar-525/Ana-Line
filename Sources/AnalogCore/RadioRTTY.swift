import Foundation

public enum RTTYPolarity: String, CaseIterable, Codable, Sendable {
    case normal = "Normal"
    case reverse = "Reverse"
}

public enum RTTYStopBits: Double, CaseIterable, Codable, Sendable {
    case one = 1.0
    case onePointFive = 1.5
    case two = 2.0

    public var label: String {
        switch self {
        case .one: "1"
        case .onePointFive: "1.5"
        case .two: "2"
        }
    }
}

public struct RTTYSettings: Sendable, Codable, Equatable {
    public static let standardBaudRates: [Double] = [45.45, 50, 75, 100, 110]
    public static let standardShiftsHz: [Double] = [170, 200, 425, 450, 850]

    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var baudRate: Double = 45.45
    public var shiftHz: Double = 170.0
    public var polarity: RTTYPolarity = .normal
    public var stopBits: RTTYStopBits = .onePointFive
    public var pitchHz: Double = 1_500.0
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              baudRate.isFinite, (20...300).contains(baudRate),
              shiftHz.isFinite, (50...1_200).contains(shiftHz),
              pitchHz.isFinite, (400...2_400).contains(pitchHz),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + shiftHz + baudRate * 2 < iqSampleRate / 2,
              pitchHz + shiftHz / 2 + baudRate * 2 < Double(audioSampleRate) / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct RTTYDecodeSnapshot: Sendable, Equatable {
    public let text: String
    public let markLevel: Float
    public let spaceLevel: Float
    public let isMark: Bool
    public let signalLocked: Bool
    public let totalEmittedCharacters: Int

    public init(text: String = "", markLevel: Float = 0, spaceLevel: Float = 0,
                isMark: Bool = true, signalLocked: Bool = false, totalEmittedCharacters: Int = 0) {
        self.text = text
        self.markLevel = markLevel
        self.spaceLevel = spaceLevel
        self.isMark = isMark
        self.signalLocked = signalLocked
        self.totalEmittedCharacters = totalEmittedCharacters
    }
}

/// ITU-T ITA2 / US-TTY 5-bit Baudot codec for RTTY.
public enum RTTYBaudot {
    public static let ltrsShift: UInt8 = 0b11111 // 31
    public static let figsShift: UInt8 = 0b11011 // 27
    public static let spaceCode: UInt8 = 0b00100 // 4
    public static let crCode: UInt8 = 0b01000    // 8
    public static let lfCode: UInt8 = 0b00010    // 2

    private static let ltrsTable: [UInt8: Character] = [
        0b00011: "A", 0b11001: "B", 0b01110: "C", 0b01001: "D", 0b00001: "E",
        0b01101: "F", 0b11010: "G", 0b10100: "H", 0b00110: "I", 0b01011: "J",
        0b01111: "K", 0b10010: "L", 0b11100: "M", 0b01100: "N", 0b11000: "O",
        0b10110: "P", 0b10111: "Q", 0b01010: "R", 0b00101: "S", 0b10000: "T",
        0b00111: "U", 0b11110: "V", 0b10011: "W", 0b11101: "X", 0b10101: "Y",
        0b10001: "Z", 0b00100: " "
    ]

    private static let figsTable: [UInt8: Character] = [
        0b00011: "-", 0b11001: "?", 0b01110: ":", 0b01001: "$", 0b00001: "3",
        0b01101: "!", 0b11010: "&", 0b10100: "#", 0b00110: "8", 0b01011: "'",
        0b01111: "(", 0b10010: ")", 0b11100: ".", 0b01100: ",", 0b11000: "9",
        0b10110: "0", 0b10111: "1", 0b01010: "4", 0b00101: "\"", 0b10000: "5",
        0b00111: "7", 0b11110: "=", 0b10011: "2", 0b11101: "/", 0b10101: "6",
        0b10001: "+", 0b00100: " "
    ]

    private static let charToLtrs: [Character: UInt8] = {
        var map: [Character: UInt8] = [:]
        for (code, ch) in ltrsTable { map[ch] = code }
        return map
    }()

    private static let charToFigs: [Character: UInt8] = {
        var map: [Character: UInt8] = [:]
        for (code, ch) in figsTable where ch != " " { map[ch] = code }
        return map
    }()

    public static func decode(code: UInt8, figures: inout Bool) -> Character? {
        let c = code & 0x1F
        if c == ltrsShift { figures = false; return nil }
        if c == figsShift { figures = true; return nil }
        if c == spaceCode { figures = false; return " " } // USOS (Unshift on Space)
        if c == crCode || c == lfCode { return " " }
        if c == 0 { return nil }
        return figures ? figsTable[c] : ltrsTable[c]
    }

    /// Encode text into a 48 kHz bit-level stream in `[0, 1]` (`0` = Space, `1` = Mark).
    public static func encode(_ text: String, baudRate: Double = 45.45,
                              stopBits: RTTYStopBits = .onePointFive,
                              sampleRate: Int = 48_000) throws -> [Float] {
        guard baudRate.isFinite, (20...300).contains(baudRate),
              (8_000...192_000).contains(sampleRate),
              text.count <= 200 else { throw FMError.invalidSettings }

        let upper = text.uppercased()
        var codes: [UInt8] = [ltrsShift]
        var inFigs = false
        for ch in upper {
            if ch == "\n" || ch == "\r" {
                codes.append(spaceCode)
                inFigs = false
            } else if ch == " " {
                codes.append(spaceCode)
                inFigs = false
            } else if let code = charToLtrs[ch] {
                if inFigs { codes.append(ltrsShift); inFigs = false }
                codes.append(code)
            } else if let code = charToFigs[ch] {
                if !inFigs { codes.append(figsShift); inFigs = true }
                codes.append(code)
            }
        }
        // Trailing space + LTRS diddle so looping stream frames cleanly
        codes.append(spaceCode)
        codes.append(ltrsShift)

        let bitSamples = Double(sampleRate) / baudRate
        var output: [Float] = []
        // Leading Mark idle (4 bit periods) so receiver UART locks on first start bit
        var bitPosition = 0.0

        func emit(level: Float, bits: Double) {
            let start = Int(bitPosition.rounded())
            bitPosition += bits * bitSamples
            let end = Int(bitPosition.rounded())
            if end > start {
                output.append(contentsOf: repeatElement(level, count: end - start))
            }
        }

        emit(level: 1.0, bits: 4.0)
        for code in codes {
            emit(level: 0.0, bits: 1.0) // Start bit (Space)
            for bit in 0..<5 {
                let isMark = ((code >> bit) & 1) != 0
                emit(level: isMark ? 1.0 : 0.0, bits: 1.0)
            }
            emit(level: 1.0, bits: stopBits.rawValue) // Stop bits (Mark)
        }
        emit(level: 1.0, bits: 4.0)
        return output
    }
}

/// Continuous-phase FSK RTTY transmitter taking `[0, 1]` Mark/Space levels.
public struct RTTYTransmitter: Sendable {
    public let settings: RTTYSettings
    private var shapedBit = 1.0
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: RTTYSettings = RTTYSettings()) throws {
        try settings.validate()
        self.settings = settings
    }

    public mutating func transmit(_ bits: [Float]) throws -> FMIQ {
        guard bits.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { throw FMError.invalidSignal }
        let start = cursor * Int64(settings.oversampling)
        guard !bits.isEmpty else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: start, i: [], q: [])
        }
        let count = bits.count * settings.oversampling
        var i = [Float](), q = [Float]()
        i.reserveCapacity(count); q.reserveCapacity(count)

        let rate = settings.iqSampleRate
        let halfShift = settings.shiftHz * 0.5 * (settings.polarity == .normal ? 1.0 : -1.0)
        // Smooth key shaping (~2.5 ms) keeps FSK sidebands realistic and clean
        let tau = min(0.0025, 0.25 / settings.baudRate)
        let alpha = 1.0 - exp(-1.0 / (tau * rate))

        for bit in bits {
            let target = Double(bit)
            for _ in 0..<settings.oversampling {
                shapedBit += alpha * (target - shapedBit)
                let freq = (shapedBit * 2.0 - 1.0) * halfShift
                phase = (phase + 2.0 * Double.pi * freq / rate).remainder(dividingBy: 2.0 * .pi)
                i.append(Float(cos(phase)))
                q.append(Float(sin(phase)))
            }
        }
        cursor += Int64(bits.count)
        return FMIQ(sampleRate: rate, firstSampleIndex: start, i: i, q: q)
    }
}

/// Twin-filter complex FSK discriminator + asynchronous 5-bit Baudot UART decoder.
public struct RTTYDecoder: Sendable {
    private let sampleRate: Double
    private let baudRate: Double
    private let shiftHz: Double
    private let polarity: RTTYPolarity
    private let stopBits: RTTYStopBits

    private var markPhase = 0.0
    private var spacePhase = 0.0
    private var markI = 0.0, markQ = 0.0
    private var spaceI = 0.0, spaceQ = 0.0
    private var markMagSmooth = 0.0
    private var spaceMagSmooth = 0.0

    private let decimateFactor: Int
    private var decimateCounter = 0
    private let stepSeconds: Double

    private enum UARTState: Sendable {
        case idle
        case verifyStart(remaining: Double)
        case dataBit(index: Int, remaining: Double, byte: UInt8)
        case stopGuard(remaining: Double)
    }

    private var uart: UARTState = .idle
    private var prevMark = true
    private var figures = false
    private var decodedBuffer = ""
    private var totalEmitted = 0
    private var lockHoldSeconds = 0.0

    public init(settings: RTTYSettings) {
        self.sampleRate = settings.iqSampleRate
        self.baudRate = settings.baudRate
        self.shiftHz = settings.shiftHz
        self.polarity = settings.polarity
        self.stopBits = settings.stopBits
        // Evaluate UART at ~1 kHz (96 samples @ 96 kHz = 1 ms resolution, >20× oversampled even at 45.45 baud)
        self.decimateFactor = max(1, Int((settings.iqSampleRate / 1_000.0).rounded()))
        self.stepSeconds = Double(self.decimateFactor) / settings.iqSampleRate
    }

    public var snapshot: RTTYDecodeSnapshot {
        let locked = lockHoldSeconds > 0
        return RTTYDecodeSnapshot(
            text: decodedBuffer,
            markLevel: Float(min(1, markMagSmooth * 2.5)),
            spaceLevel: Float(min(1, spaceMagSmooth * 2.5)),
            isMark: markMagSmooth >= spaceMagSmooth,
            signalLocked: locked,
            totalEmittedCharacters: totalEmitted
        )
    }

    public mutating func process(i: [Float], q: [Float]) {
        let count = min(i.count, q.count)
        guard count > 0 else { return }

        let sign = polarity == .normal ? 1.0 : -1.0
        let markStep = -2.0 * Double.pi * (sign * shiftHz * 0.5) / sampleRate
        let spaceStep = -2.0 * Double.pi * (-sign * shiftHz * 0.5) / sampleRate
        // Matched 1-pole complex lowpass around each tone (~0.85 × baudRate)
        let lpCutoff = max(25.0, min(shiftHz * 0.42, baudRate * 0.85))
        let lpAlpha = 1.0 - exp(-2.0 * Double.pi * lpCutoff / sampleRate)

        for n in 0..<count {
            let re = Double(i[n]), im = Double(q[n])

            let mc = cos(markPhase), ms = sin(markPhase)
            markI += lpAlpha * (re * mc - im * ms - markI)
            markQ += lpAlpha * (re * ms + im * mc - markQ)
            markPhase = (markPhase + markStep).remainder(dividingBy: 2.0 * .pi)

            let sc = cos(spacePhase), ss = sin(spacePhase)
            spaceI += lpAlpha * (re * sc - im * ss - spaceI)
            spaceQ += lpAlpha * (re * ss + im * sc - spaceQ)
            spacePhase = (spacePhase + spaceStep).remainder(dividingBy: 2.0 * .pi)

            decimateCounter += 1
            if decimateCounter >= decimateFactor {
                decimateCounter = 0
                let mMag = hypot(markI, markQ)
                let sMag = hypot(spaceI, spaceQ)
                markMagSmooth = markMagSmooth * 0.5 + mMag * 0.5
                spaceMagSmooth = spaceMagSmooth * 0.5 + sMag * 0.5
                stepUART(markMag: mMag, spaceMag: sMag)
            }
        }
    }

    private mutating func stepUART(markMag: Double, spaceMag: Double) {
        let total = markMag + spaceMag
        let diff = markMag - spaceMag
        let disc = total > 1e-6 ? diff / total : 0.0
        let hasCarrier = max(markMag, spaceMag) > 0.008
        let strongSignal = hasCarrier && abs(disc) > 0.15
        let isMark = disc >= 0

        if strongSignal {
            lockHoldSeconds = min(2.0, lockHoldSeconds + stepSeconds * 4.0)
        } else {
            lockHoldSeconds = max(0.0, lockHoldSeconds - stepSeconds)
        }

        let bitPeriod = 1.0 / baudRate

        switch uart {
        case .idle:
            if hasCarrier && prevMark && !isMark {
                uart = .verifyStart(remaining: bitPeriod * 0.5)
            }
        case .verifyStart(let rem):
            let next = rem - stepSeconds
            if next <= 0 {
                if !isMark && max(markMag, spaceMag) > 0.006 {
                    uart = .dataBit(index: 0, remaining: bitPeriod + next, byte: 0)
                } else {
                    uart = .idle
                }
            } else {
                uart = .verifyStart(remaining: next)
            }
        case .dataBit(let index, let rem, var byte):
            let next = rem - stepSeconds
            if next <= 0 {
                if isMark { byte |= (1 << index) }
                if index == 4 {
                    uart = .stopGuard(remaining: bitPeriod * 0.5 + next)
                    emitByteIfValid(byte, markHint: isMark)
                } else {
                    uart = .dataBit(index: index + 1, remaining: bitPeriod + next, byte: byte)
                }
            } else {
                uart = .dataBit(index: index, remaining: next, byte: byte)
            }
        case .stopGuard(let rem):
            let next = rem - stepSeconds
            if next <= 0 {
                // Only return to idle once line has returned to Mark (stop bit)
                if isMark { uart = .idle }
                else { uart = .stopGuard(remaining: 0) }
            } else {
                uart = .stopGuard(remaining: next)
            }
        }
        prevMark = isMark
    }

    private mutating func emitByteIfValid(_ byte: UInt8, markHint: Bool) {
        guard lockHoldSeconds > 0 else { return }
        if let ch = RTTYBaudot.decode(code: byte, figures: &figures) {
            if ch == " " && (decodedBuffer.isEmpty || decodedBuffer.last == " ") { return }
            decodedBuffer.append(ch)
            totalEmitted += 1
            if decodedBuffer.count > 120 {
                decodedBuffer.removeFirst(decodedBuffer.count - 120)
            }
        }
        _ = markHint
    }
}

public struct RTTYReceiver: Sendable {
    public let settings: RTTYSettings
    private var tunerPhase = 0.0
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var bfoPhase = 0.0
    private var decoder: RTTYDecoder
    private var cursor: Int64 = 0

    public var decoded: RTTYDecodeSnapshot { decoder.snapshot }

    public init(settings: RTTYSettings = RTTYSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifHalfBW = settings.shiftHz * 0.5 + max(120.0, settings.baudRate * 1.6)
        let k = TVSoundFilterDesign.lowpass(ifHalfBW, rate: settings.iqSampleRate, radius: 192)
        ifI = TelevisionFIR(k)
        ifQ = TelevisionFIR(k)
        audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            settings.pitchHz + ifHalfBW + 200,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        decoder = RTTYDecoder(settings: settings)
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

        var i = ifI.process(tunedI)
        let q = ifQ.process(tunedQ)
        decoder.process(i: i, q: q)

        // Mix complex baseband to BFO center pitch for iconic two-tone RTTY audio
        let bfoStep = 2.0 * Double.pi * settings.pitchHz / settings.iqSampleRate
        for n in i.indices {
            i[n] = 0.35 * (i[n] * Float(cos(bfoPhase)) - q[n] * Float(sin(bfoPhase)))
            bfoPhase = (bfoPhase + bfoStep).remainder(dividingBy: 2.0 * .pi)
        }
        let filtered = audioFilter.process(i)
        let ratio = Int64(settings.oversampling)
        let pcm = filtered.indices.compactMap { (cursor + Int64($0)) % ratio == 0 ? filtered[$0] : nil }
        cursor += Int64(i.count)
        return pcm
    }
}

public struct RTTYEngine: Sendable {
    public private(set) var transmitter: RTTYTransmitter
    public private(set) var receiver: RTTYReceiver

    public init(settings: RTTYSettings = RTTYSettings()) throws {
        transmitter = try RTTYTransmitter(settings: settings)
        receiver = try RTTYReceiver(settings: settings)
    }

    public mutating func process(_ bits: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(bits)
        return try receiver.receive(iq)
    }
}
