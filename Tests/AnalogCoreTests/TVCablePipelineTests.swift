import XCTest
import AnalogCore
@testable import AnalogImaging

@MainActor
final class TVCablePipelineTests: XCTestCase {
    func testWeakGPUExportPixelsMatchSequentialPreview() async throws {
        guard TVCableGPURenderer().available else { throw XCTSkip("Metal cable path unavailable") }
        let path = "/usr/bin:/bin:/usr/sbin:/sbin"
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path),
              TVExecutableResolver.find("ffprobe", path: path) != nil else {
            throw XCTSkip("ffmpeg and ffprobe required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("weak.mkv")
        let generate = Process(); generate.executableURL = ffmpeg
        generate.arguments = ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-t", "0.12", "-c:v", "ffv1", source.path]
        try generate.run(); generate.waitUntilExit()
        XCTAssertEqual(generate.terminationStatus, 0)
        let renderer = TVRenderer(executableSearchPath: path)
        let duration = try await renderer.loadVideo(source, standard: .pal)
        var channel = TerrestrialSettings(system: .palDK)
        channel.performance = .mobile
        var cable = TVCableSettings(kind: .av)
        cable.cableHealth = 0.15
        cable.lines[0].tightness = 0.2
        var expected = Data()
        let frames = Int((duration * TVStandard.pal.frameRate + 1e-7).rounded(.down))
        XCTAssertGreaterThan(frames, 1)
        for index in 0..<frames {
            let preview = try await renderer.render(time: Double(index) / TVStandard.pal.frameRate,
                channel: channel, settleAfterSeek: false, cable: cable, useGPUCable: true)
            let bytes = try XCTUnwrap(preview.image.dataProvider?.data)
            expected.append(bytes as Data)
        }
        let destination = directory.appendingPathComponent("weak.mov")
        _ = try await renderer.exportVideo(to: destination, channel: channel,
            cable: cable, useGPUCable: true) { _ in }
        let decoded = directory.appendingPathComponent("export.rgb")
        let decode = Process(); decode.executableURL = ffmpeg
        decode.arguments = ["-v", "error", "-i", destination.path,
            "-f", "rawvideo", "-pix_fmt", "rgb24", decoded.path]
        try decode.run(); decode.waitUntilExit()
        XCTAssertEqual(decode.terminationStatus, 0)
        let actual = try Data(contentsOf: decoded)
        XCTAssertEqual(actual.count, expected.count)
        XCTAssertTrue(actual == expected, "Export must use the same cable and sync result once per media frame")
        await renderer.unloadVideo()
    }

    func testGPUCablePreviewSeekAndExport() async throws {
        guard TVCableGPURenderer().available else { throw XCTSkip("Metal cable path unavailable") }
        let path = "/usr/bin:/bin:/usr/sbin:/sbin"
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path),
              TVExecutableResolver.find("ffprobe", path: path) != nil else {
            throw XCTSkip("ffmpeg and ffprobe required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mkv")
        let generate = Process(); generate.executableURL = ffmpeg
        generate.arguments = ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=700:sample_rate=48000", "-t", "0.28",
            "-c:v", "ffv1", "-c:a", "pcm_f32le", source.path]
        try generate.run(); generate.waitUntilExit()
        XCTAssertEqual(generate.terminationStatus, 0)

        let renderer = TVRenderer(executableSearchPath: path)
        let duration = try await renderer.loadVideo(source, standard: .pal)
        XCTAssertGreaterThan(duration, 0)
        var channel = TerrestrialSettings(system: TerrestrialSystem(video: .pal))
        channel.performance = .mobile

        for kind in [TVCableSettings.Kind.av, .sVideo, .component] {
            let cable = TVCableSettings(kind: kind)
            let first = try await renderer.render(time: 0.02, channel: channel,
                cable: cable, useGPUCable: true)
            let second = try await renderer.render(time: 0.14, channel: channel,
                cable: cable, useGPUCable: true)
            XCTAssertEqual(first.image.width, 720)
            XCTAssertEqual(first.image.height, 576)
            XCTAssertNotEqual(first.frameIndex, second.frameIndex, "seek did not advance")
        }

        let destination = directory.appendingPathComponent("cable-gpu.mov")
        let result = try await renderer.exportVideo(to: destination, channel: channel,
            cable: TVCableSettings(kind: .av), useGPUCable: true) { _ in }
        XCTAssertEqual(result.fraction, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertGreaterThan(try Data(contentsOf: destination).count, 1000)
        await renderer.unloadVideo()
    }
}
