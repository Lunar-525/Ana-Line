import Foundation
import AudioToolbox
@preconcurrency import AVFoundation
import AnalogCore

/// Decodes incoming ALMP live audio packets (PCM16, MP3, Opus) into 48 kHz Float32 stereo/mono samples.
final class RadioMultiplayerAudioDecoder: @unchecked Sendable {
    private var converter: AudioConverterRef?
    private var activeCodec: RadioMultiplayerLiveCodec?
    private var activeChannels: Int = 0
    private var activeInputRate: Double = 0
    private var lastSequence: UInt32?

    deinit {
        resetConverter()
    }

    func resetConverter() {
        if let converter {
            AudioConverterDispose(converter)
            self.converter = nil
        }
        activeCodec = nil
        activeChannels = 0
        activeInputRate = 0
        lastSequence = nil
    }

    func decode(_ frame: RadioMultiplayerLiveAudioFrame) -> (left: [Float], right: [Float]?, reset: Bool)? {
        let channels = frame.flags.contains(.stereo) ? 2 : 1
        let seqGap = lastSequence.map { frame.seq != $0 &+ 1 } ?? false
        let shouldReset = frame.flags.contains(.discontinuity) || activeCodec != frame.codec || activeChannels != channels || seqGap
        if shouldReset {
            resetConverter()
        }
        activeCodec = frame.codec
        activeChannels = channels
        lastSequence = frame.seq

        guard !frame.payload.isEmpty else {
            return ([], channels == 2 ? [] : nil, shouldReset)
        }

        switch frame.codec {
        case .pcm16:
            return decodePCM16(frame.payload, channels: channels, reset: shouldReset)
        case .opus:
            return decodeCompressed(
                frame.payload,
                formatID: kAudioFormatOpus,
                inputRate: 48_000,
                channels: channels,
                framesPerPacket: 960,
                reset: shouldReset
            )
        case .mp3:
            let info = Self.parseMP3Header(frame.payload) ?? (sampleRate: 48_000, channels: channels, samplesPerFrame: 1152)
            return decodeCompressed(
                frame.payload,
                formatID: kAudioFormatMPEGLayer3,
                inputRate: info.sampleRate,
                channels: info.channels,
                framesPerPacket: UInt32(info.samplesPerFrame),
                reset: shouldReset
            )
        }
    }

    private func decodePCM16(_ data: Data, channels: Int, reset: Bool) -> (left: [Float], right: [Float]?, reset: Bool) {
        let strideBytes = channels * 2
        let frames = data.count / strideBytes
        guard frames > 0 else { return ([], channels == 2 ? [] : nil, reset) }
        var left = [Float]()
        left.reserveCapacity(frames)
        var right: [Float]? = channels == 2 ? [] : nil
        right?.reserveCapacity(frames)
        data.withUnsafeBytes { raw in
            for i in 0..<frames {
                let off = i * strideBytes
                let l = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: off, as: Int16.self))
                left.append(Float(l) / 32768.0)
                if channels == 2 {
                    let r = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: off + 2, as: Int16.self))
                    right?.append(Float(r) / 32768.0)
                }
            }
        }
        return (left, right, reset)
    }

    private final class PacketBox {
        let data: Data
        var consumed = false
        var packetDesc: AudioStreamPacketDescription

        init(data: Data) {
            self.data = data
            self.packetDesc = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: 0,
                mDataByteSize: UInt32(data.count)
            )
        }
    }

    private func decodeCompressed(
        _ packet: Data,
        formatID: AudioFormatID,
        inputRate: Double,
        channels: Int,
        framesPerPacket: UInt32,
        reset: Bool
    ) -> (left: [Float], right: [Float]?, reset: Bool)? {
        if converter == nil || activeInputRate != inputRate {
            if let existing = converter {
                AudioConverterDispose(existing)
                converter = nil
            }
            var inDesc = AudioStreamBasicDescription(
                mSampleRate: inputRate,
                mFormatID: formatID,
                mFormatFlags: 0,
                mBytesPerPacket: 0,
                mFramesPerPacket: framesPerPacket,
                mBytesPerFrame: 0,
                mChannelsPerFrame: UInt32(channels),
                mBitsPerChannel: 0,
                mReserved: 0
            )
            var outDesc = AudioStreamBasicDescription(
                mSampleRate: 48_000,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
                mFramesPerPacket: 1,
                mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
                mChannelsPerFrame: UInt32(channels),
                mBitsPerChannel: 32,
                mReserved: 0
            )
            var created: AudioConverterRef?
            let status = AudioConverterNew(&inDesc, &outDesc, &created)
            guard status == noErr, let created else { return nil }
            converter = created
            activeInputRate = inputRate
        }
        guard let converter else { return nil }

        let maxOutFrames = 4096
        var outInterleaved = [Float](repeating: 0, count: maxOutFrames * channels)
        var outPackets = UInt32(maxOutFrames)
        let box = PacketBox(data: packet)
        let userData = Unmanaged.passUnretained(box).toOpaque()

        let status: OSStatus = outInterleaved.withUnsafeMutableBytes { outRaw in
            var bufferList = AudioBufferList(
                mNumberBuffers: 1,
                mBuffers: AudioBuffer(
                    mNumberChannels: UInt32(channels),
                    mDataByteSize: UInt32(outRaw.count),
                    mData: outRaw.baseAddress
                )
            )
            return AudioConverterFillComplexBuffer(
                converter,
                { _, ioNumberDataPackets, ioData, outDataPacketDescription, inUserData in
                    guard let inUserData else {
                        ioNumberDataPackets.pointee = 0
                        return noErr
                    }
                    let box = Unmanaged<PacketBox>.fromOpaque(inUserData).takeUnretainedValue()
                    if box.consumed {
                        ioNumberDataPackets.pointee = 0
                        return noErr
                    }
                    box.consumed = true
                    ioNumberDataPackets.pointee = 1
                    box.data.withUnsafeBytes { raw in
                        ioData.pointee.mNumberBuffers = 1
                        ioData.pointee.mBuffers.mData = UnsafeMutableRawPointer(mutating: raw.baseAddress)
                        ioData.pointee.mBuffers.mDataByteSize = UInt32(raw.count)
                        ioData.pointee.mBuffers.mNumberChannels = 0
                    }
                    if let outDesc = outDataPacketDescription {
                        outDesc.pointee = withUnsafeMutablePointer(to: &box.packetDesc) { $0 }
                    }
                    return noErr
                },
                userData,
                &outPackets,
                &bufferList,
                nil
            )
        }

        guard (status == noErr || outPackets > 0), outPackets > 0 else { return nil }
        let frames = Int(outPackets)
        var left = [Float]()
        left.reserveCapacity(frames)
        var right: [Float]? = channels == 2 ? [] : nil
        right?.reserveCapacity(frames)
        for i in 0..<frames {
            left.append(outInterleaved[i * channels])
            if channels == 2 {
                right?.append(outInterleaved[i * channels + 1])
            }
        }
        return (left, right, reset)
    }

    /// Parses an MPEG Layer III frame header for sample rate, channel count, and samples per frame.
    static func parseMP3Header(_ data: Data) -> (sampleRate: Double, channels: Int, samplesPerFrame: Int)? {
        guard data.count >= 4 else { return nil }
        let b0 = data[0], b1 = data[1], b2 = data[2], b3 = data[3]
        guard b0 == 0xFF, (b1 & 0xE0) == 0xE0 else { return nil }
        let versionBits = (b1 >> 3) & 0x03
        let layerBits = (b1 >> 1) & 0x03
        guard versionBits != 1, layerBits == 1 else { return nil } // Layer III only
        let srIdx = Int((b2 >> 2) & 0x03)
        guard srIdx < 3 else { return nil }

        let srTable: [Double]
        let samplesPerFrame: Int
        if versionBits == 3 { // MPEG 1
            srTable = [44_100, 48_000, 32_000]
            samplesPerFrame = 1152
        } else if versionBits == 2 { // MPEG 2
            srTable = [22_050, 24_000, 16_000]
            samplesPerFrame = 576
        } else { // MPEG 2.5
            srTable = [11_025, 12_000, 8_000]
            samplesPerFrame = 576
        }
        let channelMode = (b3 >> 6) & 0x03
        let channels = (channelMode == 3) ? 1 : 2
        return (srTable[srIdx], channels, samplesPerFrame)
    }
}

/// Real-time MP3 frame pacer & microphone PCM16 streamer for outgoing ALMP `live_audio` TXs.
enum RadioMultiplayerAudioSender {
    static func streamMP3File(
        url: URL,
        send: @escaping @Sendable (_ payload: Data, _ channels: Int, _ framesAt48k: Int) async throws -> Void
    ) async throws {
        let data = try Data(contentsOf: url)
        var offset = 0
        // Skip ID3v2 header if present
        if data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 {
            let size = (Int(data[6] & 0x7F) << 21) | (Int(data[7] & 0x7F) << 14) |
                       (Int(data[8] & 0x7F) << 7) | Int(data[9] & 0x7F)
            offset = min(data.count, 10 + size)
        }

        let start = ContinuousClock.now
        var deadlineMs = 0.0
        var samplePosition: Int64 = 0

        let bitratesV1L3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
        let bitratesV2L3 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]

        while !Task.isCancelled {
            if offset + 4 > data.count {
                // Loop from beginning (skipping ID3v2)
                offset = 0
                if data.count >= 10, data[0] == 0x49, data[1] == 0x44, data[2] == 0x33 {
                    let size = (Int(data[6] & 0x7F) << 21) | (Int(data[7] & 0x7F) << 14) |
                               (Int(data[8] & 0x7F) << 7) | Int(data[9] & 0x7F)
                    offset = min(data.count, 10 + size)
                }
                if offset + 4 > data.count { break }
            }

            // Sync to next 0xFF 0xE0 frame
            if data[offset] != 0xFF || (data[offset + 1] & 0xE0) != 0xE0 {
                offset += 1
                continue
            }
            let b1 = data[offset + 1], b2 = data[offset + 2]
            let versionBits = (b1 >> 3) & 0x03
            let layerBits = (b1 >> 1) & 0x03
            let brIdx = Int((b2 >> 4) & 0x0F)
            let padding = Int((b2 >> 1) & 0x01)
            guard let info = RadioMultiplayerAudioDecoder.parseMP3Header(data.subdata(in: offset..<(offset + 4))),
                  layerBits == 1, brIdx > 0, brIdx < 15 else {
                offset += 1
                continue
            }
            let kbps = (versionBits == 3) ? bitratesV1L3[brIdx] : bitratesV2L3[brIdx]
            let coeff = (versionBits == 3) ? 144 : 72
            let frameLen = (coeff * kbps * 1000) / Int(info.sampleRate) + padding
            guard frameLen >= 4, offset + frameLen <= data.count else {
                offset += 1
                continue
            }

            let frameBytes = data.subdata(in: offset..<(offset + frameLen))
            offset += frameLen

            let elapsed = start.duration(to: .now).components
            let elapsedMs = Double(elapsed.seconds) * 1000.0 + Double(elapsed.attoseconds) / 1e15
            let waitMs = deadlineMs - elapsedMs
            if waitMs > 1.0 {
                try await Task.sleep(for: .milliseconds(Int(waitMs)))
            }

            deadlineMs += Double(info.samplesPerFrame) * 1000.0 / info.sampleRate
            let nextPos = Int64((deadlineMs * 48.0).rounded())
            let framesAt48k = max(1, Int(nextPos - samplePosition))
            samplePosition = nextPos
            try await send(frameBytes, info.channels, framesAt48k)
        }
    }

    static func streamMicrophonePCM16(
        send: @escaping @Sendable (_ payload: Data, _ channels: Int, _ framesAt48k: Int) async throws -> Void
    ) async throws {
        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw NSError(domain: "RadioMultiplayer", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio input device available."])
        }

        let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw NSError(domain: "RadioMultiplayer", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot create microphone resampler."])
        }

        let stream = AsyncStream<Data> { continuation in
            var pending = [Float]()
            pending.reserveCapacity(4096)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { buffer, _ in
                let ratio = 48_000.0 / hwFormat.sampleRate
                let outCap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 64)
                guard let outBuf = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outCap) else { return }
                var err: NSError?
                nonisolated(unsafe) var provided = false
                converter.convert(to: outBuf, error: &err) { _, outStatus in
                    if provided {
                        outStatus.pointee = .noDataNow
                        return nil
                    }
                    provided = true
                    outStatus.pointee = .haveData
                    return buffer
                }
                guard err == nil, let ch = outBuf.floatChannelData?[0] else { return }
                let n = Int(outBuf.frameLength)
                pending.append(contentsOf: UnsafeBufferPointer(start: ch, count: n))
                while pending.count >= 960 {
                    var pcm = Data(capacity: 960 * 2)
                    for i in 0..<960 {
                        let s = Int16(max(-1, min(1, pending[i])) * 32767.0)
                        var le = s.littleEndian
                        withUnsafeBytes(of: &le) { pcm.append(contentsOf: $0) }
                    }
                    pending.removeFirst(960)
                    continuation.yield(pcm)
                }
            }
            continuation.onTermination = { _ in
                inputNode.removeTap(onBus: 0)
                engine.stop()
            }
        }

        try engine.start()
        defer {
            inputNode.removeTap(onBus: 0)
            engine.stop()
        }

        for await packet in stream {
            if Task.isCancelled { break }
            try await send(packet, 1, 960)
        }
    }
}
