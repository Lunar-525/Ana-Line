import XCTest
@testable import AnalogCore

/// The companion now comes out of its own worker, ahead of the vision chain, and
/// only for split sound. Both facts are cross-frame: the extractor carries NCO
/// phase and FIR history, and a frame it does not extract has to leave its state
/// the way the single-extractor sequential engine would have. This test runs a
/// mode change mid-stream and demands the same audio, sample for sample.
final class TVSoundStageTests: XCTestCase {
    private func cvbs(_ system: TerrestrialSystem, frame: Int64) throws -> CompositeVideo {
        try TVEngine.encode(TVFrame.colorBars(system.video), frameIndex: frame)
    }
    private func tone(_ system: TerrestrialSystem, frame: Int64) -> [Float] {
        let start = TVSoundClock.offset(frame: frame,standard: system.video)
        return (0..<TVSoundClock.count(frame: frame,standard: system.video)).map {
            Float(0.3*sin(2 * .pi * 700 * Double(start+Int64($0))/48_000))
        }
    }
    private func settings(_ system: TerrestrialSystem,
                          _ mode: TVSoundDetectionMode) -> TerrestrialSettings {
        var s = TerrestrialSettings(system: system)
        s.echoGain = 0.15; s.echoDelayMicroseconds = 4.3; s.tuningOffsetKHz = 20
        s.transmitter.enabled = true; s.transmitter.powerDB = 3
        s.frontEnd.soundDetection = mode
        return s
    }

    func testModeSwitchKeepsTheSequentialResetSequence() throws {
        // Split, split, intercarrier, intercarrier, split: the intercarrier pair is
        // extracted by the detector, so the off-thread extractor has to be dropped
        // before the last frame or its carried phase would differ from the
        // sequential run.
        let modes: [TVSoundDetectionMode] = [.splitSound,.splitSound,.intercarrier,.intercarrier,.splitSound]
        for system in TerrestrialSystem.allCases {
            var frames = [CompositeVideo](), audio = [[Float]]()
            for n in 0..<modes.count {
                frames.append(try cvbs(system,frame: Int64(n)))
                audio.append(tone(system,frame: Int64(n)))
            }
            var sequential = TVUnifiedChannelEngine(system: system)
            var expected = [TerrestrialReception]()
            for n in 0..<modes.count {
                expected.append(try sequential.process(frames[n],settings: settings(system,modes[n]),
                                                       audio: audio[n]))
            }

            let pipeline = TVFramePipeline(system: system)
            try pipeline.submit(frames[0],settings: settings(system,modes[0]),audio: audio[0])
            for n in 0..<modes.count {
                if pipeline.allowsLookahead,n+1 < modes.count {
                    try pipeline.submit(frames[n+1],settings: settings(system,modes[n+1]),audio: audio[n+1])
                }
                let actual = try pipeline.receive()
                XCTAssertEqual(actual.audio.count,expected[n].audio.count,"\(system) frame \(n): audio length")
                for (x,y) in zip(actual.audio,expected[n].audio) {
                    XCTAssertEqual(x,y,"\(system) frame \(n) (\(modes[n])): audio must be bit-identical")
                }
                XCTAssertEqual(actual.soundCarrierDB,expected[n].soundCarrierDB,
                               "\(system) frame \(n): carrier level")
                XCTAssertEqual(actual.frame.rgb.count,expected[n].frame.rgb.count)
                var worst: Float = 0
                for (x,y) in zip(actual.frame.rgb,expected[n].frame.rgb) {
                    for c in 0..<3 { worst = max(worst,abs(x[c]-y[c])) }
                }
                XCTAssertEqual(worst,0,"\(system) frame \(n): vision must be bit-identical")
            }
            XCTAssertEqual(pipeline.pendingFrames,0)
        }
    }

    /// A silent frame has no companion to extract, which is the other path that
    /// must leave the stage clean for the split frames around it.
    func testFramesWithoutCompanionDoNotDisturbTheNextOne() throws {
        let modes: [TVSoundDetectionMode] = [.splitSound,.splitSound,.splitSound]
        let silent = [false,true,false]
        for system in TerrestrialSystem.allCases {
            var frames = [CompositeVideo](), audio = [[Float]?]()
            for n in 0..<modes.count {
                frames.append(try cvbs(system,frame: Int64(n)))
                audio.append(silent[n] ? nil : tone(system,frame: Int64(n)))
            }
            var sequential = TVUnifiedChannelEngine(system: system)
            var expected = [TerrestrialReception]()
            for n in 0..<modes.count {
                expected.append(try sequential.process(frames[n],settings: settings(system,modes[n]),
                                                       audio: audio[n]))
            }
            let pipeline = TVFramePipeline(system: system)
            try pipeline.submit(frames[0],settings: settings(system,modes[0]),audio: audio[0])
            for n in 0..<modes.count {
                if pipeline.allowsLookahead,n+1 < modes.count {
                    try pipeline.submit(frames[n+1],settings: settings(system,modes[n+1]),audio: audio[n+1])
                }
                let actual = try pipeline.receive()
                XCTAssertEqual(actual.audio.count,expected[n].audio.count,"\(system) frame \(n)")
                for (x,y) in zip(actual.audio,expected[n].audio) {
                    XCTAssertEqual(x,y,"\(system) frame \(n): audio must be bit-identical")
                }
            }
        }
    }
}
