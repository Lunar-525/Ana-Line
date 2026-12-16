import XCTest
@testable import AnalogCore

private extension RadioSceneSettings {
    static let testBaseHz = RadioSceneSettings.defaultFrequencyHz // 100.000 MHz
    static func crosstalkDemo() -> Self {
        var result = Self()
        var a = RadioSceneTX(); a.toneHz = 440; a.carrierHz = testBaseHz
        var b = RadioSceneTX(); b.toneHz = 880; b.carrierHz = testBaseHz + 1500; b.powerDBm = 37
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
                (tx.mode == .cw || tx.mode == .rtty)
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

    func testAntennaPresetsAndCustomSettingsRoundTrip() throws {
        for type in RadioAntennaType.allCases {
            XCTAssertNoThrow(try RadioAntennaSettings(type: type).validate())
        }
        for preset in RadioAntennaPreset.allCases {
            XCTAssertNoThrow(try preset.settings.validate())
            XCTAssertEqual(preset.settings.preset, preset)
        }
        let diamond = RadioAntennaPreset.diamondX50A.settings
        XCTAssertEqual(diamond.gainDBi(frequencyHz: 146e6, azimuthDegrees: 0, elevationDegrees: 0), 4.5)
        XCTAssertEqual(diamond.gainDBi(frequencyHz: 445e6, azimuthDegrees: 180, elevationDegrees: 0), 7.2)
        XCTAssertLessThan(diamond.gainDBi(frequencyHz: 300e6, azimuthDegrees: 0, elevationDegrees: 0), -20)

        let legacy = RadioSceneSettings.crosstalkDemo()
        let encoded = try JSONEncoder().encode(legacy)
        let originalJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let storedTransmitters = try XCTUnwrap(originalJSON["transmitters"] as? [[String: Any]])
        let storedReceivers = try XCTUnwrap(originalJSON["receivers"] as? [[String: Any]])
        XCTAssertTrue(storedTransmitters.allSatisfy { $0["antenna"] == nil })
        XCTAssertTrue(storedReceivers.allSatisfy { $0["antenna"] == nil })
        let decodedLegacy = try JSONDecoder().decode(RadioSceneSettings.self, from: encoded)
        XCTAssertEqual(decodedLegacy, legacy)
        XCTAssertEqual(decodedLegacy.transmitters[0].antenna.type, .isotropic)
        XCTAssertEqual(decodedLegacy.receivers[0].antenna.type, .isotropic)

        var settings = decodedLegacy
        settings.transmitters[0].antenna = diamond
        settings.receivers[0].antenna = RadioAntennaSettings(type: .custom)
        settings.receivers[0].antenna.elevationDegrees = -19
        settings.receivers[0].antenna.bands = [.init(144, 148, gainDBi: 5.3), .init(435, 450, gainDBi: 6.1)]
        let custom = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(RadioSceneSettings.self, from: custom), settings)
        settings.receivers[0].antenna.bands[0].upperMHz = 140
        XCTAssertThrowsError(try settings.validate())
    }

    func testAntennaBoresightAndGroundRayPolarization() throws {
        let sector = RadioAntennaPreset.airmaxSector.settings
        XCTAssertEqual(sector.patternGainDB(azimuthDegrees: 0, elevationDegrees: -4), 0, accuracy: 1e-9)
        // A horizontal cut through the tilted boresight is rotated in world space.
        let halfWidth = sector.horizontalBeamwidthDegrees * .pi / 360
        let tilt = sector.elevationDegrees * .pi / 180
        let azimuth = atan2(sin(halfWidth), cos(halfWidth) * cos(tilt)) * 180 / .pi
        let elevation = asin(cos(halfWidth) * sin(tilt)) * 180 / .pi
        XCTAssertEqual(sector.patternGainDB(azimuthDegrees: azimuth, elevationDegrees: elevation), -3, accuracy: 1e-9)

        var tx = RadioSceneTX()
        tx.positionKm = -1
        tx.heightM = 25
        tx.antenna = RadioAntennaSettings(type: .helical)
        tx.antenna.pattern = .uniform
        var rx = RadioSceneRX()
        rx.heightM = 25
        rx.antenna = tx.antenna
        let path = RadioPropagationModel.evaluate(txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                                                  rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                                                  frequencyHz: tx.carrierHz, settings: .init())
        let direct = RadioPropagationModel.antennaGainDB(tx: tx, rx: rx, path: path)
        let ground = RadioPropagationModel.antennaGainDB(tx: tx, rx: rx, path: path, groundReflection: true)
        XCTAssertEqual(direct, 24, accuracy: 1e-9)
        XCTAssertEqual(ground, direct - 60, accuracy: 1e-9)
        rx.antenna.polarization = .leftCircular
        XCTAssertEqual(RadioPropagationModel.antennaGainDB(tx: tx, rx: rx, path: path), ground, accuracy: 1e-9)
        XCTAssertEqual(RadioPropagationModel.antennaGainDB(tx: tx, rx: rx, path: path, groundReflection: true), direct, accuracy: 1e-9)
    }

    func testLiveAntennaSteeringRejectsCochannelTXAtEitherEndpoint() throws {
        var settings = RadioSceneSettings.crosstalkDemo()
        settings.ambientNoiseDBmPerHz = -200
        settings.propagation.dimension = .twoD
        settings.receivers = [settings.receivers[0]]
        settings.receivers[0].heightM = 40
        let receiver = settings.receivers[0].id
        settings.transmitters[0].positionKm = 1
        settings.transmitters[1].positionKm = -1
        settings.transmitters[1].carrierHz = settings.transmitters[0].carrierHz
        settings.transmitters[1].powerDBm = 40

        var engine = RadioSceneEngine()
        let isotropic = try XCTUnwrap(render(settings, engine: &engine)[receiver])
        let original = amplitudes(isotropic, frequency: 880)
        XCTAssertGreaterThan(original, 0.05)

        settings.receivers[0].antenna = RadioAntennaSettings(type: .custom)
        settings.receivers[0].antenna.offAxisLimitDB = 40
        let steered = try XCTUnwrap(render(settings, engine: &engine)[receiver])
        XCTAssertLessThan(amplitudes(steered, frequency: 880), original * 0.03)
        XCTAssertGreaterThan(amplitudes(steered, frequency: 440), 0.05)

        settings.receivers[0].antenna = RadioAntennaSettings()
        settings.transmitters[1].antenna = RadioAntennaSettings(type: .custom)
        settings.transmitters[1].antenna.azimuthDegrees = 180
        settings.transmitters[1].antenna.offAxisLimitDB = 40
        let turnedAway = try XCTUnwrap(render(settings, engine: &engine)[receiver])
        XCTAssertLessThan(amplitudes(turnedAway, frequency: 880), original * 0.03)
        settings.transmitters[1].antenna.azimuthDegrees = 0
        let turnedBack = try XCTUnwrap(render(settings, engine: &engine)[receiver])
        XCTAssertEqual(amplitudes(turnedBack, frequency: 880), original, accuracy: original * 0.03)
    }

    func testCochannelInterferenceDisappearsWhenTXIsOff() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz; settings.transmitters[1].powerDBm = 40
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
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
        for n in settings.transmitters.indices {
            settings.transmitters[n].mode = .fm
            settings.transmitters[n].carrierHz = RadioSceneSettings.testBaseHz
        }
        settings.transmitters[1].powerDBm = 22
        settings.receivers = [settings.receivers[0]]; settings.receivers[0].mode = .fm
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)[settings.receivers[0].id]!
        XCTAssertGreaterThan(amplitudes(output, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(output, frequency: 880), 0.02)
    }

    func testReflectedRFPathChangesReception() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
        settings.transmitters[1].carrierHz = RadioSceneSettings.testBaseHz + 20_000
        settings.transmitters[1].powerDBm = 40
        settings.receivers[1].mode = .am; settings.receivers[1].tuningHz = RadioSceneSettings.testBaseHz + 20_000
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let a = output[settings.receivers[0].id]!, b = output[settings.receivers[1].id]!
        XCTAssertGreaterThan(amplitudes(a, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(a, frequency: 880), 0.006)
        XCTAssertGreaterThan(amplitudes(b, frequency: 880), 0.08)
        XCTAssertLessThan(amplitudes(b, frequency: 440), 0.006)
    }

    func testReceiverOrderKeepsIndependentPropagationHistories() throws {
        var settings = RadioSceneSettings.crosstalkDemo()
        settings.receivers[1].positionKm = -0.7
        settings.propagation.groundReflection = 0.4
        settings.echoGain = 0.3
        settings.echoDelayMicroseconds = 180
        var reordered = settings
        reordered.receivers.reverse()
        var reference = RadioSceneEngine()
        var changedOrder = RadioSceneEngine()

        for block in 0..<8 {
            let input = inputs(settings, start: block * 1024, count: 1024)
            let expected = try reference.process(input, count: 1024, settings: settings)
            let actual = try changedOrder.process(input, count: 1024, settings: block < 4 ? settings : reordered)
            for rx in settings.receivers {
                let expectedRX = try XCTUnwrap(expected.receptions[rx.id])
                let actualRX = try XCTUnwrap(actual.receptions[rx.id])
                XCTAssertEqual(actualRX.samples, expectedRX.samples)
                XCTAssertEqual(actualRX.environment?.powerDB, expectedRX.environment?.powerDB)
            }
        }
    }

    func testReceiverPositionsProduceIndependentFieldStrength() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
        settings.transmitters = [settings.transmitters[0]]
        settings.receivers[1].mode = .am; settings.receivers[1].positionKm = -2
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let a = amplitudes(output[settings.receivers[0].id]!, frequency: 440)
        let b = amplitudes(output[settings.receivers[1].id]!, frequency: 440)
        XCTAssertEqual(b / a, 1 / 3, accuracy: 0.04)
    }

    func testAbsoluteFrequencyCrossBandIsolationAndFSPL() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
        // Put TX0 at 50.1 MHz (6m VHF) and TX1 at 2412 MHz (2.4G S-band), same 2 km distance.
        settings.transmitters[0].carrierHz = 50_100_000; settings.transmitters[0].positionKm = 2.0; settings.transmitters[0].powerDBm = 40
        settings.transmitters[1].carrierHz = 2_412_000_000; settings.transmitters[1].positionKm = 2.0; settings.transmitters[1].powerDBm = 40
        settings.receivers[0].mode = .am; settings.receivers[0].tuningHz = 50_100_000
        settings.receivers[1].mode = .am; settings.receivers[1].tuningHz = 2_412_000_000
        var engine = RadioSceneEngine()
        let output = try render(settings, engine: &engine)
        let vhf = output[settings.receivers[0].id]!, sband = output[settings.receivers[1].id]!
        // Complete cross-band isolation (no bleeding between 50 MHz and 2.4 GHz).
        XCTAssertGreaterThan(amplitudes(vhf, frequency: 440), 0.08)
        XCTAssertLessThan(amplitudes(vhf, frequency: 880), 0.002)
        XCTAssertGreaterThan(amplitudes(sband, frequency: 880), 0.001)
        XCTAssertLessThan(amplitudes(sband, frequency: 440), 0.0005)
        // FSPL at 2412 MHz is ~33.6 dB higher than at 50.1 MHz -> much lower amplitude.
        XCTAssertLessThan(amplitudes(sband, frequency: 880) / amplitudes(vhf, frequency: 440), 0.06)
    }

    func test2DPropagationDistanceAndRidgeDiffraction() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        settings.ambientNoiseDBmPerHz = -124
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

        // RX 3 and RX 4 share a band outside both initial receivers' windows.
        var third = RadioSceneRX()
        third.mode = .usb
        third.tuningHz = 915_000_000
        var fourth = RadioSceneRX()
        fourth.mode = third.mode
        fourth.tuningHz = third.tuningHz
        settings.receivers.append(contentsOf: [third, fourth])
        var fourRX = RadioSceneEngine()
        let fourOutputs = try render(settings, engine: &fourRX, blocks: 8)
        let thirdNoise = Array(try XCTUnwrap(fourOutputs[third.id]).suffix(4096))
        let fourthNoise = Array(try XCTUnwrap(fourOutputs[fourth.id]).suffix(4096))
        XCTAssertGreaterThan(pearson(thirdNoise, fourthNoise), 0.8)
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
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        settings.transmitters.removeLast()
        while settings.receivers.count < RadioSceneSettings.receiverSlots + RadioSceneSettings.tvReceiverSlots {
            settings.receivers.append(RadioSceneRX())
        }
        let expanded = try whole.process(inputs(settings, start: count + 1024, count: 1024),
                                          count: 1024, settings: settings, measure: false)
        XCTAssertEqual(Set(expanded.receptions.keys), Set(settings.receivers.map(\.id)))
        settings.receivers.append(RadioSceneRX())
        XCTAssertThrowsError(try settings.validate())
    }

    func testReceptionLevelReportsSilenceMuteAndClipping() throws {
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        // Allow the 3 ms exponential de-click ramp to decay below 1e-5 before checking full silence.
        for _ in 0..<2 {
            _ = try engine.process(inputs(settings, start: Int(engine.audioCursor), count: 1024),
                                   count: 1024, settings: settings, measure: false)
        }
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
        var settings = RadioSceneSettings.crosstalkDemo(); settings.ambientNoiseDBmPerHz = -200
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
        settings = .crosstalkDemo(); settings.transmitters[0].carrierHz = 1_000_000 // below 1.8 MHz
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

    func testSixteenTXTwoRXAntennaOverhead() throws {
        #if DEBUG
        throw XCTSkip("Measure production DSP with -c release")
        #else
        var baseline = RadioSceneSettings.defaultScene()
        baseline.propagation.dimension = .twoD
        baseline.propagation.groundReflection = 0.4
        for index in baseline.transmitters.indices {
            baseline.transmitters[index].enabled = true
            baseline.transmitters[index].mode = .fm
            baseline.transmitters[index].carrierHz = RadioSceneSettings.testBaseHz + Double(index - 7) * 40_000
        }
        for index in baseline.receivers.indices {
            baseline.receivers[index].mode = .fm
            baseline.receivers[index].tuningHz = RadioSceneSettings.testBaseHz
        }
        var directional = baseline
        for index in directional.transmitters.indices {
            directional.transmitters[index].antenna = RadioAntennaSettings(type: .yagi)
            directional.transmitters[index].antenna.azimuthDegrees = Double(index) * 22.5
            directional.transmitters[index].antenna.bands = [.init(99, 101, gainDBi: 5)]
        }
        for index in directional.receivers.indices {
            directional.receivers[index].antenna = RadioAntennaSettings(type: .panel)
            directional.receivers[index].antenna.azimuthDegrees = Double(index) * 90
            directional.receivers[index].antenna.bands = [.init(99, 101, gainDBi: 5)]
        }

        let blocks = (0..<24).map { inputs(baseline, start: $0 * 1024, count: 1024) }
        func measure(_ settings: RadioSceneSettings, engine: inout RadioSceneEngine) throws -> Double {
            let start = ContinuousClock.now
            for (index, input) in blocks.enumerated() {
                _ = try engine.process(input, count: 1024, settings: settings, measure: index % 4 == 0)
            }
            let elapsed = start.duration(to: .now).components
            return (Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15) / Double(blocks.count)
        }
        var plainEngine = RadioSceneEngine()
        var antennaEngine = RadioSceneEngine()
        _ = try measure(baseline, engine: &plainEngine)
        _ = try measure(directional, engine: &antennaEngine)
        var baselineTimes: [Double] = []
        var antennaTimes: [Double] = []
        for run in 0..<5 {
            if run.isMultiple(of: 2) {
                baselineTimes.append(try measure(baseline, engine: &plainEngine))
                antennaTimes.append(try measure(directional, engine: &antennaEngine))
            } else {
                antennaTimes.append(try measure(directional, engine: &antennaEngine))
                baselineTimes.append(try measure(baseline, engine: &plainEngine))
            }
        }
        let medianBaseline = baselineTimes.sorted()[2]
        let medianAntenna = antennaTimes.sorted()[2]
        print("RADIO_ANTENNA_REALTIME 16 TX / 2 RX with ground reflection: \(medianBaseline) ms isotropic / \(medianAntenna) ms directional")
        XCTAssertLessThan(medianAntenna, 1024 / 48.0)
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
        settings.ambientNoiseDBmPerHz = -154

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

    func testAPRS1200Bell202AX25CRCAndRFDecode() throws {
        // 1. AX.25 UI frame + CRC-16/CCITT roundtrip & corruption rejection
        var frame = APRSAX25Codec.encodeUIFrame(
            source: "BG1ANA-9",
            destination: "APRS",
            path: "WIDE1-1",
            payload: "!3954.25N/11623.85E>AnaLine APRS Beacon"
        )
        let parsed = try XCTUnwrap(APRSAX25Codec.decodeUIFrame(frame, id: 1))
        XCTAssertEqual(parsed.source, "BG1ANA-9")
        XCTAssertEqual(parsed.destination, "APRS")
        XCTAssertEqual(parsed.path, "WIDE1-1")
        XCTAssertEqual(parsed.payload, "!3954.25N/11623.85E>AnaLine APRS Beacon")
        frame[10] ^= 0x04
        XCTAssertNil(APRSAX25Codec.decodeUIFrame(frame, id: 2), "Corrupted AX.25 frame must fail CRC-16 FCS")

        // 2. Direct APRSEngine Bell 202 AFSK -> FM -> RX decode
        var aprs = APRSSettings()
        aprs.sourceCallsign = "BG1ANA-9"
        aprs.destinationCallsign = "APRS"
        aprs.digipeaterPath = "WIDE1-1"
        aprs.payload = "!3954.25N/11623.85E>AnaLine APRS Beacon"
        aprs.repeatIntervalSeconds = 1.5
        let pcm = APRSAX25Codec.synthesizeLoopPCM(settings: aprs)
        var engine = try APRSEngine(settings: aprs)
        for offset in stride(from: 0, to: pcm.count, by: 1024) {
            let chunk = Array(pcm[offset..<min(pcm.count, offset + 1024)])
            _ = try engine.process(chunk)
        }
        XCTAssertGreaterThanOrEqual(engine.decoded.validPacketCount, 1, "Bell 202 AFSK must decode AX.25 packet")
        XCTAssertEqual(engine.decoded.packets.last?.source, "BG1ANA-9")
        XCTAssertEqual(engine.decoded.packets.last?.payload, "!3954.25N/11623.85E>AnaLine APRS Beacon")

        // 3. Full 768 kHz RadioSceneEngine end-to-end APRS TX -> RX
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .aprs
        sceneSettings.transmitters[0].carrierHz = 144_800_000
        sceneSettings.transmitters[0].parameters.aprs = aprs
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .aprs
        sceneSettings.receivers[0].tuningHz = 144_800_000
        sceneSettings.receivers[0].parameters.aprs = aprs

        var scene = RadioSceneEngine()
        var lastSnap: APRSDecodeSnapshot?
        for offset in stride(from: 0, to: pcm.count, by: 1024) {
            var block = Array(pcm[offset..<min(pcm.count, offset + 1024)])
            if block.count < 1024 { block.append(contentsOf: repeatElement(0, count: 1024 - block.count)) }
            let frame = try scene.process([sceneSettings.transmitters[0].id: block],
                                          count: 1024, settings: sceneSettings, measure: false)
            lastSnap = frame.receptions[sceneSettings.receivers[0].id]?.aprsDecode
        }
        let snap = try XCTUnwrap(lastSnap)
        XCTAssertGreaterThanOrEqual(snap.validPacketCount, 1, "768 kHz RF scene must decode APRS packet")
        XCTAssertEqual(snap.packets.last?.summary, "BG1ANA-9>APRS,WIDE1-1: !3954.25N/11623.85E>AnaLine APRS Beacon")
        XCTAssertEqual(snap.recentFrames.last?.fcsValid, true, "APRS trace must record verified FCS frame")
    }

    func testPOCSAGBCHErrorCorrectionBaudRatesPolarityAndRFDecode() throws {
        // 1. BCH(31,21) + even parity 1-bit error correction across all 32 bit positions
        let validWord = POCSAGCodec.encodeAddressCodeword(ric: 1_234_560, functionBits: 3)
        XCTAssertEqual(POCSAGCodec.decodeCodeword(validWord).correctedErrors, 0)
        for bit in 0..<32 {
            let corrupted = validWord ^ (UInt32(1) << bit)
            let repaired = POCSAGCodec.decodeCodeword(corrupted)
            XCTAssertTrue(repaired.valid, "Single-bit error at bit \(bit) must be recoverable")
            XCTAssertEqual(repaired.word, validWord, "Repaired word must match original at bit \(bit)")
            XCTAssertEqual(repaired.correctedErrors, 1)
        }

        // 2. Direct POCSAGEngine across 512 Numeric, 1200 Alpha Normal, and 2400 Alpha Inverted
        let cases: [(POCSAGBaudRate, POCSAGPolarity, POCSAGEncoding, Int, Int, String)] = [
            (.baud512, .normal, .numeric, 421_337, 0, "138-0013-8000"),
            (.baud1200, .normal, .alphanumeric, 1_234_560, 3, "ANA-LINE PAGER TEST 73"),
            (.baud2400, .inverted, .alphanumeric, 987_654, 2, "FAST 2400 INVERTED")
        ]
        for (baud, polarity, encoding, ric, fn, text) in cases {
            var s = POCSAGSettings()
            s.baudRate = baud
            s.polarity = polarity
            s.encoding = encoding
            s.ric = ric
            s.functionBits = fn
            s.message = text
            s.repeatIntervalSeconds = 2.0
            let nrz = POCSAGCodec.synthesizeLoopNRZ(settings: s)
            var engine = try POCSAGEngine(settings: s)
            for offset in stride(from: 0, to: nrz.count, by: 1024) {
                let chunk = Array(nrz[offset..<min(nrz.count, offset + 1024)])
                _ = try engine.process(chunk)
            }
            let msg = try XCTUnwrap(engine.decoded.messages.last, "POCSAG \(baud.rawValue) \(polarity.rawValue) must decode")
            XCTAssertEqual(msg.ric, ric)
            XCTAssertEqual(msg.functionBits, fn)
            XCTAssertEqual(msg.text, text)
        }

        // 3. Full 768 kHz RadioSceneEngine end-to-end POCSAG 1200 TX -> RX
        var pocsag = POCSAGSettings()
        pocsag.baudRate = .baud1200
        pocsag.ric = 1_234_560
        pocsag.functionBits = 3
        pocsag.encoding = .alphanumeric
        pocsag.message = "ANA-LINE PAGER TEST 73"
        pocsag.repeatIntervalSeconds = 1.5
        let nrz = POCSAGCodec.synthesizeLoopNRZ(settings: pocsag)

        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .pocsag
        sceneSettings.transmitters[0].carrierHz = 152_480_000
        sceneSettings.transmitters[0].parameters.pocsag = pocsag
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .pocsag
        sceneSettings.receivers[0].tuningHz = 152_480_000
        sceneSettings.receivers[0].parameters.pocsag = pocsag

        var scene = RadioSceneEngine()
        var lastSnap: POCSAGDecodeSnapshot?
        for offset in stride(from: 0, to: nrz.count, by: 1024) {
            var block = Array(nrz[offset..<min(nrz.count, offset + 1024)])
            if block.count < 1024 { block.append(contentsOf: repeatElement(0, count: 1024 - block.count)) }
            let frame = try scene.process([sceneSettings.transmitters[0].id: block],
                                          count: 1024, settings: sceneSettings, measure: false)
            lastSnap = frame.receptions[sceneSettings.receivers[0].id]?.pocsagDecode
        }
        let snap = try XCTUnwrap(lastSnap)
        let decoded = try XCTUnwrap(snap.messages.last, "768 kHz RF scene must decode POCSAG page")
        XCTAssertEqual(decoded.ric, 1_234_560)
        XCTAssertEqual(decoded.functionBits, 3)
        XCTAssertEqual(decoded.text, "ANA-LINE PAGER TEST 73")
        XCTAssertTrue(snap.recentCodewords.contains(where: { $0.kind == .sync }), "POCSAG trace must include FSC sync event")
        XCTAssertTrue(snap.recentCodewords.contains(where: { $0.kind == .address }), "POCSAG trace must include ADDR codeword")
        XCTAssertTrue(snap.recentCodewords.contains(where: { $0.kind == .message }), "POCSAG trace must include MSG codeword")
    }

    func testPSK31VaricodeDifferentialBPSKAndRFDecode() throws {
        var psk = PSK31Settings()
        psk.baudRate = .psk63 // faster for crisp unit test
        psk.text = "CQ DE ANA-LINE 73 "
        var engine = try PSK31Engine(settings: psk)
        let silence = [Float](repeating: 0, count: 1024)
        for _ in 0..<180 {
            _ = try engine.process(silence)
        }
        XCTAssertTrue(engine.decoded.signalLocked, "PSK31/63 receiver must lock phase")
        XCTAssertTrue(engine.decoded.text.contains("ANA-LINE 73"), "Decoded PSK text was: '\(engine.decoded.text)'")

        // End-to-end 768 kHz RadioSceneEngine PSK31 test
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .psk31
        sceneSettings.transmitters[0].carrierHz = 145_070_000
        sceneSettings.transmitters[0].parameters.psk31 = psk
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .psk31
        sceneSettings.receivers[0].tuningHz = 145_070_000
        sceneSettings.receivers[0].parameters.psk31 = psk

        var scene = RadioSceneEngine()
        var lastSnap: PSK31DecodeSnapshot?
        for _ in 0..<160 {
            let frame = try scene.process([sceneSettings.transmitters[0].id: silence],
                                          count: 1024, settings: sceneSettings, measure: false)
            lastSnap = frame.receptions[sceneSettings.receivers[0].id]?.psk31Decode
        }
        let snap = try XCTUnwrap(lastSnap)
        XCTAssertTrue(snap.text.contains("ANA-LINE"), "768 kHz RF scene PSK decode was: '\(snap.text)'")
    }

    func testLoRaCSSDechirpNegativeSNRAndRFDecode() throws {
        // 1. Direct LoRaEngine SF7 / 128 kHz with CRC-8 verification
        var lora = LoRaSettings()
        lora.spreadingFactor = .sf7
        lora.bandwidth = .bw128k
        lora.payload = "ANA-LINE LORA CSS 73"
        lora.repeatIntervalSeconds = 1.0

        var engine = try LoRaEngine(settings: lora)
        let silence = [Float](repeating: 0, count: 1024)
        for _ in 0..<60 {
            _ = try engine.process(silence)
        }
        let pkt = try XCTUnwrap(engine.decoded.packets.last, "LoRa SF7 CSS must decode packet")
        XCTAssertEqual(pkt.payload, "ANA-LINE LORA CSS 73")
        XCTAssertTrue(pkt.crcValid)

        // 2. End-to-end 768 kHz RadioSceneEngine LoRa SF7 CSS with heavy AWGN (-50 dB noise floor)
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -149
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .lora
        sceneSettings.transmitters[0].carrierHz = 433_920_000
        sceneSettings.transmitters[0].parameters.lora = lora
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .lora
        sceneSettings.receivers[0].tuningHz = 433_920_000
        sceneSettings.receivers[0].parameters.lora = lora

        var scene = RadioSceneEngine()
        var lastSnap: LoRaDecodeSnapshot?
        for _ in 0..<60 {
            let frame = try scene.process([sceneSettings.transmitters[0].id: silence],
                                          count: 1024, settings: sceneSettings, measure: false)
            lastSnap = frame.receptions[sceneSettings.receivers[0].id]?.loraDecode
        }
        let snap = try XCTUnwrap(lastSnap)
        let rfPkt = try XCTUnwrap(snap.packets.last, "768 kHz RF scene LoRa must decode packet")
        XCTAssertEqual(rfPkt.payload, "ANA-LINE LORA CSS 73")
    }

    func testDSBSCSuppressedCarrierAndCostasLoopLock() throws {
        // 1. Verify carrier suppression (zero DC on TX IQ) & Costas lock under tuning phase offset
        var dsb = DSBSCSettings()
        dsb.audioBandwidthHz = 5_000
        dsb.costasEnabled = true
        dsb.tuningOffsetHz = 12.0 // small carrier offset for Costas loop to track and lock!
        var tx = try DSBSCTransmitter(settings: dsb)
        var rx = try DSBSCReceiver(settings: dsb)

        var output: [Float] = []
        var dcSum: Double = 0
        var totalIQ = 0
        for block in 0..<32 {
            let start = block * 1024
            let tone = (0..<1024).map { Float(0.5 * sin(2 * Double.pi * 660.0 * Double(start + $0) / 48_000)) }
            let iq = try tx.transmit(tone)
            for v in iq.i { dcSum += Double(v) }
            totalIQ += iq.i.count
            // Rotate IQ by 35 degrees to simulate arbitrary carrier phase
            let rot = 35.0 * Double.pi / 180.0
            let c = Float(cos(rot)), s = Float(sin(rot))
            let rotI = zip(iq.i, iq.q).map { $0 * c - $1 * s }
            let rotQ = zip(iq.i, iq.q).map { $0 * s + $1 * c }
            let shifted = FMIQ(sampleRate: iq.sampleRate, firstSampleIndex: iq.firstSampleIndex, i: rotI, q: rotQ)
            output += try rx.receive(shifted)
        }
        XCTAssertLessThan(abs(dcSum / Double(totalIQ)), 0.01, "DSB-SC must suppress DC carrier")
        XCTAssertTrue(rx.decoded.costasLocked, "Costas loop must lock to suppressed carrier")
        XCTAssertGreaterThan(amplitudes(output, frequency: 660), 0.30, "Costas loop must recover 660 Hz audio cleanly")
    }

    func testRadioSSTVVISAutoDetectAndLiveScanlineRFDecode() throws {
        // 1. Synthesize Robot36 Color Bars via reused SSTVEngine.encode
        let frame = RadioSSTVCodec.generateTestFrame(mode: .robot36, pattern: .colorBars)
        let pcm = RadioSSTVCodec.synthesizeLoopPCM(frame: frame, gapSeconds: 0.2)

        // Feed first 4 seconds (~0.91s VIS header + ~20 scanlines) through RadioSSTVEngine
        var sstv = RadioSSTVSettings()
        sstv.sstvMode = .martinM1 // Intentionally set RX default to Martin M1 to verify VIS auto-switches to Robot36 (VIS 8)!
        var engine = try RadioSSTVEngine(settings: sstv)
        let samplesToRun = min(pcm.count, 48_000 * 4)
        for offset in stride(from: 0, to: samplesToRun, by: 1024) {
            let chunk = Array(pcm[offset..<min(samplesToRun, offset + 1024)])
            _ = try engine.process(chunk)
        }
        let snap = engine.decoded
        XCTAssertEqual(snap.visCode, SSTVMode.robot36.vis, "SSTV receiver must auto-detect Robot36 VIS code 8")
        XCTAssertEqual(snap.detectedMode, .robot36)
        XCTAssertGreaterThanOrEqual(snap.currentRow, 16, "Must decode live scanlines progressively")
        let img = try XCTUnwrap(snap.image)
        // Check row 8: left bar (x=20) is white (high R/G/B), right bar (x=300) is blue (B > R)
        let whiteIdx = (8 * img.width + 20) * 4
        let blueIdx = (8 * img.width + 300) * 4
        XCTAssertGreaterThan(img.rgba[whiteIdx], 180)
        XCTAssertGreaterThan(img.rgba[whiteIdx + 1], 180)
        XCTAssertGreaterThan(img.rgba[whiteIdx + 2], 180)
        XCTAssertGreaterThan(Int(img.rgba[blueIdx + 2]), Int(img.rgba[blueIdx]) + 80, "Rightmost bar must decode blue")

        // 1b. Mid-reception SSTV header preemption: send a new Martin M1 header while still mid-Robot36!
        let martinFrame = RadioSSTVCodec.generateTestFrame(mode: .martinM1, pattern: .grid)
        let martinPCM = RadioSSTVCodec.synthesizeLoopPCM(frame: martinFrame, gapSeconds: 0.2)
        let martinSamples = min(martinPCM.count, 48_000 * 3)
        for offset in stride(from: 0, to: martinSamples, by: 1024) {
            let chunk = Array(martinPCM[offset..<min(martinSamples, offset + 1024)])
            _ = try engine.process(chunk)
        }
        XCTAssertEqual(engine.decoded.visCode, SSTVMode.martinM1.vis, "New SSTV header mid-frame must restart reception and detect Martin M1 VIS 44")
        XCTAssertEqual(engine.decoded.detectedMode, .martinM1)
        XCTAssertGreaterThanOrEqual(engine.decoded.currentRow, 2)
        XCTAssertLessThan(engine.decoded.currentRow, 15, "Must have restarted from row 0 rather than continuing old Robot36 rows")

        // 2. End-to-end 768 kHz RadioSceneEngine SSTV TX -> RX
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .sstv
        sceneSettings.transmitters[0].carrierHz = 145_800_000
        sceneSettings.transmitters[0].parameters.sstv.sstvMode = .robot36
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .sstv
        sceneSettings.receivers[0].tuningHz = 145_800_000

        var scene = RadioSceneEngine()
        var lastSnap: RadioSSTVDecodeSnapshot?
        let sceneSamples = min(pcm.count, 48_000 * 3)
        for offset in stride(from: 0, to: sceneSamples, by: 1024) {
            var block = Array(pcm[offset..<min(sceneSamples, offset + 1024)])
            if block.count < 1024 { block.append(contentsOf: repeatElement(0, count: 1024 - block.count)) }
            let f = try scene.process([sceneSettings.transmitters[0].id: block],
                                      count: 1024, settings: sceneSettings, measure: false)
            lastSnap = f.receptions[sceneSettings.receivers[0].id]?.sstvDecode
        }
        let rfSnap = try XCTUnwrap(lastSnap)
        XCTAssertEqual(rfSnap.visCode, SSTVMode.robot36.vis)
        XCTAssertGreaterThanOrEqual(rfSnap.currentRow, 10)
    }

    func testRadioSSTVWeakSignalSensitivityInNoisyRF() throws {
        // Test SSTV VIS auto-detection and scanline reception under heavy RF noise (low SNR)
        let frame = RadioSSTVCodec.generateTestFrame(mode: .robot36, pattern: .colorBars)
        let pcm = RadioSSTVCodec.synthesizeLoopPCM(frame: frame, gapSeconds: 0.2)

        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -109 // Heavy RF noise floor across 768 kHz scene
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .sstv
        sceneSettings.transmitters[0].carrierHz = 145_800_000
        sceneSettings.transmitters[0].powerDBm = 28 // Weak distant signal (~0.63 W)
        sceneSettings.transmitters[0].positionKm = 6.0
        sceneSettings.transmitters[0].parameters.sstv.sstvMode = .robot36
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .sstv
        sceneSettings.receivers[0].tuningHz = 145_800_000
        sceneSettings.receivers[0].parameters.sstv.sstvMode = .martinM1 // Must still auto-detect Robot36 VIS=8!

        var scene = RadioSceneEngine()
        var lastSnap: RadioSSTVDecodeSnapshot?
        let sceneSamples = min(pcm.count, 48_000 * 3)
        for offset in stride(from: 0, to: sceneSamples, by: 1024) {
            var block = Array(pcm[offset..<min(sceneSamples, offset + 1024)])
            if block.count < 1024 { block.append(contentsOf: repeatElement(0, count: 1024 - block.count)) }
            let f = try scene.process([sceneSettings.transmitters[0].id: block],
                                      count: 1024, settings: sceneSettings, measure: false)
            lastSnap = f.receptions[sceneSettings.receivers[0].id]?.sstvDecode
        }
        let noisySnap = try XCTUnwrap(lastSnap)
        XCTAssertEqual(noisySnap.visCode, SSTVMode.robot36.vis, "Matched-filter SSTV must auto-detect Robot36 VIS even in heavy RF noise")
        XCTAssertEqual(noisySnap.detectedMode, .robot36)
        XCTAssertGreaterThanOrEqual(noisySnap.currentRow, 10, "Must decode live scanlines under noisy RF")
    }

    func testFT8EightFSKCostasSyncHammingFECAndRFDecode() throws {
        // 1. Direct FT8Engine 8-FSK (Fast Lab 25 Bd) decode
        var ft8 = FT8Settings()
        ft8.speedMode = .fast
        ft8.message = "CQ BG1ANA OM89"
        ft8.repeatIntervalSeconds = 4.0

        var engine = try FT8Engine(settings: ft8)
        let silence = [Float](repeating: 0, count: 1024)
        // ~3.5 seconds at 48 kHz = ~165 blocks
        for _ in 0..<180 {
            _ = try engine.process(silence)
        }
        let msg = try XCTUnwrap(engine.decoded.messages.last, "FT8 8-FSK Costas decoder must decode message")
        XCTAssertEqual(msg.text, "CQ BG1ANA OM89")
        XCTAssertTrue(msg.crcValid)

        // 2. End-to-end 768 kHz RadioSceneEngine FT8 TX -> RX
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -169
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .ft8
        sceneSettings.transmitters[0].carrierHz = 50_313_000
        sceneSettings.transmitters[0].parameters.ft8 = ft8
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .ft8
        sceneSettings.receivers[0].tuningHz = 50_313_000
        sceneSettings.receivers[0].parameters.ft8 = ft8

        var scene = RadioSceneEngine()
        var lastSnap: FT8DecodeSnapshot?
        for _ in 0..<180 {
            let f = try scene.process([sceneSettings.transmitters[0].id: silence],
                                      count: 1024, settings: sceneSettings, measure: false)
            lastSnap = f.receptions[sceneSettings.receivers[0].id]?.ft8Decode
        }
        let rfMsg = try XCTUnwrap(lastSnap?.messages.last, "768 kHz RF scene FT8 must decode QSO")
        XCTAssertEqual(rfMsg.text, "CQ BG1ANA OM89")
    }

    func testC4FMFourFSKEyeLevelsCRCAndRFDecode() throws {
        // 1. Direct C4FMEngine 4800 sym/s (9600 bps) 4-FSK decode
        var c4fm = C4FMSettings()
        c4fm.symbolRate = .baud4800
        c4fm.callsign = "BG1ANA"
        c4fm.message = "C4FM 9600 BPS 4-FSK DIGITAL TEST"
        c4fm.repeatIntervalSeconds = 1.0

        let bb = C4FMCodec.synthesizeLoopBaseband(settings: c4fm)
        var engine = try C4FMEngine(settings: c4fm)
        for offset in stride(from: 0, to: bb.count, by: 1024) {
            let chunk = Array(bb[offset..<min(bb.count, offset + 1024)])
            _ = try engine.process(chunk)
        }
        let frame = try XCTUnwrap(engine.decoded.frames.last, "4-FSK / C4FM must decode frame")
        XCTAssertEqual(frame.callsign, "BG1ANA")
        XCTAssertEqual(frame.message, "C4FM 9600 BPS 4-FSK DIGITAL TEST")
        XCTAssertLessThan(engine.decoded.evmPercent, 25.0, "Clean 4-FSK eye EVM must be tight")
        XCTAssertFalse(engine.decoded.recentSoftLevels.isEmpty)

        // 2. End-to-end 768 kHz RadioSceneEngine C4FM TX -> RX
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .c4fm
        sceneSettings.transmitters[0].carrierHz = 439_500_000
        sceneSettings.transmitters[0].parameters.c4fm = c4fm
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .c4fm
        sceneSettings.receivers[0].tuningHz = 439_500_000
        sceneSettings.receivers[0].parameters.c4fm = c4fm

        var scene = RadioSceneEngine()
        var lastSnap: C4FMDecodeSnapshot?
        for offset in stride(from: 0, to: bb.count, by: 1024) {
            var block = Array(bb[offset..<min(bb.count, offset + 1024)])
            if block.count < 1024 { block.append(contentsOf: repeatElement(0, count: 1024 - block.count)) }
            let f = try scene.process([sceneSettings.transmitters[0].id: block],
                                      count: 1024, settings: sceneSettings, measure: false)
            lastSnap = f.receptions[sceneSettings.receivers[0].id]?.c4fmDecode
        }
        let rfFrame = try XCTUnwrap(lastSnap?.frames.last, "768 kHz RF scene C4FM must decode frame")
        XCTAssertEqual(rfFrame.summary, "BG1ANA: C4FM 9600 BPS 4-FSK DIGITAL TEST")
    }

    func testVSBAsymmetricSidebandAndRFDecode() throws {
        // 1. Verify asymmetric sideband spectrum: +3000 Hz USB passes, -3000 Hz LSB (beyond 1250 Hz vestige) is suppressed
        let vsb = VSBSettings()
        var tx = try VSBTransmitter(settings: vsb)
        let n = 8192
        let tone3k = (0..<n).map { Float(0.7 * sin(2 * Double.pi * 3_000 * Double($0) / 48_000)) }
        let iq = try tx.transmit(tone3k)
        // Measure complex DFT power at +3000 Hz vs -3000 Hz in the steady-state middle
        var posRe = 0.0, posIm = 0.0, negRe = 0.0, negIm = 0.0
        let start = 2048, len = 4096
        for k in 0..<len {
            let idx = start + k
            let re = Double(iq.i[idx]), im = Double(iq.q[idx])
            let ang = 2.0 * Double.pi * 3_000.0 * Double(k) / vsb.iqSampleRate
            let c = cos(ang), s = sin(ang)
            // +3000 Hz bin: multiply by e^{-j ang}
            posRe += re * c + im * s
            posIm += im * c - re * s
            // -3000 Hz bin: multiply by e^{+j ang}
            negRe += re * c - im * s
            negIm += im * c + re * s
        }
        let posPower = posRe * posRe + posIm * posIm
        let negPower = negRe * negRe + negIm * negIm
        XCTAssertGreaterThan(posPower / max(negPower, 1e-12), 100.0, "VSB must suppress lower sideband beyond vestige by >20 dB")

        // 2. Direct round-trip + 768 kHz RF scene decode of 1000 Hz tone
        let tone1k = (0..<16_384).map { Float(0.7 * sin(2 * Double.pi * 1_000 * Double($0) / 48_000)) }
        var engine = try VSBEngine(settings: vsb)
        let directOut = try engine.process(tone1k)
        let directTail = Array(directOut.dropFirst(4096))
        let directMag = goertzelMagnitude(directTail, hz: 1_000, rate: 48_000)
        let directOther = goertzelMagnitude(directTail, hz: 2_300, rate: 48_000)
        XCTAssertGreaterThan(directMag, 0.25)
        XCTAssertGreaterThan(directMag / max(directOther, 1e-6), 15.0)

        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -200
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .vsb
        sceneSettings.transmitters[0].carrierHz = 100_000_000
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .vsb
        sceneSettings.receivers[0].tuningHz = 100_000_000

        var scene = RadioSceneEngine()
        var recovered: [Float] = []
        for offset in stride(from: 0, to: tone1k.count, by: 1024) {
            let block = Array(tone1k[offset..<(offset + 1024)])
            let f = try scene.process([sceneSettings.transmitters[0].id: block],
                                      count: 1024, settings: sceneSettings, measure: false)
            recovered.append(contentsOf: f.receptions[sceneSettings.receivers[0].id]?.samples ?? [])
        }
        let rfTail = Array(recovered.dropFirst(4096))
        XCTAssertGreaterThan(goertzelMagnitude(rfTail, hz: 1_000, rate: 48_000), 0.15)
    }

    func testNBFMNarrowDeviationSquelchAndRFDecode() throws {
        // 1. Direct NBFM ±5 kHz round-trip
        var nbfm = NBFMSettings()
        nbfm.deviationHz = 5_000
        nbfm.squelchDB = -40
        let tone1k = (0..<16_384).map { Float(0.6 * sin(2 * Double.pi * 1_000 * Double($0) / 48_000)) }
        let engine = try NBFMEngine(settings: nbfm)
        let directOut = try engine.roundTrip(tone1k)
        let directTail = Array(directOut.dropFirst(4096))
        let directMag = goertzelMagnitude(directTail, hz: 1_000, rate: 48_000)
        let directNoise = goertzelMagnitude(directTail, hz: 2_300, rate: 48_000)
        XCTAssertGreaterThan(directMag, 0.35)
        XCTAssertGreaterThan(directMag / max(directNoise, 1e-6), 20.0)

        // 2. 768 kHz RF scene: squelch opens with TX on, mutes when TX turns off
        var sceneSettings = RadioSceneSettings.defaultScene()
        sceneSettings.ambientNoiseDBmPerHz = -154
        for idx in sceneSettings.transmitters.indices { sceneSettings.transmitters[idx].enabled = false }
        sceneSettings.transmitters[0].enabled = true
        sceneSettings.transmitters[0].mode = .nbfm
        sceneSettings.transmitters[0].carrierHz = 145_500_000
        sceneSettings.transmitters[0].parameters.nbfm = nbfm
        sceneSettings.receivers = [sceneSettings.receivers[0]]
        sceneSettings.receivers[0].enabled = true
        sceneSettings.receivers[0].mode = .nbfm
        sceneSettings.receivers[0].tuningHz = 145_500_000
        sceneSettings.receivers[0].parameters.nbfm = nbfm

        var scene = RadioSceneEngine()
        var openAudio: [Float] = []
        var lastSnap: NBFMDecodeSnapshot?
        for offset in stride(from: 0, to: tone1k.count, by: 1024) {
            let block = Array(tone1k[offset..<(offset + 1024)])
            let f = try scene.process([sceneSettings.transmitters[0].id: block],
                                      count: 1024, settings: sceneSettings, measure: false)
            let rx = f.receptions[sceneSettings.receivers[0].id]
            openAudio.append(contentsOf: rx?.samples ?? [])
            lastSnap = rx?.nbfmDecode
        }
        XCTAssertEqual(lastSnap?.squelchOpen, true, "NBFM squelch must open on strong carrier")
        XCTAssertGreaterThan(goertzelMagnitude(Array(openAudio.dropFirst(4096)), hz: 1_000, rate: 48_000), 0.25)

        // Turn TX off and verify squelch closes and mutes noise
        sceneSettings.transmitters[0].enabled = false
        var mutedAudio: [Float] = []
        for _ in 0..<24 {
            let f = try scene.process([:], count: 1024, settings: sceneSettings, measure: false)
            let rx = f.receptions[sceneSettings.receivers[0].id]
            mutedAudio = rx?.samples ?? []
            lastSnap = rx?.nbfmDecode
        }
        XCTAssertEqual(lastSnap?.squelchOpen, false, "NBFM squelch must close when carrier drops below threshold")
        let maxMuted = mutedAudio.map { abs($0) }.max() ?? 1
        XCTAssertLessThan(maxMuted, 0.005, "Muted NBFM output must be silent")
    }

    func testPWMAndPPMPulseModulationAndRFDecode() throws {
        let tone440 = (0..<24_576).map { Float(0.7 * sin(2 * Double.pi * 440 * Double($0) / 48_000)) }

        // 1. PWM direct + 768 kHz RF scene
        let pwm = PWMSettings()
        let pwmEngine = try PWMEngine(settings: pwm)
        let pwmDirect = try pwmEngine.roundTrip(tone440)
        let pwmTail = Array(pwmDirect.dropFirst(8192))
        let pwmMag = goertzelMagnitude(pwmTail, hz: 440, rate: 48_000)
        let pwmNoise = goertzelMagnitude(pwmTail, hz: 1_300, rate: 48_000)
        XCTAssertGreaterThan(pwmMag, 0.35, "PWM direct round-trip must recover 440 Hz tone")
        XCTAssertGreaterThan(pwmMag / max(pwmNoise, 1e-6), 20.0)

        var pwmSceneSettings = RadioSceneSettings.defaultScene()
        pwmSceneSettings.ambientNoiseDBmPerHz = -200
        for idx in pwmSceneSettings.transmitters.indices { pwmSceneSettings.transmitters[idx].enabled = false }
        pwmSceneSettings.transmitters[0].enabled = true
        pwmSceneSettings.transmitters[0].mode = .pwm
        pwmSceneSettings.transmitters[0].carrierHz = 100_000_000
        pwmSceneSettings.receivers = [pwmSceneSettings.receivers[0]]
        pwmSceneSettings.receivers[0].enabled = true
        pwmSceneSettings.receivers[0].mode = .pwm
        pwmSceneSettings.receivers[0].tuningHz = 100_000_000

        var pwmScene = RadioSceneEngine()
        var pwmRF: [Float] = []
        for offset in stride(from: 0, to: tone440.count, by: 1024) {
            let block = Array(tone440[offset..<(offset + 1024)])
            let f = try pwmScene.process([pwmSceneSettings.transmitters[0].id: block],
                                         count: 1024, settings: pwmSceneSettings, measure: false)
            pwmRF.append(contentsOf: f.receptions[pwmSceneSettings.receivers[0].id]?.samples ?? [])
        }
        let pwmRFTail = Array(pwmRF.dropFirst(8192))
        XCTAssertGreaterThan(goertzelMagnitude(pwmRFTail, hz: 440, rate: 48_000), 0.20, "PWM 768 kHz RF scene must recover 440 Hz tone")

        // 2. PPM direct + 768 kHz RF scene (with path propagation delay!)
        let ppm = PPMSettings()
        let ppmEngine = try PPMEngine(settings: ppm)
        let ppmDirect = try ppmEngine.roundTrip(tone440)
        let ppmTail = Array(ppmDirect.dropFirst(8192))
        let ppmMag = goertzelMagnitude(ppmTail, hz: 440, rate: 48_000)
        let ppmNoise = goertzelMagnitude(ppmTail, hz: 1_300, rate: 48_000)
        XCTAssertGreaterThan(ppmMag, 0.30, "PPM direct round-trip must recover 440 Hz tone")
        XCTAssertGreaterThan(ppmMag / max(ppmNoise, 1e-6), 12.0)

        var ppmSceneSettings = RadioSceneSettings.defaultScene()
        ppmSceneSettings.ambientNoiseDBmPerHz = -200
        for idx in ppmSceneSettings.transmitters.indices { ppmSceneSettings.transmitters[idx].enabled = false }
        ppmSceneSettings.transmitters[0].enabled = true
        ppmSceneSettings.transmitters[0].mode = .ppm
        ppmSceneSettings.transmitters[0].carrierHz = 100_000_000
        ppmSceneSettings.transmitters[0].positionKm = 2.5 // Non-zero RF propagation delay
        ppmSceneSettings.receivers = [ppmSceneSettings.receivers[0]]
        ppmSceneSettings.receivers[0].enabled = true
        ppmSceneSettings.receivers[0].mode = .ppm
        ppmSceneSettings.receivers[0].tuningHz = 100_000_000

        var ppmScene = RadioSceneEngine()
        var ppmRF: [Float] = []
        for offset in stride(from: 0, to: tone440.count, by: 1024) {
            let block = Array(tone440[offset..<(offset + 1024)])
            let f = try ppmScene.process([ppmSceneSettings.transmitters[0].id: block],
                                         count: 1024, settings: ppmSceneSettings, measure: false)
            ppmRF.append(contentsOf: f.receptions[ppmSceneSettings.receivers[0].id]?.samples ?? [])
        }
        let ppmRFTail = Array(ppmRF.dropFirst(8192))
        let ppmRFMag = goertzelMagnitude(ppmRFTail, hz: 440, rate: 48_000)
        let ppmRFNoise = goertzelMagnitude(ppmRFTail, hz: 1_300, rate: 48_000)
        XCTAssertGreaterThan(ppmRFMag, 0.20, "PPM 768 kHz RF scene must recover 440 Hz tone despite propagation delay")
        XCTAssertGreaterThan(ppmRFMag / max(ppmRFNoise, 1e-6), 8.0)
    }

    func testPhysicalRFCalibrationWattsDBmAndLegacyMigration() throws {
        // 1. Watts <-> dBm unit conversion & auto-scaled formatting
        XCTAssertEqual(RadioRFCalibration.wattsToDBm(0.001), 0.0, accuracy: 1e-6)
        XCTAssertEqual(RadioRFCalibration.wattsToDBm(1.0), 30.0, accuracy: 1e-6)
        XCTAssertEqual(RadioRFCalibration.wattsToDBm(10.0), 40.0, accuracy: 1e-6)
        XCTAssertEqual(RadioRFCalibration.wattsToDBm(1_000.0), 60.0, accuracy: 1e-6)
        XCTAssertEqual(RadioRFCalibration.dBmToWatts(40.0), 10.0, accuracy: 1e-6)
        XCTAssertEqual(RadioRFCalibration.formatWatts(dBm: 0), "1.00 mW")
        XCTAssertEqual(RadioRFCalibration.formatWatts(dBm: 40), "10.0 W")
        XCTAssertEqual(RadioRFCalibration.formatWatts(dBm: 60), "1.00 kW")

        // 2. Thermal noise floor k*T*B*NF
        let n768 = RadioRFCalibration.thermalNoisePowerDBm(bandwidthHz: 768_000, temperatureC: nil, noiseFigureDB: 6.0)
        // -173.977 + 58.854 + 6.0 = -109.123 dBm
        XCTAssertEqual(n768, -109.12, accuracy: 0.05)

        // 3. Friis free-space path loss calibration: 10 W (+40 dBm) @ 100 MHz, 1 km -> -32.45 dBm on RX spectrum
        var settings = RadioSceneSettings.defaultScene()
        settings.ambientNoiseDBmPerHz = -200
        for i in settings.transmitters.indices { settings.transmitters[i].enabled = false }
        settings.transmitters[0].enabled = true
        settings.transmitters[0].mode = .am
        settings.transmitters[0].carrierHz = 100_000_000
        settings.transmitters[0].powerWatts = 10.0 // +40 dBm
        settings.transmitters[0].positionKm = 1.0
        settings.transmitters[0].positionYKm = 0.0
        settings.transmitters[0].heightM = 40.0
        settings.receivers = [settings.receivers[0]]
        settings.receivers[0].enabled = true
        settings.receivers[0].mode = .am
        settings.receivers[0].tuningHz = 100_000_000
        settings.receivers[0].positionKm = 0.0
        settings.receivers[0].positionYKm = 0.0
        settings.receivers[0].heightM = 40.0
        settings.receivers[0].gainDB = 30.0
        settings.receivers[0].noiseFigureDB = 6.0

        var engine = RadioSceneEngine()
        let silence = [Float](repeating: 0, count: 1024)
        var peakDBm: Float = -200
        for _ in 0..<8 {
            let frame = try engine.process([settings.transmitters[0].id: silence], count: 1024, settings: settings, measure: true)
            if let env = frame.receptions[settings.receivers[0].id]?.environment {
                peakDBm = env.powerDB.max() ?? -200
            }
        }
        let report = RadioPropagationModel.evaluate(
            txXKm: 1.0, txYKm: 0.0, txHeightM: 40.0,
            rxXKm: 0.0, rxYKm: 0.0, rxHeightM: 40.0,
            frequencyHz: 100_000_000, settings: settings.propagation
        )
        let expectedDBm = 40.0 + report.pathGainDB // ~ -32.45 dBm total carrier power
        // Hann-windowed FFT normalized by sum(w^2) puts 2/3 (-1.76 dB) of a bin-centered tone in the center bin.
        let expectedBinPeakDBm = expectedDBm + 10.0 * log10(2.0 / 3.0)
        XCTAssertEqual(Double(peakDBm), expectedBinPeakDBm, accuracy: 0.25, "Calibrated RX spectrum peak must match physical Friis dBm")

        // Changing RX gain must NOT shift calibrated antenna-port dBm spectrum peak
        settings.receivers[0].gainDB = 10.0
        var peakAfterGainChange: Float = -200
        for _ in 0..<4 {
            let frame = try engine.process([settings.transmitters[0].id: silence], count: 1024, settings: settings, measure: true)
            if let env = frame.receptions[settings.receivers[0].id]?.environment {
                peakAfterGainChange = env.powerDB.max() ?? -200
            }
        }
        XCTAssertEqual(Double(peakAfterGainChange), Double(peakDBm), accuracy: 0.5, "Antenna-port dBm spectrum must be invariant to RX gain")

        // 4. Legacy v1 JSON migration (powerDB / noiseDB / gainDB -> powerDBm / ambientNoiseDBmPerHz / gainDB+30)
        let legacyJSON = """
        {
          "noiseDB": -80,
          "transmitters": [{"carrierHz": 100000000, "powerDB": 0}],
          "interferers": [{"carrierHz": 100000000, "powerDB": -6}],
          "tvTransmitters": [{"carrierHz": 495250000, "powerDB": 0}],
          "receivers": [{"tuningHz": 100000000, "gainDB": 0}]
        }
        """.data(using: .utf8)!
        let migrated = try JSONDecoder().decode(RadioSceneSettings.self, from: legacyJSON)
        XCTAssertEqual(migrated.ambientNoiseDBmPerHz, -164, accuracy: 0.01)
        XCTAssertEqual(migrated.transmitters[0].powerDBm, 40, accuracy: 0.01)
        XCTAssertEqual(migrated.interferers[0].powerDBm, 30, accuracy: 0.01)
        XCTAssertEqual(migrated.tvTransmitters[0].powerDBm, 60, accuracy: 0.01)
        XCTAssertEqual(migrated.receivers[0].gainDB, 30, accuracy: 0.01)
        XCTAssertEqual(migrated.receivers[0].noiseFigureDB, 6, accuracy: 0.01)
        try migrated.validate()
    }

    private func goertzelMagnitude(_ samples: [Float], hz: Double, rate: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let omega = 2.0 * Double.pi * hz / rate
        let coeff = 2.0 * cos(omega)
        var s0 = 0.0, s1 = 0.0, s2 = 0.0
        for x in samples {
            s0 = Double(x) + coeff * s1 - s2
            s2 = s1
            s1 = s0
        }
        let power = s1 * s1 + s2 * s2 - coeff * s1 * s2
        return 2.0 * sqrt(max(0, power)) / Double(samples.count)
    }
}
