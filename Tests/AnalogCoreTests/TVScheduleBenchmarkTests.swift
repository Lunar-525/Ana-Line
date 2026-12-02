import XCTest
import AnalogCore
@testable import AnalogImaging

/// The scheduling comparison behind the renderer's two submit points.
///
/// This is a benchmark, not a gate: it only runs when `ANALINE_TV_BENCH` is set,
/// because every frame costs a real chain pass and the numbers only mean anything
/// on an otherwise idle machine. Run it with
///
///     ANALINE_TV_BENCH=1 swift test --disable-sandbox --filter TVScheduleBenchmarkTests
///
/// It answers two questions at once: how much each submit point costs under the
/// two caller rhythms, and whether the two produce the same frames.
final class TVScheduleBenchmarkTests: XCTestCase {
    private let searchPath = "/usr/bin:/bin:/usr/sbin:/sbin"
    private let measuredFrames = 45
    private let warmupFrames = 4

    private func fixture(in directory: URL) throws -> URL {
        guard let ffmpeg = TVExecutableResolver.find("ffmpeg", path: searchPath) else {
            throw XCTSkip("ffmpeg required")
        }
        let source = directory.appendingPathComponent("source.mkv")
        let generate = Process()
        generate.executableURL = ffmpeg
        generate.arguments = ["-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x120:rate=25",
            "-f", "lavfi", "-i", "sine=frequency=700:sample_rate=48000", "-t", "2.0",
            "-c:v", "ffv1", "-c:a", "pcm_f32le", source.path]
        try generate.run(); generate.waitUntilExit()
        guard generate.terminationStatus == 0 else { throw XCTSkip("ffmpeg could not make a fixture") }
        return source
    }

    /// The scenario the numbers are quoted for: damaged PAL/NTSC with a companion,
    /// propagation and weather on, cable off.
    private func settings(_ standard: TVStandard, agc: Bool = false) -> TerrestrialSettings {
        var s = TerrestrialSettings(system: TerrestrialSystem(video: standard))
        s.performance = .full
        // The shared front-end AGC is the one value that crosses frames, so a
        // prefetched frame has to wait for it. Measuring the scenario both ways
        // says what that wait costs now that only the tuning pays it.
        s.frontEnd.agcEnabled = agc
        s.automaticGain = agc
        s.echoGain = 0.15; s.echoDelayMicroseconds = 4.3; s.echoPhaseDegrees = 30
        s.tuningOffsetKHz = 20
        s.transmitter.enabled = true; s.transmitter.powerDB = 3
        s.transmitter.sharedCoupling = 0.15
        s.transmitter.encoder.enabled = true; s.transmitter.encoder.differentialGain = 0.05
        s.transmitter.vsb.enabled = true
        s.receiverDamage.agcEnabled = true; s.receiverDamage.syncEnabled = true
        s.propagation.enabled = true; s.propagation.weather.enabled = true
        s.propagation.weather.rainMMHour = 10
        return s
    }

    private struct Result {
        let mean: Double
        let p95: Double
        var overlaps = 0
    }

    /// One run: `paced` waits out the frame duration after each call, which is what
    /// a 1x player does; `burst` calls back to back, which is what an export or a
    /// refilling buffer does.
    private func measure(_ renderer: TVRenderer, channel: TerrestrialSettings, standard: TVStandard,
                         schedule: TVRenderer.Schedule, paced: Bool) async throws -> Result {
        let frameDuration = standard.frameDuration
        var costs = [Double]()
        var last = 0
        for index in 0..<(warmupFrames+measuredFrames) {
            let started = ContinuousClock.now
            let preview = try await renderer.render(time: Double(index)*standard.frameDuration,
                channel: channel, settleAfterSeek: false, schedule: schedule)
            let elapsed = Self.seconds(started.duration(to: .now))
            if index >= warmupFrames { costs.append(elapsed) }
            last = preview.overlappedTransmits
            if paced, elapsed < frameDuration {
                try await Task.sleep(for: .seconds(frameDuration-elapsed))
            }
        }
        let sorted = costs.sorted()
        return Result(mean: costs.reduce(0,+) / Double(costs.count),
                      p95: sorted[min(sorted.count-1, Int(Double(sorted.count)*0.95))],
                      overlaps: last)
    }

    /// Frame fingerprints, so the comparison is not just about time.
    private func fingerprint(_ renderer: TVRenderer, channel: TerrestrialSettings, standard: TVStandard,
                             schedule: TVRenderer.Schedule) async throws -> [String] {
        var prints = [String]()
        for index in 0..<8 {
            let preview = try await renderer.render(time: Double(index)*standard.frameDuration,
                channel: channel, settleAfterSeek: false, schedule: schedule)
            let rgb = preview.reception.frame.rgb
            var rgbSum: Float = 0
            for pixel in rgb { rgbSum += pixel.x + pixel.y + pixel.z }
            let audioSum = preview.reception.audio.reduce(0,+)
            prints.append("\(rgb.count):\(rgbSum):\(preview.reception.audio.count):\(audioSum):\(preview.reception.lock)")
        }
        return prints
    }

    private static func seconds(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds)+Double(c.attoseconds)/1e18
    }

    /// Where a frame's wall time actually goes, so a slow run can be attributed
    /// instead of guessed at.
    func testStageBreakdown() async throws {
        guard ProcessInfo.processInfo.environment["ANALINE_TV_BENCH"] != nil else {
            throw XCTSkip("set ANALINE_TV_BENCH=1 to measure scheduling")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-breakdown-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try fixture(in: directory)
        for standard in TVStandard.allCases {
            let channel = settings(standard)
            let renderer = TVRenderer(executableSearchPath: searchPath)
            _ = try await renderer.loadVideo(source, standard: standard)
            for index in 0..<6 {
                let started = ContinuousClock.now
                let preview = try await renderer.render(time: Double(index)*standard.frameDuration,
                    channel: channel, settleAfterSeek: false, schedule: .throughput)
                let wall = Self.seconds(started.duration(to: .now))
                let t = preview.reception.timings
                print(String(format: "STAGE %@ f%d wall %.1f src %.1f enc %.1f dec %.1f out %.1f | tune %.1f carrier %.1f sync %.1f decode %.1f sound %.1f extract %.1f",
                    "\(standard)", index, wall*1000, preview.sourceSeconds*1000, preview.encodeSeconds*1000,
                    preview.decodeSeconds*1000, preview.outputSeconds*1000,
                    t.tuner*1000, t.carrier*1000, t.synchronization*1000, t.videoDecode*1000,
                    preview.reception.soundSeconds*1000, preview.reception.timings.soundExtraction*1000))
            }
            await renderer.unloadVideo()
        }
    }

    func testScheduleCostUnderBothRhythms() async throws {
        guard ProcessInfo.processInfo.environment["ANALINE_TV_BENCH"] != nil else {
            throw XCTSkip("set ANALINE_TV_BENCH=1 to measure scheduling")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("analine-schedule-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try fixture(in: directory)

        for standard in TVStandard.allCases {
            let channel = settings(standard)
            // The two schedules must run the same simulation, not just similar ones.
            var prints = [TVRenderer.Schedule: [String]]()
            for schedule in [TVRenderer.Schedule.paced, .throughput] {
                let renderer = TVRenderer(executableSearchPath: searchPath)
                _ = try await renderer.loadVideo(source, standard: standard)
                prints[schedule] = try await fingerprint(renderer, channel: channel, standard: standard, schedule: schedule)
                await renderer.unloadVideo()
            }
            XCTAssertEqual(prints[.paced], prints[.throughput],
                           "\(standard): the submit point must not change the signal")
            for agc in [false, true] {
            let channel = settings(standard, agc: agc)
            for paced in [false, true] {
                var line = "\(standard) \(paced ? "paced-25fps" : "burst") agc-\(agc ? "on" : "off")"
                for schedule in [TVRenderer.Schedule.paced, .throughput] {
                    let renderer = TVRenderer(executableSearchPath: searchPath)
                    _ = try await renderer.loadVideo(source, standard: standard)
                    let result = try await measure(renderer, channel: channel, standard: standard, schedule: schedule, paced: paced)
                    await renderer.unloadVideo()
                    line += String(format: " | %@ mean %.2f ms p95 %.2f ms overlap %d",
                                   schedule == .paced ? "paced" : "through",
                                   result.mean*1000, result.p95*1000, result.overlaps)
                }
                print("BENCH "+line)
            }
            }
        }
    }
}
