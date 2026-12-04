import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A 2010-era phone transcode. Every generation decodes the previous file and
/// runs the same chain again, so compression damage accumulates the way it did
/// when a clip was re-uploaded through chat apps.
public struct ThreeGPSettings: Equatable, Sendable {
    public var resolution: ThreeGPResolution
    public var frameRate: Int
    public var videoBitrate: Int
    public var contrast: Double
    public var saturation: Double
    public var cast: ThreeGPCast
    public var castStrength: Double
    public var sharpen: Double
    public var motionBlur: Double
    public var audioBitrate: Int
    public var clipMicrophone: Bool
    public var squeeze43: Bool
    public var timestamp: String
    public var codec: ThreeGPCodec
    public var videoEncoding: ThreeGPVideoEncoding
    public var audioCodec: ThreeGPAudioCodec
    public var amrBitRate: Int

    public init(resolution: ThreeGPResolution = .qvga, frameRate: Int = 15, videoBitrate: Int = 80,
                contrast: Double = 1.3, saturation: Double = 1.4, cast: ThreeGPCast = .green,
                castStrength: Double = 0.5, sharpen: Double = 1.2, motionBlur: Double = 0.4,
                audioBitrate: Int = 16, clipMicrophone: Bool = true, squeeze43: Bool = true,
                timestamp: String = "2010-08-14 16:23", codec: ThreeGPCodec = .mpeg4,
                videoEncoding: ThreeGPVideoEncoding = .init(), audioCodec: ThreeGPAudioCodec = .aacLC,
                amrBitRate: Int = 12200) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.videoBitrate = videoBitrate
        self.contrast = contrast
        self.saturation = saturation
        self.cast = cast
        self.castStrength = castStrength
        self.sharpen = sharpen
        self.motionBlur = motionBlur
        self.audioBitrate = audioBitrate
        self.clipMicrophone = clipMicrophone
        self.squeeze43 = squeeze43
        self.timestamp = timestamp
        self.codec = codec
        self.videoEncoding = videoEncoding
        self.audioCodec = audioCodec
        self.amrBitRate = amrBitRate
    }

    public var encodedResolution: ThreeGPResolution {
        codec == .h263 && resolution == .qvga ? .cif : resolution
    }
}

public struct ThreeGPVideoEncoding: Equatable, Sendable {
    public var gopLength = 0
    public var quantizers: ClosedRange<Int>?
    public var rateControl: ThreeGPRateControl = .vbr
    public var fixedQP = 23
    public var deblock = false
    public var motionSearch: ThreeGPMotionSearch = .standard

    public init() {}
}

public enum ThreeGPRateControl: String, CaseIterable, Sendable {
    case cbr = "CBR", vbr = "VBR", fixedQP = "Fixed QP"
}

public enum ThreeGPMotionSearch: String, CaseIterable, Sendable {
    case fast = "Fast search", standard = "Standard search", detailed = "Detailed search"

    public func algorithm(for codec: ThreeGPCodec) -> String {
        switch (codec.h264Profile != nil, self) {
        case (true, .fast): "dia"
        case (true, .standard): "hex"
        case (true, .detailed): "umh"
        case (false, .fast): "zero"
        case (false, .standard): "epzs"
        case (false, .detailed): "xone"
        }
    }
}

public enum ThreeGPAudioCodec: String, CaseIterable, Sendable {
    case amrNB = "AMR-NB", aacLC = "AAC-LC", heAAC = "HE-AAC"

    public static let amrBitRates = [4750, 5150, 5900, 6700, 7400, 7950, 10200, 12200]

    public var externalEncoder: String? {
        switch self {
        case .amrNB: "libopencore_amrnb"
        case .heAAC: "libfdk_aac"
        case .aacLC: nil
        }
    }
}

public enum ThreeGPResolution: String, CaseIterable, Sendable {
    case qcif, qvga, cif

    public var width: Int {
        switch self {
        case .qcif: 176
        case .qvga: 320
        case .cif: 352
        }
    }

    public var height: Int {
        switch self {
        case .qcif: 144
        case .qvga: 240
        case .cif: 288
        }
    }
}

public enum ThreeGPCast: String, CaseIterable, Sendable {
    case off, green, yellow, magenta
}

public enum ThreeGPCodec: String, CaseIterable, Sendable {
    case h263 = "H.263"
    case mpeg4 = "MPEG-4 Part 2"
    case h264 = "H.264 Baseline"
    case h264Main = "H.264 Main"
    case h264High = "H.264 High"

    public var h264Profile: String? {
        switch self {
        case .h264: "baseline"
        case .h264Main: "main"
        case .h264High: "high"
        case .h263, .mpeg4: nil
        }
    }

    public var quantizerRange: ClosedRange<Int> { h264Profile == nil ? 1...31 : 0...51 }

    fileprivate var ffmpegEncoder: String {
        switch self {
        case .h263: "h263"
        case .mpeg4: "mpeg4"
        case .h264, .h264Main, .h264High: "libx264"
        }
    }
}

public enum ThreeGPDamageError: LocalizedError {
    case ffmpegNotFound
    case ffprobeNotFound
    case unreadableSource
    case encodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .ffmpegNotFound: "ffmpeg was not found in PATH or the Homebrew/MacPorts installation folders"
        case .ffprobeNotFound: "ffprobe was not found in PATH or the Homebrew/MacPorts installation folders"
        case .unreadableSource: "ffprobe could not read this video"
        case .encodingFailed(let detail): detail
        }
    }
}

/// Pure command construction, kept separate from process handling so the
/// filter chain can be asserted without running FFmpeg.
public enum ThreeGPCommand {
    public static func videoFilter(_ settings: ThreeGPSettings) -> String {
        let width = settings.encodedResolution.width
        let height = settings.encodedResolution.height
        var filters = [String]()
        if settings.squeeze43 {
            // Deliberately non-uniform: a 16:9 clip is squashed into 4:3
            // instead of being cropped, which is the free-video-site look.
            filters.append("scale=\(width):\(height):flags=bilinear,setsar=1")
        } else {
            filters.append("scale=\(width):\(height):force_original_aspect_ratio=decrease:flags=bilinear," +
                           "pad=\(width):\(height):(ow-iw)/2:(oh-ih)/2,setsar=1")
        }
        filters.append("fps=\(clamped(settings.frameRate, 10, 30))")
        if settings.motionBlur > 0.01 {
            let frames = settings.motionBlur > 0.6 ? 3 : 2
            let weights = Array(repeating: "1", count: frames).joined(separator: " ")
            filters.append("tmix=frames=\(frames):weights='\(weights)'")
        }
        filters.append("eq=contrast=\(decimal(clamped(settings.contrast, 1, 1.8)))" +
                       ":saturation=\(decimal(clamped(settings.saturation, 0.8, 2)))" +
                       ":brightness=0.02")
        if let cast = colorBalance(settings), !cast.isEmpty {
            filters.append(cast)
        }
        // Crush the blacks and let everything above ~86% clip to white.
        filters.append("curves=all='0/0 0.18/0.08 0.5/0.52 0.78/0.93 0.86/1 1/1'")
        let sharpen = clamped(settings.sharpen, 0, 2)
        if sharpen > 0.01 {
            filters.append("unsharp=5:5:\(decimal(sharpen)):5:5:0")
        }
        return filters.joined(separator: ",")
    }

    public static func audioFilter(_ settings: ThreeGPSettings) -> String? {
        guard settings.clipMicrophone else { return nil }
        return "volume=12dB,alimiter=level=disabled:limit=0.9"
    }

    public static func arguments(source: URL, watermark: URL?, settings: ThreeGPSettings,
                                 output: URL, hasAudio: Bool, clip: Range<Double>? = nil) -> [String] {
        var arguments = ["-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1", "-y"]
        if let clip, clip.lowerBound > 0 {
            arguments += ["-ss", decimal(clip.lowerBound)]
        }
        arguments += ["-i", source.path]
        if let watermark {
            arguments += ["-i", watermark.path]
        }
        let filter = videoFilter(settings)
        if watermark != nil {
            arguments += ["-filter_complex",
                          "[0:v]\(filter)[v0];[1:v]format=rgba[v1];" +
                          "[v0][v1]overlay=W-w-6:H-h-6:shortest=0[v]",
                          "-map", "[v]"]
        } else {
            arguments += ["-vf", filter]
        }
        if watermark == nil {
            // Any explicit -map disables FFmpeg's automatic stream selection,
            // so the video stream must be named when there is no overlay map.
            arguments += ["-map", "0:v:0"]
        }
        if hasAudio {
            arguments += ["-map", "0:a:0?"]
        }

        arguments += videoEncoding(settings)
        if hasAudio {
            arguments += audioEncoding(settings)
            if let audio = audioFilter(settings) {
                arguments += ["-af", audio]
            }
        }
        if let clip {
            arguments += ["-t", decimal(clip.upperBound - clip.lowerBound)]
        }
        arguments += ["-f", "3gp", output.path]
        return arguments
    }

    private static func videoEncoding(_ settings: ThreeGPSettings) -> [String] {
        let encoding = settings.videoEncoding
        let codec = settings.codec
        let profile = codec.h264Profile
        let bitrate = clamped(settings.videoBitrate, 40, 120)
        let frameRate = clamped(settings.frameRate, 10, 30)
        let gop = encoding.gopLength > 0 ? clamped(encoding.gopLength, 1, 250) : frameRate * 2
        var arguments = ["-c:v", codec.ffmpegEncoder, "-pix_fmt", "yuv420p"]
        switch encoding.rateControl {
        case .vbr, .cbr:
            arguments += ["-b:v", "\(bitrate)k", "-maxrate", "\(bitrate)k", "-bufsize", "\(bitrate * 2)k"]
            if encoding.rateControl == .cbr { arguments += ["-minrate", "\(bitrate)k"] }
            if let quantizers = encoding.quantizers {
                arguments += ["-qmin", "\(quantizer(quantizers.lowerBound, codec))",
                              "-qmax", "\(quantizer(quantizers.upperBound, codec))"]
            }
        case .fixedQP:
            let qp = quantizer(encoding.fixedQP, codec)
            arguments += [profile == nil ? "-q:v" : "-qp", "\(qp)"]
        }
        if let profile {
            let bframes = codec == .h264 ? 0 : 2
            var parameters = ["no-deblock=\(encoding.deblock ? 0 : 1)", "ref=1", "bframes=\(bframes)",
                              "keyint=\(gop)", "min-keyint=\(gop)", "scenecut=0"]
            if encoding.motionSearch != .standard {
                parameters.append("me=\(encoding.motionSearch.algorithm(for: codec))")
            }
            if encoding.rateControl == .cbr { parameters.append("filler=1") }
            if encoding.rateControl == .fixedQP { parameters += ["ipratio=1", "pbratio=1"] }
            arguments += ["-profile:v", profile, "-x264-params", parameters.joined(separator: ":")]
        } else {
            arguments += ["-g", "\(gop)", "-motion_est", encoding.motionSearch.algorithm(for: codec)]
        }
        return arguments
    }

    private static func quantizer(_ value: Int, _ codec: ThreeGPCodec) -> Int {
        clamped(value, codec.quantizerRange.lowerBound, codec.quantizerRange.upperBound)
    }

    private static func audioEncoding(_ settings: ThreeGPSettings) -> [String] {
        switch settings.audioCodec {
        case .amrNB:
            let rate = ThreeGPAudioCodec.amrBitRates.contains(settings.amrBitRate) ? settings.amrBitRate : 12200
            return ["-c:a", "libopencore_amrnb", "-b:a", "\(rate)", "-ar", "8000", "-ac", "1"]
        case .aacLC:
            return ["-c:a", "aac", "-profile:a", "aac_low", "-b:a", "\(clamped(settings.audioBitrate, 12, 24))k",
                    "-ar", "8000", "-ac", "1"]
        case .heAAC:
            return ["-c:a", "libfdk_aac", "-profile:a", "aac_he", "-b:a", "\(clamped(settings.audioBitrate, 12, 48))k",
                    "-ar", "32000", "-ac", "1"]
        }
    }

    static func colorBalance(_ settings: ThreeGPSettings) -> String? {
        let amount = clamped(settings.castStrength, 0, 1) * 0.18
        guard amount > 0.001 else { return nil }
        switch settings.cast {
        case .off:
            return nil
        case .green:
            return "colorbalance=gs=\(decimal(amount*0.5)):gm=\(decimal(amount))" +
                   ":bs=\(decimal(-amount*0.35)):bm=\(decimal(-amount*0.5))"
        case .yellow:
            return "colorbalance=rs=\(decimal(amount*0.4)):gs=\(decimal(amount*0.3))" +
                   ":rm=\(decimal(amount*0.5)):gm=\(decimal(amount*0.7)):bm=\(decimal(-amount*0.6))"
        case .magenta:
            return "colorbalance=rm=\(decimal(amount*0.5)):bm=\(decimal(amount*0.7))" +
                   ":gm=\(decimal(-amount*0.4))"
        }
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    private static func clamped(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(upper, max(lower, value))
    }

    private static func clamped(_ value: Int, _ lower: Int, _ upper: Int) -> Int {
        min(upper, max(lower, value))
    }
}

public actor ThreeGPDamageRenderer {
    public static let generations = 1...5

    public struct Source: Sendable {
        public let url: URL
        public let duration: Double
        public let width: Int
        public let height: Int
        public let hasAudio: Bool
    }

    public struct Output: Sendable {
        public let url: URL
        public let playbackURL: URL
        public let generation: Int
        fileprivate let workspace: ThreeGPWorkingDirectory
    }

    public struct Preview: Sendable {
        public let url: URL
        public let range: Range<Double>
        fileprivate let workspace: ThreeGPWorkingDirectory
    }

    private let searchPath: String
    private var cachedSource: URL?
    private var cachedPasses: [ThreeGPSettings] = []
    private var outputs = [URL]()
    private var workspace: ThreeGPWorkingDirectory?
    private var encoders: [(url: URL, names: Set<String>)]?

    public init() {
        searchPath = ProcessInfo.processInfo.environment["PATH", default: "/usr/bin:/bin:/usr/sbin:/sbin"]
    }

    init(searchPath: String) {
        self.searchPath = searchPath
    }

    public func prepare(_ url: URL) throws -> Source {
        guard let ffprobe = TVExecutableResolver.find("ffprobe", path: searchPath) else {
            throw ThreeGPDamageError.ffprobeNotFound
        }
        let data = try Self.run(ffprobe, ["-v", "error", "-show_entries", "format=duration",
                                          "-show_entries", "stream=codec_type,width,height",
                                          "-of", "json", url.path])
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let format = root["format"] as? [String: Any],
              let durationText = format["duration"] as? String,
              let duration = Double(durationText), duration.isFinite, duration > 0 else {
            throw ThreeGPDamageError.unreadableSource
        }
        let streams = root["streams"] as? [[String: Any]] ?? []
        let video = streams.first { $0["codec_type"] as? String == "video" }
        guard let video, let width = video["width"] as? Int, let height = video["height"] as? Int,
              width > 0, height > 0 else {
            throw ThreeGPDamageError.unreadableSource
        }
        return Source(url: url, duration: duration, width: width, height: height,
                      hasAudio: streams.contains { $0["codec_type"] as? String == "audio" })
    }

    public func render(_ source: Source, settings: ThreeGPSettings, generation: Int,
                       progress: (@Sendable (Double) -> Void)? = nil) throws -> Output {
        let passes = Array(repeating: settings, count: min(Self.generations.upperBound, max(1, generation)))
        return try render(source, passes: passes, progress: progress)
    }

    public func render(_ source: Source, passes: [ThreeGPSettings],
                       progress: (@Sendable (Double) -> Void)? = nil) throws -> Output {
        try Task.checkCancellation()
        let passes = Array(passes.prefix(Self.generations.upperBound))
        guard let last = passes.last else { throw ThreeGPDamageError.encodingFailed("No encoding generations were requested") }
        let target = passes.count
        if cachedSource != source.url || zip(cachedPasses, passes).contains(where: { $0 != $1 }) {
            cachedPasses.removeAll()
            outputs.removeAll()
            workspace = nil
            cachedSource = source.url
        }
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: searchPath) else {
            throw ThreeGPDamageError.ffmpegNotFound
        }
        let workspace = try workspace ?? ThreeGPWorkingDirectory()
        self.workspace = workspace
        if outputs.count < target {
            for index in outputs.count..<target {
                let settings = passes[index]
                let watermark = try writeWatermark(settings, in: workspace.url)
                let executable = try encoder(for: settings, hasAudio: source.hasAudio, fallback: ffmpeg)
                let output = try transcode(executable, input: outputs.last ?? source.url, source: source,
                                           settings: settings, watermark: watermark, directory: workspace.url,
                                           pass: index + 1, target: target, progress: progress)
                outputs.append(output)
                cachedPasses.append(settings)
            }
        }
        progress?(1)
        let url = outputs[target - 1]
        let playbackURL = try compatiblePlayback(ffmpeg, url: url, settings: last, hasAudio: source.hasAudio)
        return Output(url: url, playbackURL: playbackURL, generation: target, workspace: workspace)
    }

    /// Local preview files begin on an independently encoded frame. The full
    /// export still runs each generation over the original uninterrupted clip.
    public func renderPreview(_ source: Source, range: Range<Double>,
                              passes: [ThreeGPSettings]) throws -> Preview {
        try Task.checkCancellation()
        let passes = Array(passes.prefix(Self.generations.upperBound))
        guard range.lowerBound.isFinite, range.upperBound.isFinite,
              range.lowerBound >= 0, range.upperBound <= source.duration, !range.isEmpty,
              let last = passes.last else {
            throw ThreeGPDamageError.unreadableSource
        }
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: searchPath) else {
            throw ThreeGPDamageError.ffmpegNotFound
        }
        let workspace = try ThreeGPWorkingDirectory()
        let length = range.upperBound - range.lowerBound
        var input = source.url
        for (index, settings) in passes.enumerated() {
            let watermark = try writeWatermark(settings, in: workspace.url)
            let executable = try encoder(for: settings, hasAudio: source.hasAudio, fallback: ffmpeg)
            let output = try transcode(executable, input: input, source: source,
                                       settings: settings, watermark: watermark, directory: workspace.url,
                                       pass: index + 1, target: passes.count, clip: index == 0 ? range : 0..<length)
            if index > 0 { try? FileManager.default.removeItem(at: input) }
            input = output
        }
        let playable = try compatiblePlayback(ffmpeg, url: input, settings: last, hasAudio: source.hasAudio)
        if playable != input { try? FileManager.default.removeItem(at: input) }
        return Preview(url: playable, range: range, workspace: workspace)
    }

    public func availableAudioCodecs() throws -> Set<ThreeGPAudioCodec> {
        let catalog = try encoderCatalog()
        return Set(ThreeGPAudioCodec.allCases.filter { codec in
            catalog.contains { $0.names.contains(codec.externalEncoder ?? "aac") }
        })
    }

    private func encoder(for settings: ThreeGPSettings, hasAudio: Bool, fallback: URL) throws -> URL {
        guard hasAudio, let name = settings.audioCodec.externalEncoder else { return fallback }
        let catalog = try encoderCatalog()
        guard let match = catalog.first(where: { $0.names.contains(name) && $0.names.contains(settings.codec.ffmpegEncoder) }) else {
            throw ThreeGPDamageError.encodingFailed(
                "\(settings.audioCodec.rawValue) requires FFmpeg with \(name) and \(settings.codec.ffmpegEncoder)"
            )
        }
        return match.url
    }

    private func encoderCatalog() throws -> [(url: URL, names: Set<String>)] {
        if let encoders { return encoders }
        let candidates = TVExecutableResolver.candidates("ffmpeg", path: searchPath)
        guard !candidates.isEmpty else { throw ThreeGPDamageError.ffmpegNotFound }
        var catalog: [(url: URL, names: Set<String>)] = []
        for url in candidates {
            try Task.checkCancellation()
            guard let data = try? Self.run(url, ["-hide_banner", "-encoders"]) else { continue }
            let names = Set(String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
                line.split(whereSeparator: \.isWhitespace).dropFirst().first.map(String.init)
            })
            catalog.append((url, names))
        }
        encoders = catalog
        return catalog
    }

    /// Older 3GP codecs are decoded by FFmpeg for the monitor. Export always
    /// uses the encoded original, while this file only feeds AVPlayer.
    private func compatiblePlayback(_ ffmpeg: URL, url: URL, settings: ThreeGPSettings, hasAudio: Bool) throws -> URL {
        let convertVideo = settings.codec == .h263
        let convertAudio = hasAudio && settings.audioCodec != .aacLC
        guard convertVideo || convertAudio else { return url }
        let compatible = url.deletingPathExtension().appendingPathExtension("preview.mp4")
        guard !FileManager.default.fileExists(atPath: compatible.path) else { return compatible }
        let temporary = compatible.deletingLastPathComponent()
            .appendingPathComponent("proxy-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: temporary) }
        var arguments = ["-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1", "-y",
                         "-i", url.path, "-map", "0:v:0", "-map", "0:a:0?"]
        arguments += convertVideo
            ? ["-c:v", "libx264", "-preset", "ultrafast", "-crf", "10", "-g", "15", "-pix_fmt", "yuv420p"] : ["-c:v", "copy"]
        arguments += convertAudio ? ["-c:a", "aac", "-b:a", "64k", "-ar", "32000"] : ["-c:a", "copy"]
        arguments += ["-movflags", "+faststart", temporary.path]
        try Self.runTranscode(ffmpeg, arguments, duration: 0, pass: 1, target: 1, progress: nil)
        try FileManager.default.moveItem(at: temporary, to: compatible)
        return compatible
    }

    private func transcode(_ ffmpeg: URL, input: URL, source: Source, settings: ThreeGPSettings,
                           watermark: URL?, directory: URL, pass: Int, target: Int,
                           clip: Range<Double>? = nil, progress: (@Sendable (Double) -> Void)? = nil) throws -> URL {
        try Task.checkCancellation()
        let output = directory.appendingPathComponent(String(format: "generation-%02d.3gp", pass))
        let temporary = directory.appendingPathComponent("pass-\(UUID().uuidString).3gp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        let arguments = ThreeGPCommand.arguments(source: input, watermark: watermark, settings: settings,
                                                 output: temporary, hasAudio: source.hasAudio, clip: clip)
        let duration = clip.map { $0.upperBound - $0.lowerBound } ?? source.duration
        try Self.runTranscode(ffmpeg, arguments, duration: duration, pass: pass, target: target, progress: progress)
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: temporary.path) else {
            throw ThreeGPDamageError.encodingFailed("ffmpeg finished without writing a file")
        }
        try FileManager.default.moveItem(at: temporary, to: output)
        return output
    }

    private func writeWatermark(_ settings: ThreeGPSettings, in directory: URL) throws -> URL? {
        let text = settings.timestamp
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        guard let image = ThreeGPWatermark.image(text: text, width: settings.encodedResolution.width,
                                                 height: settings.encodedResolution.height) else {
            return nil
        }
        let url = directory.appendingPathComponent("timestamp.png")
        try? FileManager.default.removeItem(at: url)
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return url
    }

    private static func run(_ executable: URL, _ arguments: [String]) throws -> Data {
        let process = try TVFFmpegProcess(executable, arguments)
        defer { process.close() }
        let data = process.output.readDataToEndOfFile()
        try process.finish()
        return data
    }

    private static func runTranscode(_ executable: URL, _ arguments: [String], duration: Double,
                                     pass: Int, target: Int,
                                     progress: (@Sendable (Double) -> Void)?) throws {
        let process = try TVFFmpegProcess(executable, arguments)
        defer { process.close() }
        var pending = Data()
        var descriptor = pollfd(fd: process.output.fileDescriptor, events: Int16(POLLIN), revents: 0)
        while true {
            try Task.checkCancellation()
            let ready = poll(&descriptor, 1, 50)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0 else { throw CocoaError(.fileReadUnknown) }
            let data = process.output.availableData
            if data.isEmpty { break }
            guard let progress else { continue }
            pending.append(data)
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                pending.removeSubrange(...end)
                if line.hasPrefix("out_time_us="), let micros = Double(line.dropFirst("out_time_us=".count)),
                   micros.isFinite, duration > 0 {
                    let fraction = min(1, max(0, micros / 1e6 / duration))
                    progress(Double(pass - 1) / Double(target) + fraction / Double(target))
                }
            }
        }
        try Task.checkCancellation()
        try process.finish()
        progress?(Double(pass) / Double(target))
    }
}

/// Player items keep the files alive while a new set of parameters invalidates
/// the renderer's cache or a different preview segment is prepared.
fileprivate final class ThreeGPWorkingDirectory: Sendable {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnaLine-3GP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// The timestamp is drawn in Core Graphics at the target resolution (this
/// FFmpeg build has no drawtext) and overlaid on every generation, so it gets
/// blockier as the clip is re-encoded.
enum ThreeGPWatermark {
    static func image(text: String, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.setShouldAntialias(false)
        let size = max(8, min(22, CGFloat(height) * 0.05).rounded())
        let font = CTFontCreateWithName("Arial" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): font,
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 0.72)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 0,
                          color: CGColor(gray: 0, alpha: 0.85))
        context.textPosition = CGPoint(x: max(4, CGFloat(width) - lineWidth - 6), y: 6)
        CTLineDraw(line, context)
        return context.makeImage()
    }
}
