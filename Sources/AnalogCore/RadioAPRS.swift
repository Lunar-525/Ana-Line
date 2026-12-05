import Foundation

public struct APRSSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var deviationHz: Double = 3_000.0
    public var sourceCallsign: String = "BG1ANA-9"
    public var destinationCallsign: String = "APRS"
    public var digipeaterPath: String = "WIDE1-1"
    public var payload: String = "!3954.25N/11623.85E>AnaLine APRS Beacon"
    public var txDelayMs: Double = 220.0
    public var txTailMs: Double = 40.0
    public var repeatIntervalSeconds: Double = 3.5
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              deviationHz.isFinite, (1_500...6_000).contains(deviationHz),
              txDelayMs.isFinite, (40...800).contains(txDelayMs),
              txTailMs.isFinite, (10...200).contains(txTailMs),
              repeatIntervalSeconds.isFinite, (1.0...30.0).contains(repeatIntervalSeconds),
              sourceCallsign.count <= 12,
              destinationCallsign.count <= 12,
              digipeaterPath.count <= 32,
              payload.count <= 160,
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + deviationHz + 4_000 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct APRSPacket: Sendable, Equatable, Identifiable {
    public let id: Int
    public let source: String
    public let destination: String
    public let path: String
    public let payload: String
    public let fcsValid: Bool

    public var summary: String {
        let route = path.isEmpty ? "\(source)>\(destination)" : "\(source)>\(destination),\(path)"
        return "\(route): \(payload)"
    }

    public init(id: Int, source: String, destination: String, path: String, payload: String, fcsValid: Bool = true) {
        self.id = id
        self.source = source
        self.destination = destination
        self.path = path
        self.payload = payload
        self.fcsValid = fcsValid
    }
}

public enum APRSDecodePhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case flags = "0x7E"
    case frame = "AX.25"
}

public struct APRSFrameTrace: Sendable, Equatable, Identifiable {
    public let id: Int
    public let byteCount: Int
    public let stuffedBitsRemoved: Int
    public let receivedFCS: UInt16
    public let computedFCS: UInt16
    public let fcsValid: Bool
    public let hexPreview: String
    public let summary: String

    public init(id: Int, byteCount: Int, stuffedBitsRemoved: Int, receivedFCS: UInt16,
                computedFCS: UInt16, fcsValid: Bool, hexPreview: String, summary: String) {
        self.id = id
        self.byteCount = byteCount
        self.stuffedBitsRemoved = stuffedBitsRemoved
        self.receivedFCS = receivedFCS
        self.computedFCS = computedFCS
        self.fcsValid = fcsValid
        self.hexPreview = hexPreview
        self.summary = summary
    }
}

public struct APRSDecodeSnapshot: Sendable, Equatable {
    public let packets: [APRSPacket]
    public let latestSummary: String
    public let dcdActive: Bool
    public let markLevel: Float
    public let spaceLevel: Float
    public let validPacketCount: Int
    public let crcErrorCount: Int
    public let phase: APRSDecodePhase
    public let flagCount: Int
    public let currentFrameBytes: Int
    public let stuffedBitsRemoved: Int
    public let recentFrames: [APRSFrameTrace]

    public init(packets: [APRSPacket] = [], latestSummary: String = "", dcdActive: Bool = false,
                markLevel: Float = 0, spaceLevel: Float = 0, validPacketCount: Int = 0, crcErrorCount: Int = 0,
                phase: APRSDecodePhase = .idle, flagCount: Int = 0, currentFrameBytes: Int = 0,
                stuffedBitsRemoved: Int = 0, recentFrames: [APRSFrameTrace] = []) {
        self.packets = packets
        self.latestSummary = latestSummary
        self.dcdActive = dcdActive
        self.markLevel = markLevel
        self.spaceLevel = spaceLevel
        self.validPacketCount = validPacketCount
        self.crcErrorCount = crcErrorCount
        self.phase = phase
        self.flagCount = flagCount
        self.currentFrameBytes = currentFrameBytes
        self.stuffedBitsRemoved = stuffedBitsRemoved
        self.recentFrames = recentFrames
    }
}

/// AX.25 UI frame, CRC-16/CCITT (FCS), HDLC bit-stuffing, and Bell 202 AFSK waveform codec.
public enum APRSAX25Codec {
    public static let flagByte: UInt8 = 0x7E
    public static let controlUI: UInt8 = 0x03
    public static let pidNoLayer3: UInt8 = 0xF0
    public static let baudRate: Double = 1_200.0
    public static let markHz: Double = 1_200.0
    public static let spaceHz: Double = 2_200.0

    public static func crc16CCITT(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in bytes {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0x8408
                } else {
                    crc >>= 1
                }
            }
        }
        return crc ^ 0xFFFF
    }

    public static func encodeAddress(_ raw: String, isLast: Bool) -> [UInt8] {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let parts = cleaned.split(separator: "-", maxSplits: 1)
        let callRaw = parts.first.map(String.init) ?? "N0CALL"
        let ssidVal = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        let ssid = UInt8(max(0, min(15, ssidVal)))

        var callChars = Array(callRaw.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(6))
        if callChars.isEmpty { callChars = Array("N0CALL") }
        while callChars.count < 6 { callChars.append(" ") }

        var bytes = callChars.map { ($0.asciiValue ?? 0x20) << 1 }
        let ssidByte: UInt8 = 0b0110_0000 | (ssid << 1) | (isLast ? 1 : 0)
        bytes.append(ssidByte)
        return bytes
    }

    public static func decodeAddress(_ slice: ArraySlice<UInt8>) -> String {
        guard slice.count == 7 else { return "" }
        let base = slice.startIndex
        var chars: [Character] = []
        chars.reserveCapacity(6)
        for i in 0..<6 {
            let ascii = slice[base + i] >> 1
            if ascii >= 0x20 && ascii <= 0x7E {
                chars.append(Character(UnicodeScalar(ascii)))
            }
        }
        let call = String(chars).trimmingCharacters(in: .whitespaces)
        let ssid = Int((slice[base + 6] >> 1) & 0x0F)
        return ssid > 0 ? "\(call)-\(ssid)" : call
    }

    /// Build complete AX.25 UI frame bytes including 2-byte FCS.
    public static func encodeUIFrame(source: String, destination: String, path: String, payload: String) -> [UInt8] {
        let digis = path
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(2)

        var frame: [UInt8] = []
        frame.reserveCapacity(32 + payload.utf8.count)
        frame.append(contentsOf: encodeAddress(destination.isEmpty ? "APRS" : destination, isLast: false))
        frame.append(contentsOf: encodeAddress(source.isEmpty ? "N0CALL" : source, isLast: digis.isEmpty))
        for (idx, digi) in digis.enumerated() {
            frame.append(contentsOf: encodeAddress(digi, isLast: idx == digis.count - 1))
        }
        frame.append(controlUI)
        frame.append(pidNoLayer3)
        for byte in payload.utf8.prefix(160) {
            frame.append(byte)
        }
        let fcs = crc16CCITT(frame)
        frame.append(UInt8(fcs & 0xFF))
        frame.append(UInt8((fcs >> 8) & 0xFF))
        return frame
    }

    /// Decode and verify an AX.25 UI frame (including 2-byte FCS).
    public static func decodeUIFrame(_ bytes: [UInt8], id: Int = 0) -> APRSPacket? {
        guard bytes.count >= 18 else { return nil }
        let bodyCount = bytes.count - 2
        let receivedFCS = UInt16(bytes[bodyCount]) | (UInt16(bytes[bodyCount + 1]) << 8)
        let computedFCS = crc16CCITT(Array(bytes[0..<bodyCount]))
        guard receivedFCS == computedFCS else { return nil }

        // Parse address fields (7 bytes each until LSB of 7th byte == 1)
        var offset = 0
        var addresses: [String] = []
        while offset + 7 <= bodyCount && addresses.count < 10 {
            addresses.append(decodeAddress(bytes[offset..<(offset + 7)]))
            let isLast = (bytes[offset + 6] & 0x01) != 0
            offset += 7
            if isLast { break }
        }
        guard addresses.count >= 2, offset + 2 <= bodyCount else { return nil }
        // Control & PID
        let ctrl = bytes[offset]
        let pid = bytes[offset + 1]
        guard ctrl == controlUI, pid == pidNoLayer3 else { return nil }
        offset += 2

        let payloadBytes = bytes[offset..<bodyCount]
        let payload = String(bytes: payloadBytes, encoding: .utf8)
            ?? String(payloadBytes.map { Character(UnicodeScalar($0)) })
        let dest = addresses[0]
        let src = addresses[1]
        let path = addresses.count > 2 ? addresses[2...].joined(separator: ",") : ""
        return APRSPacket(id: id, source: src, destination: dest, path: path, payload: payload, fcsValid: true)
    }

    /// Encode AX.25 frame into NRZI-encoded bit stream with HDLC flags and bit stuffing.
    public static func encodeNRZIBits(settings: APRSSettings) -> [UInt8] {
        let frame = encodeUIFrame(
            source: settings.sourceCallsign,
            destination: settings.destinationCallsign,
            path: settings.digipeaterPath,
            payload: settings.payload
        )
        let leadFlags = max(4, Int((settings.txDelayMs * 0.001 * baudRate / 8.0).rounded()))
        let tailFlags = max(2, Int((settings.txTailMs * 0.001 * baudRate / 8.0).rounded()))

        var rawBits: [UInt8] = []
        rawBits.reserveCapacity((leadFlags + tailFlags + frame.count) * 9)

        func appendRawByte(_ byte: UInt8) {
            for bit in 0..<8 {
                rawBits.append((byte >> bit) & 1)
            }
        }

        for _ in 0..<leadFlags { appendRawByte(flagByte) }
        var ones = 0
        for byte in frame {
            for bit in 0..<8 {
                let b = (byte >> bit) & 1
                rawBits.append(b)
                if b == 1 {
                    ones += 1
                    if ones == 5 {
                        rawBits.append(0) // HDLC bit stuffing
                        ones = 0
                    }
                } else {
                    ones = 0
                }
            }
        }
        for _ in 0..<tailFlags { appendRawByte(flagByte) }

        // NRZI: 0 -> toggle, 1 -> hold
        var nrzi: [UInt8] = []
        nrzi.reserveCapacity(rawBits.count)
        var state: UInt8 = 1
        for b in rawBits {
            if b == 0 { state ^= 1 }
            nrzi.append(state)
        }
        return nrzi
    }

    /// Synthesize a Bell 202 AFSK 1200 Hz / 2200 Hz audio burst (at 48 kHz) followed by silence up to `repeatIntervalSeconds`.
    public static func synthesizeLoopPCM(settings: APRSSettings, amplitude: Float = 0.72) -> [Float] {
        let fs = Double(settings.audioSampleRate)
        let samplesPerBit = fs / baudRate // exact 40.0 at 48 kHz
        let bits = encodeNRZIBits(settings: settings)
        let burstSamples = Int((Double(bits.count) * samplesPerBit).rounded())
        let totalSamples = max(burstSamples + Int(fs * 0.25), Int((settings.repeatIntervalSeconds * fs).rounded()))

        var pcm = [Float](repeating: 0, count: totalSamples)
        var phase = 0.0
        let twoPi = 2.0 * Double.pi
        let rampSamples = min(48, burstSamples / 8)

        for n in 0..<burstSamples {
            let bitIndex = min(bits.count - 1, Int(Double(n) / samplesPerBit))
            let freq = bits[bitIndex] == 1 ? markHz : spaceHz
            var env: Float = amplitude
            if n < rampSamples {
                env *= Float(n) / Float(max(1, rampSamples))
            } else if n >= burstSamples - rampSamples {
                env *= Float(burstSamples - 1 - n) / Float(max(1, rampSamples))
            }
            pcm[n] = env * Float(sin(phase))
            phase += twoPi * freq / fs
            if phase >= twoPi { phase -= twoPi }
        }
        return pcm
    }
}

/// Narrowband FM transmitter for Bell 202 AFSK / APRS audio baseband.
public struct APRSTransmitter: Sendable {
    public let settings: APRSSettings
    private var interpFilter: TelevisionFIR
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: APRSSettings = APRSSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let k = TVSoundFilterDesign.lowpass(3_400, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(k)
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in audioPCM.indices {
            up[n * ratio] = audioPCM[n]
        }
        let shaped = interpFilter.process(up)
        let iqRate = settings.iqSampleRate
        let kf = 2.0 * Double.pi * settings.deviationHz / iqRate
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

/// Real-time Bell 202 AFSK 1200 demodulator + DPLL + NRZI + HDLC + AX.25 UI packet decoder.
public struct APRSDecoder: Sendable {
    private let sampleRate: Double
    private let samplesPerBit: Double

    // Twin complex heterodyne mixers (1200 Hz Mark, 2200 Hz Space)
    private var markPhase = 0.0
    private var spacePhase = 0.0
    private let markInc: Double
    private let spaceInc: Double

    // 2nd-order Butterworth LPF at 650 Hz on Mark I/Q and Space I/Q
    private let b0: Double, b1: Double, b2: Double, a1: Double, a2: Double
    private var mI1 = 0.0, mI2 = 0.0, mIy1 = 0.0, mIy2 = 0.0
    private var mQ1 = 0.0, mQ2 = 0.0, mQy1 = 0.0, mQy2 = 0.0
    private var sI1 = 0.0, sI2 = 0.0, sIy1 = 0.0, sIy2 = 0.0
    private var sQ1 = 0.0, sQ2 = 0.0, sQy1 = 0.0, sQy2 = 0.0

    // DPLL clock recovery
    private var pllPhase = 0.0
    private var prevDisc = 0.0
    private var prevToneBit: UInt8 = 1

    // HDLC / AX.25 deframer
    private var flagShift: UInt8 = 0
    private var inFrame = false
    private var onesCount = 0
    private var currentByte: UInt8 = 0
    private var bitPos = 0
    private var frameBytes: [UInt8] = []

    // Telemetry & decoded history
    private var markEnv: Float = 0
    private var spaceEnv: Float = 0
    private var dcdHold = 0
    private var flagCount = 0
    private var stuffedInFrame = 0
    private var nextPacketID = 1
    private var nextTraceID = 1
    private var recentFrames: [APRSFrameTrace] = []
    public private(set) var packets: [APRSPacket] = []
    public private(set) var validPacketCount = 0
    public private(set) var crcErrorCount = 0

    public init(sampleRate: Double = 48_000.0) {
        self.sampleRate = sampleRate
        self.samplesPerBit = sampleRate / APRSAX25Codec.baudRate
        self.markInc = 2.0 * Double.pi * APRSAX25Codec.markHz / sampleRate
        self.spaceInc = 2.0 * Double.pi * APRSAX25Codec.spaceHz / sampleRate

        // 2nd-order Butterworth LPF at 650 Hz
        let k = tan(Double.pi * 650.0 / sampleRate)
        let norm = 1.0 / (1.0 + sqrt(2.0) * k + k * k)
        self.b0 = k * k * norm
        self.b1 = 2.0 * self.b0
        self.b2 = self.b0
        self.a1 = 2.0 * (k * k - 1.0) * norm
        self.a2 = (1.0 - sqrt(2.0) * k + k * k) * norm
    }

    public var snapshot: APRSDecodeSnapshot {
        let phase: APRSDecodePhase
        if dcdHold <= 0 {
            phase = .idle
        } else if inFrame && !frameBytes.isEmpty {
            phase = .frame
        } else if inFrame || flagCount > 0 {
            phase = .flags
        } else {
            phase = .idle
        }
        return APRSDecodeSnapshot(
            packets: packets,
            latestSummary: packets.last?.summary ?? "",
            dcdActive: dcdHold > 0,
            markLevel: min(1, markEnv * 2.5),
            spaceLevel: min(1, spaceEnv * 2.5),
            validPacketCount: validPacketCount,
            crcErrorCount: crcErrorCount,
            phase: phase,
            flagCount: flagCount,
            currentFrameBytes: frameBytes.count,
            stuffedBitsRemoved: stuffedInFrame,
            recentFrames: recentFrames
        )
    }

    public mutating func reset() {
        pllPhase = 0
        prevDisc = 0
        prevToneBit = 1
        flagShift = 0
        inFrame = false
        onesCount = 0
        currentByte = 0
        bitPos = 0
        flagCount = 0
        stuffedInFrame = 0
        frameBytes.removeAll(keepingCapacity: true)
        recentFrames.removeAll(keepingCapacity: true)
        packets.removeAll(keepingCapacity: true)
        validPacketCount = 0
        crcErrorCount = 0
        dcdHold = 0
    }

    public mutating func process(_ audio: [Float]) {
        let twoPi = 2.0 * Double.pi
        let phaseStep = 1.0 / samplesPerBit

        for raw in audio {
            let x = Double(raw)

            // Heterodyne to 1200 Hz (Mark) and 2200 Hz (Space)
            let mInI = x * cos(markPhase)
            let mInQ = -x * sin(markPhase)
            markPhase += markInc
            if markPhase >= twoPi { markPhase -= twoPi }

            let sInI = x * cos(spacePhase)
            let sInQ = -x * sin(spacePhase)
            spacePhase += spaceInc
            if spacePhase >= twoPi { spacePhase -= twoPi }

            // Biquad LPF
            let mI = b0 * mInI + b1 * mI1 + b2 * mI2 - a1 * mIy1 - a2 * mIy2
            mI2 = mI1; mI1 = mInI; mIy2 = mIy1; mIy1 = mI
            let mQ = b0 * mInQ + b1 * mQ1 + b2 * mQ2 - a1 * mQy1 - a2 * mQy2
            mQ2 = mQ1; mQ1 = mInQ; mQy2 = mQy1; mQy1 = mQ

            let sI = b0 * sInI + b1 * sI1 + b2 * sI2 - a1 * sIy1 - a2 * sIy2
            sI2 = sI1; sI1 = sInI; sIy2 = sIy1; sIy1 = sI
            let sQ = b0 * sInQ + b1 * sQ1 + b2 * sQ2 - a1 * sQy1 - a2 * sQy2
            sQ2 = sQ1; sQ1 = sInQ; sQy2 = sQy1; sQy1 = sQ

            let mMag = hypot(mI, mQ)
            let sMag = hypot(sI, sQ)
            markEnv += (Float(mMag) - markEnv) * 0.015
            spaceEnv += (Float(sMag) - spaceEnv) * 0.015

            let peakMag = max(mMag, sMag)
            if peakMag > 0.035 {
                dcdHold = 1200 // ~25 ms hold
            } else if dcdHold > 0 {
                dcdHold -= 1
            }

            let disc = mMag - sMag

            // Zero-crossing DPLL nudge toward bit boundary (±0.5)
            if dcdHold > 0 && ((prevDisc < 0 && disc >= 0) || (prevDisc >= 0 && disc < 0)) {
                if pllPhase < 0 {
                    pllPhase -= 0.25 * (pllPhase + 0.5)
                } else {
                    pllPhase += 0.25 * (0.5 - pllPhase)
                }
            }
            prevDisc = disc

            let prevPll = pllPhase
            pllPhase += phaseStep

            // Sample at bit center (crossing 0.0)
            if prevPll < 0 && pllPhase >= 0 {
                let toneBit: UInt8 = disc >= 0 ? 1 : 0
                let rawBit: UInt8 = (toneBit == prevToneBit) ? 1 : 0
                prevToneBit = toneBit
                if dcdHold > 0 {
                    consumeHDLCBit(rawBit)
                } else {
                    inFrame = false
                    flagCount = 0
                    stuffedInFrame = 0
                    frameBytes.removeAll(keepingCapacity: true)
                }
            }

            if pllPhase >= 0.5 {
                pllPhase -= 1.0
            }
        }
    }

    private mutating func consumeHDLCBit(_ bit: UInt8) {
        flagShift = (flagShift >> 1) | (bit << 7)

        if flagShift == APRSAX25Codec.flagByte {
            flagCount += 1
            if inFrame && frameBytes.count >= 18 {
                let bodyCount = frameBytes.count - 2
                let rxFCS = UInt16(frameBytes[bodyCount]) | (UInt16(frameBytes[bodyCount + 1]) << 8)
                let calcFCS = APRSAX25Codec.crc16CCITT(Array(frameBytes[0..<bodyCount]))
                let hex = frameBytes.prefix(16).map { String(format: "%02X", $0) }.joined(separator: " ")
                    + (frameBytes.count > 16 ? " …" : "")

                if let packet = APRSAX25Codec.decodeUIFrame(frameBytes, id: nextPacketID) {
                    nextPacketID += 1
                    validPacketCount += 1
                    packets.append(packet)
                    if packets.count > 8 {
                        packets.removeFirst(packets.count - 8)
                    }
                    recentFrames.append(APRSFrameTrace(
                        id: nextTraceID,
                        byteCount: frameBytes.count,
                        stuffedBitsRemoved: stuffedInFrame,
                        receivedFCS: rxFCS,
                        computedFCS: calcFCS,
                        fcsValid: true,
                        hexPreview: hex,
                        summary: packet.summary
                    ))
                } else {
                    crcErrorCount += 1
                    recentFrames.append(APRSFrameTrace(
                        id: nextTraceID,
                        byteCount: frameBytes.count,
                        stuffedBitsRemoved: stuffedInFrame,
                        receivedFCS: rxFCS,
                        computedFCS: calcFCS,
                        fcsValid: false,
                        hexPreview: hex,
                        summary: "CRC-16 FCS MISMATCH"
                    ))
                }
                nextTraceID += 1
                if recentFrames.count > 12 {
                    recentFrames.removeFirst(recentFrames.count - 12)
                }
            }
            inFrame = true
            onesCount = 0
            currentByte = 0
            bitPos = 0
            stuffedInFrame = 0
            frameBytes.removeAll(keepingCapacity: true)
            return
        }

        guard inFrame else { return }

        if bit == 1 {
            onesCount += 1
            if onesCount >= 7 {
                // HDLC abort sequence
                inFrame = false
                stuffedInFrame = 0
                frameBytes.removeAll(keepingCapacity: true)
                return
            }
            currentByte |= (1 << bitPos)
            bitPos += 1
        } else {
            if onesCount == 5 {
                // Bit-stuffing zero: discard
                onesCount = 0
                stuffedInFrame += 1
                return
            }
            onesCount = 0
            bitPos += 1
        }

        if bitPos == 8 {
            if frameBytes.count < 330 {
                frameBytes.append(currentByte)
            } else {
                inFrame = false
                frameBytes.removeAll(keepingCapacity: true)
            }
            currentByte = 0
            bitPos = 0
        }
    }
}

/// Complete AFSK 1200 / APRS receiver: IF filter + FM discriminator + Bell 202 / AX.25 decoder.
public struct APRSReceiver: Sendable {
    public let settings: APRSSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var prevI: Float = 1
    private var prevQ: Float = 0
    private var dcX1: Float = 0
    private var dcY1: Float = 0
    private var tunerPhase = 0.0
    private var cursor: Int64 = 0
    private var decoder: APRSDecoder

    public var decoded: APRSDecodeSnapshot { decoder.snapshot }

    public init(settings: APRSSettings = APRSSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, max(6_500, settings.deviationHz + 4_000))
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 96)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            3_400,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = APRSDecoder(sampleRate: Double(settings.audioSampleRate))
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
        var audio: [Float] = []
        audio.reserveCapacity(filtered.count / settings.oversampling + 1)
        let r: Float = 0.985 // ~115 Hz DC blocker at 48 kHz
        for idx in filtered.indices where (cursor + Int64(idx)) % ratio == 0 {
            let x = filtered[idx]
            let y = x - dcX1 + r * dcY1
            dcX1 = x; dcY1 = y
            audio.append(y)
        }
        cursor += Int64(fi.count)
        decoder.process(audio)
        return audio
    }

    public mutating func resetDecoder() {
        decoder.reset()
    }
}

public struct APRSEngine: Sendable {
    public private(set) var transmitter: APRSTransmitter
    public private(set) var receiver: APRSReceiver

    public var decoded: APRSDecodeSnapshot { receiver.decoded }

    public init(settings: APRSSettings = APRSSettings()) throws {
        transmitter = try APRSTransmitter(settings: settings)
        receiver = try APRSReceiver(settings: settings)
    }

    public mutating func process(_ audioPCM: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(audioPCM)
        return try receiver.receive(iq)
    }
}
