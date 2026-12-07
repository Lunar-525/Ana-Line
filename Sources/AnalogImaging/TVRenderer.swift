import Foundation
import CoreGraphics
import AnalogCore

public struct TVPreparationProgress: Sendable {
    public enum Stage: Sendable { case inspecting, video, audio, caching, cached }
    public let stage: Stage
    public let fraction: Double?
}

/// Normalizes arbitrary movie inputs with the user's PATH ffmpeg, then runs
/// selected frames through CVBS, VSB RF, a terrestrial channel and receiver.
public actor TVRenderer {
    /// When the next frame is handed to the pipeline. The two caller rhythms want
    /// opposite choices and the gain is only visible when the submit point matches
    /// the rhythm, so the caller states its rhythm instead of the renderer guessing.
    public enum Schedule: Sendable {
        /// Submit the next frame once this one's picture is ready. A paced player
        /// is idle between calls, and that gap is exactly the next transmit and
        /// front end; the call itself never pays for them.
        case paced
        /// Submit the next frame before receiving this one, so its transmit runs
        /// while this frame is detected. A caller with no gap between calls — an
        /// offline export, or a buffer refilling after a stall — has nothing to
        /// hide the transmit in, so overlapping is the only way to shorten a frame.
        case throughput
    }

    public struct Preview: @unchecked Sendable {
        public let original: CGImage
        public let image: CGImage
        public let duration: Double
        public let frameIndex: Int64
        public let encodeSeconds: Double
        public let decodeSeconds: Double
        public let sourceSeconds: Double
        public let outputSeconds: Double
        public let cableSeconds: Double
        public let prerollSeconds: Double
        /// Transmits that provably ran while an earlier frame was still being
        /// received, cumulative since the pipeline started. A flat count for a
        /// whole run means the stages never actually overlapped, whatever the
        /// wall-clock timing says.
        public let overlappedTransmits: Int
        public let reception: TerrestrialReception
        public var totalSeconds: Double { sourceSeconds + encodeSeconds + decodeSeconds + outputSeconds + prerollSeconds }
    }

    private var ffmpeg: URL?
    private var ffprobe: URL?
    private struct PreparedVideo: Sendable {
        let url: URL
        let duration: Double
    }
    private var preparedVideos = [TVStandard: PreparedVideo]()
    private var cacheLease: TVMediaCache.Lease?
    private var normalizedURL: URL?
    private var audioURL: URL?
    private var audioPCM: Data?
    private var reader: TVFFmpegProcess?
    private var gpuCable: TVCableGPURenderer?
    private var nextFrameIndex: Int64 = 0
    private var standard: TVStandard = .pal
    private var duration: Double = 0
    // A synchronous frame job stays exclusive to this actor, while Dispatch scopes
    // interactive QoS across the job and its concurrent filter/sample workers.
    // No process-wide priority or system power setting is changed.
    private let frameQueue = DispatchQueue(label: "AnaLine.TV.Frame",qos: .userInteractive)
    /// Streaming engine. Its transmit and front-end stages run on their own
    /// threads at the same QoS as this queue, so the frame that follows the one
    /// being received is built, transmitted and tuned while this frame is
    /// detected. Both stages stay off the caller: measured on this machine, the
    /// call-thread front end cost more tail latency than the extra hand-off saved,
    /// in paced and back-to-back playback alike.
    private var pipeline: TVFramePipeline?
    /// The next playback frame, already handed to the pipeline and not yet
    /// received: its source pixels are cached too, so the next call neither reads
    /// the decoder pipe again nor converts them twice.
    private var prepared: PreparedFrame?
    private var simulationFrame: Int64?
    private var simulationSeed: UInt64 = 42
    private var simulationProfile = TVChainProfile.full

    /// A frame whose construction has been handed to the pipeline.
    private struct PreparedFrame {
        let frameIndex: Int64
        let frame: TVFrame
        let original: CGImage?
        let audio: [Float]?
        /// Encode time measured on the transmit thread, read once the frame has
        /// been received (the hand-off semaphore orders the two).
        let timing: EncodeTiming
    }
    private final class EncodeTiming: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Duration = .zero
        var duration: Duration {
            get { lock.lock(); defer { lock.unlock() }; return value }
            set { lock.lock(); value = newValue; lock.unlock() }
        }
    }
    private let executableSearchPath: String

    public init() {
        executableSearchPath = ProcessInfo.processInfo.environment["PATH", default: "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    init(executableSearchPath: String) { self.executableSearchPath = executableSearchPath }

    deinit {
        // These UUID paths are owned conversion outputs, never the user's source.
        // A renderer released after playback must not leave hundreds of MB behind.
        if cacheLease == nil {
            for video in preparedVideos.values { try? FileManager.default.removeItem(at: video.url) }
            if let audioURL { try? FileManager.default.removeItem(at: audioURL) }
        }
    }

    public func loadVideo(_ url: URL, standard: TVStandard = .pal,
                          cache: TVMediaCacheConfiguration? = nil,
                          fillFrame: Bool = false,
                          progress: (@Sendable (TVPreparationProgress) -> Void)? = nil) throws -> Double {
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: executableSearchPath) else { throw TVVideoError.ffmpegNotFound }
        progress?(TVPreparationProgress(stage: .inspecting,fraction: nil))
        let identity = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
        cache?.trim()
        let key = (cache?.maximumBytes ?? 0) == 0 ? nil : try TVMediaCache.key(for: url, fillFrame: fillFrame)
        if let cache,let key,let lease = TVMediaCache.acquire(key: key,configuration: cache) {
            let pcm = try lease.audio.map { try Data(contentsOf: $0,options: .mappedIfSafe) }
            try Task.checkCancellation()
            clearPreparedVideo()
            self.ffmpeg = ffmpeg; cacheLease = lease
            preparedVideos = Dictionary(uniqueKeysWithValues: TVStandard.allCases.map {
                ($0,PreparedVideo(url: lease.video($0),duration: lease.manifest.durations[$0.rawValue]!))
            })
            audioURL = lease.audio; audioPCM = pcm
            progress?(TVPreparationProgress(stage: .cached,fraction: 1))
            return try selectStandard(standard)
        }
        guard let ffprobe = TVExecutableResolver.find("ffprobe", path: executableSearchPath) else { throw TVVideoError.ffprobeNotFound }
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("AnaLine-TV-\(UUID().uuidString)")
        let outputs = Dictionary(uniqueKeysWithValues: TVStandard.allCases.map {
            ($0,base.appendingPathExtension($0.rawValue).appendingPathExtension("mp4"))
        })
        let audioOutput = base.appendingPathExtension("f32le")
        // Decode the source once, then scale/rate-convert both branches directly
        // from it. NTSC is never made from a PAL conversion (or vice versa).
        let branches = TVStandard.allCases.map { s in
            let size = "\(s.squarePixelWidth):\(s.height)"
            let fit = fillFrame
                ? "force_original_aspect_ratio=increase:flags=lanczos,crop=\(size):exact=1"
                : "force_original_aspect_ratio=decrease:flags=lanczos,pad=\(size):(ow-iw)/2:(oh-ih)/2:color=black"
            return "[\(s.rawValue)in]scale=\(size):\(fit),scale=\(s.width):\(s.height):flags=lanczos,setsar=\(s.pixelAspect),fps=\(s.ffmpegFrameRate)[\(s.rawValue)out]"
        }
        let filter = "[0:v:0]scale=iw*sar:ih:flags=lanczos,setsar=1,split=2[palin][ntscin];"+branches.joined(separator: ";")
        do {
            progress?(TVPreparationProgress(stage: .video,fraction: nil))
            let sourceProbe = try Self.run(ffprobe, ["-v", "error", "-show_entries", "format=duration",
                "-of", "default=noprint_wrappers=1:nokey=1", url.path])
            let sourceDuration = Double(String(decoding: sourceProbe,as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
            let audioProbe = try Self.run(ffprobe, ["-v", "error", "-select_streams", "a:0",
                "-show_entries", "stream=index", "-of", "csv=p=0", url.path])
            let hasAudio = !audioProbe.isEmpty
            var arguments = ["-hide_banner","-loglevel","error","-y","-i",url.path,
                             "-filter_complex_threads","2","-filter_complex",filter]
            // Bound forward decoding after a seek to one second instead of
            // x264's default ten-second GOP. This cache is for editing/playback.
            for s in TVStandard.allCases {
                arguments += ["-map","[\(s.rawValue)out]","-an","-c:v","libx264","-preset","ultrafast",
                              "-threads","2","-g",String(Int(s.frameRate.rounded())),"-crf","0","-pix_fmt","yuv444p","-movflags","+faststart",outputs[s]!.path]
            }
            try Self.runPreparing(ffmpeg,arguments,duration: sourceDuration,stage: .video,
                                  start: 0,weight: hasAudio ? 0.88 : 0.98,progress: progress)
            var prepared = [TVStandard: PreparedVideo]()
            for s in TVStandard.allCases {
                let output = outputs[s]!
                let probe = try Self.run(ffprobe,["-v","error","-show_entries","format=duration",
                    "-of","default=noprint_wrappers=1:nokey=1",output.path])
                guard let parsed = Double(String(decoding: probe,as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)),
                      parsed.isFinite, parsed > 0 else { throw TVVideoError.invalidVideo }
                prepared[s] = PreparedVideo(url: output,duration: parsed)
            }
            // Pad PCM through the longer rate-normalized endpoint. Both frame
            // clocks index the same 48 kHz recording, without resampling on switch.
            let audioDuration = prepared.values.map(\.duration).max()!
            if hasAudio {
                try Self.runPreparing(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y", "-i", url.path,
                    "-map", "0:a:0", "-vn", "-c:a", "pcm_f32le", "-ar", "48000", "-ac", "1",
                    "-af", "aresample=async=1:first_pts=0,apad", "-t", String(audioDuration),
                    "-f", "f32le", audioOutput.path],duration: audioDuration,stage: .audio,
                    start: 0.88,weight: 0.1,progress: progress)
            }
            let pcm = hasAudio ? try Data(contentsOf: audioOutput,options: .mappedIfSafe) : nil
            try Task.checkCancellation()
            progress?(TVPreparationProgress(stage: .caching,fraction: 0.98))
            let unchanged = try url.resourceValues(forKeys: [.fileSizeKey,.contentModificationDateKey])
            let lease: TVMediaCache.Lease?
            if let cache,let key,unchanged.fileSize == identity.fileSize,
               unchanged.contentModificationDate == identity.contentModificationDate {
                lease = TVMediaCache.store(key: key,videos: outputs,durations: prepared.mapValues(\.duration),
                    audio: hasAudio ? audioOutput : nil,configuration: cache)
            } else { lease = nil }
            clearPreparedVideo()
            cacheLease = lease
            if let lease {
                for s in TVStandard.allCases {
                    prepared[s] = PreparedVideo(url: lease.video(s),duration: lease.manifest.durations[s.rawValue]!)
                }
                for output in outputs.values { try? FileManager.default.removeItem(at: output) }
                try? FileManager.default.removeItem(at: audioOutput)
            }
            self.ffmpeg = ffmpeg; self.ffprobe = ffprobe; preparedVideos = prepared
            audioURL = lease?.audio ?? (hasAudio ? audioOutput : nil)
            audioPCM = pcm
            let selectedDuration = try selectStandard(standard)
            progress?(TVPreparationProgress(stage: hasAudio ? .audio : .video,fraction: 1))
            return selectedDuration
        } catch {
            for output in outputs.values { try? FileManager.default.removeItem(at: output) }
            try? FileManager.default.removeItem(at: audioOutput)
            throw error
        }
    }

    public func unloadVideo() {
        clearPreparedVideo()
    }
    private func clearPreparedVideo() {
        endPlayback()
        if cacheLease == nil {
            for video in preparedVideos.values { try? FileManager.default.removeItem(at: video.url) }
            if let audioURL { try? FileManager.default.removeItem(at: audioURL) }
        }
        cacheLease = nil
        preparedVideos.removeAll()
        normalizedURL = nil; audioURL = nil; audioPCM = nil; duration = 0
    }

    /// Switches only existing import outputs. No source access or transcoding.
    @discardableResult
    public func selectStandard(_ standard: TVStandard) throws -> Double {
        guard let video = preparedVideos[standard] else { throw TVVideoError.noVideo }
        endPlayback()
        self.standard = standard; normalizedURL = video.url; duration = video.duration
        pipeline = nil; prepared = nil
        return duration
    }

    // Internal diagnostics used to verify cache reuse and lifetime cleanup.
    func normalizedVideoURL(standard: TVStandard) -> URL? { preparedVideos[standard]?.url }

    /// Scratch mono float32 little-endian PCM at 48 kHz, not a playable media container.
    public func normalizedAudioURL() -> URL? { audioURL }
    public func hasAudioTrack() -> Bool { audioPCM != nil }

    private func sourceAudio(frame: Int64) -> [Float]? {
        guard let audioPCM else { return nil }
        let start = Int(TVSoundClock.offset(frame: frame,standard: standard))
        let count = TVSoundClock.count(frame: frame,standard: standard)
        return audioPCM.withUnsafeBytes { bytes in
            (0..<count).map { n in
                let offset = (start+n)*MemoryLayout<Float>.size
                return offset+4 <= bytes.count ? Float(bitPattern: UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset,as: UInt32.self))) : 0
            }
        }
    }

    public func endPlayback() {
        gpuCable?.reset()
        reader?.close(); reader = nil; simulationFrame = nil
        pipeline = nil; prepared = nil
    }

    public func render(time: Double, channel settings: TerrestrialSettings? = nil,
                       settleAfterSeek: Bool = true, cable: TVCableSettings = .off,
                       useGPUCable: Bool = false, schedule: Schedule = .paced,
                       includeAudio: Bool = true, buildOriginalImage: Bool = true,
                       injectChannelIQ: (@Sendable (inout TVChannelIQ) -> Void)? = nil) throws -> Preview {
        try Task.checkCancellation()
        let result = try frameQueue.sync { try renderFrame(time: time,channel: settings,
            settleAfterSeek: settleAfterSeek, cable: cable, useGPUCable: useGPUCable,
            schedule: schedule, includeAudio: includeAudio, buildOriginalImage: buildOriginalImage,
            injectChannelIQ: injectChannelIQ) }
        try Task.checkCancellation()
        return result
    }

    private func renderFrame(time: Double, channel settings: TerrestrialSettings?,
                             settleAfterSeek: Bool, cable: TVCableSettings,
                             useGPUCable: Bool, schedule: Schedule,
                             includeAudio: Bool, buildOriginalImage: Bool,
                             injectChannelIQ: (@Sendable (inout TVChannelIQ) -> Void)? = nil) throws -> Preview {
        let started = ContinuousClock.now
        try Task.checkCancellation()
        let settings = settings ?? TerrestrialSettings(system: TerrestrialSystem(video: standard))
        guard let ffmpeg, let normalizedURL else { throw TVVideoError.noVideo }
        let boundedTime = min(max(0, time), max(0, duration - 1 / standard.frameRate))
        let frameIndex = Int64((boundedTime * standard.frameRate + 1e-7).rounded(.down))
        // The frame's inputs: cached when this call follows the one we prepared,
        // otherwise read and converted now.
        let discontinuity = simulationFrame != frameIndex-1 || simulationSeed != settings.seed || simulationProfile != settings.performance
            || (prepared != nil && prepared!.frameIndex != frameIndex)
        // Adjacent playback frames retain every FIR, delay line, oscillator and
        // PLL. A seek, a new seed or a frame we did not prepare starts a fresh
        // receiver acquisition.
        if discontinuity || pipeline == nil {
            // The stages must run at the same QoS as this queue: a UI-priority
            // caller blocking on userInitiated workers is a priority inversion, and
            // under load the frames then arrive late.
            let fresh = TVFramePipeline(system: TerrestrialSystem(video: standard), seed: settings.seed,
                                        qos: DispatchQoS(qosClass: .userInteractive,relativePriority: 0))
            pipeline = fresh
            prepared = nil
        }
        guard let pipeline else { throw TVVideoError.noVideo }
        let frame: TVFrame
        let original: CGImage?
        let audio: [Float]?
        let timing: EncodeTiming
        var reusedPrepared = false
        if let ready = prepared, ready.frameIndex == frameIndex {
            frame = ready.frame; original = ready.original; audio = ready.audio; timing = ready.timing
            reusedPrepared = true
            prepared = nil
        } else {
            let bytes = try readSourceFrame(frameIndex,ffmpeg: ffmpeg,normalizedURL: normalizedURL,
                                            expectedBytes: standard.width*standard.height*3)
            frame = try makeFrame(bytes)
            original = buildOriginalImage ? (try Self.image(bytes,width: standard.width,height: standard.height)) : nil
            audio = includeAudio ? sourceAudio(frame: frameIndex) : nil
            timing = EncodeTiming()
        }
        let sourceDone = ContinuousClock.now
        if !reusedPrepared {
            if discontinuity {
                // Seek acquisition uses two frozen-picture pre-roll frames. This
                // settles carrier/AGC loops before a paused preview, without
                // inventing RF lock.
                for prior in settleAfterSeek ? [max(0, frameIndex-2), max(0, frameIndex-1)] : [] {
                    try Task.checkCancellation()
                    let priorAudio = includeAudio ? sourceAudio(frame: prior) : nil
                    try pipeline.submit(TVFrameRequest(frameIndex: prior,settings: settings) { _ in
                        (try TVEngine.encode(frame,frameIndex: prior,execution: settings.execution,damage: settings.transmitter.encoder),priorAudio)
                    })
                    _ = try pipeline.receive()
                }
            }
            try Task.checkCancellation()
            try pipeline.submit(TVFrameRequest(frameIndex: frameIndex,settings: settings,injectChannelIQ: injectChannelIQ) { index in
                let encodeStart = ContinuousClock.now
                let composite = try TVEngine.encode(frame,frameIndex: index,execution: settings.execution,damage: settings.transmitter.encoder)
                timing.duration = encodeStart.duration(to: .now)
                return (composite,audio)
            })
        }
        // Back-to-back callers have no gap to hide the next transmit in, so hand
        // that frame over now and let its transmit run against this frame's
        // detection. A frame after a discontinuity is not prepared either way: the
        // stream is dropping or jumping, so it would very likely be discarded and
        // its read, conversion and transmit wasted on an already-behind producer.
        if schedule == .throughput, !discontinuity, injectChannelIQ == nil {
            prepared = prepareLookahead(after: frameIndex,ffmpeg: ffmpeg,normalizedURL: normalizedURL,
                                        settings: settings, includeAudio: includeAudio, buildOriginalImage: buildOriginalImage)
        }
        let acquiredAt = ContinuousClock.now
        let decoded = try pipeline.receive()
        simulationSeed = settings.seed
        simulationProfile = settings.performance
        simulationFrame = frameIndex
        try Task.checkCancellation()
        let decodedAt = ContinuousClock.now
        let image: CGImage
        let cableSeconds: Double
        if cable.kind == .off {
            cableSeconds = 0
            image = try Self.image(decoded.frame)
        } else {
            let cableRGB = cablePixels(decoded.frame.rgb, settings: cable,
                frameIndex: frameIndex, standard: standard, useGPU: useGPUCable)
            cableSeconds = Self.seconds(decodedAt.duration(to: .now))
            image = try Self.image(try TVFrame(standard: standard, rgb: cableRGB))
        }
        let finished = ContinuousClock.now
        // Paced callers hand the next playback frame over here, so its
        // construction, transmit and front end run during the gap before the next
        // call and that call is left with detection and this image conversion only.
        // A call that just went through a discontinuity does not prepare anything.
        if schedule == .paced, injectChannelIQ == nil {
            prepared = discontinuity ? nil
                : prepareLookahead(after: frameIndex,ffmpeg: ffmpeg,normalizedURL: normalizedURL,
                                   settings: settings, includeAudio: includeAudio, buildOriginalImage: buildOriginalImage)
        }
        return Preview(original: original ?? image, image: image, duration: duration,
            frameIndex: frameIndex, encodeSeconds: Self.seconds(timing.duration),
            decodeSeconds: Self.seconds(acquiredAt.duration(to: decodedAt)),
            sourceSeconds: Self.seconds(started.duration(to: sourceDone)),
            outputSeconds: Self.seconds(decodedAt.duration(to: finished)),
            cableSeconds: cableSeconds,
            prerollSeconds: discontinuity && !reusedPrepared
                ? Self.seconds(sourceDone.duration(to: acquiredAt)) : 0,
            overlappedTransmits: pipeline.overlapped, reception: decoded)
    }

    /// Read one frame's pixels from the decoder pipe, restarting it for large or
    /// backward jumps exactly as playback always has.
    private func readSourceFrame(_ frameIndex: Int64, ffmpeg: URL, normalizedURL: URL,
                                 expectedBytes: Int) throws -> Data {
        // Reuse a backpressured RGB pipe for nearby forward frames. Large or
        // backward seeks restart at the requested timestamp instead of decoding
        // the whole clip or spawning FFmpeg again for every playback frame.
        if reader == nil || frameIndex < nextFrameIndex || frameIndex - nextFrameIndex > 8 {
            reader?.close(); reader = nil; prepared = nil
            let timestamp = Double(frameIndex)/standard.frameRate
            reader = try TVFFmpegProcess(ffmpeg, ["-hide_banner", "-loglevel", "error", "-ss",
                String(format: "%.9f", timestamp), "-threads", "2", "-filter_threads", "1", "-i", normalizedURL.path, "-map", "0:v:0", "-an",
                "-f", "rawvideo", "-pix_fmt", "rgb24", "pipe:1"])
            nextFrameIndex = frameIndex
        }
        var bytes = Data()
        do {
            while nextFrameIndex <= frameIndex {
                try Task.checkCancellation()
                bytes = try reader!.readFrame(byteCount: expectedBytes)
                nextFrameIndex += 1
            }
        } catch {
            // A failed read leaves the pipe at an unknown position, so the reader has
            // to go. The frame stages do not: they hold the receiver, the cable sync
            // history and the pipeline, and a speculative read at the end of a clip
            // must not reset them out from under a frame that is still arriving.
            reader?.close(); reader = nil
            throw error
        }
        return bytes
    }

    /// Convert raw RGB24 bytes into a frame, borrowing once so Data's per-subscript
    /// checks and bridging do not run for every colour component.
    private func makeFrame(_ bytes: Data) throws -> TVFrame {
        let pixelCount = standard.width*standard.height
        let rgb = bytes.withUnsafeBytes { raw in
            let source = raw.baseAddress!.assumingMemoryBound(to: UInt8.self)
            return [SIMD3<Float>](unsafeUninitializedCapacity: pixelCount) { buffer,initialized in
                let target = buffer.baseAddress!
                for n in 0..<pixelCount {
                    let p = n*3
                    target.advanced(by: n).initialize(to: SIMD3(Float(source[p])/255,
                        Float(source[p+1])/255,Float(source[p+2])/255))
                }
                initialized = pixelCount
            }
        }
        return try TVFrame(standard: standard, rgb: rgb)
    }

    /// Prepare and submit the frame the playback clock is expected to ask for
    /// next. Anything that fails here — the end of the clip, a cancellation, a
    /// reader error — leaves nothing in flight, so the next call simply acquires
    /// its frame the ordinary way. The pipeline is asked first: a stage set that
    /// cannot accept another frame would only waste the source read.
    private func prepareLookahead(after frameIndex: Int64, ffmpeg: URL, normalizedURL: URL,
                                  settings: TerrestrialSettings, includeAudio: Bool, buildOriginalImage: Bool) -> PreparedFrame? {
        guard let pipeline, pipeline.allowsLookahead else { return nil }
        let next = frameIndex+1
        // The container's duration rounds up to a whole frame, so "next is within
        // the duration" still asks the decoder for a frame that does not exist and
        // pays for a failed read at the end of every clip.
        guard Double(next) < duration*standard.frameRate-1e-6 else { return nil }
        do {
            let bytes = try readSourceFrame(next,ffmpeg: ffmpeg,normalizedURL: normalizedURL,
                                            expectedBytes: standard.width*standard.height*3)
            let frame = try makeFrame(bytes)
            let original = buildOriginalImage ? (try Self.image(bytes,width: standard.width,height: standard.height)) : nil
            let audio = includeAudio ? sourceAudio(frame: next) : nil
            let timing = EncodeTiming()
            try pipeline.submit(TVFrameRequest(frameIndex: next,settings: settings) { index in
                let encodeStart = ContinuousClock.now
                let composite = try TVEngine.encode(frame,frameIndex: index,execution: settings.execution,damage: settings.transmitter.encoder)
                timing.duration = encodeStart.duration(to: .now)
                return (composite,audio)
            })
            return PreparedFrame(frameIndex: next,frame: frame,original: original,audio: audio,timing: timing)
        } catch {
            prepared = nil
            return nil
        }
    }

    private static func seconds(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }

    private static func run(_ executable: URL, _ arguments: [String]) throws -> Data {
        let process = try TVFFmpegProcess(executable, arguments)
        defer { process.close() }
        let data = process.output.readDataToEndOfFile()
        try process.finish()
        return data
    }

    private static func runPreparing(_ executable: URL, _ arguments: [String], duration: Double?,
                                     stage: TVPreparationProgress.Stage, start: Double, weight: Double,
                                     progress: (@Sendable (TVPreparationProgress) -> Void)?) throws {
        let process = try TVFFmpegProcess(executable,["-nostats","-stats_period","0.1","-progress","pipe:1"]+arguments)
        defer { process.close() }
        let duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        progress?(TVPreparationProgress(stage: stage,fraction: duration == nil ? nil : start))
        var pending = Data(), last = start
        while true {
            let data = process.output.availableData
            if data.isEmpty { break }
            try Task.checkCancellation()
            pending.append(data)
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end],as: UTF8.self)
                pending.removeSubrange(...end)
                if line.hasPrefix("out_time_us="), let duration,
                   let micros = Double(line.dropFirst("out_time_us=".count)), micros.isFinite {
                    last = max(last,start+weight*min(1,max(0,micros/1e6/duration)))
                    progress?(TVPreparationProgress(stage: stage,fraction: last))
                }
            }
        }
        try process.finish()
        progress?(TVPreparationProgress(stage: stage,fraction: start+weight))
    }

    private func cablePixels(_ rgb: [SIMD3<Float>], settings: TVCableSettings,
                             frameIndex: Int64, standard: TVStandard,
                             useGPU: Bool) -> [SIMD3<Float>] {
        // Settings keep their kind through normalization, so this is the same guard
        // the shared body makes, only in time to avoid building an unused backend.
        if useGPU, settings.kind != .off, gpuCable == nil { gpuCable = TVCableGPURenderer() }
        return Self.cablePixels(rgb, settings: settings, frameIndex: frameIndex, standard: standard,
            useGPU: useGPU, gpu: gpuCable)
    }

    /// The cable stage without the actor. The offline export runs it on its writer
    /// task so it overlaps the next frame's simulation instead of waiting for this
    /// actor; both callers share one body so a preview and an export cannot drift
    /// into different cable results.
    private nonisolated static func cablePixels(_ rgb: [SIMD3<Float>], settings: TVCableSettings,
                                                frameIndex: Int64, standard: TVStandard,
                                                useGPU: Bool, gpu: TVCableGPURenderer?) -> [SIMD3<Float>] {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off else { return rgb }
        if useGPU, let result = gpu?.process(rgb, width: standard.width, height: standard.height,
            settings: settings, frameIndex: frameIndex, standard: standard) {
            return result
        }
        gpu?.reset()
        return TVCableProcessor.apply(rgb, width: standard.width, height: standard.height,
            settings: settings, frameIndex: frameIndex)
    }

    private static func image(_ frame: TVFrame) throws -> CGImage {
        try image(rgbBytes(frame.rgb), width: frame.standard.width, height: frame.standard.height)
    }

    private static func rgbBytes(_ pixels: [SIMD3<Float>]) -> Data {
        let count = pixels.count*3
        let bytes = pixels.withUnsafeBufferPointer { source in
            [UInt8](unsafeUninitializedCapacity: count) { buffer,initialized in
                let target = buffer.baseAddress!, pixels = source.baseAddress!
                for n in 0..<source.count {
                    let p = pixels[n]
                    target.advanced(by: n*3).initialize(to: UInt8(min(255,max(0,(p.x*255).rounded()))))
                    target.advanced(by: n*3+1).initialize(to: UInt8(min(255,max(0,(p.y*255).rounded()))))
                    target.advanced(by: n*3+2).initialize(to: UInt8(min(255,max(0,(p.z*255).rounded()))))
                }
                initialized = count
            }
        }
        return Data(bytes)
    }

    private static func image(_ bytes: Data, width: Int, height: Int) throws -> CGImage {
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 24,
                bytesPerRow: width * 3, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { throw TVVideoError.invalidFrame }
        return image
    }
}

public enum TVVideoError: Error, LocalizedError {
    case ffmpegNotFound, ffprobeNotFound, noVideo, invalidVideo, invalidFrame
    case processLaunch(String, String), processFailed(String, Int32, String)
    public var errorDescription: String? {
        switch self {
        case .ffmpegNotFound: "ffmpeg was not found in PATH or the Homebrew/MacPorts installation folders"
        case .ffprobeNotFound: "ffprobe was not found in PATH or the Homebrew/MacPorts installation folders"
        case .noVideo: "Load a video before rendering a television frame"
        case .invalidVideo: "ffprobe could not read the normalized video's duration"
        case .invalidFrame: "ffmpeg returned an incomplete television frame"
        case let .processLaunch(tool, reason): "Could not start \(tool): \(reason)"
        case let .processFailed(tool, code, detail): "\(tool) exited with status \(code)\(detail.isEmpty ? "" : ": " + detail)"
        }
    }
}


public struct TVExportProgress: Sendable {
    public let fraction: Double
    /// Media seconds produced per wall-clock second, including file writes.
    public let speed: Double
}

public struct TVVideoDisplayExport: Sendable {
    public enum Format: Sendable { case sdr, hdrPQ }
    public typealias HDRFrameRenderer = @Sendable (CGImage, Double, TVHDRPixelBuffer) async throws -> Void
    public typealias HDRTextureRenderer = @Sendable (TVCableGPUFrame, Double, TVHDRPixelBuffer) async throws -> Void
    private static let masteringDisplay = "G(8500,39850)B(6550,2300)R(35400,14600)WP(15635,16450)L(10000000,1)"
    public let width: Int
    public let height: Int
    public let format: Format
    let renderFrame: @Sendable (CGImage, Double) async throws -> Data
    let renderHDRFrame: HDRFrameRenderer?
    let renderHDRTexture: HDRTextureRenderer?

    /// Returns packed RGBA8 (SDR) or little-endian RGBA16 (BT.2020 PQ).
    /// A retry starts at time zero so the renderer can reset its history.
    public init(width: Int, height: Int, format: Format,
                renderHDRFrame: HDRFrameRenderer? = nil,
                renderHDRTexture: HDRTextureRenderer? = nil,
                renderFrame: @escaping @Sendable (CGImage, Double) async throws -> Data) {
        self.width = width
        self.height = height
        self.format = format
        self.renderFrame = renderFrame
        self.renderHDRFrame = renderHDRFrame
        self.renderHDRTexture = renderHDRTexture
    }

    var pixelFormat: String { format == .hdrPQ ? "rgba64le" : "rgba" }
    func frameByteCount() throws -> Int {
        let (pixels, sizeOverflow) = width.multipliedReportingOverflow(by: height)
        let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: format == .hdrPQ ? 8 : 4)
        guard width > 0, height > 0, !sizeOverflow, !byteOverflow else { throw TVVideoError.invalidFrame }
        return bytes
    }
    var encodingArguments: [String] {
        switch format {
        case .sdr:
            return ["-c:v", "png", "-pix_fmt", "rgb24", "-vf", "setsar=1",
                    "-color_primaries", "bt709", "-color_trc", "iec61966-2-1", "-colorspace", "rgb"]
        case .hdrPQ:
            let color = ["-vf", "scale=in_range=full:out_range=tv:out_color_matrix=bt2020:flags=area,setsar=1,"
                + "setparams=range=limited:color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc",
             "-profile:v", "main10", "-tag:v", "hvc1", "-color_range", "tv",
             "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc",
             "-movflags", "+write_colr"]
            return color + ["-c:v", "libx265", "-preset", "fast", "-crf", "14", "-pix_fmt", "yuv420p10le",
             "-x265-params", "hdr10=1:hdr10-opt=1:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc:"
                + "master-display=\(Self.masteringDisplay)"]
        }
    }
}

extension TVRenderer {
    private struct HardwareEncoderFailed: Error {}

    private static func runExportEncoder(_ executable: URL, _ arguments: [String], logDirectory: URL) async throws {
        let logURL = logDirectory.appendingPathComponent("encoder.log")
        FileManager.default.createFile(atPath: logURL.path, contents: nil)
        let log = try FileHandle(forWritingTo: logURL)
        let process = Process()
        process.executableURL = executable; process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice; process.standardError = log
        defer {
            if process.isRunning { process.terminate() }
            try? log.close()
        }
        try process.run()
        while process.isRunning {
            try await Task.sleep(for: .milliseconds(50))
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: (try? Data(contentsOf: logURL)) ?? Data(), as: UTF8.self)
            throw TVVideoError.processFailed("ffmpeg", process.terminationStatus, String(detail.suffix(4096)))
        }
    }

    /// Offline, continuous simulation with recovered audio and optional display rendering.
    public func exportVideo(to destination: URL, channel: TerrestrialSettings,
                            cable: TVCableSettings = .off,
                            useGPUCable: Bool = false,
                            display: TVVideoDisplayExport? = nil,
                            progress: @escaping @Sendable (TVExportProgress) -> Void) async throws -> TVExportProgress {
        if display?.format == .hdrPQ, display?.renderHDRFrame != nil {
            do {
                return try await exportVideo(to: destination, channel: channel, cable: cable,
                    useGPUCable: useGPUCable, display: display, hardwareHDR: true, progress: progress)
            } catch is HardwareEncoderFailed {
                try Task.checkCancellation()
                progress(TVExportProgress(fraction: 0, speed: 0))
            }
        }
        return try await exportVideo(to: destination, channel: channel, cable: cable,
            useGPUCable: useGPUCable, display: display, hardwareHDR: false, progress: progress)
    }

    private func exportVideo(to destination: URL, channel: TerrestrialSettings,
                             cable: TVCableSettings, useGPUCable: Bool,
                             display: TVVideoDisplayExport?, hardwareHDR: Bool,
                             progress: @escaping @Sendable (TVExportProgress) -> Void) async throws -> TVExportProgress {
        try Task.checkCancellation()
        guard let ffmpeg, normalizedURL != nil else { throw TVVideoError.noVideo }
        let displayByteCount = try display?.frameByteCount()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("AnaLine-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let rgbURL = directory.appendingPathComponent("video.rgb")
        let pcmURL = directory.appendingPathComponent("audio.f32le")
        let movie = destination.deletingLastPathComponent().appendingPathComponent(".AnaLine-" + UUID().uuidString + ".mov")
        defer {
            try? FileManager.default.removeItem(at: directory)
            try? FileManager.default.removeItem(at: movie)
            endPlayback()
        }
        let frameCount = max(1, Int((duration * standard.frameRate + 1e-7).rounded(.down)))
        let withAudio = audioPCM != nil
        let rate = standard.ffmpegFrameRate
        let seconds = String(Double(frameCount)/standard.frameRate)
        let encodedVideo = withAudio ? directory.appendingPathComponent("display.mov") : movie
        let native: TVHDRMovieWriter?
        let encoder: TVFFmpegProcess?
        let video: FileHandle?
        if hardwareHDR, let display {
            do {
                native = try TVHDRMovieWriter(url: encodedVideo, width: display.width, height: display.height, standard: standard)
            } catch {
                throw HardwareEncoderFailed()
            }
            encoder = nil
            video = nil
        } else if let display {
            native = nil
            let arguments = ["-v", "error", "-nostdin", "-f", "rawvideo",
                "-pixel_format", display.pixelFormat, "-video_size", "\(display.width)x\(display.height)",
                "-framerate", rate, "-i", "pipe:0"] + display.encodingArguments + [encodedVideo.path]
            encoder = try TVFFmpegProcess(ffmpeg, arguments, writableInput: true)
            video = nil
        } else {
            native = nil
            encoder = nil
            FileManager.default.createFile(atPath: rgbURL.path, contents: nil)
            video = try FileHandle(forWritingTo: rgbURL)
        }
        defer { native?.cancel(); encoder?.close(); try? video?.close() }
        FileManager.default.createFile(atPath: pcmURL.path, contents: nil)
        let audio = try FileHandle(forWritingTo: pcmURL)
        defer { try? audio.close() }
        endPlayback()
        let start = ContinuousClock.now
        // The receiver chain and the write side share nothing but the finished
        // preview: `render` keeps every bit of receiver state to itself, and the
        // writer only touches the frame it was handed. Splitting them across two
        // tasks hides the cable, display and encoder time behind the next frame's
        // simulation, which is otherwise the export's whole critical path. The
        // hand-off is a rendezvous, so the cost is one frame of look-ahead and never
        // more than two live previews.
        if useGPUCable, cable.kind != .off, gpuCable == nil { gpuCable = TVCableGPURenderer() }
        let handoff = TVExportHandoff()
        let sink = ExportSink(native: native, encoder: encoder, video: video, audio: audio)
        let gpu = gpuCable
        let standard = self.standard
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await self.renderExportFrames(into: handoff, frameCount: frameCount,
                    channel: channel)
            }
            group.addTask {
                try await self.writeExportFrames(from: handoff, sink: sink, display: display,
                    cable: cable, useGPUCable: useGPUCable, gpu: gpu,
                    frameCount: frameCount, displayByteCount: displayByteCount,
                    withAudio: withAudio, standard: standard, start: start, progress: progress)
            }
            // Propagate the first failure immediately so the group cancels a
            // sibling parked at the handoff, then joins it before an encoder retry.
            while let _ = try await group.next() {}
        }
        try video?.close(); try audio.close()
        try Task.checkCancellation()
        var arguments = ["-v", "error", "-nostdin"]
        if let native {
            native.beginFinishing()
            do {
                while try !native.isFinished() { try await Task.sleep(for: .milliseconds(10)) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw HardwareEncoderFailed()
            }
            arguments += ["-i", encodedVideo.path]
        } else if let encoder {
            try await encoder.finishWriting()
            arguments += ["-i", encodedVideo.path]
        } else {
            arguments += ["-f", "rawvideo", "-pixel_format", "rgb24", "-video_size",
                          "\(standard.width)x\(standard.height)", "-framerate", rate, "-i", rgbURL.path]
        }
        if withAudio { arguments += ["-f", "f32le", "-ar", "48000", "-ac", "1", "-i", pcmURL.path] }
        if display == nil {
            arguments += ["-c:v", "png", "-pix_fmt", "rgb24", "-vf", "setsar=\(standard.pixelAspect)"]
        } else {
            arguments += ["-c:v", "copy"]
        }
        if withAudio { arguments += ["-c:a", "pcm_f32le"] }
        if display == nil || withAudio {
            arguments += ["-frames:v", String(frameCount), "-t", seconds, movie.path]
            try await Self.runExportEncoder(ffmpeg, arguments, logDirectory: directory)
        }
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: movie)
        } else { try FileManager.default.moveItem(at: movie, to: destination) }
        let result = TVExportProgress(fraction: 1, speed: (Double(frameCount)/standard.frameRate)
            / max(1e-9, Self.seconds(start.duration(to: .now))))
        progress(result)
        return result
    }

    /// The export's write side. Only the writer task touches these handles while it
    /// runs, and the export only after the group has joined it; the box exists purely
    /// to carry Foundation/AV objects that are not Sendable across that task boundary.
    private struct ExportSink: @unchecked Sendable {
        let native: TVHDRMovieWriter?
        let encoder: TVFFmpegProcess?
        let video: FileHandle?
        let audio: FileHandle
    }

    /// Simulate frames in the order the export will write them. The actor's serial
    /// frame queue already keeps one simulation at a time; this task is what lets the
    /// writer run beside it instead of after it.
    private func renderExportFrames(into handoff: TVExportHandoff, frameCount: Int,
                                    channel: TerrestrialSettings) async throws {
        do {
            for index in 0..<frameCount {
                try Task.checkCancellation()
                // Decode RF once, then run the cable exactly once for the exported pixels.
                let preview = try render(time: Double(index)/standard.frameRate, channel: channel,
                    settleAfterSeek: false, cable: .off, useGPUCable: false,
                    schedule: .throughput)
                try await handoff.send(preview)
            }
        } catch {
            // Wake the writer with the real error instead of making it wait for the
            // group's cancellation to arrive.
            handoff.fail(error)
            throw error
        }
        handoff.finish()
    }

    /// Cable, display, encoder and audio for the frame the renderer just finished.
    /// Deliberately non-isolated: it has to keep running while the actor is inside
    /// the next frame's simulation, and it touches no renderer state.
    private nonisolated func writeExportFrames(from handoff: TVExportHandoff, sink: ExportSink,
        display: TVVideoDisplayExport?, cable: TVCableSettings, useGPUCable: Bool,
        gpu: TVCableGPURenderer?, frameCount: Int, displayByteCount: Int?,
        withAudio: Bool, standard: TVStandard, start: ContinuousClock.Instant,
        progress: @escaping @Sendable (TVExportProgress) -> Void) async throws {
        let native = sink.native, encoder = sink.encoder, video = sink.video, audio = sink.audio
        var lastUpdate = start
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let preview = try await handoff.receive()
            let received = preview.reception.frame.rgb
            let cableFrame: TVCableGPUFrame?
            if native != nil, display?.renderHDRTexture != nil, useGPUCable, cable.kind != .off {
                cableFrame = try? gpu?.processTexture(received, width: standard.width, height: standard.height,
                    settings: cable, frameIndex: preview.frameIndex, standard: standard)
            } else {
                cableFrame = nil
            }
            let pixels = cable.kind == .off || cableFrame != nil ? received
                : Self.cablePixels(received, settings: cable,
                    frameIndex: preview.frameIndex, standard: standard, useGPU: useGPUCable, gpu: gpu)
            if let display {
                let image = cableFrame != nil ? nil : (cable.kind == .off ? preview.image
                    : try Self.image(Self.rgbBytes(pixels), width: standard.width, height: standard.height))
                let time = Double(index)/standard.frameRate
                if let native, let render = display.renderHDRFrame {
                    do {
                        let acquisitionDeadline = ContinuousClock.now + .seconds(5)
                        var buffer = try native.acquireBuffer()
                        while buffer == nil {
                            guard ContinuousClock.now < acquisitionDeadline else { throw HardwareEncoderFailed() }
                            try await Task.sleep(for: .milliseconds(1))
                            buffer = try native.acquireBuffer()
                        }
                        guard let buffer else { throw TVVideoError.invalidFrame }
                        if let cableFrame, let renderTexture = display.renderHDRTexture {
                            try await renderTexture(cableFrame, time, buffer)
                        } else if let image {
                            try await render(image, time, buffer)
                        } else {
                            throw TVVideoError.invalidFrame
                        }
                        try Task.checkCancellation()
                        let appendDeadline = ContinuousClock.now + .seconds(5)
                        while try !native.appendIfReady(buffer) {
                            guard ContinuousClock.now < appendDeadline else { throw HardwareEncoderFailed() }
                            try await Task.sleep(for: .milliseconds(1))
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        throw HardwareEncoderFailed()
                    }
                } else if let encoder, let image {
                    let bytes = try await display.renderFrame(image, time)
                    guard bytes.count == displayByteCount else { throw TVVideoError.invalidFrame }
                    try Task.checkCancellation()
                    try encoder.writeFrame(bytes)
                }
            } else if let video {
                try video.write(contentsOf: Self.rgbBytes(pixels))
            }
            if withAudio {
                try preview.reception.audio.withUnsafeBytes { try audio.write(contentsOf: $0) }
            }
            let now = ContinuousClock.now
            if Self.seconds(lastUpdate.duration(to: now)) >= 0.25 || index == frameCount-1 {
                let elapsed = max(1e-9, Self.seconds(start.duration(to: now)))
                progress(TVExportProgress(fraction: Double(index+1)/Double(frameCount),
                    speed: (Double(index+1)/standard.frameRate)/elapsed))
                lastUpdate = now
            }
            await Task.yield()
        }
    }
}
