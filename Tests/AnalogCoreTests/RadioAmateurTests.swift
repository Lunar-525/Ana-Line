import XCTest
@testable import AnalogCore

final class RadioAmateurTests: XCTestCase {
    func testAmateurProfilesRoundTripThroughSSB() throws {
        let profiles: [(mode: RadioSceneMode, seconds: Int)] = [
            (.ft8, 17), (.ft4, 9), (.wspr, 122), (.jt65, 62), (.jt9, 62), (.js8, 54),
            (.olivia, 42), (.contestia, 30), (.mfsk16, 14), (.mt63, 30),
            (.hellschreiber, 12), (.thor, 15), (.dominoex, 15)
        ]
        for profile in profiles {
            var settings = RadioAmateurSettings()
            settings[profile.mode] = profile.mode == .wspr ? "K1ABC FN42 30" : "CQ K1ABC FN42"
            var tx = try RadioAmateurTransmitter(mode: profile.mode, settings: settings)
            var rx = try RadioAmateurReceiver(mode: profile.mode)
            // Non-divisible block length exercises the streaming resampler.
            let block = 2047
            for _ in 0..<(profile.seconds * 48_000 + block - 1) / block {
                let iq = try tx.transmit(count: block)
                _ = try rx.receive(iq)
            }
            rx.finishDecoding()
            if profile.mode == .hellschreiber {
                XCTAssertEqual(rx.decoded.raster.count % 14, 0)
                XCTAssertTrue(rx.decoded.raster.contains { $0 > 127 })
            } else {
                XCTAssertTrue(rx.decoded.text.contains(settings[profile.mode]),
                              "\(profile.mode.rawValue) decoded \(rx.decoded.text)")
            }
        }
    }

    func testDefaultAmateurMessagesThroughRadioScene() throws {
        let intervals: [(RadioSceneMode, Int)] = [
            (.ft8, 18), (.ft4, 10), (.wspr, 124), (.jt65, 64), (.jt9, 64), (.js8, 58),
            (.olivia, 60), (.contestia, 40), (.mfsk16, 20), (.mt63, 42),
            (.hellschreiber, 10), (.thor, 20), (.dominoex, 20)
        ]
        for (mode, seconds) in intervals {
            var settings = RadioSceneSettings.defaultScene()
            settings.transmitters = Array(settings.transmitters.prefix(1))
            settings.receivers = Array(settings.receivers.prefix(1))
            settings.transmitters[0].mode = mode
            settings.receivers[0].mode = mode
            let id = settings.receivers[0].id
            var engine = RadioSceneEngine()
            var result = RadioAmateurSnapshot()
            let expected = mode.defaultAmateurMessage
            for block in 0..<(seconds * 48_000 / 1024) {
                let reception = try XCTUnwrap(engine.process([:], count: 1024, settings: settings,
                                                             measure: false).receptions[id])
                result = try XCTUnwrap(reception.amateurDecode)
                if result.text.contains(expected) || result.raster.contains(where: { $0 > 127 }) {
                    print("RADIO DEFAULT \(mode.rawValue) \(Double(block * 1_024) / 48_000) s")
                    break
                }
            }
            if mode.amateurSlotSeconds != nil && !result.text.contains(expected) {
                for _ in 0..<35 {
                    Thread.sleep(forTimeInterval: 0.1)
                    let trailing = try engine.process([:], count: 8192, settings: settings, measure: false)
                    result = try XCTUnwrap(trailing.receptions[id]?.amateurDecode)
                    if result.text.contains(expected) { break }
                }
            }
            if mode == .hellschreiber {
                XCTAssertTrue(result.raster.contains { $0 > 127 }, mode.rawValue)
            } else {
                XCTAssertTrue(result.text.contains(expected), "\(mode.rawValue) decoded \(result.text)")
            }
        }
    }

    func testFourReceiversDecodeDifferentAmateurModesInOneScene() throws {
        var settings = RadioSceneSettings()
        let modes: [RadioSceneMode] = [.ft4, .contestia, .hellschreiber, .dominoex]
        for (index, mode) in modes.enumerated() {
            var tx = RadioSceneTX()
            tx.enabled = true
            tx.carrierHz = 14_100_000 + Double(index) * 35_000
            tx.mode = mode
            settings.transmitters.append(tx)
            var rx = RadioSceneRX()
            rx.tuningHz = tx.carrierHz
            rx.mode = mode
            settings.receivers.append(rx)
        }

        var engine = RadioSceneEngine()
        var decoded: Set<RadioSceneMode> = []
        for block in 0..<750 {
            let frame = try engine.process([:], count: 1024, settings: settings, measure: block % 4 == 0)
            for rx in settings.receivers {
                let result = try XCTUnwrap(frame.receptions[rx.id]?.amateurDecode)
                if result.text.contains(rx.mode.defaultAmateurMessage) || result.raster.contains(where: { $0 > 127 }) {
                    decoded.insert(rx.mode)
                }
            }
            if decoded.count == modes.count { break }
        }
        XCTAssertEqual(decoded, Set(modes))
    }

    func testPSK125AndFT4ThroughScene() throws {
        var settings = RadioSceneSettings.defaultScene()
        settings.ambientNoiseDBmPerHz = -200
        settings.transmitters = Array(settings.transmitters.prefix(1))
        settings.receivers = Array(settings.receivers.prefix(1))
        settings.transmitters[0].enabled = true
        settings.receivers[0].enabled = true
        settings.transmitters[0].carrierHz = 14_080_000
        settings.receivers[0].tuningHz = 14_080_000
        let id = settings.receivers[0].id
        let block = 2048
        for mode in [RadioSceneMode.psk125, .ft4] {
            settings.transmitters[0].mode = mode
            settings.receivers[0].mode = mode
            settings.transmitters[0].parameters.psk31.text = "CQ K1ABC FN42 "
            var scene = RadioSceneEngine()
            var text = ""
            for _ in 0..<(48_000 * (mode == .ft4 ? 15 : 4) / block) {
                let reception = try XCTUnwrap(scene.process([:], count: block, settings: settings,
                                                            measure: false).receptions[id])
                text = (mode == .ft4 ? reception.amateurDecode?.text : reception.psk31Decode?.text) ?? ""
                if text.contains("K1ABC FN42") { break }
            }
            XCTAssertTrue(text.contains("K1ABC FN42"), "\(mode.rawValue) decoded \(text)")
        }
    }

    func testLateFT4ReceiverJoinsSceneClock() throws {
        var settings = RadioSceneSettings()
        settings.ambientNoiseDBmPerHz = -200
        var tx = RadioSceneTX()
        tx.mode = .ft4
        tx.carrierHz = 14_080_000
        tx.enabled = true
        settings.transmitters = [tx]
        var rx = RadioSceneRX()
        rx.mode = .am
        rx.tuningHz = tx.carrierHz
        rx.enabled = true
        settings.receivers = [rx]

        var scene = RadioSceneEngine()
        let block = 2048
        for _ in 0..<(4 * 48_000 / block) {
            _ = try scene.process([:], count: block, settings: settings, measure: false)
        }
        rx.mode = .ft4
        settings.receivers = [rx]
        var text = ""
        for _ in 0..<(14 * 48_000 / block) {
            let frame = try scene.process([:], count: block, settings: settings, measure: false)
            text = frame.receptions[rx.id]?.amateurDecode?.text ?? ""
            if text.contains("CQ K1ABC FN42") { break }
        }
        XCTAssertTrue(text.contains("CQ K1ABC FN42"), "Late FT4 receiver decoded \(text)")
    }

    func testAmateurMessagesValidateAndPersistPerMode() throws {
        var settings = RadioAmateurSettings()
        settings[.wspr] = "K1ABC FN42 30"
        settings[.js8] = "HELLO"
        let recovered = try JSONDecoder().decode(RadioAmateurSettings.self,
                                                 from: JSONEncoder().encode(settings))
        XCTAssertEqual(recovered, settings)
        XCTAssertEqual(recovered[.jt9], "")
        XCTAssertTrue(RadioAmateurSettings.accepts(settings[.wspr], for: .wspr))
        XCTAssertFalse(RadioAmateurSettings.accepts(settings[.js8], for: .wspr))
    }

}
