import Foundation
import Network
import AnalogCore

// MARK: - KiwiSDR Binary SND Frame Parser

struct KiwiSNDFrame: Equatable, Sendable {
    let flags: UInt8
    let sequence: UInt32
    let sMeterDBm: Float
    let i: [Float]
    let q: [Float]
}

enum KiwiSNDFrameParser {
    static let flagCompressed: UInt8 = 0x10
    static let flagStereoIQ: UInt8 = 0x08
    static let flagLittleEndian: UInt8 = 0x80

    /// Parses a KiwiSDR `/SND` binary WebSocket message into normalized complex I/Q.
    /// Layout:
    ///   [0..2]  "SND"
    ///   [3]     flags (0x08 = stereo/IQ + 10-byte GPS header, 0x80 = little-endian)
    ///   [4..7]  sequence (UInt32 LE)
    ///   [8..9]  s-meter (UInt16 BE -> 0.1 * raw - 127.0 dBm)
    ///   [10..19] optional 10-byte GPS timestamp when stereo/IQ
    ///   [offset...] interleaved signed 16-bit (I, Q) pairs
    static func parse(_ data: Data, expectIQ: Bool = true) -> KiwiSNDFrame? {
        guard data.count >= 10 else { return nil }
        return data.withUnsafeBytes { raw -> KiwiSNDFrame? in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            guard base[0] == 0x53, base[1] == 0x4E, base[2] == 0x44 else { return nil } // "SND"
            let flags = base[3]
            let seq = UInt32(base[4])
                | (UInt32(base[5]) << 8)
                | (UInt32(base[6]) << 16)
                | (UInt32(base[7]) << 24)
            let rawSMeter = (UInt16(base[8]) << 8) | UInt16(base[9])
            let sMeterDBm = Float(rawSMeter) * 0.1 - 127.0

            // Compressed ADPCM is mono audio, not raw IQ.
            if (flags & flagCompressed) != 0 { return nil }
            // Wait until the server confirms IQ stereo frames (0x08) after SET mod=iq.
            if expectIQ && (flags & flagStereoIQ) == 0 { return nil }

            let hasGPSHeader = (flags & flagStereoIQ) != 0
            let payloadOffset = hasGPSHeader ? 20 : 10
            guard data.count > payloadOffset else { return nil }
            let payloadBytes = data.count - payloadOffset
            let pairCount = payloadBytes / 4
            guard pairCount > 0 else { return nil }

            let littleEndian = (flags & flagLittleEndian) != 0
            var outI = [Float](repeating: 0, count: pairCount)
            var outQ = [Float](repeating: 0, count: pairCount)
            let scale: Float = 1.0 / 32768.0
            var offset = payloadOffset
            for k in 0..<pairCount {
                let iRaw: Int16
                let qRaw: Int16
                if littleEndian {
                    iRaw = Int16(bitPattern: UInt16(base[offset]) | (UInt16(base[offset + 1]) << 8))
                    qRaw = Int16(bitPattern: UInt16(base[offset + 2]) | (UInt16(base[offset + 3]) << 8))
                } else {
                    iRaw = Int16(bitPattern: (UInt16(base[offset]) << 8) | UInt16(base[offset + 1]))
                    qRaw = Int16(bitPattern: (UInt16(base[offset + 2]) << 8) | UInt16(base[offset + 3]))
                }
                outI[k] = Float(iRaw) * scale
                outQ[k] = Float(qRaw) * scale
                offset += 4
            }
            return KiwiSNDFrame(flags: flags, sequence: seq, sMeterDBm: sMeterDBm, i: outI, q: outQ)
        }
    }
}

// MARK: - SpyServer Binary Protocol Codec

enum SpyServerProtocol {
    static let protocolVersion: UInt32 = (2 << 24) | (0 << 16) | 1700 // 0x020006A4

    static let cmdHello: UInt32 = 0
    static let cmdSetSetting: UInt32 = 2

    static let settingStreamingMode: UInt32 = 0
    static let settingStreamingEnabled: UInt32 = 1
    static let settingGain: UInt32 = 2
    static let settingIQFormat: UInt32 = 100
    static let settingIQFrequency: UInt32 = 101
    static let settingIQDecimation: UInt32 = 102
    static let settingIQDigitalGain: UInt32 = 103
    static let settingFFTFormat: UInt32 = 200
    static let settingFFTFrequency: UInt32 = 201
    static let settingFFTDecimation: UInt32 = 202
    static let settingFFTDBOffset: UInt32 = 203
    static let settingFFTDBRange: UInt32 = 204
    static let settingFFTDisplayPixels: UInt32 = 205

    static let streamingModeIQOnly: UInt32 = 1
    static let streamingModeFFTIQ: UInt32 = 3
    static let streamFormatUInt8: UInt32 = 1
    static let streamFormatInt16: UInt32 = 2

    static let msgTypeDeviceInfo: UInt32 = 0
    static let msgTypeClientSync: UInt32 = 1
    static let msgTypeUInt8IQ: UInt32 = 100
    static let msgTypeInt16IQ: UInt32 = 101
    static let msgTypeUInt8FFT: UInt32 = 102
    static let msgTypeFloatIQ: UInt32 = 103

    struct MessageHeader: Equatable, Sendable {
        let protocolID: UInt32
        let messageType: UInt32
        let streamType: UInt32
        let sequenceNumber: UInt32
        let bodySize: UInt32
    }

    struct DeviceInfo: Equatable, Sendable {
        let deviceType: UInt32
        let maximumSampleRate: UInt32
        let maximumBandwidth: UInt32
        let decimationStageCount: UInt32
        let gainStageCount: UInt32
        let maximumGainIndex: UInt32
        let minimumFrequency: UInt32
        let maximumFrequency: UInt32
        let minimumIQDecimation: UInt32
    }

    static func encodeHello(clientName: String = "AnaLine") -> Data {
        let nameBytes = Array(clientName.utf8)
        let bodySize = UInt32(4 + nameBytes.count)
        var data = Data(capacity: 12 + nameBytes.count)
        appendLE(&data, cmdHello)
        appendLE(&data, bodySize)
        appendLE(&data, protocolVersion)
        data.append(contentsOf: nameBytes)
        return data
    }

    static func encodeSetSetting(_ setting: UInt32, value: UInt32) -> Data {
        var data = Data(capacity: 16)
        appendLE(&data, cmdSetSetting)
        appendLE(&data, UInt32(8))
        appendLE(&data, setting)
        appendLE(&data, value)
        return data
    }

    static func decodeHeader(_ data: Data) -> MessageHeader? {
        guard data.count >= 20 else { return nil }
        return MessageHeader(
            protocolID: readLE32(data, at: 0),
            messageType: readLE32(data, at: 4) & 0xFFFF,
            streamType: readLE32(data, at: 8),
            sequenceNumber: readLE32(data, at: 12),
            bodySize: readLE32(data, at: 16)
        )
    }

    static func decodeDeviceInfo(_ body: Data) -> DeviceInfo? {
        guard body.count >= 48 else { return nil }
        return DeviceInfo(
            deviceType: readLE32(body, at: 0),
            maximumSampleRate: readLE32(body, at: 12),
            maximumBandwidth: readLE32(body, at: 16),
            decimationStageCount: readLE32(body, at: 20),
            gainStageCount: readLE32(body, at: 24),
            maximumGainIndex: readLE32(body, at: 28),
            minimumFrequency: readLE32(body, at: 32),
            maximumFrequency: readLE32(body, at: 36),
            minimumIQDecimation: readLE32(body, at: 44)
        )
    }

    static func decodeIQ(type: UInt32, body: Data) -> ([Float], [Float])? {
        switch type {
        case msgTypeUInt8IQ:
            let count = body.count / 2
            guard count > 0 else { return nil }
            var i = [Float](repeating: 0, count: count)
            var q = [Float](repeating: 0, count: count)
            body.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for k in 0..<count {
                    i[k] = (Float(p[k * 2]) - 127.5) / 127.5
                    q[k] = (Float(p[k * 2 + 1]) - 127.5) / 127.5
                }
            }
            return (i, q)

        case msgTypeInt16IQ:
            let count = body.count / 4
            guard count > 0 else { return nil }
            var i = [Float](repeating: 0, count: count)
            var q = [Float](repeating: 0, count: count)
            let scale: Float = 1.0 / 32768.0
            body.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for k in 0..<count {
                    let o = k * 4
                    let iv = Int16(bitPattern: UInt16(p[o]) | (UInt16(p[o + 1]) << 8))
                    let qv = Int16(bitPattern: UInt16(p[o + 2]) | (UInt16(p[o + 3]) << 8))
                    i[k] = Float(iv) * scale
                    q[k] = Float(qv) * scale
                }
            }
            return (i, q)

        case msgTypeFloatIQ:
            let count = body.count / 8
            guard count > 0 else { return nil }
            var i = [Float](repeating: 0, count: count)
            var q = [Float](repeating: 0, count: count)
            body.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                for k in 0..<count {
                    let o = k * 8
                    let ib = UInt32(p[o]) | (UInt32(p[o + 1]) << 8) | (UInt32(p[o + 2]) << 16) | (UInt32(p[o + 3]) << 24)
                    let qb = UInt32(p[o + 4]) | (UInt32(p[o + 5]) << 8) | (UInt32(p[o + 6]) << 16) | (UInt32(p[o + 7]) << 24)
                    i[k] = Float(bitPattern: ib)
                    q[k] = Float(bitPattern: qb)
                }
            }
            return (i, q)

        default:
            return nil
        }
    }

    static func decodeUInt8FFT(body: Data, centerHz: Double, spanHz: Double) -> TVSpectrum? {
        guard body.count >= 16, spanHz > 0 else { return nil }
        var powerDB = [Float](repeating: -100, count: body.count)
        body.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for k in 0..<body.count {
                powerDB[k] = min(0, max(-100, Float(p[k]) / 2.55 - 100.0))
            }
        }
        return TVSpectrum(sampleRate: spanHz, centerHz: centerHz, powerDB: powerDB)
    }

    private static func appendLE(_ data: inout Data, _ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func readLE32(_ data: Data, at offset: Int) -> UInt32 {
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            return UInt32(p[offset])
                | (UInt32(p[offset + 1]) << 8)
                | (UInt32(p[offset + 2]) << 16)
                | (UInt32(p[offset + 3]) << 24)
        }
    }
}

// MARK: - RTL-TCP Protocol Helpers

enum RTLTCPProtocol {
    static func encodeCommand(_ opcode: UInt8, value: UInt32) -> Data {
        var data = Data(capacity: 5)
        data.append(opcode)
        var be = value.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
        return data
    }

    static func decodeUInt8IQ(_ data: Data) -> ([Float], [Float]) {
        let count = data.count / 2
        guard count > 0 else { return ([], []) }
        var i = [Float](repeating: 0, count: count)
        var q = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            let p = raw.bindMemory(to: UInt8.self)
            for k in 0..<count {
                i[k] = (Float(p[k * 2]) - 127.5) / 127.5
                q[k] = (Float(p[k * 2 + 1]) - 127.5) / 127.5
            }
        }
        return (i, q)
    }
}

// MARK: - Thread-Safe Resampling External IQ Ring Buffer

/// Bridges asynchronous network IQ packets (at 12 kS/s – 384 kS/s) into the
/// synchronous 768 kHz RadioSceneEngine receiver front-end grid without locks
/// blocking the network or DSP for more than a few microseconds.
final class RadioExternalIQBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var ringI: [Float]
    private var ringQ: [Float]
    private var readIndex = 0
    private var writeIndex = 0
    private var available = 0
    private var inputRate: Double = 12_000.0
    private var fractionalPos: Double = 0.0
    private var lastI: Float = 0
    private var lastQ: Float = 0
    private let capacity: Int
    private var nativeHistoryI = [Float](repeating: 0, count: 2048)
    private var nativeHistoryQ = [Float](repeating: 0, count: 2048)
    private var nativeHistoryWrite = 0
    private var nativeHistoryCount = 0

    init(capacity: Int = 524_288) {
        self.capacity = capacity
        self.ringI = [Float](repeating: 0, count: capacity)
        self.ringQ = [Float](repeating: 0, count: capacity)
    }

    var currentInputRate: Double {
        lock.lock(); defer { lock.unlock() }
        return inputRate
    }

    var bufferedSeconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(available) / max(1, inputRate)
    }

    func setInputRate(_ rate: Double) {
        guard rate.isFinite, rate >= 4_000, rate <= 4_000_000 else { return }
        lock.lock()
        if abs(inputRate - rate) > 1 {
            inputRate = rate
        }
        lock.unlock()
    }

    func reset() {
        lock.lock()
        readIndex = 0
        writeIndex = 0
        available = 0
        fractionalPos = 0
        lastI = 0
        lastQ = 0
        nativeHistoryWrite = 0
        nativeHistoryCount = 0
        lock.unlock()
    }

    func push(i: [Float], q: [Float], sampleRate: Double? = nil) {
        let count = min(i.count, q.count)
        guard count > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if let sampleRate, sampleRate.isFinite, sampleRate >= 4_000 {
            inputRate = sampleRate
        }
        // Keep latency bounded below ~0.65 s by discarding oldest samples on buildup.
        let maxLatencySamples = min(capacity - 1, max(4096, Int(inputRate * 0.65)))
        if available + count > maxLatencySamples {
            let drop = min(available, available + count - maxLatencySamples / 2)
            readIndex = (readIndex + drop) % capacity
            available -= drop
            fractionalPos = 0
        }
        let toWrite = min(count, capacity - available)
        let start = count - toWrite
        for k in 0..<toWrite {
            let si = i[start + k]
            let sq = q[start + k]
            ringI[writeIndex] = si
            ringQ[writeIndex] = sq
            writeIndex += 1
            if writeIndex == capacity { writeIndex = 0 }
            nativeHistoryI[nativeHistoryWrite] = si
            nativeHistoryQ[nativeHistoryWrite] = sq
            nativeHistoryWrite = (nativeHistoryWrite + 1) & 2047
            if nativeHistoryCount < 2048 { nativeHistoryCount += 1 }
        }
        available += toWrite
    }

    /// Returns a contiguous 2048-sample native-rate IQ snapshot for high-resolution
    /// Panorama FFT analysis across the exact WebSDR IQ window.
    func nativeSpectrumWindow() -> (i: [Float], q: [Float], rate: Double)? {
        lock.lock()
        defer { lock.unlock() }
        guard nativeHistoryCount >= 2048 else { return nil }
        var outI = [Float](repeating: 0, count: 2048)
        var outQ = [Float](repeating: 0, count: 2048)
        let tail = 2048 - nativeHistoryWrite
        outI.withUnsafeMutableBufferPointer { dst in
            nativeHistoryI.withUnsafeBufferPointer { src in
                dst.baseAddress!.update(from: src.baseAddress! + nativeHistoryWrite, count: tail)
                if nativeHistoryWrite > 0 {
                    (dst.baseAddress! + tail).update(from: src.baseAddress!, count: nativeHistoryWrite)
                }
            }
        }
        outQ.withUnsafeMutableBufferPointer { dst in
            nativeHistoryQ.withUnsafeBufferPointer { src in
                dst.baseAddress!.update(from: src.baseAddress! + nativeHistoryWrite, count: tail)
                if nativeHistoryWrite > 0 {
                    (dst.baseAddress! + tail).update(from: src.baseAddress!, count: nativeHistoryWrite)
                }
            }
        }
        return (outI, outQ, inputRate)
    }

    /// Resamples `outputCount` complex samples onto `targetRate` (768 kHz).
    func popResampled(outputCount: Int, targetRate: Double = RadioSceneSettings.sampleRate) -> (i: [Float], q: [Float]) {
        guard outputCount > 0 else { return ([], []) }
        lock.lock()
        defer { lock.unlock() }

        var outI = [Float](repeating: 0, count: outputCount)
        var outQ = [Float](repeating: 0, count: outputCount)
        guard available >= 2 else {
            // Smooth decay to zero on momentary network underrun (prevents clicks).
            var li = lastI, lq = lastQ
            for n in 0..<outputCount {
                li *= 0.992; lq *= 0.992
                outI[n] = li; outQ[n] = lq
            }
            lastI = li; lastQ = lq
            return (outI, outQ)
        }

        let step = inputRate / targetRate
        var pos = fractionalPos
        var consumed = 0
        let maxReadable = available - 1

        for n in 0..<outputCount {
            let idx = Int(pos)
            if idx >= maxReadable {
                // Smooth fade tail if we reach the end of buffered samples mid-block.
                lastI *= 0.992; lastQ *= 0.992
                outI[n] = lastI; outQ[n] = lastQ
                continue
            }
            let frac = Float(pos - Double(idx))
            let p0 = (readIndex + idx) % capacity
            let p1 = p0 + 1 == capacity ? 0 : p0 + 1
            let si = ringI[p0] + (ringI[p1] - ringI[p0]) * frac
            let sq = ringQ[p0] + (ringQ[p1] - ringQ[p0]) * frac
            outI[n] = si
            outQ[n] = sq
            lastI = si
            lastQ = sq
            pos += step
            consumed = Int(pos)
        }

        let advance = min(available - 1, consumed)
        readIndex = (readIndex + advance) % capacity
        available -= advance
        fractionalPos = max(0, pos - Double(advance))
        return (outI, outQ)
    }
}

// MARK: - Proxied TCP Stream Helper (Direct / HTTP CONNECT / SOCKS5)

private final class ProxiedTCPStream: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.analine.radio.websdr.tcp", qos: .userInitiated)
    private var connection: NWConnection?
    private let targetHost: String
    private let targetPort: Int
    private let proxy: RadioProxyEndpoint?
    private var cancelled = false

    init(targetHost: String, targetPort: Int, proxy: RadioProxyEndpoint?) {
        self.targetHost = targetHost
        self.targetPort = targetPort
        self.proxy = proxy
    }

    func connect() async throws {
        let connectHost = proxy?.host ?? targetHost
        let connectPort = proxy?.port ?? targetPort
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: connectPort)) else {
            throw URLError(.badURL)
        }
        let conn = NWConnection(host: NWEndpoint.Host(connectHost), port: nwPort, using: .tcp)
        self.connection = conn

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            final class OnceGate: @unchecked Sendable {
                private let lock = NSLock()
                private var fired = false
                func claim() -> Bool {
                    lock.withLock {
                        if fired { return false }
                        fired = true
                        return true
                    }
                }
            }
            let gate = OnceGate()
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if gate.claim() { continuation.resume() }
                case .failed(let error):
                    if gate.claim() { continuation.resume(throwing: error) }
                case .cancelled:
                    if gate.claim() { continuation.resume(throwing: CancellationError()) }
                default:
                    break
                }
            }
            conn.start(queue: queue)
        }

        if let proxy {
            switch proxy.scheme {
            case .http, .https:
                try await performHTTPConnect(proxy: proxy)
            case .socks5:
                try await performSOCKS5Handshake(proxy: proxy)
            }
        }
    }

    func send(_ data: Data) async throws {
        guard let conn = connection, !cancelled else { throw CancellationError() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            conn.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    func receiveExact(_ count: Int) async throws -> Data {
        var buffer = Data()
        buffer.reserveCapacity(count)
        while buffer.count < count {
            let chunk = try await receiveChunk(minLength: 1, maxLength: count - buffer.count)
            if chunk.isEmpty { throw URLError(.networkConnectionLost) }
            buffer.append(chunk)
        }
        return buffer
    }

    func receiveChunk(minLength: Int = 1, maxLength: Int = 65_536) async throws -> Data {
        guard let conn = connection, !cancelled else { throw CancellationError() }
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            conn.receive(minimumIncompleteLength: minLength, maximumLength: maxLength) { content, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let content, !content.isEmpty {
                    continuation.resume(returning: content)
                } else if isComplete {
                    continuation.resume(throwing: URLError(.networkConnectionLost))
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
    }

    func cancel() {
        cancelled = true
        connection?.cancel()
        connection = nil
    }

    private func performHTTPConnect(proxy: RadioProxyEndpoint) async throws {
        var lines = [
            "CONNECT \(targetHost):\(targetPort) HTTP/1.1",
            "Host: \(targetHost):\(targetPort)",
            "User-Agent: AnaLine/1.0"
        ]
        if let user = proxy.username, !user.isEmpty {
            let token = Data("\(user):\(proxy.password ?? "")".utf8).base64EncodedString()
            lines.append("Proxy-Authorization: Basic \(token)")
        }
        let headerText = lines.joined(separator: "\r\n") + "\r\n\r\n"
        try await send(Data(headerText.utf8))

        var response = Data()
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A])
        while response.range(of: delimiter) == nil {
            let byte = try await receiveExact(1)
            response.append(byte)
            if response.count > 8192 { throw URLError(.badServerResponse) }
        }
        guard let text = String(data: response, encoding: .utf8),
              let statusLine = text.split(separator: "\r\n").first,
              statusLine.contains(" 200") else {
            throw NSError(domain: "RadioWebSDR", code: -10,
                          userInfo: [NSLocalizedDescriptionKey: L("HTTP proxy rejected CONNECT tunnel.")])
        }
    }

    private func performSOCKS5Handshake(proxy: RadioProxyEndpoint) async throws {
        let hasAuth = !(proxy.username ?? "").isEmpty
        let greeting: [UInt8] = hasAuth ? [0x05, 0x02, 0x00, 0x02] : [0x05, 0x01, 0x00]
        try await send(Data(greeting))
        let methodResp = try await receiveExact(2)
        guard methodResp[0] == 0x05, methodResp[1] != 0xFF else {
            throw NSError(domain: "RadioWebSDR", code: -11,
                          userInfo: [NSLocalizedDescriptionKey: L("SOCKS5 proxy rejected authentication.")])
        }
        if methodResp[1] == 0x02 {
            let userBytes = Array((proxy.username ?? "").utf8)
            let passBytes = Array((proxy.password ?? "").utf8)
            guard userBytes.count <= 255, passBytes.count <= 255 else { throw URLError(.userAuthenticationRequired) }
            var auth = Data([0x01, UInt8(userBytes.count)])
            auth.append(contentsOf: userBytes)
            auth.append(UInt8(passBytes.count))
            auth.append(contentsOf: passBytes)
            try await send(auth)
            let authResp = try await receiveExact(2)
            guard authResp[1] == 0x00 else {
                throw NSError(domain: "RadioWebSDR", code: -12,
                              userInfo: [NSLocalizedDescriptionKey: L("SOCKS5 proxy authentication failed.")])
            }
        }

        let hostBytes = Array(targetHost.utf8)
        guard hostBytes.count <= 255 else { throw URLError(.badURL) }
        var req = Data([0x05, 0x01, 0x00, 0x03, UInt8(hostBytes.count)])
        req.append(contentsOf: hostBytes)
        req.append(UInt8((targetPort >> 8) & 0xFF))
        req.append(UInt8(targetPort & 0xFF))
        try await send(req)

        let replyHead = try await receiveExact(4)
        guard replyHead[0] == 0x05, replyHead[1] == 0x00 else {
            throw NSError(domain: "RadioWebSDR", code: -13,
                          userInfo: [NSLocalizedDescriptionKey: String(format: L("SOCKS5 connect failed (code %d)."), Int(replyHead[1]))])
        }
        switch replyHead[3] {
        case 0x01: _ = try await receiveExact(6) // IPv4 + port
        case 0x03:
            let len = Int((try await receiveExact(1))[0])
            _ = try await receiveExact(len + 2)
        case 0x04: _ = try await receiveExact(18) // IPv6 + port
        default: break
        }
        _ = greeting.count
    }
}

// MARK: - Active Stream Connection Wrapper

enum RadioWebSDRConnectionStatus: Equatable, Sendable {
    case local
    case connecting
    case streaming
    case error(String)

    var isActive: Bool {
        switch self {
        case .connecting, .streaming: true
        case .local, .error: false
        }
    }
}

@MainActor
final class RadioWebSDRViewport: ObservableObject {
    @Published var centerHz: Double = 15_000_000
    @Published var spanHz: Double = 30_000_000
    @Published var maxBandwidthHz: Double = 30_000_000
    @Published var maxZoom: Int = 14
    var isSpyServer: Bool = false

    var minSpanHz: Double {
        max(1_000, maxBandwidthHz / Double(1 << max(0, maxZoom)))
    }

    var logZoom: Double {
        let bw = max(12_000, maxBandwidthHz)
        let s = min(bw, max(minSpanHz, spanHz))
        return min(Double(maxZoom), max(0, log2(bw / s)))
    }

    /// Integer server zoom level whose span covers the current continuous UI viewport.
    var serverZoom: Int {
        min(maxZoom, max(0, Int(floor(logZoom + 1e-6))))
    }

    var isZoomed: Bool {
        spanHz < maxBandwidthHz * 0.995
    }

    func clampedCenter(_ raw: Double, forSpan s: Double) -> Double {
        if isSpyServer {
            return RadioFrequencyFormat.clamped(raw)
        }
        let bw = max(12_000, maxBandwidthHz)
        let half = min(bw, max(1_000, s)) * 0.5
        return min(max(half, raw), max(half, bw - half))
    }

    func reset(maxBandwidthHz bw: Double, maxZoom z: Int, centerHz c: Double, isSpyServer spy: Bool) {
        self.isSpyServer = spy
        self.maxBandwidthHz = max(12_000, bw)
        self.maxZoom = max(1, z)
        self.spanHz = self.maxBandwidthHz
        self.centerHz = clampedCenter(c, forSpan: self.spanHz)
    }
}

@MainActor
final class RadioWebSDRSlotState: ObservableObject {
    @Published var server: RadioWebSDRServer?
    @Published var status: RadioWebSDRConnectionStatus = .local
    @Published var sampleRateHz: Double = 12_000
    @Published var sMeterDBm: Float?
    @Published var bufferedMilliseconds: Double = 0
    @Published var widebandAvailable = false
    @Published var widebandMaxZoom: Int = 14
    @Published var widebandMaxBandwidthHz: Double = 30_000_000
}

private final class ActiveWebSDRStream: @unchecked Sendable {
    let server: RadioWebSDRServer
    let buffer = RadioExternalIQBuffer()
    private let lock = NSLock()
    private var currentTuningHz: Double
    private var currentSampleRateHz: Double = 12_000
    private var wfZoom: Int = 0
    private var wfMaxZoom: Int = 14
    private var wfMaxBandwidthHz: Double = 30_000_000
    private var wfFFTSize: Int = 1024
    private var wfCenterHz: Double = 15_000_000
    private var wfSpeed: Int = 4
    private var spyMaxSampleRate: Double = 2_500_000
    private var spyMaxDecimation: Int = 6
    private var task: Task<Void, Never>?
    private var pendingWFTask: Task<Void, Never>?
    private var wsTask: URLSessionWebSocketTask?
    private var wfTask: URLSessionWebSocketTask?
    private var wsSession: URLSession?
    private var tcpStream: ProxiedTCPStream?
    private var lastRetuneTime = ContinuousClock.now - .seconds(1)
    private var lastWFCommandTime = ContinuousClock.now - .seconds(1)
    private let onStatus: @Sendable (RadioWebSDRConnectionStatus, Double?, Float?) -> Void
    private let onWidebandSpectrum: @Sendable (TVSpectrum, Double, Int) -> Void

    init(server: RadioWebSDRServer, initialTuningHz: Double,
         initialKiwiWFSpeed: Int = 4,
         networkConfig: RadioNetworkConfigSnapshot,
         onStatus: @escaping @Sendable (RadioWebSDRConnectionStatus, Double?, Float?) -> Void,
         onWidebandSpectrum: @escaping @Sendable (TVSpectrum, Double, Int) -> Void) {
        self.server = server
        self.currentTuningHz = initialTuningHz
        self.wfSpeed = min(4, max(1, initialKiwiWFSpeed))
        self.wfCenterHz = server.platform == .spyServer ? initialTuningHz : 15_000_000
        self.onStatus = onStatus
        self.onWidebandSpectrum = onWidebandSpectrum
        self.task = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            await self.run(networkConfig: networkConfig)
        }
    }

    var tuningHz: Double {
        lock.lock(); defer { lock.unlock() }
        return currentTuningHz
    }

    func setWidebandView(centerHz: Double, zoom: Int, force: Bool = false) {
        let now = ContinuousClock.now
        let (ws, tcp, clampedZoom, clampedCenter, maxBW, maxDec, shouldScheduleTrailing): (URLSessionWebSocketTask?, ProxiedTCPStream?, Int, Double, Double, Int, Bool) = lock.withLock {
            let maxZ = server.platform == .spyServer ? spyMaxDecimation : wfMaxZoom
            let z = min(max(0, maxZ), max(0, zoom))
            let bw = server.platform == .spyServer ? spyMaxSampleRate : wfMaxBandwidthHz
            let span = bw / Double(1 << z)
            let c: Double
            if server.platform == .spyServer {
                c = max(RadioSceneSettings.minFrequencyHz, min(RadioSceneSettings.maxFrequencyHz, centerHz))
            } else {
                let half = span / 2.0
                c = min(max(half, centerHz), max(half, bw - half))
            }
            let changed = (z != wfZoom) || abs(c - wfCenterHz) >= max(50, span * 0.001)
            wfZoom = z
            wfCenterHz = c
            if force || (changed && (now - lastWFCommandTime >= .milliseconds(50))) {
                lastWFCommandTime = now
                pendingWFTask?.cancel()
                pendingWFTask = nil
                return (wfTask, tcpStream, z, c, bw, maxZ, false)
            }
            let needTrailing = changed && pendingWFTask == nil
            return (nil, nil, z, c, bw, maxZ, needTrailing)
        }

        if shouldScheduleTrailing {
            let task = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(55))
                guard !Task.isCancelled, let self else { return }
                let target: (Double, Int) = self.lock.withLock {
                    self.pendingWFTask = nil
                    return (self.wfCenterHz, self.wfZoom)
                }
                self.setWidebandView(centerHz: target.0, zoom: target.1, force: true)
            }
            lock.withLock {
                if pendingWFTask == nil { pendingWFTask = task } else { task.cancel() }
            }
            return
        }

        switch server.platform {
        case .kiwiSDR, .web888, .phantomSDRPlus:
            guard let ws else { return }
            let cmd = String(format: "SET zoom=%d cf=%.3f", clampedZoom, clampedCenter / 1_000.0)
            ws.send(.string(cmd)) { _ in }
        case .spyServer:
            guard let tcp else { return }
            let dec = UInt32(min(maxDec, max(0, clampedZoom)))
            let freq = UInt32(clamping: Int64(clampedCenter.rounded()))
            let p1 = SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTDecimation, value: dec)
            let p2 = SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTFrequency, value: freq)
            _ = maxBW
            Task.detached {
                try? await tcp.send(p1)
                try? await tcp.send(p2)
            }
        case .rtlTCP:
            break
        }
    }

    func setKiwiWaterfallSpeed(_ speed: Int) {
        let clamped = min(4, max(1, speed))
        let ws: URLSessionWebSocketTask? = lock.withLock {
            wfSpeed = clamped
            return wfTask
        }
        guard server.platform == .kiwiSDR || server.platform == .web888 || server.platform == .phantomSDRPlus,
              let ws else { return }
        ws.send(.string("SET wf_speed=\(clamped)")) { _ in }
    }

    func retune(frequencyHz: Double) {
        lock.lock()
        let prev = currentTuningHz
        currentTuningHz = frequencyHz
        let rate = currentSampleRateHz
        let now = ContinuousClock.now
        let shouldSend = abs(prev - frequencyHz) >= 1 && (now - lastRetuneTime >= .milliseconds(35))
        if shouldSend { lastRetuneTime = now }
        let ws = wsTask
        let tcp = tcpStream
        lock.unlock()

        guard shouldSend else { return }
        switch server.platform {
        case .kiwiSDR, .web888, .phantomSDRPlus:
            guard let ws else { return }
            let halfCut = Int(min(22_000, max(4_800, rate * 0.46)))
            let kHz = frequencyHz / 1_000.0
            let cmd = String(format: "SET mod=iq low_cut=%d high_cut=%d freq=%.3f", -halfCut, halfCut, kHz)
            ws.send(.string(cmd)) { _ in }
        case .spyServer:
            guard let tcp else { return }
            let packet = SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQFrequency, value: UInt32(clamping: Int64(frequencyHz.rounded())))
            Task.detached { try? await tcp.send(packet) }
        case .rtlTCP:
            guard let tcp else { return }
            let packet = RTLTCPProtocol.encodeCommand(0x01, value: UInt32(clamping: Int64(frequencyHz.rounded())))
            Task.detached { try? await tcp.send(packet) }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        lock.lock()
        let pendingWF = pendingWFTask; pendingWFTask = nil
        let ws = wsTask; wsTask = nil
        let wf = wfTask; wfTask = nil
        let sess = wsSession; wsSession = nil
        let tcp = tcpStream; tcpStream = nil
        lock.unlock()
        pendingWF?.cancel()
        ws?.cancel(with: .normalClosure, reason: nil)
        wf?.cancel(with: .normalClosure, reason: nil)
        sess?.invalidateAndCancel()
        tcp?.cancel()
        buffer.reset()
    }

    private func run(networkConfig: RadioNetworkConfigSnapshot) async {
        onStatus(.connecting, nil, nil)
        do {
            switch server.platform {
            case .kiwiSDR, .web888, .phantomSDRPlus:
                try await runKiwiWebSocket(networkConfig: networkConfig)
            case .spyServer:
                try await runSpyServer(networkConfig: networkConfig)
            case .rtlTCP:
                try await runRTLTCP(networkConfig: networkConfig)
            }
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled {
                onStatus(.error(error.localizedDescription), nil, nil)
            }
        }
    }

    private func runKiwiWebSocket(networkConfig: RadioNetworkConfigSnapshot) async throws {
        let scheme = server.useTLS ? "wss" : "ws"
        let timestamp = Int(Date().timeIntervalSince1970)
        let prefix = server.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let baseURL = prefix.isEmpty
            ? "\(scheme)://\(server.host):\(server.port)/\(timestamp)"
            : "\(scheme)://\(server.host):\(server.port)/\(prefix)/\(timestamp)"
        guard let sndURL = URL(string: "\(baseURL)/SND"),
              let wfURL = URL(string: "\(baseURL)/W/F") else { throw URLError(.badURL) }

        let session = URLSession(configuration: networkConfig.makeURLSessionConfiguration(timeout: 15))
        let ws = session.webSocketTask(with: sndURL)
        let initialHz: Double = lock.withLock {
            wsSession = session
            wsTask = ws
            return currentTuningHz
        }
        defer {
            ws.cancel(with: .normalClosure, reason: nil)
            let wf = lock.withLock { () -> URLSessionWebSocketTask? in
                let old = wfTask; wfTask = nil; return old
            }
            wf?.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }

        ws.resume()
        let pwd = server.password.isEmpty ? "#" : server.password
        try await ws.send(.string("SET auth t=kiwi p=\(pwd)"))
        try await ws.send(.string("SET AR OK in=12000 out=44100"))
        try await ws.send(.string("SET compression=0"))
        try await ws.send(.string("SET squelch=0 max=0"))
        try await ws.send(.string("SET genattn=0"))
        try await ws.send(.string("SET gen=0 mix=-1"))
        try await ws.send(.string("SET agc=0 hang=0 thresh=-100 slope=6 decay=1000 manGain=50"))
        try await ws.send(.string(String(format: "SET mod=iq low_cut=-5500 high_cut=5500 freq=%.3f", initialHz / 1_000.0)))
        try await ws.send(.string("SET ident_user=AnaLine"))
        try await ws.send(.string("SET keepalive"))

        // Companion `/W/F` WebSocket with the EXACT SAME timestamp shares this
        // KiwiSDR/Web-888/PhantomSDR-Plus user slot and streams 0–30 MHz wideband
        // waterfall bins without consuming an extra slot.
        let waterfallTask = Task.detached(priority: .utility) { [weak self, weak session] in
            guard let self, let session else { return }
            await self.runKiwiWaterfall(session: session, url: wfURL, password: pwd)
        }
        defer { waterfallTask.cancel() }

        let keepaliveTask = Task.detached { [weak ws] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard let ws, !Task.isCancelled else { break }
                try? await ws.send(.string("SET keepalive"))
            }
        }
        defer { keepaliveTask.cancel() }

        var announcedStreaming = false
        var sampleRate = 12_000.0
        var lastMeterUpdate = ContinuousClock.now - .seconds(1)

        while !Task.isCancelled {
            let message = try await ws.receive()
            switch message {
            case .string(let text):
                try await handleKiwiMessage(text, ws: ws, sampleRate: &sampleRate)
            case .data(let data):
                if data.count >= 3,
                   data[data.startIndex] == 0x4D, data[data.startIndex + 1] == 0x53, data[data.startIndex + 2] == 0x47,
                   let text = String(data: data, encoding: .utf8) {
                    try await handleKiwiMessage(text, ws: ws, sampleRate: &sampleRate)
                } else if let frame = KiwiSNDFrameParser.parse(data, expectIQ: true) {
                    buffer.push(i: frame.i, q: frame.q, sampleRate: sampleRate)
                    let now = ContinuousClock.now
                    if !announcedStreaming || now - lastMeterUpdate >= .milliseconds(60) {
                        announcedStreaming = true
                        lastMeterUpdate = now
                        onStatus(.streaming, sampleRate, frame.sMeterDBm)
                    }
                }
            @unknown default:
                break
            }
        }
    }

    private func handleKiwiMessage(_ text: String, ws: URLSessionWebSocketTask, sampleRate: inout Double) async throws {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        for token in tokens {
            if token.hasPrefix("too_busy=") && token != "too_busy=0" {
                throw NSError(domain: "RadioWebSDR", code: -20,
                              userInfo: [NSLocalizedDescriptionKey: L("KiwiSDR server is full (all user slots busy).")])
            }
            if token.hasPrefix("badp=") && token != "badp=0" {
                throw NSError(domain: "RadioWebSDR", code: -21,
                              userInfo: [NSLocalizedDescriptionKey: L("KiwiSDR rejected password or API access.")])
            }
            if token.hasPrefix("down=") && token != "down=0" {
                throw NSError(domain: "RadioWebSDR", code: -22,
                              userInfo: [NSLocalizedDescriptionKey: L("KiwiSDR server is currently down.")])
            }
            let rateValue: Double? = if token.hasPrefix("sample_rate=") {
                Double(token.dropFirst("sample_rate=".count))
            } else if token.hasPrefix("audio_rate=") {
                Double(token.dropFirst("audio_rate=".count))
            } else {
                nil
            }
            if let parsed = rateValue, parsed >= 6_000, parsed <= 200_000 {
                sampleRate = parsed
                buffer.setInputRate(parsed)
                let freqHz: Double = lock.withLock {
                    currentSampleRateHz = parsed
                    return currentTuningHz
                }
                let halfCut = Int(min(22_000, max(4_800, parsed * 0.46)))
                try? await ws.send(.string("SET AR OK in=\(Int(parsed.rounded())) out=44100"))
                try? await ws.send(.string(String(format: "SET mod=iq low_cut=%d high_cut=%d freq=%.3f", -halfCut, halfCut, freqHz / 1_000.0)))
            }
            parseKiwiMetadataToken(token)
        }
    }

    private func parseKiwiMetadataToken(_ token: Substring) {
        if token.hasPrefix("bandwidth="),
           let bw = Double(token.dropFirst("bandwidth=".count)), bw >= 100_000 {
            lock.withLock { wfMaxBandwidthHz = bw }
        } else if token.hasPrefix("zoom_max=") || token.hasPrefix("max_zoom=") {
            let valueStr = token.split(separator: "=").last ?? ""
            if let z = Int(valueStr), (4...18).contains(z) {
                lock.withLock { wfMaxZoom = z }
            }
        } else if token.hasPrefix("wf_fft_size="),
                  let n = Int(token.dropFirst("wf_fft_size=".count)), (256...8192).contains(n) {
            lock.withLock { wfFFTSize = n }
        }
    }

    private func runKiwiWaterfall(session: URLSession, url: URL, password: String) async {
        // Brief head-start so `/SND` completes auth and claims the slot first.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }

        let wf = session.webSocketTask(with: url)
        let (initZoom, initCenter, initSpeed) = lock.withLock { () -> (Int, Double, Int) in
            wfTask = wf
            return (wfZoom, wfCenterHz, wfSpeed)
        }
        defer {
            wf.cancel(with: .normalClosure, reason: nil)
            lock.withLock {
                if wfTask === wf { wfTask = nil }
            }
        }

        wf.resume()
        do {
            try await wf.send(.string("SET auth t=kiwi p=\(password)"))
            try await wf.send(.string("SET maxdb=-10 mindb=-120"))
            try await wf.send(.string("SET wf_speed=\(initSpeed)"))
            try await wf.send(.string("SET wf_comp=0"))
            try await wf.send(.string("SET interp=13"))
            try await wf.send(.string(String(format: "SET zoom=%d cf=%.3f", initZoom, initCenter / 1_000.0)))
            try await wf.send(.string("SET ident_user=AnaLine"))
            try await wf.send(.string("SET keepalive"))

            let keepalive = Task.detached { [weak wf] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    guard let wf, !Task.isCancelled else { break }
                    try? await wf.send(.string("SET keepalive"))
                }
            }
            defer { keepalive.cancel() }

            while !Task.isCancelled {
                let msg = try await wf.receive()
                switch msg {
                case .string(let text):
                    for tok in text.split(whereSeparator: \.isWhitespace) {
                        parseKiwiMetadataToken(tok)
                    }
                case .data(let data):
                    if data.count >= 3,
                       data[data.startIndex] == 0x4D, data[data.startIndex + 1] == 0x53, data[data.startIndex + 2] == 0x47,
                       let text = String(data: data, encoding: .utf8) {
                        for tok in text.split(whereSeparator: \.isWhitespace) {
                            parseKiwiMetadataToken(tok)
                        }
                    } else {
                        let (maxBW, maxZ, fftN) = lock.withLock { (wfMaxBandwidthHz, wfMaxZoom, wfFFTSize) }
                        if let frame = KiwiWaterfallFrameParser.parse(
                            data,
                            maxBandwidthHz: maxBW,
                            maxZoom: maxZ,
                            fftSize: fftN
                        ) {
                            onWidebandSpectrum(frame.toSpectrum(), maxBW, maxZ)
                        }
                    }
                @unknown default:
                    break
                }
            }
        } catch {
            // Waterfall is a non-fatal companion stream; `/SND` IQ continues uninterrupted.
            return
        }
    }

    private func runSpyServer(networkConfig: RadioNetworkConfigSnapshot) async throws {
        let proxy = networkConfig.proxyMode == .custom ? networkConfig.customProxy : nil
        let tcp = ProxiedTCPStream(targetHost: server.host, targetPort: server.port, proxy: proxy)
        let initialHz: Double = lock.withLock {
            tcpStream = tcp
            return currentTuningHz
        }
        defer { tcp.cancel() }

        try await tcp.connect()
        try await tcp.send(SpyServerProtocol.encodeHello(clientName: "AnaLine"))

        var iqRate = 48_000.0
        var configured = false
        var announcedStreaming = false

        while !Task.isCancelled {
            let headData = try await tcp.receiveExact(20)
            guard let header = SpyServerProtocol.decodeHeader(headData) else { continue }
            guard header.bodySize <= 4_194_304 else { throw URLError(.badServerResponse) }
            let body = header.bodySize > 0 ? try await tcp.receiveExact(Int(header.bodySize)) : Data()

            if header.messageType == SpyServerProtocol.msgTypeDeviceInfo,
               let info = SpyServerProtocol.decodeDeviceInfo(body), !configured {
                configured = true
                let maxRate = Double(max(48_000, info.maximumSampleRate))
                let minDec = Int(info.minimumIQDecimation)
                let maxDec = max(minDec, Int(info.decimationStageCount))
                var chosenDec = minDec
                for stage in minDec...maxDec {
                    let candidate = maxRate / pow(2.0, Double(stage))
                    chosenDec = stage
                    if candidate <= 250_000 { break }
                }
                iqRate = maxRate / pow(2.0, Double(chosenDec))
                buffer.setInputRate(iqRate)
                lock.withLock {
                    currentSampleRateHz = iqRate
                    spyMaxSampleRate = maxRate
                    spyMaxDecimation = maxDec
                    wfZoom = 0
                    wfCenterHz = initialHz
                }

                let clampedFreq = UInt32(clamping: Int64(initialHz.rounded()))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingStreamingMode, value: SpyServerProtocol.streamingModeFFTIQ))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQFormat, value: SpyServerProtocol.streamFormatInt16))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQDecimation, value: UInt32(chosenDec)))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQFrequency, value: clampedFreq))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingIQDigitalGain, value: 0))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTFormat, value: SpyServerProtocol.streamFormatUInt8))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTDisplayPixels, value: 1024))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTDBOffset, value: 0))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTDBRange, value: 100))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTDecimation, value: 0))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingFFTFrequency, value: clampedFreq))
                try await tcp.send(SpyServerProtocol.encodeSetSetting(SpyServerProtocol.settingStreamingEnabled, value: 1))
            } else if header.messageType == SpyServerProtocol.msgTypeUInt8FFT {
                let (maxRate, maxDec, curZoom, curCenter) = lock.withLock {
                    (spyMaxSampleRate, spyMaxDecimation, wfZoom, wfCenterHz)
                }
                let fftSpan = maxRate / pow(2.0, Double(min(maxDec, max(0, curZoom))))
                if let spec = SpyServerProtocol.decodeUInt8FFT(body: body, centerHz: curCenter, spanHz: fftSpan) {
                    onWidebandSpectrum(spec, maxRate, maxDec)
                }
            } else if let (i, q) = SpyServerProtocol.decodeIQ(type: header.messageType, body: body) {
                buffer.push(i: i, q: q, sampleRate: iqRate)
                if !announcedStreaming {
                    announcedStreaming = true
                    onStatus(.streaming, iqRate, nil)
                }
            }
        }
    }

    private func runRTLTCP(networkConfig: RadioNetworkConfigSnapshot) async throws {
        let proxy = networkConfig.proxyMode == .custom ? networkConfig.customProxy : nil
        let tcp = ProxiedTCPStream(targetHost: server.host, targetPort: server.port, proxy: proxy)
        let initialHz: Double = lock.withLock {
            tcpStream = tcp
            return currentTuningHz
        }
        defer { tcp.cancel() }

        try await tcp.connect()
        let dongleHeader = try await tcp.receiveExact(12)
        guard dongleHeader.count == 12,
              dongleHeader[0] == 0x52, dongleHeader[1] == 0x54, dongleHeader[2] == 0x4C, dongleHeader[3] == 0x30 else {
            throw NSError(domain: "RadioWebSDR", code: -30,
                          userInfo: [NSLocalizedDescriptionKey: L("Invalid RTL-TCP server header.")])
        }

        let rate: UInt32 = 250_000
        buffer.setInputRate(Double(rate))
        lock.withLock { currentSampleRateHz = Double(rate) }

        try await tcp.send(RTLTCPProtocol.encodeCommand(0x02, value: rate))
        try await tcp.send(RTLTCPProtocol.encodeCommand(0x01, value: UInt32(clamping: Int64(initialHz.rounded()))))
        try await tcp.send(RTLTCPProtocol.encodeCommand(0x03, value: 0)) // Auto gain

        var announcedStreaming = false
        var carryByte: UInt8?

        while !Task.isCancelled {
            var chunk = try await tcp.receiveChunk(minLength: 2, maxLength: 16_384)
            if let carry = carryByte {
                chunk.insert(carry, at: 0)
                carryByte = nil
            }
            if chunk.count % 2 == 1 {
                carryByte = chunk.removeLast()
            }
            guard chunk.count >= 2 else { continue }
            let (i, q) = RTLTCPProtocol.decodeUInt8IQ(chunk)
            buffer.push(i: i, q: q, sampleRate: Double(rate))
            if !announcedStreaming {
                announcedStreaming = true
                onStatus(.streaming, Double(rate), nil)
            }
        }
    }
}

// MARK: - Whole-Environment WebSDR Session Manager

final class RadioWebSDRManager: @unchecked Sendable {
    private let lock = NSLock()
    private var environmentActive = false
    private var activeStream: ActiveWebSDRStream?
    private var widebandOrigin = ContinuousClock.now
    @MainActor let environmentState: RadioWebSDRSlotState
    @MainActor let widebandViewport: RadioWebSDRViewport
    let widebandHistory: TVSpectrumHistory

    @MainActor init() {
        self.environmentState = RadioWebSDRSlotState()
        self.widebandViewport = RadioWebSDRViewport()
        self.widebandHistory = TVSpectrumHistory(
            width: 512,
            height: RadioWaterfallSpeedState.waterfallHeight,
            rowsPerSecond: RadioWaterfallSpeedState.defaultRowsPerSecond,
            preserveOnRetune: false,
            fillScrollGaps: true
        )
    }

    var isEnvironmentActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return environmentActive
    }

    @MainActor func setEnvironmentActive(_ active: Bool) {
        if !active {
            disconnect()
        }
        lock.lock()
        environmentActive = active
        lock.unlock()
    }

    @MainActor func setWidebandWaterfallSpeed(rowsPerSecond: Double, kiwiSpeed: Int) {
        widebandHistory.rowsPerSecond = rowsPerSecond
        let stream = lock.withLock { activeStream }
        stream?.setKiwiWaterfallSpeed(kiwiSpeed)
    }

    @MainActor func connect(
        to server: RadioWebSDRServer,
        tuningHz: Double,
        waterfallRowsPerSecond: Double = RadioWaterfallSpeedState.defaultRowsPerSecond,
        kiwiWaterfallSpeed: Int = 4
    ) {
        disconnect()
        RadioWebSDRDirectoryStore.shared.recordRecent(server)
        environmentState.server = server
        environmentState.status = .connecting
        environmentState.sMeterDBm = nil
        environmentState.widebandAvailable = false
        let isSpy = server.platform == .spyServer
        let initBW = isSpy ? 2_500_000.0 : 30_000_000.0
        let initMaxZ = isSpy ? 6 : 14
        environmentState.widebandMaxBandwidthHz = initBW
        environmentState.widebandMaxZoom = initMaxZ
        widebandViewport.reset(
            maxBandwidthHz: initBW,
            maxZoom: initMaxZ,
            centerHz: isSpy ? tuningHz : initBW * 0.5,
            isSpyServer: isSpy
        )
        widebandHistory.rowsPerSecond = waterfallRowsPerSecond
        widebandHistory.reset()
        lock.withLock {
            widebandOrigin = ContinuousClock.now
        }
        let netConfig = RadioNetworkPreferences.shared.snapshot

        let stream = ActiveWebSDRStream(
            server: server,
            initialTuningHz: tuningHz,
            initialKiwiWFSpeed: kiwiWaterfallSpeed,
            networkConfig: netConfig,
            onStatus: { [weak self] status, rate, sMeter in
                Task { @MainActor [weak self] in
                    guard let self, self.environmentState.server?.id == server.id else { return }
                    if self.environmentState.status != status {
                        self.environmentState.status = status
                    }
                    if let rate, abs(self.environmentState.sampleRateHz - rate) > 0.5 {
                        self.environmentState.sampleRateHz = rate
                    }
                    if let sMeter {
                        let prev = self.environmentState.sMeterDBm
                        if prev == nil || abs(sMeter - prev!) >= 0.4 {
                            self.environmentState.sMeterDBm = sMeter
                        }
                    }
                }
            },
            onWidebandSpectrum: { [weak self] spectrum, maxBW, maxZ in
                guard let self else { return }
                let now = ContinuousClock.now
                let origin = self.lock.withLock { self.widebandOrigin }
                let d = origin.duration(to: now).components
                let elapsed = max(0.001, Double(d.seconds) + Double(d.attoseconds) / 1e18)
                self.widebandHistory.render(spectrum, time: elapsed)
                Task { @MainActor [weak self] in
                    guard let self, self.environmentState.server?.id == server.id else { return }
                    if !self.environmentState.widebandAvailable {
                        self.environmentState.widebandAvailable = true
                    }
                    if abs(self.environmentState.widebandMaxBandwidthHz - maxBW) > 1.0 {
                        self.environmentState.widebandMaxBandwidthHz = maxBW
                        self.widebandViewport.maxBandwidthHz = max(12_000, maxBW)
                        if self.widebandViewport.spanHz > self.widebandViewport.maxBandwidthHz {
                            self.widebandViewport.spanHz = self.widebandViewport.maxBandwidthHz
                            self.widebandViewport.centerHz = self.widebandViewport.clampedCenter(
                                self.widebandViewport.centerHz,
                                forSpan: self.widebandViewport.spanHz
                            )
                        }
                    }
                    if self.environmentState.widebandMaxZoom != maxZ {
                        self.environmentState.widebandMaxZoom = maxZ
                        self.widebandViewport.maxZoom = max(1, maxZ)
                    }
                    self.widebandHistory.publishIfDirty()
                }
            }
        )
        lock.lock()
        environmentActive = true
        activeStream = stream
        lock.unlock()
    }

    @MainActor func disconnect() {
        lock.lock()
        let old = activeStream
        activeStream = nil
        lock.unlock()
        old?.stop()
        widebandHistory.reset()
        environmentState.server = nil
        environmentState.status = .local
        environmentState.sMeterDBm = nil
        environmentState.bufferedMilliseconds = 0
        environmentState.widebandAvailable = false
        widebandViewport.reset(maxBandwidthHz: 30_000_000, maxZoom: 14, centerHz: 15_000_000, isSpyServer: false)
    }

    /// Updates the continuous UI wideband viewport immediately (0 ms lag, never overwritten by server)
    /// and asynchronously asks the remote server for the matching integer zoom tile.
    @MainActor func setWidebandViewport(centerHz: Double, spanHz: Double, force: Bool = false) {
        let maxBW = max(12_000, widebandViewport.maxBandwidthHz)
        let clampedSpan = min(maxBW, max(widebandViewport.minSpanHz, spanHz))
        let clampedCenter = widebandViewport.clampedCenter(centerHz, forSpan: clampedSpan)
        if abs(widebandViewport.spanHz - clampedSpan) > 0.5 {
            widebandViewport.spanHz = clampedSpan
        }
        if abs(widebandViewport.centerHz - clampedCenter) > 0.5 {
            widebandViewport.centerHz = clampedCenter
        }
        let serverZoom = widebandViewport.serverZoom
        let stream = lock.withLock { activeStream }
        stream?.setWidebandView(centerHz: clampedCenter, zoom: serverZoom, force: force)
    }

    @MainActor func setWidebandView(centerHz: Double, zoom: Int, force: Bool = false) {
        let clampedZoom = min(max(0, widebandViewport.maxZoom), max(0, zoom))
        let maxBW = max(12_000, widebandViewport.maxBandwidthHz)
        let span = maxBW / Double(1 << clampedZoom)
        setWidebandViewport(centerHz: centerHz, spanHz: span, force: force)
    }

    func retune(frequencyHz: Double) {
        lock.lock()
        let stream = activeStream
        lock.unlock()
        stream?.retune(frequencyHz: frequencyHz)
    }

    /// Called by the DSP thread once per 1024-audio-sample block.
    /// Returns `nil` in Local RF simulation mode. When switched to the WebSDR
    /// electromagnetic environment, always returns an external IQ chunk (live
    /// resampled stream when connected, or clean silence while idle/connecting)
    /// so local simulated TXs/interferers never leak through.
    func pullEnvironmentIQ(rfCount: Int, fallbackCenterHz: Double) -> RadioExternalIQChunk? {
        lock.lock()
        let active = environmentActive
        let stream = activeStream
        lock.unlock()
        guard active else { return nil }
        if let stream {
            let (i, q) = stream.buffer.popResampled(outputCount: rfCount, targetRate: RadioSceneSettings.sampleRate)
            let native = stream.buffer.nativeSpectrumWindow()
            return RadioExternalIQChunk(
                i: i, q: q,
                centerHz: stream.tuningHz,
                nativeI: native?.i,
                nativeQ: native?.q,
                nativeSampleRateHz: native?.rate
            )
        }
        return RadioExternalIQChunk(
            i: [Float](repeating: 0, count: rfCount),
            q: [Float](repeating: 0, count: rfCount),
            centerHz: fallbackCenterHz
        )
    }
}
