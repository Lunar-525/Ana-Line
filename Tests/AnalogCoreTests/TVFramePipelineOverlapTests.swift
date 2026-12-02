import XCTest
@testable import AnalogCore

/// Scheduling guarantees of the three-stage pipeline. The sequential engine is
/// the reference: a prefetched frame may be built, transmitted and front-ended
/// while the previous frame is still being detected, and that must not move a
/// single sample — including through the shared front-end gain, which the AGC
/// loop feeds from one frame into the next.
///
/// Every test drives the documented prefetch pattern
/// (`if allowsLookahead { submit(N+1) }` before `receive(N)`) and nothing else:
/// no sleeps, no thread priorities, no handshakes. Overlap is a property of the
/// schedule the caller asks for, not of how loaded the machine happens to be.
final class TVFramePipelineOverlapTests: XCTestCase {
    /// One run's inputs, built once and shared by the reference and the pipeline.
    private struct Fixture {
        let settings: TerrestrialSettings
        let frames: [CompositeVideo]
        let audio: [[Float]]
    }
    /// Result of a background teardown, read only after its semaphore, so the
    /// assertion stays on the test thread where XCTest expects it.
    private final class Failure: @unchecked Sendable {
        var error: Error?
    }

    private func cvbs(_ system: TerrestrialSystem, frame: Int64) throws -> CompositeVideo {
        try TVEngine.encode(TVFrame.colorBars(system.video), frameIndex: frame)
    }
    private func tone(_ system: TerrestrialSystem, frame: Int64) -> [Float] {
        let start = TVSoundClock.offset(frame: frame,standard: system.video)
        return (0..<TVSoundClock.count(frame: frame,standard: system.video)).map {
            Float(0.3*sin(2 * .pi * 700 * Double(start+Int64($0))/48_000))
        }
    }
    private func damaged(_ system: TerrestrialSystem) -> TerrestrialSettings {
        var s = TerrestrialSettings(system: system)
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
    private func fixture(_ system: TerrestrialSystem, count: Int,
                         _ mutate: (inout TerrestrialSettings) -> Void = { _ in }) throws -> Fixture {
        var settings = damaged(system)
        mutate(&settings)
        var frames = [CompositeVideo](), audio = [[Float]]()
        for n in 0..<count { frames.append(try cvbs(system,frame: Int64(n))); audio.append(tone(system,frame: Int64(n))) }
        return Fixture(settings: settings,frames: frames,audio: audio)
    }

    /// The sequential reference: one frame at a time, same inputs, same settings.
    private func sequential(_ system: TerrestrialSystem, _ fixture: Fixture) throws -> [TerrestrialReception] {
        var engine = TVUnifiedChannelEngine(system: system)
        var expected = [TerrestrialReception]()
        for n in 0..<fixture.frames.count {
            expected.append(try engine.process(fixture.frames[n],settings: fixture.settings,
                                               audio: fixture.audio[n]))
        }
        return expected
    }

    /// The caller's documented prefetch pattern. The submit is what produces the
    /// overlap; nothing here waits for a thread to start.
    private func prefetched(_ system: TerrestrialSystem, _ fixture: Fixture,
                            frontEndOnCaller: Bool = false) throws
        -> (pipeline: TVFramePipeline, received: [TerrestrialReception]) {
        let pipeline = TVFramePipeline(system: system)
        pipeline.frontEndOnCaller = frontEndOnCaller
        try pipeline.submit(fixture.frames[0],settings: fixture.settings,audio: fixture.audio[0])
        var received = [TerrestrialReception]()
        for n in 0..<fixture.frames.count {
            if pipeline.allowsLookahead,n+1 < fixture.frames.count {
                try pipeline.submit(fixture.frames[n+1],settings: fixture.settings,audio: fixture.audio[n+1])
            }
            received.append(try pipeline.receive())
        }
        return (pipeline,received)
    }

    private func assertSameSignal(_ a: TerrestrialReception, _ b: TerrestrialReception,
                                  _ label: String) {
        XCTAssertEqual(a.frame.rgb.count,b.frame.rgb.count,label)
        var worst: Float = 0
        for (x,y) in zip(a.frame.rgb,b.frame.rgb) { for c in 0..<3 { worst = max(worst,abs(x[c]-y[c])) } }
        XCTAssertEqual(worst,0,"\(label): vision must be bit-identical")
        XCTAssertEqual(a.audio.count,b.audio.count,"\(label): audio length")
        for (x,y) in zip(a.audio,b.audio) { XCTAssertEqual(x,y,"\(label): audio must be bit-identical") }
        XCTAssertEqual(a.lock,b.lock,label)
        XCTAssertEqual(a.recoveredLines,b.recoveredLines,label)
        XCTAssertEqual(a.colorLockedLines,b.colorLockedLines,label)
        XCTAssertEqual(a.agcDB,b.agcDB,label)
        XCTAssertEqual(a.carrierErrorHz,b.carrierErrorHz,label)
        XCTAssertEqual(a.soundCarrierDB,b.soundCarrierDB,label)
        XCTAssertEqual(a.transmitter.forwardPower,b.transmitter.forwardPower,label)
        XCTAssertEqual(a.transmitter.saturated,b.transmitter.saturated,label)
        XCTAssertEqual(a.transmitter.overmodulated,b.transmitter.overmodulated,label)
        XCTAssertEqual(a.carrierTracked,b.carrierTracked,label)
        XCTAssertEqual(a.carrierEstimationDecimation,b.carrierEstimationDecimation,label)
        XCTAssertEqual(a.carrierPLLStrideUsed,b.carrierPLLStrideUsed,label)
    }

    private func assertSameRun(_ actual: [TerrestrialReception], _ expected: [TerrestrialReception],
                               _ label: String) {
        XCTAssertEqual(actual.count,expected.count,"\(label): frame count")
        for (n,(got,want)) in zip(actual,expected).enumerated() {
            XCTAssertEqual(got.frameIdentity?.frameIndex,want.frameIdentity?.frameIndex,"\(label): order")
            assertSameSignal(got,want,"\(label) frame \(n)")
        }
    }

    /// The key regression. The front-end gain measured by frame N is applied by
    /// frame N+1, so overlapping those two frames is exactly the case that used to
    /// be refused. The loop must not drift by a single sample.
    func testAGCWithPrefetchIsBitIdenticalToSequential() throws {
        for system in TerrestrialSystem.allCases {
            let fixture = try fixture(system,count: 5) {
                $0.frontEnd.agcEnabled = true
                $0.automaticGain = true
            }
            let expected = try sequential(system,fixture)
            let (pipeline,actual) = try prefetched(system,fixture)
            assertSameRun(actual,expected,"\(system) AGC prefetch")
            XCTAssertEqual(pipeline.pendingFrames,0)
            XCTAssertGreaterThan(pipeline.overlapped,0,
                "\(system): prefetching must overlap frame N+1 with frame N")
        }
    }

    /// A fixed manual gain leaves the feedback loop with nothing to feed forward,
    /// but the front-end pass still resolves it; overlap must stay invisible.
    func testFixedManualGainWithPrefetchIsBitIdenticalToSequential() throws {
        for system in TerrestrialSystem.allCases {
            let fixture = try fixture(system,count: 3) {
                $0.frontEnd.agcEnabled = true
                $0.automaticGain = false
                $0.manualGainDB = -6
            }
            let expected = try sequential(system,fixture)
            let (pipeline,received) = try prefetched(system,fixture)
            assertSameRun(received,expected,"\(system) manual gain prefetch")
            XCTAssertEqual(pipeline.pendingFrames,0)
        }
    }

    /// Overlap evidence without a reference run: the prefetch pattern alone must
    /// put a transmit half behind a receive half, and the queue must drain.
    func testPrefetchProducesOverlapAndDrainsToEmptyQueue() throws {
        for system in TerrestrialSystem.allCases {
            let fixture = try fixture(system,count: 3)
            let (pipeline,received) = try prefetched(system,fixture)
            XCTAssertEqual(received.count,fixture.frames.count)
            XCTAssertGreaterThan(pipeline.overlapped,0,
                "\(system): the transmit half must run ahead of the receive half")
            XCTAssertEqual(pipeline.pendingFrames,0,
                "\(system): the last receive must drain the queue")
            XCTAssertTrue(pipeline.allowsLookahead,
                "\(system): every permit must come back after the run")
        }
    }

    /// `frontEndOnCaller` resolves the shared gain on the receiving thread instead
    /// of the front-end worker. One less hand-off must not change the samples.
    func testPrefetchWithFrontEndOnCallerIsBitIdenticalToSequential() throws {
        for system in TerrestrialSystem.allCases {
            let fixture = try fixture(system,count: 2) {
                $0.frontEnd.agcEnabled = true
                $0.automaticGain = true
            }
            let expected = try sequential(system,fixture)
            let (pipeline,received) = try prefetched(system,fixture,frontEndOnCaller: true)
            assertSameRun(received,expected,"\(system) caller front end")
            XCTAssertEqual(pipeline.pendingFrames,0)
            XCTAssertGreaterThan(pipeline.overlapped,0)
        }
    }

    func testAutomaticGainPrefetchSurvivesPausedConsumption() throws {
        let system = TerrestrialSystem.palDK
        let fixture = try fixture(system, count: 2) {
            $0.frontEnd.agcEnabled = true
            $0.automaticGain = true
        }
        var sequential = TVUnifiedChannelEngine(system: system)
        let pipeline = TVFramePipeline(system: system)
        for index in fixture.frames.indices {
            try pipeline.submit(fixture.frames[index], settings: fixture.settings, audio: fixture.audio[index])
        }

        // Let the old five-second background gain timeout elapse before consuming.
        Thread.sleep(forTimeInterval: 5.5)
        for index in fixture.frames.indices {
            let expected = try sequential.process(fixture.frames[index], settings: fixture.settings,
                                                  audio: fixture.audio[index])
            let actual = try pipeline.receive()
            assertSameSignal(actual, expected, "after pause, frame \(index)")
        }
    }

    /// A run can stop with a prefetched frame that is never received — a player
    /// that seeks, a benchmark that hits its duration. Its front-end pass may be
    /// waiting for a detection that will never come, so teardown must be bounded
    /// instead of hanging. The 10 s timeout is the assertion.
    func testPrefetchedFrameNeverReceivedDoesNotHangTeardown() throws {
        let system = TerrestrialSystem.palDK
        let fixture = try fixture(system,count: 2) {
            $0.frontEnd.agcEnabled = true
            $0.automaticGain = true
        }
        let finished = DispatchSemaphore(value: 0)
        let failure = Failure()
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let pipeline = TVFramePipeline(system: system)
                try pipeline.submit(fixture.frames[0],settings: fixture.settings,audio: fixture.audio[0])
                try pipeline.submit(fixture.frames[1],settings: fixture.settings,audio: fixture.audio[1])
                _ = try pipeline.receive()
                // Leaves frame 1 prefetched and never received: teardown here.
            } catch {
                failure.error = error
            }
            finished.signal()
        }
        XCTAssertEqual(finished.wait(timeout: .now()+10),.success,
                       "teardown with a prefetched frame in flight must not hang")
        XCTAssertNil(failure.error)
    }

    /// Strict ordering predates the new scheduling and must not have moved: a
    /// repeated frame is still refused, and the refusal must not wedge the stages
    /// that were already queued behind it.
    func testStrictFrameOrderStillRefusesARepeatedFrame() throws {
        let system = TerrestrialSystem.palDK
        let fixture = try fixture(system,count: 2) {
            $0.frontEnd.agcEnabled = true
            $0.automaticGain = true
        }
        let pipeline = TVFramePipeline(system: system)
        pipeline.strictFrameOrder = true
        try pipeline.submit(fixture.frames[0],settings: fixture.settings,audio: fixture.audio[0])
        _ = try pipeline.receive()

        try pipeline.submit(fixture.frames[0],settings: fixture.settings,audio: fixture.audio[0])
        XCTAssertThrowsError(try pipeline.receive()) { error in
            guard case TVError.outOfOrderFrame = error else {
                return XCTFail("Expected outOfOrderFrame, got \(error)")
            }
        }

        // The violation must not deadlock the shared gain gate: the next frame
        // still resolves.
        try pipeline.submit(fixture.frames[1],settings: fixture.settings,audio: fixture.audio[1])
        XCTAssertNoThrow(try pipeline.receive())
        XCTAssertEqual(pipeline.pendingFrames,0)
    }
}
