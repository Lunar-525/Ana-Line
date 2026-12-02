import XCTest
import AnalogCore
@testable import AnalogImaging

/// The renderer's two submit points must be interchangeable: the same clip, the
/// same settings, the same frames, whichever rhythm the caller uses. The submit
/// point decides which side of the receive call the next frame's read happens on,
/// which is also where a prefetch at the end of a clip used to reset the receiver,
/// the cable sync history and the pipeline.
final class TVScheduleTests: XCTestCase {
    private let searchPath = "/usr/bin:/bin:/usr/sbin:/sbin"

    private func fixture(in directory: URL, seconds: Double) throws -> URL {
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: searchPath) else {
            throw XCTSkip("ffmpeg required")
        }
        let source = directory.appendingPathComponent("source.mkv")
        let generate = Process()
        generate.executableURL = ffmpeg
        generate.arguments = ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=700:sample_rate=48000", "-t", String(seconds),
            "-c:v", "ffv1", "-c:a", "pcm_f32le", source.path]
        try generate.run(); generate.waitUntilExit()
        guard generate.terminationStatus == 0 else { throw XCTSkip("ffmpeg could not make a fixture") }
        return source
    }

    private func settings(_ standard: TVStandard) -> TerrestrialSettings {
        var s = TerrestrialSettings(system: TerrestrialSystem(video: standard))
        s.performance = .mobile
        s.echoGain = 0.15; s.tuningOffsetKHz = 20
        s.transmitter.enabled = true; s.transmitter.powerDB = 3
        return s
    }

    /// One run's per-frame fingerprints: pixels, companion, lock state and the
    /// pipeline's own overlap count.
    private struct Frame: Equatable {
        let index: Int64
        let rgb: String
        let audio: String
        let lock: String
        let lines: Int
    }

    private func run(_ schedule: TVRenderer.Schedule, source: URL, standard: TVStandard,
                     frames: Int, cable: TVCableSettings) async throws -> [Frame] {
        let channel = settings(standard)
        let renderer = TVRenderer(executableSearchPath: searchPath)
        _ = try await renderer.loadVideo(source, standard: standard)
        defer { Task { await renderer.unloadVideo() } }
        var out = [Frame]()
        for index in 0..<frames {
            let preview = try await renderer.render(time: Double(index)*standard.frameDuration,
                channel: channel, settleAfterSeek: false, cable: cable, useGPUCable: true,
                schedule: schedule)
            var rgbSum: Float = 0
            for pixel in preview.reception.frame.rgb { rgbSum += pixel.x+pixel.y*2+pixel.z*3 }
            let audioSum = preview.reception.audio.reduce(0,+)
            out.append(Frame(index: preview.frameIndex, rgb: "\(preview.reception.frame.rgb.count):\(rgbSum)",
                             audio: "\(preview.reception.audio.count):\(audioSum)",
                             lock: "\(preview.reception.lock)", lines: preview.reception.recoveredLines))
            // The last call is the one that used to prefetch past the end of the clip.
            XCTAssertEqual(preview.frameIndex, Int64(index), "\(schedule) frame \(index)")
        }
        return out
    }

    func testBothSubmitPointsProduceTheSameRun() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-schedule-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        guard TVCableGPURenderer().available else { throw XCTSkip("Metal cable path unavailable") }
        let source = try fixture(in: directory, seconds: 0.2) // exactly five frames
        // The cable carries the only cross-frame state outside the receiver: its
        // sync PLL. A prefetch that resets it between frames shows up here and
        // nowhere else in a clip this short.
        var cable = TVCableSettings(kind: .av)
        cable.cableHealth = 0.15
        cable.lines[0].tightness = 0.2
        for standard in TVStandard.allCases {
            let paced = try await run(.paced, source: source, standard: standard, frames: 5, cable: cable)
            let throughput = try await run(.throughput, source: source, standard: standard, frames: 5, cable: cable)
            XCTAssertEqual(paced, throughput, "\(standard): the submit point must not change the run")
            XCTAssertEqual(paced.last?.index, 4)
        }
    }

}
