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

    public init(resolution: ThreeGPResolution = .qvga, frameRate: Int = 15, videoBitrate: Int = 80,
                contrast: Double = 1.3, saturation: Double = 1.4, cast: ThreeGPCast = .green,
                castStrength: Double = 0.5, sharpen: Double = 1.2, motionBlur: Double = 0.4,
                audioBitrate: Int = 16, clipMicrophone: Bool = true, squeeze43: Bool = true,
                timestamp: String = "2010-08-14 16:23", codec: ThreeGPCodec = .mpeg4) {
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
    case mpeg4 = "MPEG-4"
    case h264 = "H.264"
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
        let width = settings.resolution.width
        let height = settings.resolution.height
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
                                 output: URL, hasAudio: Bool) -> [String] {
        var arguments = ["-hide_banner", "-loglevel", "error", "-nostats", "-progress", "pipe:1", "-y",
                         "-i", source.path]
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
            arguments += ["-map", "0:a:0"]
        }

        let bitrate = clamped(settings.videoBitrate, 40, 120)
        let frameRate = clamped(settings.frameRate, 10, 30)
        switch settings.codec {
        case .mpeg4:
            arguments += ["-c:v", "mpeg4",
                          "-b:v", "\(bitrate)k", "-maxrate", "\(bitrate)k", "-bufsize", "\(bitrate*2)k",
                          "-g", "\(frameRate*2)", "-pix_fmt", "yuv420p"]
        case .h264:
            arguments += ["-c:v", "libx264", "-profile:v", "baseline", "-pix_fmt", "yuv420p",
                          "-b:v", "\(bitrate)k", "-maxrate", "\(bitrate)k", "-bufsize", "\(bitrate*2)k",
                          "-x264-params",
                          "deblock=0:ref=1:bframes=0:keyint=\(frameRate*2):min-keyint=\(frameRate*2):scenecut=0"]
        }
        if hasAudio {
            arguments += ["-c:a", "aac", "-b:a", "\(clamped(settings.audioBitrate, 12, 24))k",
                          "-ar", "8000", "-ac", "1"]
            if let audio = audioFilter(settings) {
                arguments += ["-af", audio]
            }
        }
        arguments += ["-f", "3gp", output.path]
        return arguments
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
        public let generation: Int
    }

    private let searchPath: String
    private var cacheKey: (source: URL, settings: ThreeGPSettings)?
    private var outputs = [URL]()
    private var directory: URL?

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
        let target = min(Self.generations.upperBound, max(1, generation))
        if cacheKey?.source != source.url || cacheKey?.settings != settings {
            reset()
            cacheKey = (source.url, settings)
        }
        if outputs.count >= target {
            return Output(url: outputs[target - 1], generation: target)
        }
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: searchPath) else {
            throw ThreeGPDamageError.ffmpegNotFound
        }
        let directory = try workspace()
        let watermark = settings.timestamp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : try writeWatermark(text: settings.timestamp, settings: settings, in: directory)

        for pass in (outputs.count + 1)...target {
            try Task.checkCancellation()
            let output = directory.appendingPathComponent(String(format: "generation-%02d.3gp", pass))
            let input = outputs.last ?? source.url
            let arguments = ThreeGPCommand.arguments(source: input, watermark: watermark,
                                                     settings: settings, output: output,
                                                     hasAudio: source.hasAudio)
            try Self.runTranscode(ffmpeg, arguments, duration: source.duration,
                                  pass: pass, target: target, progress: progress)
            guard FileManager.default.fileExists(atPath: output.path) else {
                throw ThreeGPDamageError.encodingFailed("ffmpeg finished without writing a file")
            }
            outputs.append(output)
        }
        progress?(1)
        return Output(url: outputs[target - 1], generation: target)
    }

    private func reset() {
        outputs.removeAll()
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    private func workspace() throws -> URL {
        if let directory, FileManager.default.fileExists(atPath: directory.path) {
            return directory
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnaLine-3GP-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
        return url
    }

    private func writeWatermark(text: String, settings: ThreeGPSettings, in directory: URL) throws -> URL? {
        guard let image = ThreeGPWatermark.image(text: text, width: settings.resolution.width,
                                                 height: settings.resolution.height) else {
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
        while true {
            let data = process.output.availableData
            if data.isEmpty { break }
            try Task.checkCancellation()
            pending.append(data)
            while let end = pending.firstIndex(of: 10) {
                let line = String(decoding: pending[..<end], as: UTF8.self)
                pending.removeSubrange(...end)
                if line.hasPrefix("out_time_us="), let micros = Double(line.dropFirst("out_time_us=".count)),
                   micros.isFinite, duration > 0 {
                    let fraction = min(1, max(0, micros / 1e6 / duration))
                    progress?(Double(pass - 1) / Double(target) + fraction / Double(target))
                }
            }
        }
        try process.finish()
        progress?(Double(pass) / Double(target))
    }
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
