import XCTest
@testable import AnalogImaging

final class ThreeGPDamageTests: XCTestCase {
    func testFilterAndCommandMatchThePhoneRecipe() {
        var settings = ThreeGPSettings(resolution: .qcif, frameRate: 15, videoBitrate: 50,
                                       contrast: 1.3, saturation: 1.4, cast: .green, castStrength: 0.5,
                                       sharpen: 1.2, motionBlur: 0.4,
                                       timestamp: "2010-08-14 16:23")
        let filter = ThreeGPCommand.videoFilter(settings)
        XCTAssertTrue(filter.contains("scale=176:144"))
        XCTAssertTrue(filter.contains("setsar=1"))
        XCTAssertTrue(filter.contains("fps=15"))
        XCTAssertTrue(filter.contains("tmix=frames=2"))
        XCTAssertTrue(filter.contains("colorbalance="))
        XCTAssertTrue(filter.contains("curves=all="))
        XCTAssertTrue(filter.contains("unsharp=5:5:1.200"))

        let arguments = ThreeGPCommand.arguments(source: URL(fileURLWithPath: "/tmp/in.mp4"),
                                                 watermark: URL(fileURLWithPath: "/tmp/time.png"),
                                                 settings: settings,
                                                 output: URL(fileURLWithPath: "/tmp/out.3gp"),
                                                 hasAudio: true)
        XCTAssertTrue(arguments.contains("-filter_complex"))
        XCTAssertTrue(arguments.contains { $0.contains("overlay=W-w-6:H-h-6:shortest=0[v]") })
        XCTAssertFalse(arguments.contains("-vf"))
        XCTAssertTrue(arguments.contains("50k"))
        XCTAssertTrue(arguments.contains("-c:a"))
        XCTAssertEqual(Array(arguments.suffix(2)), ["3gp", "/tmp/out.3gp"])

        settings.cast = .off
        settings.motionBlur = 0
        settings.sharpen = 0
        settings.timestamp = ""
        let clean = ThreeGPCommand.videoFilter(settings)
        XCTAssertFalse(clean.contains("colorbalance"))
        XCTAssertFalse(clean.contains("tmix"))
        XCTAssertFalse(clean.contains("unsharp"))
        XCTAssertTrue(ThreeGPCommand.audioFilter(settings) != nil)

        var quiet = settings
        quiet.clipMicrophone = false
        XCTAssertNil(ThreeGPCommand.audioFilter(quiet))

        var silent = settings
        silent.timestamp = ""
        let silentArguments = ThreeGPCommand.arguments(source: URL(fileURLWithPath: "/tmp/in.mp4"),
                                                       watermark: nil, settings: silent,
                                                       output: URL(fileURLWithPath: "/tmp/out.3gp"),
                                                       hasAudio: false)
        XCTAssertFalse(silentArguments.contains("-filter_complex"))
        XCTAssertTrue(silentArguments.contains("-vf"))
        XCTAssertFalse(silentArguments.contains("-c:a"))
        XCTAssertTrue(silentArguments.contains("0:v:0"))

        let voicedArguments = ThreeGPCommand.arguments(source: URL(fileURLWithPath: "/tmp/in.mp4"),
                                                       watermark: nil, settings: silent,
                                                       output: URL(fileURLWithPath: "/tmp/out.3gp"),
                                                       hasAudio: true)
        XCTAssertTrue(voicedArguments.contains("0:v:0"))
        XCTAssertTrue(voicedArguments.contains("0:a:0?"))
    }

    func testH264VariantDisablesDeblocking() {
        var settings = ThreeGPSettings()
        settings.codec = .h264
        let arguments = ThreeGPCommand.arguments(source: URL(fileURLWithPath: "/tmp/in.mp4"),
                                                 watermark: nil, settings: settings,
                                                 output: URL(fileURLWithPath: "/tmp/out.3gp"),
                                                 hasAudio: true)
        XCTAssertTrue(arguments.contains("libx264"))
        XCTAssertTrue(arguments.contains("no-deblock=1:ref=1:bframes=0:keyint=30:min-keyint=30:scenecut=0"))
    }

    func testRenderProducesLowBitratePhoneVideo() async throws {
        guard let ffmpeg = executable("ffmpeg"), let ffprobe = executable("ffprobe") else {
            throw XCTSkip("ffmpeg/ffprobe are not installed")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("3gp-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mp4")
        try run(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
                         "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30",
                         "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100",
                         "-t", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                         "-c:a", "aac", "-shortest", source.path])

        let renderer = ThreeGPDamageRenderer()
        let prepared = try await renderer.prepare(source)
        XCTAssertEqual(prepared.width, 320)
        XCTAssertEqual(prepared.height, 240)
        XCTAssertTrue(prepared.hasAudio)
        XCTAssertEqual(prepared.duration, 2, accuracy: 0.3)

        let settings = ThreeGPSettings(resolution: .qcif, frameRate: 15, videoBitrate: 50,
                                       timestamp: "2010-08-14 16:23")
        let updates = ProgressRecorder()
        let first = try await renderer.render(prepared, settings: settings, generation: 1) {
            updates.record($0)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertFalse(updates.snapshot.isEmpty)

        let info = try probe(ffprobe, first.url)
        XCTAssertEqual(info.width, 176)
        XCTAssertEqual(info.height, 144)
        XCTAssertEqual(info.frameRate, 15, accuracy: 0.01)
        XCTAssertEqual(info.sampleRate, 8000)
        XCTAssertEqual(info.channels, 1)
        XCTAssertLessThan(info.bitRate, 200_000)

        let second = try await renderer.render(prepared, settings: settings, generation: 2)
        XCTAssertNotEqual(try Data(contentsOf: first.url), try Data(contentsOf: second.url))

        // The "Forum loop" preset uses H.264 inside the 3GP container; make sure
        // that muxing path is exercised too.
        var h264 = settings
        h264.codec = .h264
        h264.timestamp = ""
        let h264Output = try await renderer.render(prepared, settings: h264, generation: 1)
        let h264Info = try probe(ffprobe, h264Output.url)
        XCTAssertEqual(h264Info.width, 176)
        XCTAssertEqual(h264Info.height, 144)
        XCTAssertEqual(h264Info.frameRate, 15, accuracy: 0.01)
        XCTAssertEqual(h264Info.profile, "Constrained Baseline")
        XCTAssertEqual(try deblockingFlag(ffmpeg, h264Output.url), "1")

        var h263 = settings
        h263.codec = .h263
        h263.resolution = .qvga
        h263.videoEncoding.gopLength = 15
        h263.videoEncoding.rateControl = .fixedQP
        h263.videoEncoding.fixedQP = 26
        h263.videoEncoding.motionSearch = .fast
        let earlyPhone = try await renderer.render(prepared, passes: [settings, h263])
        let earlyInfo = try probe(ffprobe, earlyPhone.url)
        XCTAssertEqual(earlyInfo.videoCodec, "h263")
        XCTAssertEqual(earlyInfo.width, 352)
        XCTAssertEqual(try probe(ffprobe, earlyPhone.playbackURL).videoCodec, "h264")

        let audioCodecs = try await renderer.availableAudioCodecs()
        for (codec, profile) in [(ThreeGPCodec.h264Main, "Main"), (.h264High, "High")] {
            h264.codec = codec
            h264.videoEncoding.rateControl = .cbr
            h264.videoEncoding.quantizers = 12...42
            h264.videoEncoding.deblock = true
            h264.videoEncoding.motionSearch = .detailed
            let mixed = try await renderer.render(prepared, passes: [settings, h263, h264])
            XCTAssertEqual(mixed.generation, 3)
            XCTAssertEqual(try probe(ffprobe, mixed.url).profile, profile)
            XCTAssertEqual(try deblockingFlag(ffmpeg, mixed.url), "0")
        }
        let preview = try await renderer.renderPreview(prepared, range: 0.5..<1.5, passes: [h263, h264])
        XCTAssertEqual(preview.range, 0.5..<1.5)
        let previewInfo = try probe(ffprobe, preview.url)
        XCTAssertEqual(previewInfo.videoCodec, "h264")
        XCTAssertEqual(previewInfo.duration, 1, accuracy: 0.2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: earlyPhone.url.path))

        if audioCodecs.contains(.amrNB) {
            h263.audioCodec = .amrNB
            let amr = try await renderer.render(prepared, settings: h263, generation: 1)
            let amrInfo = try probe(ffprobe, amr.url)
            XCTAssertEqual(amrInfo.audioCodec, "amr_nb")
            XCTAssertEqual(amrInfo.sampleRate, 8000)
            XCTAssertEqual(try probe(ffprobe, amr.playbackURL).audioCodec, "aac")
        }
        if audioCodecs.contains(.heAAC) {
            h264.audioCodec = .heAAC
            let he = try await renderer.render(prepared, settings: h264, generation: 1)
            XCTAssertEqual(try probe(ffprobe, he.url).audioProfile, "HE-AAC")
        }
    }

    // MARK: - Helpers

    private struct Probe {
        let width: Int
        let height: Int
        let frameRate: Double
        let sampleRate: Int
        let channels: Int
        let bitRate: Int
        let videoCodec: String
        let audioCodec: String
        let profile: String?
        let audioProfile: String?
        let duration: Double
    }

    private final class ProgressRecorder: @unchecked Sendable {
        private let lock = NSLock()
        private var values = [Double]()

        func record(_ value: Double) {
            lock.lock()
            values.append(value)
            lock.unlock()
        }

        var snapshot: [Double] {
            lock.lock()
            defer { lock.unlock() }
            return values
        }
    }

    private func executable(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH", default: "/usr/bin:/bin:/usr/sbin:/sbin"]
        return TVExecutableResolver.find(name, path: path)
    }

    private func run(_ executable: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private func deblockingFlag(_ ffmpeg: URL, _ url: URL) throws -> Substring? {
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = ["-hide_banner", "-i", url.path, "-map", "0:v:0", "-c:v", "copy",
                             "-bsf:v", "trace_headers", "-f", "null", "-"]
        let diagnostics = Pipe()
        process.standardError = diagnostics
        try process.run()
        let data = diagnostics.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        let line = String(decoding: data, as: UTF8.self).split(separator: "\n")
            .first { $0.contains("disable_deblocking_filter_idc") }
        return line?.split(whereSeparator: \.isWhitespace).last
    }

    private func probe(_ ffprobe: URL, _ url: URL) throws -> Probe {
        let process = Process()
        process.executableURL = ffprobe
        process.arguments = ["-v", "error", "-show_entries",
                             "stream=codec_type,codec_name,profile,width,height,r_frame_rate,sample_rate,channels:format=bit_rate,duration",
                             "-of", "json", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let text = String(decoding: data, as: UTF8.self)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streams = root["streams"] as? [[String: Any]],
              let video = streams.first(where: { $0["codec_type"] as? String == "video" }),
              let audio = streams.first(where: { $0["codec_type"] as? String == "audio" }),
              let width = video["width"] as? Int, let height = video["height"] as? Int,
              let rateText = video["r_frame_rate"] as? String,
              let sampleRate = audio["sample_rate"] as? String,
              let channels = audio["channels"] as? Int,
              let videoCodec = video["codec_name"] as? String,
              let audioCodec = audio["codec_name"] as? String,
              let format = root["format"] as? [String: Any],
              let durationText = format["duration"] as? String,
              let duration = Double(durationText),
              let bitRateText = format["bit_rate"] as? String else {
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? nil
            throw NSError(domain: "3gp-probe", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "size=\(String(describing: size)) json=\(text)"
            ])
        }
        let rate = rateText.split(separator: "/").compactMap(Double.init)
        let frameRate = rate.count == 2 ? rate[0] / rate[1] : (rate.first ?? 0)
        return Probe(width: width, height: height, frameRate: frameRate,
                     sampleRate: Int(sampleRate) ?? 0, channels: channels,
                     bitRate: Int(bitRateText) ?? 0, videoCodec: videoCodec, audioCodec: audioCodec,
                     profile: video["profile"] as? String, audioProfile: audio["profile"] as? String,
                     duration: duration)
    }
}
