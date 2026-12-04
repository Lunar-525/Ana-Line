import XCTest
@testable import AnalogCore

private extension RadioSceneSettings {
    static let testBaseHz = RadioSceneSettings.defaultFrequencyHz // 100.000 MHz
    static func crosstalkDemo() -> Self {
        var result = Self()
        var a = RadioSceneTX(); a.toneHz = 440; a.carrierHz = testBaseHz
        var b = RadioSceneTX(); b.toneHz = 880; b.carrierHz = testBaseHz + 1500; b.powerDB = -3
        result.transmitters = [a, b]
        var receiver = RadioSceneRX(); receiver.tuningHz = testBaseHz
        var sideband = RadioSceneRX(); sideband.mode = .usb; sideband.tuningHz = testBaseHz
        result.receivers = [receiver, sideband]
        return result
    }
}

final class RadioSceneTests: XCTestCase {
    private func inputs(_ settings: RadioSceneSettings, start: Int, count: Int) -> [UUID: [Float]] {
        Dictionary(uniqueKeysWithValues: settings.transmitters.map { tx in
            (tx.id, (0..<count).map { n in
                tx.mode == .cw
                    ? Float(((start + n) / 2880) % 2)
                    : Float(0.12 * sin(2 * Double.pi * tx.toneHz * Double(start + n) / 48_000))
            })
        })
    }

    private func amplitudes(_ pcm: [Float], frequency: Double) -> Double {
        let samples = Array(pcm.suffix(8192))
        var c = 0.0, s = 0.0
        for n in samples.indices {
            let angle = 2 * Double.pi * frequency * Double(n) / 48_000
            c += Double(samples[n]) * cos(angle); s += Double(samples[n]) * sin(angle)
        }
        return 2 * hypot(c, s) / Double(samples.count)
    }

    private func render(_ settings: RadioSceneSettings, engine: inout RadioSceneEngine, blocks: Int = 16) throws -> [UUID: [Float]] {
        var outputs: [UUID: [Float]] = [:]
        for _ in 0..<blocks {
            let data = inputs(settings, start: Int(engine.audioCursor), count: 1024)
            let frame = try engine.process(data, count: 1024, settings: settings, measure: false)
            for (id, reception) in frame.receptions { outputs[id, default: []] += reception.samples }
        }
        return outputs
    }

    func testCochannelInterferenceDisappearsWhenTXIsOff() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz; settings.transmitters[1].powerDB = 0
        settings.receivers = [settings.receivers[0]]
        var engine = RadioSceneEngine()
        let rx = settings.receivers[0].id
        let mixed = try render(settings, engine: &engine)[rx]!
        XCTAssertGreaterThan(amplitudes(mixed, frequency: 440), 0.08)
        XCTAssertGreaterThan(amplitudes(mixed, frequency: 880), 0.08)
        settings.transmitters[1].enabled = false
        let single = try render(settings, engine: &engine)[rx]!
        XCTAssertGreaterThan(amplitudes(single, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(single, frequency: 880), 0.005)
    }

    func testSilentAMCarriersProduceRealBeatInterference() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.receivers = [settings.receivers[0]]
        var engine = RadioSceneEngine(), output: [Float] = []
        for _ in 0..<16 {
            let silence = Dictionary(uniqueKeysWithValues: settings.transmitters.map { ($0.id, [Float](repeating: 0, count: 1024)) })
            let frame = try engine.process(silence, count: 1024, settings: settings, measure: false)
            output += frame.receptions[settings.receivers[0].id]!.samples
        }
        XCTAssertGreaterThan(amplitudes(output, frequency: 1500), 0.3,
                             "Silent audio must still beat when two RF carriers enter an AM detector")
    }

    func testFMCaptureTracksStrongerCochannelStation() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        for n in settings.transmitters.indices {
            settings.transmitters[n].mode = .fm
            settings.transmitters[n].carrierHz = RadioSceneSettings.testBaseHz
        }
        settings.transmitters[1].powerDB = -18
        settings.receivers = [settings.receivers[0]]; settings.receivers[0].mode = .fm
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)[settings.receivers[0].id]!
        XCTAssertGreaterThan(amplitudes(output, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(output, frequency: 880), 0.02)
    }

    func testReflectedRFPathChangesReception() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters = [settings.transmitters[0]]; settings.receivers = [settings.receivers[0]]
        var baseline = RadioSceneEngine()
        let clean = try render(settings, engine: &baseline)[settings.receivers[0].id]!
        // At 100 MHz, one RF cycle is 0.01 µs; 30.00 µs is constructive, 30.005 µs is destructive.
        settings.echoGain = 0.8; settings.echoDelayMicroseconds = 30.0
        var constructive = RadioSceneEngine()
        let strong = try render(settings, engine: &constructive)[settings.receivers[0].id]!
        settings.echoDelayMicroseconds = 30.005
        var destructive = RadioSceneEngine()
        let weak = try render(settings, engine: &destructive)[settings.receivers[0].id]!
        let reference = amplitudes(clean, frequency: 440)
        XCTAssertGreaterThan(amplitudes(strong, frequency: 440) / reference, 1.55)
        XCTAssertLessThan(amplitudes(weak, frequency: 440) / reference, 0.35)
    }

    func testTwoReceiversSelectDifferentStations() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz + 20_000
        settings.transmitters[1].powerDB = 0
        settings.receivers[1].mode = .am; settings.receivers[1].tuningHz = RadioSceneSettings.testBaseHz + 20_000
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let a = output[settings.receivers[0].id]!, b = output[settings.receivers[1].id]!
        XCTAssertGreaterThan(amplitudes(a, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(a, frequency: 880), 0.006)
        XCTAssertGreaterThan(amplitudes(b, frequency: 880), 0.08)
        XCTAssertLessThan(amplitudes(b, frequency: 440), 0.006)
    }

    func testReceiverPositionsProduceIndependentFieldStrength() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters = [settings.transmitters[0]]
        settings.receivers[1].mode = .am; settings.receivers[1].positionKm = -2
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let a = amplitudes(output[settings.receivers[0].id]!, frequency: 440)
        let b = amplitudes(output[settings.receivers[1].id]!, frequency: 440)
        XCTAssertEqual(b / a, 1 / 3, accuracy: 0.04)
    }

    func testAbsoluteFrequencyCrossBandIsolationAndFSPL() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        // Put TX0 at 50.1 MHz (6m VHF) and TX1 at 2412 MHz (2.4G S-band), same 2 km distance.
        settings.transmitters[0].carrierHz = 50_100_000; settings.transmitters[0].positionKm = 2.0; settings.transmitters[0].powerDB = 0
        settings.transmitters[1].carrierHz = 2_412_000_000; settings.transmitters[1].positionKm = 2.0; settings.transmitters[1].powerDB = 0
        settings.receivers[0].mode = .am; settings.receivers[0].tuningHz = 50_100_000
        settings.receivers[1].mode = .am; settings.receivers[1].tuningHz = 2_412_000_000
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let vhf = output[settings.receivers[0].id]!, sband = output[settings.receivers[1].id]!
        // Complete cross-band isolation (no bleeding between 50 MHz and 2.4 GHz).
        XCTAssertGreaterThan(amplitudes(vhf, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(vhf, frequency: 880), 0.002)
        XCTAssertGreaterThan(amplitudes(sband, frequency: 880), 0.002)
        XCTAssertLessThan(amplitudes(sband, frequency: 440), 0.002)
        // FSPL at 2412 MHz is ~33.6 dB higher than at 50.1 MHz -> much lower amplitude.
        XCTAssertLessThan(amplitudes(sband, frequency: 880) / amplitudes(vhf, frequency: 440), 0.06)
    }

    func test2DPropagationDistanceAndRidgeDiffraction() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.propagation.dimension = .twoD
        settings.transmitters = [settings.transmitters[0]]
        settings.transmitters[0].carrierHz = 433_920_000
        settings.transmitters[0].positionKm = 3.0; settings.transmitters[0].positionYKm = 4.0 // 5 km hypotenuse
        settings.receivers = [settings.receivers[0]]
        settings.receivers[0].tuningHz = 433_920_000
        settings.receivers[0].positionKm = 0; settings.receivers[0].positionYKm = 0

        let reportOpen = RadioPropagationModel.evaluate(
            txXKm: 3, txYKm: 4, txHeightM: 40, rxXKm: 0, rxYKm: 0, rxHeightM: 15,
            frequencyHz: 433_920_000, settings: settings.propagation
        )
        XCTAssertEqual(reportOpen.distanceM, 5000, accuracy: 1)

        var openEngine = RadioSceneEngine()
        let openOut = try render(settings, engine: &openEngine)[settings.receivers[0].id]!
        let openAmp = amplitudes(openOut, frequency: 440)

        // Place a 120 m obstacle right along the (0,0)->(3,4) line at (1.5, 2.0).
        settings.propagation.ridgeEnabled = true
        settings.propagation.ridgeHeightM = 120
        settings.propagation.ridgePositionXKm = 1.5
        settings.propagation.ridgePositionYKm = 2.0
        settings.propagation.ridgeRadiusKm = 1.0

        let reportBlocked = RadioPropagationModel.evaluate(
            txXKm: 3, txYKm: 4, txHeightM: 40, rxXKm: 0, rxYKm: 0, rxHeightM: 15,
            frequencyHz: 433_920_000, settings: settings.propagation
        )
        XCTAssertTrue(reportBlocked.obstructed)
        XCTAssertGreaterThan(reportBlocked.diffractionLossDB, 10)

        // At 2400 MHz the same ridge causes even steeper Fresnel diffraction loss than at 50 MHz.
        let reportVHF = RadioPropagationModel.evaluate(
            txXKm: 3, txYKm: 4, txHeightM: 40, rxXKm: 0, rxYKm: 0, rxHeightM: 15,
            frequencyHz: 50_000_000, settings: settings.propagation
        )
        let reportSHF = RadioPropagationModel.evaluate(
            txXKm: 3, txYKm: 4, txHeightM: 40, rxXKm: 0, rxYKm: 0, rxHeightM: 15,
            frequencyHz: 2_400_000_000, settings: settings.propagation
        )
        XCTAssertGreaterThan(reportSHF.diffractionLossDB, reportVHF.diffractionLossDB + 6)

        var blockedEngine = RadioSceneEngine()
        let blockedOut = try render(settings, engine: &blockedEngine)[settings.receivers[0].id]!
        XCTAssertLessThan(amplitudes(blockedOut, frequency: 440), openAmp * 0.35)
    }

    func testSharedEnvironmentAWGNCoherenceAndFrequencyRollOff() throws {
        // Two identical USB receivers tuned to the exact same frequency with all TX off
        // must observe strongly correlated shared external AWGN.
        var settings = RadioSceneSettings()
        settings.noiseDB = -40
        var rx1 = RadioSceneRX(); rx1.mode = .usb; rx1.tuningHz = 100_000_000
        var rx2 = RadioSceneRX(); rx2.mode = .usb; rx2.tuningHz = 100_000_000
        settings.receivers = [rx1, rx2]

        var sameBandEngine = RadioSceneEngine()
        let sameOut = try render(settings, engine: &sameBandEngine, blocks: 8)
        let a = Array(sameOut[rx1.id]!.suffix(4096))
        let b = Array(sameOut[rx2.id]!.suffix(4096))
        let corrSame = pearson(a, b)
        XCTAssertGreaterThan(corrSame, 0.90, "Overlapping RX windows must observe coherent shared environment AWGN")

        // When tuned to disjoint bands (30 MHz vs 2400 MHz), noise must be independent
        // and low-VHF external noise must be significantly louder than S-band.
        settings.receivers[0].tuningHz = 30_000_000
        settings.receivers[1].tuningHz = 2_400_000_000
        var splitEngine = RadioSceneEngine()
        let splitOut = try render(settings, engine: &splitEngine, blocks: 8)
        let vhfNoise = Array(splitOut[rx1.id]!.suffix(4096))
        let sbandNoise = Array(splitOut[rx2.id]!.suffix(4096))
        XCTAssertLessThan(abs(pearson(vhfNoise, sbandNoise)), 0.15)
        let vhfRMS = sqrt(vhfNoise.map { $0 * $0 }.reduce(0, +) / Float(vhfNoise.count))
        let sbandRMS = sqrt(sbandNoise.map { $0 * $0 }.reduce(0, +) / Float(sbandNoise.count))
        XCTAssertGreaterThan(vhfRMS, sbandRMS * 4.0, "30 MHz external noise must exceed 2.4 GHz floor")
    }

    private func pearson(_ x: [Float], _ y: [Float]) -> Double {
        let n = Double(min(x.count, y.count))
        guard n > 1 else { return 0 }
        let mx = x.reduce(0.0) { $0 + Double($1) } / n
        let my = y.reduce(0.0) { $0 + Double($1) } / n
        var num = 0.0, dx2 = 0.0, dy2 = 0.0
        for i in 0..<Int(n) {
            let dx = Double(x[i]) - mx, dy = Double(y[i]) - my
            num += dx * dy; dx2 += dx * dx; dy2 += dy * dy
        }
        return num / max(1e-12, sqrt(dx2 * dy2))
    }

    func testRFCarrierSpectraAndWrongDemodulation() throws {
        var settings = RadioSceneSettings.crosstalkDemo()
        let carrier = RadioSceneSettings.testBaseHz + 40_000
        settings.transmitters = [settings.transmitters[0]]; settings.transmitters[0].carrierHz = carrier
        settings.receivers[0].tuningHz = carrier; settings.receivers[1].tuningHz = carrier; settings.receivers[1].mode = .cw
        var engine = RadioSceneEngine()
        for _ in 0..<8 { _ = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings, measure: false) }
        let frame = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings)
        let spectrum = try XCTUnwrap(frame.transmitSpectra[settings.transmitters[0].id])
        XCTAssertEqual(spectrum.centerHz, carrier, accuracy: 1)
        let peak = spectrum.powerDB.indices.max { spectrum.powerDB[$0] < spectrum.powerDB[$1] }!
        let offset = (Double(peak) - Double(spectrum.powerDB.count) / 2) * spectrum.binHz
        XCTAssertEqual(offset, 0, accuracy: spectrum.binHz)
        let first = frame.receptions[settings.receivers[0].id]!.samples
        let second = frame.receptions[settings.receivers[1].id]!.samples
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(first.count, 1024); XCTAssertEqual(second.count, 1024)
        XCTAssertNotNil(frame.receptions[settings.receivers[1].id]?.spectrum)
    }

    func testFractionalPropagationDelayPreservesHighOffsetStationPower() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters = [settings.transmitters[0]]; settings.receivers = [settings.receivers[0]]
        var base = RadioSceneEngine()
        let clean = try render(settings, engine: &base)[settings.receivers[0].id]!
        settings.transmitters[0].carrierHz = RadioSceneSettings.testBaseHz + 240_000
        settings.receivers[0].tuningHz = RadioSceneSettings.testBaseHz + 240_000
        var shifted = RadioSceneEngine()
        let high = try render(settings, engine: &shifted)[settings.receivers[0].id]!
        XCTAssertEqual(amplitudes(high, frequency: 440) / amplitudes(clean, frequency: 440), 1, accuracy: 0.03)
    }

    func testContinuousPartitionsAndMaximumStationCount() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.echoGain = 0.3; settings.echoDelayMicroseconds = 180
        var whole = RadioSceneEngine(), split = RadioSceneEngine()
        let count = 4096, full = try whole.process(inputs(settings, start: 0, count: count), count: count, settings: settings, measure: false)
        var outputs: [UUID: [Float]] = [:]
        for start in stride(from: 0, to: count, by: 128) {
            let frame = try split.process(inputs(settings, start: start, count: 128), count: 128, settings: settings, measure: false)
            for (id, result) in frame.receptions { outputs[id, default: []] += result.samples }
        }
        for (id, result) in full.receptions {
            XCTAssertEqual(outputs[id]!.count, result.samples.count)
            XCTAssertLessThan(zip(outputs[id]!, result.samples).map { abs($0 - $1) }.max() ?? 0, 0.0005)
        }
        while settings.transmitters.count < RadioSceneSettings.transmitterSlots {
            var next = RadioSceneTX()
            next.carrierHz = RadioSceneSettings.testBaseHz + Double(settings.transmitters.count - 7) * 30_000
            settings.transmitters.append(next)
        }
        let modes = RadioSceneMode.allCases
        for n in settings.transmitters.indices { settings.transmitters[n].mode = modes[n % modes.count] }
        let frame = try whole.process(inputs(settings, start: count, count: 1024), count: 1024, settings: settings)
        XCTAssertEqual(frame.transmitSpectra.count, RadioSceneSettings.transmitterSlots)
        XCTAssertEqual(frame.receptions.count, 2)
        XCTAssertTrue(frame.receptions.values.allSatisfy { $0.samples.count == 1024 && $0.samples.allSatisfy(\.isFinite) })
        settings.transmitters.append(RadioSceneTX())
        XCTAssertThrowsError(try settings.validate())
        settings.transmitters.removeLast(); settings.receivers.append(RadioSceneRX())
        XCTAssertThrowsError(try settings.validate())
    }

    func testReceptionLevelReportsSilenceMuteAndClipping() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz
        settings.receivers = [settings.receivers[0]]
        var engine = RadioSceneEngine()
        var levels: [Float] = []
        for _ in 0..<24 {
            let frame = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024),
                                           count: 1024, settings: settings, measure: false)
            levels.append(frame.receptions[settings.receivers[0].id]!.levelDB)
        }
        XCTAssertGreaterThan(levels.last!, -40)
        XCTAssertTrue(levels.allSatisfy { $0.isFinite && $0 >= -100 })
        settings.receivers[0].enabled = false
        let muted = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024),
                                       count: 1024, settings: settings, measure: false)
        XCTAssertEqual(muted.receptions[settings.receivers[0].id]!.levelDB, -100, accuracy: 0.01)
        XCTAssertFalse(muted.receptions[settings.receivers[0].id]!.isClipping)
        XCTAssertEqual(RadioSceneReception.level(of: [0.5, -0.5]), 20 * log10(0.5), accuracy: 0.001)
        XCTAssertEqual(RadioSceneReception.level(of: []), -100, accuracy: 0.001)
        let clipped = RadioSceneReception(samples: [1], spectrum: nil, environment: nil, overloaded: false,
                                          levelDB: RadioSceneReception.level(of: [1]))
        XCTAssertTrue(clipped.isClipping)
        XCTAssertFalse(RadioSceneReception(samples: [0.1], spectrum: nil, environment: nil, overloaded: false,
                                           levelDB: RadioSceneReception.level(of: [0.1])).isClipping)
    }

    func testEnvironmentSpectrumShowsEveryCarrierBeforeTuning() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.noiseDB = -120
        settings.transmitters[0].carrierHz = RadioSceneSettings.testBaseHz - 120_000
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz + 90_000
        settings.receivers = [settings.receivers[0]]
        settings.receivers[0].tuningHz = RadioSceneSettings.testBaseHz
        var engine = RadioSceneEngine()
        var frame: RadioSceneFrame?
        for _ in 0..<8 {
            frame = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024),
                                       count: 1024, settings: settings)
        }
        let reception = try XCTUnwrap(frame?.receptions[settings.receivers[0].id])
        let environment = try XCTUnwrap(reception.environment)
        func peak(_ offsetHz: Double) -> Float {
            let index = Int(offsetHz / environment.binHz) + environment.powerDB.count / 2
            let lo = max(0, index - 3), hi = min(environment.powerDB.count, index + 4)
            return environment.powerDB[lo..<hi].max() ?? -200
        }
        XCTAssertGreaterThan(peak(-120_000), peak(-15_000) + 20)
        XCTAssertGreaterThan(peak(90_000), peak(-15_000) + 20)
        XCTAssertEqual(reception.spectrum?.sampleRate, 96_000)
        XCTAssertEqual(reception.environment?.sampleRate, RadioSceneSettings.sampleRate)
        XCTAssertEqual(reception.environment?.centerHz, RadioSceneSettings.testBaseHz)
    }

    func testInvalidBlockDoesNotAdvanceClock() throws {
        var engine = RadioSceneEngine(), settings = RadioSceneSettings.crosstalkDemo()
        XCTAssertThrowsError(try engine.process([settings.transmitters[0].id: [.nan]], count: 1, settings: settings))
        XCTAssertEqual(engine.audioCursor, 0)
        settings.transmitters[1].id = settings.transmitters[0].id
        XCTAssertThrowsError(try settings.validate())
        settings = .crosstalkDemo(); settings.transmitters[0].carrierHz = 10_000_000 // below 30 MHz
        XCTAssertThrowsError(try settings.validate())
        settings = .crosstalkDemo(); settings.transmitters[0].carrierHz = 3_500_000_000 // above 3000 MHz
        XCTAssertThrowsError(try settings.validate())
    }

    func testSixteenTXTwoRXRealtimeBudget() throws {
        #if DEBUG
        throw XCTSkip("Measure production DSP with -c release")
        #else
        var settings = RadioSceneSettings.defaultScene()
        for n in settings.transmitters.indices {
            settings.transmitters[n].enabled = true
            settings.transmitters[n].mode = .fm
            settings.transmitters[n].carrierHz = RadioSceneSettings.testBaseHz + Double(n - 7) * 40_000
        }
        for n in settings.receivers.indices {
            settings.receivers[n].mode = .fm
            settings.receivers[n].tuningHz = RadioSceneSettings.testBaseHz
        }
        var engine = RadioSceneEngine()
        _ = try engine.process(inputs(settings, start: 0, count: 1024), count: 1024, settings: settings)
        let clock = ContinuousClock.now
        for n in 0..<24 {
            _ = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024),
                                   count: 1024, settings: settings, measure: n % 4 == 0)
        }
        let d = clock.duration(to: .now).components
        let mean = (Double(d.seconds) + Double(d.attoseconds) / 1e18) / 24
        print("RADIO_SCENE_REALTIME 16 TX / 2 RX (all on-air same window): \(mean * 1000) ms / 21.33 ms")
        XCTAssertLessThan(mean, 1024 / 48_000.0)
        #endif
    }

    func testLiveModeAndParameterChangesContinueWithoutDiscontinuity() throws {
        var settings = RadioSceneSettings.defaultScene()
        settings.transmitters[0].enabled = true
        settings.transmitters[0].mode = .am
        settings.transmitters[0].carrierHz = RadioSceneSettings.testBaseHz
        settings.transmitters[0].toneHz = 440
        settings.receivers[0].enabled = true
        settings.receivers[0].mode = .am
        settings.receivers[0].tuningHz = RadioSceneSettings.testBaseHz

        var engine = RadioSceneEngine()
        // Run several blocks so rfCursor & nativeCursor are non-zero.
        for _ in 0..<4 {
            _ = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings)
        }

        // Switch RX across every demodulation mode (96 kHz <-> 384 kHz) & adjust IF bandwidth mid-stream.
        for mode in [RadioSceneMode.fm, .usb, .lsb, .cw, .pm, .am] {
            settings.receivers[0].mode = mode
            settings.receivers[0].parameters.am.audioBandwidthHz = mode == .am ? 8_000 : 5_000
            let frame = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings)
            let rx = try XCTUnwrap(frame.receptions[settings.receivers[0].id])
            XCTAssertEqual(rx.samples.count, 1024)
            XCTAssertTrue(rx.samples.allSatisfy(\.isFinite))
        }

        // Power TX off for several blocks (advancing rfCursor), switch TX mode to FM, and power back on:
        // resampler cursors must stay aligned so TX produces live energy instead of silence.
        settings.transmitters[0].enabled = false
        for _ in 0..<4 {
            _ = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings)
        }
        settings.transmitters[0].enabled = true
        settings.transmitters[0].mode = .fm
        settings.receivers[0].mode = .fm
        var peak: Float = 0
        for _ in 0..<4 {
            let frame = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024), count: 1024, settings: settings)
            if let rx = frame.receptions[settings.receivers[0].id] {
                peak = max(peak, rx.samples.map(abs).max() ?? 0)
            }
        }
        XCTAssertGreaterThan(peak, 0.05, "TX mode switch and power-cycle mid-playback must still emit live signal")
    }

    func testCWMorseDecoderTracksMultipleSpeedsAndRealRFChannel() throws {
        // 1. Direct CWEngine tests at 12, 20, and 35 WPM
        for (phrase, wpm) in [("CQ DE ANA LINE", 20.0), ("SOS 73", 35.0), ("TEST", 12.0)] {
            var engine = try CWEngine()
            let key = try CWMorse.encode(phrase, wordsPerMinute: wpm)
            // Pad trailing silence so the final character flushes cleanly
            let padded = key + [Float](repeating: 0, count: 48_000)
            var offset = 0
            while offset < padded.count {
                let end = min(padded.count, offset + 1024)
                _ = try engine.process(Array(padded[offset..<end]))
                offset = end
            }
            let decoded = engine.receiver.decoded
            XCTAssertTrue(decoded.text.contains(phrase),
                          "Expected '\(phrase)' at \(wpm) WPM, got '\(decoded.text)'")
            XCTAssertEqual(decoded.estimatedWPM, wpm, accuracy: wpm * 0.22,
                           "Estimated WPM should track \(wpm) WPM")
        }

        // 2. End-to-end RadioSceneEngine CW TX -> 768 kHz RF + AWGN -> CW RX decode
        var settings = RadioSceneSettings.defaultScene()
        for idx in settings.transmitters.indices { settings.transmitters[idx].enabled = false }
        settings.transmitters[0].enabled = true
        settings.transmitters[0].mode = .cw
        settings.transmitters[0].carrierHz = RadioSceneSettings.testBaseHz
        settings.transmitters[0].morseText = "CQ 73"
        settings.transmitters[0].wordsPerMinute = 25
        settings.receivers[0].enabled = true
        settings.receivers[0].mode = .cw
        settings.receivers[0].tuningHz = RadioSceneSettings.testBaseHz
        settings.noiseDB = -70

        let key = try CWMorse.encode("CQ 73", wordsPerMinute: 25) + [Float](repeating: 0, count: 24_000)
        var scene = RadioSceneEngine()
        var lastDecode: CWDecodeSnapshot?
        var offset = 0
        while offset + 1024 <= key.count {
            let slice = Array(key[offset..<(offset + 1024)])
            let frame = try scene.process([settings.transmitters[0].id: slice], count: 1024, settings: settings, measure: false)
            lastDecode = frame.receptions[settings.receivers[0].id]?.cwDecode
            offset += 1024
        }
        let decoded = try XCTUnwrap(lastDecode)
        XCTAssertTrue(decoded.text.contains("CQ 73"), "RF CW decode got '\(decoded.text)'")

        // 3. Noise-only check: with TX off, AWGN must not hallucinate Morse characters
        settings.transmitters[0].enabled = false
        var quietScene = RadioSceneEngine()
        var quietDecode: CWDecodeSnapshot?
        for _ in 0..<24 {
            let frame = try quietScene.process([:], count: 1024, settings: settings, measure: false)
            quietDecode = frame.receptions[settings.receivers[0].id]?.cwDecode
        }
        XCTAssertTrue((quietDecode?.text ?? "").isEmpty, "Pure AWGN noise must not produce false CW characters")
    }

    func testRTTYBaudRateShiftPolarityStopBitsAndRFDecode() throws {
        // 1. Standard 45.45 baud, 170 Hz shift, Normal polarity, 1.5 stop bits
        var rtty = RTTYSettings()
        rtty.baudRate = 45.45; rtty.shiftHz = 170; rtty.polarity = .normal; rtty.stopBits = .onePointFive
        var engine = try RTTYEngine(settings: rtty)
        let bits = try RTTYBaudot.encode("CQ DE ANA 73", baudRate: rtty.baudRate, stopBits: rtty.stopBits)
            + [Float](repeating: 1, count: 4_096)
        var offset = 0
        while offset < bits.count {
            let end = min(bits.count, offset + 1024)
            _ = try engine.process(Array(bits[offset..<end]))
            offset = end
        }
        XCTAssertTrue(engine.receiver.decoded.text.contains("CQ DE ANA 73"),
                      "RTTY 45.45/170 decode got '\(engine.receiver.decoded.text)'")

        // 2. Reverse polarity + 75 baud + 425 Hz shift + 2 stop bits
        var fast = RTTYSettings()
        fast.baudRate = 75; fast.shiftHz = 425; fast.polarity = .reverse; fast.stopBits = .two
        var fastEngine = try RTTYEngine(settings: fast)
        let fastBits = try RTTYBaudot.encode("TEST 123", baudRate: fast.baudRate, stopBits: fast.stopBits)
            + [Float](repeating: 1, count: 4_096)
        offset = 0
        while offset < fastBits.count {
            let end = min(fastBits.count, offset + 1024)
            _ = try fastEngine.process(Array(fastBits[offset..<end]))
            offset = end
        }
        XCTAssertTrue(fastEngine.receiver.decoded.text.contains("TEST 123"),
                      "RTTY 75/425 reverse decode got '\(fastEngine.receiver.decoded.text)'")

        // 3. Polarity mismatch: Normal TX vs Reverse RX must NOT decode the clean phrase
        var txOnly = try RTTYTransmitter(settings: rtty)
        var rxRevSettings = rtty; rxRevSettings.polarity = .reverse
        var rxRev = try RTTYReceiver(settings: rxRevSettings)
        offset = 0
        while offset < bits.count {
            let end = min(bits.count, offset + 1024)
            let iq = try txOnly.transmit(Array(bits[offset..<end]))
            _ = try rxRev.receive(iq)
            offset = end
        }
        XCTAssertFalse(rxRev.decoded.text.contains("CQ DE ANA 73"),
                       "Mismatched polarity should not decode cleanly")
    }

    func testWFMStereoSeparationPilotLockAndRDSDecode() throws {
        var wfm = WFMSettings()
        wfm.stereoEnabled = true
        wfm.rdsEnabled = true
        wfm.stationName = "ANALINE"
        wfm.radioText = "WFM STEREO 98.5"

        var engine = try WFMEngine(settings: wfm)
        // Drive Left with 1000 Hz tone and Right with silence -> strong L/R stereo separation
        var lastL: [Float] = [], lastR: [Float] = []
        for block in 0..<26 {
            let start = block * 1024
            let left = (0..<1024).map { Float(0.6 * sin(2 * Double.pi * 1000.0 * Double(start + $0) / 48_000)) }
            let right = [Float](repeating: 0, count: 1024)
            let (outL, outR) = try engine.process(left: left, right: right)
            lastL = outL; lastR = outR
        }
        let rmsL = sqrt(lastL.map { $0 * $0 }.reduce(0, +) / Float(lastL.count))
        let rmsR = sqrt(lastR.map { $0 * $0 }.reduce(0, +) / Float(lastR.count))
        let snap = engine.receiver.decoded
        XCTAssertTrue(snap.stereoLocked, "19 kHz pilot must lock stereo decoder (pilot=\(snap.pilotLevel))")
        XCTAssertGreaterThan(rmsL, rmsR * 2.5, "Stereo L/R separation must keep left channel dominant (L=\(rmsL), R=\(rmsR))")
        XCTAssertTrue(snap.rdsLocked, "57 kHz DBPSK RDS must lock")
        XCTAssertEqual(snap.stationName, "ANALINE")
        XCTAssertEqual(snap.radioText, "WFM STEREO 98.5")

        // End-to-end RadioSceneEngine WFM Stereo test
        var sceneSettings = RadioSceneSettings.defaultScene()
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .wfm
        sceneSettings.transmitters[0].carrierHz = 98_500_000
        sceneSettings.transmitters[0].parameters.wfm = wfm
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .wfm
        sceneSettings.receivers[0].tuningHz = 98_500_000
        sceneSettings.receivers[0].parameters.wfm = wfm

        var scene = RadioSceneEngine()
        var lastRec: RadioSceneReception?
        for block in 0..<18 {
            let start = block * 1024
            let l = (0..<1024).map { Float(0.5 * sin(2 * Double.pi * 800.0 * Double(start + $0) / 48_000)) }
            let r = [Float](repeating: 0, count: 1024)
            let frame = try scene.process([sceneSettings.transmitters[0].id: l],
                                          rightInputs: [sceneSettings.transmitters[0].id: r],
                                          count: 1024, settings: sceneSettings, measure: false)
            lastRec = frame.receptions[sceneSettings.receivers[0].id]
        }
        let rec = try XCTUnwrap(lastRec)
        XCTAssertNotNil(rec.rightSamples, "WFM receiver must deliver stereo rightSamples")
        XCTAssertEqual(rec.wfmDecode?.stereoLocked, true)
    }
}
