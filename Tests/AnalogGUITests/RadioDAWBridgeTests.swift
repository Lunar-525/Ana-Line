import XCTest
@testable import AnalogGUI
import AnalogCore
import CRadioDAW

final class RadioDAWBridgeTests: XCTestCase {
    func testRingBufferPushPopAndAutomationSync() {
        let io = RadioDAWIO()
        XCTAssertTrue(io.ensureOpen())
        io.setActive(true)
        defer { io.setActive(false) }

        var fd: Int32 = -1
        guard let shm = radio_daw_shm_open(0, &fd) else {
            XCTFail("Expected client to attach to existing SHM")
            return
        }
        defer { radio_daw_shm_close(shm, fd, 0) }

        // Simulate TX plugin on slot 0 pushing audio + automation
        let now = radio_daw_now_ns()
        let count = 1024
        let testL = (0..<count).map { Float(sin(2.0 * .pi * 440.0 * Double($0) / 48_000.0)) }
        let testR = (0..<count).map { Float(cos(2.0 * .pi * 880.0 * Double($0) / 48_000.0)) }

        withUnsafeMutablePointer(to: &shm.pointee.tx) { ptr in
            ptr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                radio_daw_ring_reset(&slots[0].audio)
                radio_daw_atomic_store_i64(&slots[0].pluginHeartbeatNs, now)
                testL.withUnsafeBufferPointer { lBuf in
                    testR.withUnsafeBufferPointer { rBuf in
                        let written = radio_daw_ring_push(&slots[0].audio, lBuf.baseAddress, rBuf.baseAddress, Int32(count))
                        XCTAssertEqual(written, Int32(count))
                    }
                }

                // Set carrier coarse=145 MHz, fine=+125 kHz -> 145.125 MHz, power=55 dBm, FM dev=12 kHz
                slots[0].dawParams.carrierCoarseMHz = 145.0
                slots[0].dawParams.carrierFineKHz = 125.0
                slots[0].dawParams.powerDBm = 55.0
                slots[0].dawParams.fmDeviationHz = 12_000.0
                slots[0].dawParams.antenna.azimuthDeg = 135.0
                let maskLo: UInt64 =
                    (1 << UInt64(RADIO_DAW_TX_BIT_CARRIER_COARSE_MHZ.rawValue)) |
                    (1 << UInt64(RADIO_DAW_TX_BIT_CARRIER_FINE_KHZ.rawValue)) |
                    (1 << UInt64(RADIO_DAW_TX_BIT_POWER_DBM.rawValue)) |
                    (1 << UInt64(RADIO_DAW_TX_BIT_FM_DEVIATION.rawValue)) |
                    (1 << UInt64(RADIO_DAW_TX_BIT_ANT_AZIMUTH.rawValue))
                radio_daw_atomic_store_u64(&slots[0].dirtyMaskLo, maskLo)
            }
        }

        // Verify TX audio pop
        let popped = io.popTXAudio(slot: 0, count: count)
        XCTAssertNotNil(popped)
        XCTAssertEqual(popped?.left.count, count)
        XCTAssertEqual(popped?.right?.count, count)
        XCTAssertEqual(popped!.left[100], testL[100], accuracy: 1e-6)
        XCTAssertEqual(popped!.right![100], testR[100], accuracy: 1e-6)

        // Verify TX automation applied without clobbering untouched parameters
        var settings = RadioSceneSettings.defaultScene()
        let originalHeight = settings.transmitters[0].heightM
        let (changedTX, changedRX) = io.pullAutomation(into: &settings)
        XCTAssertEqual(changedTX, [0])
        XCTAssertTrue(changedRX.isEmpty)
        XCTAssertEqual(settings.transmitters[0].carrierHz, 145_125_000.0, accuracy: 1.0)
        XCTAssertEqual(settings.transmitters[0].powerDBm, 55.0, accuracy: 1e-4)
        XCTAssertEqual(settings.transmitters[0].parameters.fm.deviationHz, 12_000.0, accuracy: 1.0)
        XCTAssertEqual(settings.transmitters[0].antenna.azimuthDegrees, 135.0, accuracy: 1e-4)
        XCTAssertEqual(settings.transmitters[0].heightM, originalHeight, accuracy: 1e-6)

        // Simulate RX plugin on slot 0 receiving audio from AnaLine
        withUnsafeMutablePointer(to: &shm.pointee.rx) { ptr in
            ptr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                radio_daw_ring_reset(&slots[0].audio)
                radio_daw_atomic_store_i64(&slots[0].pluginHeartbeatNs, now)
            }
        }
        io.pushRXAudio(slot: 0, left: testL, right: testR, levelDB: -12.5, overloaded: true, enabled: true)

        var rxOutL = [Float](repeating: 0, count: count)
        var rxOutR = [Float](repeating: 0, count: count)
        withUnsafeMutablePointer(to: &shm.pointee.rx) { ptr in
            ptr.withMemoryRebound(to: RadioDAWRXSlot.self, capacity: Int(RADIO_DAW_MAX_RX)) { slots in
                XCTAssertEqual(slots[0].hostLevelDB, -12.5, accuracy: 1e-4)
                XCTAssertEqual(slots[0].hostOverloaded, 1)
                rxOutL.withUnsafeMutableBufferPointer { lBuf in
                    rxOutR.withUnsafeMutableBufferPointer { rBuf in
                        let read = radio_daw_ring_pop(&slots[0].audio, lBuf.baseAddress, rBuf.baseAddress, Int32(count), 4096)
                        XCTAssertEqual(read, Int32(count))
                    }
                }
                // Clear synthetic heartbeats
                radio_daw_atomic_store_i64(&slots[0].pluginHeartbeatNs, 0)
            }
        }
        withUnsafeMutablePointer(to: &shm.pointee.tx) { ptr in
            ptr.withMemoryRebound(to: RadioDAWTXSlot.self, capacity: Int(RADIO_DAW_MAX_TX)) { slots in
                radio_daw_atomic_store_i64(&slots[0].pluginHeartbeatNs, 0)
            }
        }

        XCTAssertEqual(rxOutL[200], testL[200], accuracy: 1e-6)
        XCTAssertEqual(rxOutR[200], testR[200], accuracy: 1e-6)
    }

    @MainActor
    func testEnvironmentModeDAWActivationAndRestore() {
        let model = RadioSceneModel()
        XCTAssertEqual(model.environmentMode, .local)
        XCTAssertTrue(model.environmentMode.usesLocalRF)
        XCTAssertFalse(model.daw.active)

        model.muted = false
        model.setEnvironmentMode(.daw)
        XCTAssertEqual(model.environmentMode, .daw)
        XCTAssertTrue(model.environmentMode.usesLocalRF)
        XCTAssertTrue(model.daw.active)
        XCTAssertTrue(model.muted)

        model.setEnvironmentMode(.local)
        XCTAssertEqual(model.environmentMode, .local)
        XCTAssertFalse(model.daw.active)
        XCTAssertFalse(model.muted)
        model.pause()
    }
}
