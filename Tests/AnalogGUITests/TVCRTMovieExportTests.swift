import XCTest
import AppKit
import VideoToolbox
import AnalogCore
@testable import AnalogImaging
@testable import AnalogGUI

@MainActor
final class TVCRTMovieExportTests: XCTestCase {
    func testManualScanlinesAndTriadsFitSquarePixelOutput() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(242, forKey: "tvCRTLines")
        for standard in TVStandard.allCases {
            for hdr in [false, true] {
                let settings = TVCRTMovieSettings(standard: standard, hdr: hdr, defaults: defaults)
                let pitch = hdr ? 6 : 3
                XCTAssertEqual(settings.width * 3, settings.height * 4)
                XCTAssertGreaterThanOrEqual(settings.height, 242 * pitch)
                let raster = try XCTUnwrap(TVCRTPixelPerfect.make(
                    drawableSize: CGSize(width: settings.width, height: settings.height),
                    requestedRows: 242, maximumRows: standard.height, aspect: 4.0/3.0,
                    maskType: settings.maskType, enabled: true))
                XCTAssertEqual(raster.rows, 242)
                XCTAssertGreaterThanOrEqual(raster.stripeScale, hdr ? 2 : 1)
            }
        }
        defaults.set(false, forKey: "tvCRTAutomaticLines")
        defaults.set(480, forKey: "tvCRTScanlines")
        defaults.set(360, forKey: "tvCRTLines")
        XCTAssertEqual(TVCRTMovieSettings(standard: .pal, hdr: true, defaults: defaults).height, 2160)
        defaults.set(false, forKey: "tvCRTPixelPerfectStripes")
        let settings = TVCRTMovieSettings(standard: .pal, hdr: false, defaults: defaults)
        XCTAssertEqual(settings.height, 480 * 3)
    }

    func testHDRExportEncodesExtendedLightAndPreservesAudio() async throws {
        try await verifyHDRExport(forceCPUFallback: false)
    }

    func testCRTMovieFillsEdgesForPointToPointAndCurvedMasks() async throws {
        guard TVCRTDisplay.isAvailable else { throw XCTSkip("Metal unavailable") }
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(121, forKey: "tvCRTLines")
        defaults.set(1, forKey: "tvCRTCurvature")
        let context = try XCTUnwrap(CGContext(data: nil, width: 720, height: 576, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor.white)
        context.fill(CGRect(x: 0, y: 0, width: 720, height: 576))
        let image = try XCTUnwrap(context.makeImage())
        for standard in TVStandard.allCases {
            for mask in [TVCRTMaskType.apertureGrille, .shadowMask] {
                defaults.set(mask.rawValue, forKey: "tvCRTMaskType")
                let settings = TVCRTMovieSettings(standard: standard, hdr: false, defaults: defaults)
                let display = try settings.makeDisplayExport()
                let frame = try await display.renderFrame(image, 0)
                let viewport = [0, display.width - 10]
                for x in viewport {
                    for y in [0, display.height - 10] {
                        let peak = (y..<(y + 10)).flatMap { row in
                            (x..<(x + 10)).map { pixel in
                                let start = (row * display.width + pixel) * 4
                                return Int(frame[start..<(start + 3)].max() ?? 0)
                            }
                        }.max() ?? 0
                        XCTAssertGreaterThan(peak, 40, "\(standard) \(mask) at \(x),\(y)")
                    }
                }
            }
        }
    }

    func testHDRExportRestartsOnCPUWhenHardwareEncodingFails() async throws {
        try await verifyHDRExport(forceCPUFallback: true)
    }

    func testGPUCableFrameReachesHDRWriterWithoutImageFallback() async throws {
        guard TVCRTDisplay.isAvailable else { throw XCTSkip("Metal unavailable") }
        guard TVCableGPURenderer().available else { throw XCTSkip("Metal cable unavailable") }
        try requireHDRHardware()
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path),
              let ffprobe = TVExecutableResolver.find("ffprobe", path: path)
        else { throw XCTSkip("FFmpeg and ffprobe required") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("source.mkv")
        _ = try run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-frames:v", "4", "-c:v", "ffv1", input.path])
        let renderer = TVRenderer(executableSearchPath: path)
        _ = try await renderer.loadVideo(input, standard: .pal)
        var channel = TerrestrialSettings(system: .palDK)
        channel.performance = .mobile
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(120, forKey: "tvCRTLines")
        let crt = try TVCRTMovieSettings(standard: .pal, hdr: true, defaults: defaults).makeDisplayExport()
        let display = TVVideoDisplayExport(width: crt.width, height: crt.height, format: crt.format,
            renderHDRFrame: { _, _, _ in throw TVVideoError.invalidFrame },
            renderHDRTexture: try XCTUnwrap(crt.renderHDRTexture)) { _, _ in throw TVVideoError.invalidFrame }
        let output = directory.appendingPathComponent("gpu.mov")
        _ = try await renderer.exportVideo(to: output, channel: channel, cable: TVCableSettings(kind: .component),
            useGPUCable: true, display: display) { _ in }
        await renderer.unloadVideo()
        let info = try run(ffprobe, ["-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=nb_frames", "-of", "default=nw=1:nk=1", output.path])
        XCTAssertEqual(String(decoding: info, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "4")
    }

    private func requireHDRHardware() throws {
        var encoderList: CFArray?
        let status = VTCopyVideoEncoderList(nil, &encoderList)
        guard status == noErr, let entries = encoderList as? [[String: Any]],
              entries.contains(where: {
                  ($0[kVTVideoEncoderList_CodecType as String] as? UInt32) == kCMVideoCodecType_HEVC
                      && ($0[kVTVideoEncoderList_IsHardwareAccelerated as String] as? Bool) == true
              })
        else { throw XCTSkip("Media engine unavailable") }
    }

    private func verifyHDRExport(forceCPUFallback: Bool) async throws {
        guard TVCRTDisplay.isAvailable else { throw XCTSkip("Metal unavailable") }
        try requireHDRHardware()
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path),
              let ffprobe = TVExecutableResolver.find("ffprobe", path: path)
        else { throw XCTSkip("FFmpeg and ffprobe required") }
        if forceCPUFallback {
            let encoders = String(decoding: try run(ffmpeg, ["-hide_banner", "-encoders"]), as: UTF8.self)
            guard encoders.contains("libx265") else { throw XCTSkip("FFmpeg with libx265 required") }
        }

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("source.mkv")
        _ = try run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "color=white:size=160x120:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=700:sample_rate=48000", "-t", "0.40",
            "-c:v", "ffv1", "-c:a", "pcm_f32le", input.path])
        let renderer = TVRenderer(executableSearchPath: path)
        let duration = try await renderer.loadVideo(input, standard: .pal)
        var channel = TerrestrialSettings(system: .palDK)
        channel.performance = .mobile
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(120, forKey: "tvCRTLines")
        let settings = TVCRTMovieSettings(standard: .pal, hdr: true, defaults: defaults)
        let crt = try settings.makeDisplayExport()
        let shared = try XCTUnwrap(crt.renderHDRFrame)
        let chart = try makeColorChart()
        let display = TVVideoDisplayExport(width: crt.width, height: crt.height, format: crt.format,
            renderHDRFrame: { _, time, buffer in
                if forceCPUFallback && time > 0 { throw TVVideoError.invalidFrame }
                try await shared(chart, time, buffer)
            }) { _, time in
                guard forceCPUFallback else { throw TVVideoError.invalidFrame }
                return try await crt.renderFrame(chart, time)
            }
        let hdr = directory.appendingPathComponent("hdr.mov")
        _ = try await renderer.exportVideo(to: hdr, channel: channel, display: display) { _ in }
        await renderer.unloadVideo()

        let probe = try run(ffprobe, ["-v", "error", "-show_streams", "-of", "json", hdr.path])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: probe) as? [String: Any])
        let streams = try XCTUnwrap(json["streams"] as? [[String: Any]])
        let video = try XCTUnwrap(streams.first { $0["codec_type"] as? String == "video" })
        if forceCPUFallback {
            let tags = try XCTUnwrap(video["tags"] as? [String: String])
            XCTAssertTrue(tags["encoder"]?.contains("libx265") == true)
        }
        XCTAssertEqual(video["codec_tag_string"] as? String, "hvc1")
        XCTAssertEqual(video["profile"] as? String, "Main 10")
        XCTAssertEqual(video["pix_fmt"] as? String, "yuv420p10le")
        XCTAssertEqual(video["color_primaries"] as? String, "bt2020")
        XCTAssertEqual(video["color_transfer"] as? String, "smpte2084")
        XCTAssertEqual(video["color_space"] as? String, "bt2020nc")
        XCTAssertEqual(video["color_range"] as? String, "tv")
        XCTAssertEqual(video["width"] as? Int, settings.width)
        XCTAssertEqual(video["height"] as? Int, settings.height)
        // QuickTime may omit an identity pixel aspect ratio.
        XCTAssertEqual(video["sample_aspect_ratio"] as? String ?? "1:1", "1:1")
        XCTAssertEqual(settings.width * 3, settings.height * 4)
        XCTAssertEqual(Int(video["nb_frames"] as? String ?? ""), Int((duration * 25 + 1e-7).rounded(.down)))
        let audio = try XCTUnwrap(streams.first { $0["codec_type"] as? String == "audio" })
        XCTAssertEqual(audio["codec_name"] as? String, "pcm_f32le")
        XCTAssertEqual(audio["sample_rate"] as? String, "48000")
        XCTAssertEqual(Double(audio["duration"] as? String ?? "") ?? 0, duration, accuracy: 0.04)

        let decoded = try run(ffmpeg, ["-v", "error", "-i", hdr.path, "-map", "0:v:0",
            "-frames:v", "1", "-pix_fmt", "yuv420p10le", "-f", "rawvideo", "pipe:1"])
        let (maximum, cb, cr) = try decoded.withUnsafeBytes {
            let pixels = $0.bindMemory(to: UInt16.self)
            let pixelsPerFrame = settings.width * settings.height
            let chromaWidth = settings.width / 2
            let chromaCount = pixelsPerFrame / 4
            guard pixels.count == pixelsPerFrame + 2 * chromaCount else { throw TVVideoError.invalidFrame }
            func patch(_ plane: Int, _ index: Int) -> Double {
                let center = (2 * index + 1) * chromaWidth / 8
                let row = settings.height / 4
                let start = pixelsPerFrame + plane * chromaCount + row * chromaWidth + center - 12
                let strip = pixels[start..<start + 24]
                return Double(strip.reduce(0) { $0 + Int($1) }) / Double(strip.count)
            }
            return (pixels.prefix(pixelsPerFrame).max() ?? 0,
                (0..<4).map { patch(0, $0) }, (0..<4).map { patch(1, $0) })
        }
        // In legal-range 10-bit PQ, code value 509 is approximately 100 cd/m².
        XCTAssertGreaterThan(maximum, 509)
        XCTAssertEqual(cb[0], 512, accuracy: 4)
        XCTAssertEqual(cr[0], 512, accuracy: 4)
        XCTAssertGreaterThan(cr[1], 540) // Red
        XCTAssertLessThan(cb[2], 485) // Green
        XCTAssertLessThan(cr[2], 485)
        XCTAssertGreaterThan(cb[3], 540) // Blue
    }

    private func makeColorChart() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 720, height: 576, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors: [CGColor] = [.white, CGColor(red: 1, green: 0, blue: 0, alpha: 1),
            CGColor(red: 0, green: 1, blue: 0, alpha: 1), CGColor(red: 0, green: 0, blue: 1, alpha: 1)]
        for (index, color) in colors.enumerated() {
            context.setFillColor(color)
            context.fill(CGRect(x: index * 180, y: 0, width: 180, height: 576))
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testCRTSDRExportWithNoSourceAudio() async throws {
        guard TVCRTDisplay.isAvailable else { throw XCTSkip("Metal unavailable") }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path),
              let ffprobe = TVExecutableResolver.find("ffprobe", path: path)
        else { throw XCTSkip("FFmpeg and ffprobe required") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("source.mkv")
        _ = try run(ffmpeg, ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-frames:v", "2", "-c:v", "ffv1", input.path])

        let renderer = TVRenderer(executableSearchPath: path)
        _ = try await renderer.loadVideo(input, standard: .pal)
        var channel = TerrestrialSettings(system: .palDK)
        channel.performance = .mobile
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = TVCRTMovieSettings(standard: .pal, hdr: false, defaults: defaults)
        let display = try settings.makeDisplayExport()
        let output = directory.appendingPathComponent("sdr.mov")
        _ = try await renderer.exportVideo(to: output, channel: channel, display: display) { _ in }
        await renderer.unloadVideo()

        let probe = try run(ffprobe, ["-v", "error", "-show_streams", "-of", "json", output.path])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: probe) as? [String: Any])
        let streams = try XCTUnwrap(json["streams"] as? [[String: Any]])
        XCTAssertEqual(streams.count, 1)
        let video = try XCTUnwrap(streams.first)
        XCTAssertEqual(video["codec_name"] as? String, "png")
        XCTAssertEqual(video["pix_fmt"] as? String, "rgb24")
        XCTAssertEqual(video["width"] as? Int, settings.width)
        XCTAssertEqual(video["height"] as? Int, settings.height)
        XCTAssertEqual(video["sample_aspect_ratio"] as? String, "1:1")
        XCTAssertEqual(video["nb_frames"] as? String, "2")
    }

    private func run(_ executable: URL, _ arguments: [String]) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = pipe
        try process.run()
        let result = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return result
    }
}
