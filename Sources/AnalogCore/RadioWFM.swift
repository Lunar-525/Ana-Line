import Foundation

public struct WFMSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 8
    public var deviationHz = 75_000.0
    public var audioBandwidthHz = 15_000.0
    public var emphasisSeconds = 50e-6
    public var stereoEnabled = true
    public var rdsEnabled = true
    public var stationName = "ANALINE"
    public var radioText = "WFM STEREO 98.5"
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              oversampling == 8,
              deviationHz.isFinite, (15_000...90_000).contains(deviationHz),
              audioBandwidthHz.isFinite, (2_000...15_000).contains(audioBandwidthHz),
              emphasisSeconds.isFinite, (0...0.0001).contains(emphasisSeconds),
              tuningOffsetHz.isFinite,
              deviationHz + 60_000 + abs(tuningOffsetHz) < iqSampleRate / 2,
              stationName.count <= 16,
              radioText.count <= 64,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

public struct WFMDecodeSnapshot: Sendable, Equatable {
    public let stereoLocked: Bool
    public let pilotLevel: Float
    public let rdsLocked: Bool
    public let stationName: String
    public let radioText: String

    public init(stereoLocked: Bool = false, pilotLevel: Float = 0, rdsLocked: Bool = false,
                stationName: String = "", radioText: String = "") {
        self.stereoLocked = stereoLocked
        self.pilotLevel = pilotLevel
        self.rdsLocked = rdsLocked
        self.stationName = stationName
        self.radioText = radioText
    }
}

/// Compact 57 kHz DBPSK RDS packet framing (sync `0xA55A` + type + payload + CRC-8).
enum WFMRDSCodec {
    static let syncWord: UInt16 = 0xA55A
    static let typePS: UInt8 = 0x01
    static let typeRT: UInt8 = 0x02

    static func crc8(_ bytes: [UInt8]) -> UInt8 {
        var crc: UInt8 = 0xFF
        for byte in bytes {
            crc ^= byte
            for _ in 0..<8 {
                crc = (crc & 0x80) != 0 ? (crc << 1) ^ 0x31 : (crc << 1)
            }
        }
        return crc
    }

    static func buildBitStream(stationName: String, radioText: String) -> [UInt8] {
        let psBytes = Array(stationName.uppercased().utf8.prefix(8))
        let paddedPS = psBytes + [UInt8](repeating: 0x20, count: max(0, 8 - psBytes.count))
        let rtBytes = Array(radioText.utf8.prefix(48))

        var packets: [[UInt8]] = []
        packets.append(frame(type: typePS, payload: paddedPS))
        if !rtBytes.isEmpty {
            packets.append(frame(type: typeRT, payload: rtBytes))
        }

        var bits: [UInt8] = []
        for packet in packets {
            // 8-bit zero preamble for DBPSK reference stability
            bits.append(contentsOf: repeatElement(UInt8(0), count: 8))
            for byte in packet {
                for shift in stride(from: 7, through: 0, by: -1) {
                    bits.append((byte >> shift) & 1)
                }
            }
        }
        return bits
    }

    private static func frame(type: UInt8, payload: [UInt8]) -> [UInt8] {
        var body: [UInt8] = [type, UInt8(payload.count)]
        body.append(contentsOf: payload)
        let checksum = crc8(body)
        var result: [UInt8] = [UInt8(syncWord >> 8), UInt8(syncWord & 0xFF)]
        result.append(contentsOf: body)
        result.append(checksum)
        return result
    }
}

/// Broadcast Wideband FM Stereo MPX transmitter:
/// `mpx(t) = 0.45*(L+R) + 0.09*sin(2π·19k·t) + 0.45*(L-R)*cos(2π·38k·t) + 0.05*RDS(t)*cos(2π·57k·t)`
public struct WFMTransmitter: Sendable {
    public let settings: WFMSettings
    private var leftFilter: TelevisionFIR
    private var rightFilter: TelevisionFIR
    private var leftResampler: TVComplexResampler
    private var rightResampler: TVComplexResampler
    private var prevL: Float = 0
    private var prevR: Float = 0
    private var pilotPhase = 0.0
    private var pilotCycles = 0
    private var fmPhase = 0.0
    private var rdsBits: [UInt8]
    private var rdsBitIndex = 0
    private var rdsSymbolSign: Double = 1.0
    private var rdsShaped: Double = 1.0
    private var cursor: Int64 = 0

    public init(settings: WFMSettings = WFMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let rate = Double(settings.audioSampleRate)
        let k = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: rate, radius: 32)
        leftFilter = TelevisionFIR(k)
        rightFilter = TelevisionFIR(k)
        leftResampler = TVComplexResampler(inputRate: rate, outputRate: settings.iqSampleRate, radius: 12)
        rightResampler = TVComplexResampler(inputRate: rate, outputRate: settings.iqSampleRate, radius: 12)
        rdsBits = WFMRDSCodec.buildBitStream(stationName: settings.stationName, radioText: settings.radioText)
    }

    /// Transmit stereo `(left, right)` PCM at 48 kHz into a 384 kHz complex FM IQ block.
    public mutating func transmit(left: [Float], right: [Float]) throws -> FMIQ {
        guard left.count == right.count, left.allSatisfy(\.isFinite), right.allSatisfy(\.isFinite) else {
            throw FMError.invalidSignal
        }
        let start = cursor * Int64(settings.oversampling)
        guard !left.isEmpty else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: start, i: [], q: [])
        }

        var lAudio = leftFilter.process(left)
        var rAudio = rightFilter.process(right)
        let tau = Float(settings.emphasisSeconds * Double(settings.audioSampleRate))
        for n in lAudio.indices {
            let lx = lAudio[n], rx = rAudio[n]
            lAudio[n] = max(-1, min(1, lx + tau * (lx - prevL)))
            rAudio[n] = max(-1, min(1, rx + tau * (rx - prevR)))
            prevL = lx; prevR = rx
        }

        let iqCount = left.count * settings.oversampling
        let lUp = leftResampler.process(i: lAudio, q: lAudio, inputStart: cursor, outputStart: start, outputCount: iqCount).0
        let rUp = rightResampler.process(i: rAudio, q: rAudio, inputStart: cursor, outputStart: start, outputCount: iqCount).0

        let iqRate = settings.iqSampleRate
        let pilotStep = 2.0 * Double.pi * 19_000.0 / iqRate
        let fmStep = 2.0 * Double.pi * settings.deviationHz / iqRate
        let rdsAlpha = 1.0 - exp(-2.0 * Double.pi * 2_400.0 / iqRate)

        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)

        for n in 0..<iqCount {
            let l = Double(lUp[n]), r = Double(rUp[n])
            var mpx: Double
            if settings.stereoEnabled {
                let sum = 0.45 * (l + r)
                let diff = 0.45 * (l - r)
                let pilot = 0.09 * sin(pilotPhase)
                mpx = sum + pilot + diff * cos(2.0 * pilotPhase)
            } else {
                mpx = 0.45 * (l + r)
            }

            if settings.rdsEnabled && !rdsBits.isEmpty {
                rdsShaped += rdsAlpha * (rdsSymbolSign - rdsShaped)
                mpx += 0.055 * rdsShaped * cos(3.0 * pilotPhase)
            }

            let clampedMPX = max(-1.15, min(1.15, mpx))
            fmPhase = (fmPhase + fmStep * clampedMPX).remainder(dividingBy: 2.0 * .pi)
            outI[n] = Float(cos(fmPhase))
            outQ[n] = Float(sin(fmPhase))

            let nextPilot = pilotPhase + pilotStep
            if nextPilot >= 2.0 * Double.pi {
                pilotPhase = nextPilot - 2.0 * Double.pi
                pilotCycles += 1
                // RDS clock = 19 kHz / 16 = 1187.5 bps (phase-locked to pilot)
                if pilotCycles >= 16 {
                    pilotCycles = 0
                    if !rdsBits.isEmpty {
                        let bit = rdsBits[rdsBitIndex]
                        rdsBitIndex = (rdsBitIndex + 1) % rdsBits.count
                        // Differential BPSK: bit 1 flips phase, bit 0 holds phase
                        if bit == 1 { rdsSymbolSign = -rdsSymbolSign }
                    }
                }
            } else {
                pilotPhase = nextPilot
            }
        }

        cursor += Int64(left.count)
        return FMIQ(sampleRate: iqRate, firstSampleIndex: start, i: outI, q: outQ)
    }

    public mutating func transmit(_ mono: [Float]) throws -> FMIQ {
        try transmit(left: mono, right: mono)
    }
}

/// Broadcast Wideband FM Stereo MPX + 57 kHz RDS receiver.
public struct WFMReceiver: Sendable {
    public let settings: WFMSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var monoFilter: TelevisionFIR
    private var diffFilter: TelevisionFIR
    private var tunerPhase = 0.0
    private var previousIQ = SIMD2<Float>(1, 0)

    // 19 kHz Pilot PLL state
    private var pilotPhase = 0.0
    private var pilotCycles = 0
    private var pilotFreqHz = 19_000.0
    private var pilotI = 0.0, pilotQ = 0.0
    private var pilotMagnitude = 0.0
    private var stereoBlend = 0.0

    // Audio de-emphasis (48 kHz)
    private var deemphL: Float = 0
    private var deemphR: Float = 0

    // 57 kHz DBPSK RDS demodulator state (4× oversampled at 19 kHz / 4 = 4750 Hz)
    private var rdsSubI = 0.0, rdsSubQ = 0.0
    private var rdsWindowI = [Double](repeating: 0, count: 4)
    private var rdsWindowQ = [Double](repeating: 0, count: 4)
    private var rdsPhaseEnergy = [Double](repeating: 0, count: 4)
    private var rdsSubSlot = 0
    private var rdsBestSlot = 0
    private var rdsPrevI = 1.0, rdsPrevQ = 0.0
    private var rdsShiftReg: UInt16 = 0
    private var rdsReceivingPacket = false
    private var rdsPacketBytes: [UInt8] = []
    private var rdsExpectedLength = 0
    private var rdsCurrentByte: UInt8 = 0
    private var rdsBitCount = 0
    private var rdsLockHold = 0.0
    private var decodedPS = ""
    private var decodedRT = ""

    private var cursor: Int64 = 0

    public var decoded: WFMDecodeSnapshot {
        let locked = settings.stereoEnabled && pilotMagnitude > 0.035
        return WFMDecodeSnapshot(
            stereoLocked: locked,
            pilotLevel: Float(min(1, pilotMagnitude / 0.09)),
            rdsLocked: settings.rdsEnabled && rdsLockHold > 0,
            stationName: decodedPS,
            radioText: decodedRT
        )
    }

    public init(settings: WFMSettings = WFMSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.45, settings.deviationHz + 62_000)
        let ifKernel = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 48)
        ifI = TelevisionFIR(ifKernel)
        ifQ = TelevisionFIR(ifKernel)
        let audioKernel = TVSoundFilterDesign.lowpass(settings.audioBandwidthHz, rate: settings.iqSampleRate, radius: 48)
        monoFilter = TelevisionFIR(audioKernel)
        diffFilter = TelevisionFIR(audioKernel)
    }

    /// Demodulate 384 kHz FM IQ into stereo `(left, right)` 48 kHz PCM.
    public mutating func receiveStereo(_ iq: FMIQ) throws -> (left: [Float], right: [Float]) {
        guard iq.sampleRate == settings.iqSampleRate, iq.i.count == iq.q.count,
              iq.i.allSatisfy(\.isFinite), iq.q.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        guard iq.firstSampleIndex == cursor else { throw FMError.discontinuity }
        guard !iq.i.isEmpty else { return ([], []) }

        var tunedI = iq.i, tunedQ = iq.q
        if settings.tuningOffsetHz != 0 {
            let step = -2.0 * Double.pi * settings.tuningOffsetHz / iq.sampleRate
            for n in tunedI.indices {
                let a = Double(tunedI[n]), b = Double(tunedQ[n])
                let c = cos(tunerPhase), s = sin(tunerPhase)
                tunedI[n] = Float(a * c - b * s)
                tunedQ[n] = Float(a * s + b * c)
                tunerPhase = (tunerPhase + step).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let fi = ifI.process(tunedI)
        let fq = ifQ.process(tunedQ)
        let count = fi.count
        let iqRate = settings.iqSampleRate
        let discScale = Float(iqRate / (2.0 * Double.pi * settings.deviationHz))

        var mpx = [Float](repeating: 0, count: count)
        var diffMixed = [Float](repeating: 0, count: count)

        let pilotAlpha = 1.0 - exp(-2.0 * Double.pi * 80.0 / iqRate)
        // Properly damped 2nd-order PLL (~35 Hz loop bandwidth at 384 kHz)
        let omegaN = 2.0 * Double.pi * 35.0 / iqRate
        let pllKp = 1.414 * omegaN
        let pllKiHz = (omegaN * omegaN) * iqRate / (2.0 * Double.pi)

        for n in 0..<count {
            let z = SIMD2(fi[n], fq[n])
            let angle = atan2(Double(z.y * previousIQ.x - z.x * previousIQ.y),
                              Double(z.x * previousIQ.x + z.y * previousIQ.y))
            previousIQ = z
            let sample = Float(angle) * discScale
            mpx[n] = sample

            let dSample = Double(sample)
            let s19 = sin(pilotPhase)
            let c19 = cos(pilotPhase)
            // Quadrature lock to `sin(pilotPhase)`: in-phase is sin, quadrature error is cos
            pilotI += pilotAlpha * (dSample * s19 - pilotI)
            pilotQ += pilotAlpha * (dSample * c19 - pilotQ)
            pilotMagnitude = 2.0 * hypot(pilotI, pilotQ)

            if pilotMagnitude > 0.015 {
                let err = atan2(pilotQ, pilotI)
                pilotFreqHz = min(19_050, max(18_950, pilotFreqHz + pllKiHz * err))
                pilotPhase += 2.0 * Double.pi * pilotFreqHz / iqRate + pllKp * err
            } else {
                pilotFreqHz += (19_000.0 - pilotFreqHz) * 0.0002
                pilotPhase += 2.0 * Double.pi * pilotFreqHz / iqRate
            }

            // 38 kHz DSB-SC L-R demodulation (invariant to π pilot ambiguity)
            diffMixed[n] = Float(2.0 * dSample * cos(2.0 * pilotPhase))

            // 57 kHz DBPSK RDS coherent integration (4 sub-slots per 16-cycle symbol)
            if settings.rdsEnabled {
                rdsSubI += dSample * cos(3.0 * pilotPhase)
                rdsSubQ += dSample * sin(3.0 * pilotPhase)
            }

            if pilotPhase >= 2.0 * Double.pi {
                pilotPhase -= 2.0 * Double.pi
                pilotCycles += 1
                if pilotCycles >= 4 {
                    pilotCycles = 0
                    if settings.rdsEnabled {
                        advanceRDSSubSlot(subI: rdsSubI, subQ: rdsSubQ)
                    }
                    rdsSubI = 0; rdsSubQ = 0
                }
            } else if pilotPhase < 0 {
                pilotPhase += 2.0 * Double.pi
            }
        }

        if rdsLockHold > 0 {
            rdsLockHold = max(0, rdsLockHold - Double(count) / iqRate)
        }

        let monoFiltered = monoFilter.process(mpx)
        let diffFiltered = diffFilter.process(diffMixed)
        let ratio = settings.oversampling
        let audioCount = count / ratio
        var leftOut = [Float](repeating: 0, count: audioCount)
        var rightOut = [Float](repeating: 0, count: audioCount)

        let targetBlend = (settings.stereoEnabled && pilotMagnitude > 0.035)
            ? min(1.0, max(0.0, (pilotMagnitude - 0.035) / 0.04))
            : 0.0
        let deemphAlpha = Float(1.0 / (1.0 + settings.emphasisSeconds * Double(settings.audioSampleRate)))

        for k in 0..<audioCount {
            let idx = k * ratio
            stereoBlend += 0.005 * (targetBlend - stereoBlend)
            let m = monoFiltered[idx]
            let d = diffFiltered[idx] * Float(stereoBlend)
            let rawL = (m + d) * 1.1
            let rawR = (m - d) * 1.1
            deemphL += deemphAlpha * (rawL - deemphL)
            deemphR += deemphAlpha * (rawR - deemphR)
            leftOut[k] = deemphL
            rightOut[k] = deemphR
        }

        cursor += Int64(count)
        return (leftOut, rightOut)
    }

    private mutating func advanceRDSSubSlot(subI: Double, subQ: Double) {
        rdsWindowI[rdsSubSlot] = subI
        rdsWindowQ[rdsSubSlot] = subQ
        let sumI = rdsWindowI[0] + rdsWindowI[1] + rdsWindowI[2] + rdsWindowI[3]
        let sumQ = rdsWindowQ[0] + rdsWindowQ[1] + rdsWindowQ[2] + rdsWindowQ[3]
        let energy = sumI * sumI + sumQ * sumQ
        rdsPhaseEnergy[rdsSubSlot] = rdsPhaseEnergy[rdsSubSlot] * 0.92 + energy * 0.08

        // Pick the symbol boundary phase with highest matched-filter energy
        if rdsSubSlot == 3 {
            var best = 0
            for k in 1..<4 where rdsPhaseEnergy[k] > rdsPhaseEnergy[best] { best = k }
            rdsBestSlot = best
        }

        if rdsSubSlot == rdsBestSlot {
            processRDSSymbol(i: sumI, q: sumQ)
        }
        rdsSubSlot = (rdsSubSlot + 1) & 3
    }

    private mutating func processRDSSymbol(i: Double, q: Double) {
        let dot = i * rdsPrevI + q * rdsPrevQ
        let mag = hypot(i, q)
        rdsPrevI = i; rdsPrevQ = q
        guard mag > 0.5 else { return }

        let bit: UInt8 = dot < 0 ? 1 : 0

        if !rdsReceivingPacket {
            rdsShiftReg = (rdsShiftReg << 1) | UInt16(bit)
            if rdsShiftReg == WFMRDSCodec.syncWord {
                rdsReceivingPacket = true
                rdsPacketBytes.removeAll(keepingCapacity: true)
                rdsExpectedLength = 0
                rdsCurrentByte = 0
                rdsBitCount = 0
            }
            return
        }

        rdsCurrentByte = (rdsCurrentByte << 1) | bit
        rdsBitCount += 1
        guard rdsBitCount == 8 else { return }
        rdsBitCount = 0
        rdsPacketBytes.append(rdsCurrentByte)
        rdsCurrentByte = 0

        if rdsPacketBytes.count == 2 {
            let payloadLen = Int(rdsPacketBytes[1])
            guard payloadLen > 0 && payloadLen <= 64 else {
                rdsReceivingPacket = false
                return
            }
            // type(1) + len(1) + payload(payloadLen) + crc(1)
            rdsExpectedLength = 2 + payloadLen + 1
        } else if rdsExpectedLength > 0 && rdsPacketBytes.count == rdsExpectedLength {
            let body = Array(rdsPacketBytes.dropLast())
            let receivedCRC = rdsPacketBytes.last!
            if WFMRDSCodec.crc8(body) == receivedCRC {
                let type = body[0]
                let payload = Array(body.dropFirst(2))
                if let str = String(bytes: payload, encoding: .utf8) {
                    if type == WFMRDSCodec.typePS {
                        decodedPS = str.trimmingCharacters(in: .whitespaces)
                        rdsLockHold = 3.5
                    } else if type == WFMRDSCodec.typeRT {
                        decodedRT = str.trimmingCharacters(in: .whitespaces)
                        rdsLockHold = 3.5
                    }
                }
            }
            rdsReceivingPacket = false
        }
    }
}

public struct WFMEngine: Sendable {
    public private(set) var transmitter: WFMTransmitter
    public private(set) var receiver: WFMReceiver

    public init(settings: WFMSettings = WFMSettings()) throws {
        transmitter = try WFMTransmitter(settings: settings)
        receiver = try WFMReceiver(settings: settings)
    }

    public mutating func process(left: [Float], right: [Float]) throws -> (left: [Float], right: [Float]) {
        let iq = try transmitter.transmit(left: left, right: right)
        return try receiver.receiveStereo(iq)
    }
}
