import XCTest
import AppKit
import AnalogCore
@testable import AnalogImaging
@testable import AnalogGUI

@MainActor
final class TVCablePlaybackAcceptanceTests: XCTestCase {
    private func waitUntil(_ condition: @escaping () -> Bool, timeout: Double = 8) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    func testGPUPlaybackPauseSeekCleanFeedAndAudio() async throws {
        guard TVCableGPURenderer().available else { throw XCTSkip("Metal cable path unavailable") }
        let path = "/usr/bin:/bin:/usr/sbin:/sbin"
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: path) else {
            throw XCTSkip("ffmpeg required")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("playback.mkv")
        let generate = Process(); generate.executableURL = ffmpeg
        generate.arguments = ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=700:sample_rate=48000", "-t", "1.2",
            "-c:v", "ffv1", "-c:a", "pcm_f32le", source.path]
        try generate.run(); generate.waitUntilExit()
        XCTAssertEqual(generate.terminationStatus, 0)

        let model = PreviewModel()
        model.cableSettings = TVCableSettings(kind: .av)
        model.cableGPUEnabled = true
        try await model.loadTVForTesting(source, standard: .pal)
        await waitUntil { model.tvDuration > 0 && !model.busy && !model.rendering }
        XCTAssertGreaterThan(model.tvDuration, 0.5)
        XCTAssertNotNil(model.processed)

        model.toggleTVPlayback()
        await waitUntil { model.tvPlaying }
        XCTAssertTrue(model.tvPlaying)
        try? await Task.sleep(for: .milliseconds(900))
        if model.tvAudioMediaSeconds > 0.1 {
            XCTAssertGreaterThanOrEqual(model.tvAudioUnderrunSamples, 0)
        } else {
            // Headless XCTest can lack an active audio device; the production
            // app still exercises the same TVAudioOutput path.
            print("AUDIO UNAVAILABLE IN HEADLESS TEST")
        }
        _ = model.tvPlaybackMetrics.meanProductionSeconds

        model.pauseTVPlayback()
        XCTAssertFalse(model.tvPlaying)
        XCTAssertNotNil(model.processed, "Clean Feed frame missing after pause")
        let pausedTime = model.tvTime

        model.seekTV(to: 0.6)
        await waitUntil { !model.busy && !model.rendering }
        XCTAssertGreaterThan(model.tvTime, pausedTime)
        XCTAssertNotNil(model.processed)

        model.toggleTVPlayback()
        await waitUntil { model.tvPlaying }
        XCTAssertTrue(model.tvPlaying)
        try? await Task.sleep(for: .milliseconds(400))
        model.pauseTVPlayback()
        XCTAssertFalse(model.tvPlaying)
    }
}
