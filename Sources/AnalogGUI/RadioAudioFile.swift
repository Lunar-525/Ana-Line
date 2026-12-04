import Foundation
@preconcurrency import AVFoundation
import AnalogCore

/// Decodes an imported file to the 48 kHz mono PCM the radio scene expects.
enum RadioAudioFile {
    static let maximumSeconds = 300.0
    static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0,
              file.length <= AVAudioFramePosition(file.processingFormat.sampleRate*maximumSeconds),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format,
                frameCapacity: AVAudioFrameCount(Double(file.length)*48_000/file.processingFormat.sampleRate+1024))
        else { throw RadioImportError.invalidAudio }
        try file.read(into: input)
        var supplied = false, error: NSError?
        let result = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        if let error { throw error }
        guard result != .error, output.frameLength > 0, let samples = output.floatChannelData?[0] else {
            throw RadioImportError.invalidAudio
        }
        return Array(UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }

    /// Decodes an imported file to 48 kHz PCM, preserving stereo L/R when present
    /// (for WFM Stereo broadcast transmission) while remaining mono-compatible.
    static func readStereo(_ url: URL) throws -> (left: [Float], right: [Float]?) {
        let file = try AVAudioFile(forReading: url)
        let channels = file.processingFormat.channelCount
        if channels < 2 {
            return (try read(url), nil)
        }
        guard file.length > 0,
              file.length <= AVAudioFramePosition(file.processingFormat.sampleRate * maximumSeconds),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false),
              let converter = AVAudioConverter(from: file.processingFormat, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format,
                frameCapacity: AVAudioFrameCount(Double(file.length) * 48_000 / file.processingFormat.sampleRate + 1024))
        else { throw RadioImportError.invalidAudio }
        try file.read(into: input)
        var supplied = false, error: NSError?
        let result = converter.convert(to: output, error: &error) { _, state in
            if supplied { state.pointee = .endOfStream; return nil }
            supplied = true; state.pointee = .haveData; return input
        }
        if let error { throw error }
        guard result != .error, output.frameLength > 0, let data = output.floatChannelData else {
            throw RadioImportError.invalidAudio
        }
        let n = Int(output.frameLength)
        let left = Array(UnsafeBufferPointer(start: data[0], count: n))
        let right = Array(UnsafeBufferPointer(start: data[1], count: n))
        return (left, right)
    }
}

enum RadioImportError: LocalizedError {
    case invalidAudio
    var errorDescription: String? { L("Select a valid audio file up to 5 minutes long.") }
}

/// Asynchronous 48 kHz stereo WAV writer fed by the DSP producer queue.
/// Disk I/O runs on a dedicated `.utility` serial queue so neither the Core Audio
/// callback nor the `.userInteractive` DSP producer ever waits on the filesystem.
final class RadioSceneWAVRecorder: @unchecked Sendable {
    let url: URL
    private let writerQueue = DispatchQueue(label: "com.analine.radio.recorder", qos: .utility)
    private let format: AVAudioFormat
    private var file: AVAudioFile?
    private let lock = NSLock()
    private var _writtenSamples: Int64 = 0
    private var _closed = false

    var writtenSamples: Int64 {
        lock.lock(); defer { lock.unlock() }
        return _writtenSamples
    }

    var recordedSeconds: Double {
        Double(writtenSamples) / 48_000.0
    }

    init(url: URL) throws {
        self.url = url
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 2, interleaved: false) else {
            throw RadioImportError.invalidAudio
        }
        self.format = format
        if FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.removeItem(at: url)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000.0,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        self.file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
    }

    func append(left: [Float], right: [Float]) {
        let count = min(left.count, right.count)
        guard count > 0 else { return }
        lock.lock()
        let isClosed = _closed
        if !isClosed { _writtenSamples += Int64(count) }
        lock.unlock()
        guard !isClosed else { return }

        writerQueue.async { [self] in
            guard let file = self.file,
                  let buffer = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: AVAudioFrameCount(count)),
                  let channels = buffer.floatChannelData else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            for i in 0..<count {
                channels[0][i] = max(-1, min(1, left[i]))
                channels[1][i] = max(-1, min(1, right[i]))
            }
            try? file.write(from: buffer)
        }
    }

    func finish(completion: (@Sendable (Double) -> Void)? = nil) {
        lock.lock()
        guard !_closed else {
            let secs = Double(_writtenSamples) / 48_000.0
            lock.unlock()
            completion?(secs)
            return
        }
        _closed = true
        let secs = Double(_writtenSamples) / 48_000.0
        lock.unlock()

        writerQueue.async { [self] in
            self.file = nil
            completion?(secs)
        }
    }
}
