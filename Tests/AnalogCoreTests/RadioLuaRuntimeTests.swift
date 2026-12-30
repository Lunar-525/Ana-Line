import XCTest
@testable import AnalogCore

final class RadioLuaRuntimeTests: XCTestCase {
    func testBuiltinRepeaterLifecycleAndOffsetGuard() {
        let rt = RadioLuaRuntime()
        rt.load(source: RadioLuaRuntime.builtinRepeaterScript, params: [
            "squelch_dbm": -95.0,
            "snr_min_db": 6.0,
            "hang_ms": 1200.0,
            "roger_hz": 1000.0,
            "roger_ms": 120.0,
            "min_offset_hz": 100_000.0,
        ])

        // 1. Offset too small -> OFFSET_ERR, TX disabled
        let badOffset = rt.step(
            nowMs: 100,
            rx: .init(rssiDbm: -60, snrDb: 25, freqHz: 145_000_000, mode: "FM", overloaded: false, sUnits: 9),
            tx: .init(enabled: true, freqHz: 145_050_000, powerDbm: 40, mode: "FM")
        )
        XCTAssertNil(badOffset.error)
        XCTAssertEqual(badOffset.status, "OFFSET_ERR")
        XCTAssertFalse(badOffset.tx.enabled)
        XCTAssertNil(badOffset.routeAudioGain)

        // 2. Valid offset (-600 kHz), weak signal -> stays IDLE (after OFFSET_ERR, next weak frame keeps TX off)
        // First trigger REPEATING with strong signal
        let repeating = rt.step(
            nowMs: 200,
            rx: .init(rssiDbm: -70, snrDb: 20, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 9),
            tx: .init(enabled: false, freqHz: 145_000_000, powerDbm: 40, mode: "FM")
        )
        XCTAssertNil(repeating.error)
        XCTAssertEqual(repeating.status, "REPEATING")
        XCTAssertTrue(repeating.tx.enabled)
        XCTAssertEqual(repeating.routeAudioGain, 1.0)
        XCTAssertNil(repeating.beepRequest)

        // 3. Signal drops -> enters HANG, stops audio routing, fires roger beep, TX stays keyed
        let hangStart = rt.step(
            nowMs: 500,
            rx: .init(rssiDbm: -120, snrDb: -5, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 0),
            tx: repeating.tx
        )
        XCTAssertNil(hangStart.error)
        XCTAssertEqual(hangStart.status, "HANG")
        XCTAssertTrue(hangStart.tx.enabled)
        XCTAssertNil(hangStart.routeAudioGain)
        XCTAssertEqual(hangStart.beepRequest?.hz, 1000.0)
        XCTAssertEqual(hangStart.beepRequest?.ms, 120.0)

        // 4. Mid-hang (t=1000ms, hang expires at 200+1200=1400ms) -> still HANG, no second beep
        let hangMid = rt.step(
            nowMs: 1000,
            rx: .init(rssiDbm: -120, snrDb: -5, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 0),
            tx: hangStart.tx
        )
        XCTAssertEqual(hangMid.status, "HANG")
        XCTAssertTrue(hangMid.tx.enabled)
        XCTAssertNil(hangMid.beepRequest)

        // 5. Hang timer expired (t=1450ms) -> IDLE, TX unkeyed
        let idle = rt.step(
            nowMs: 1450,
            rx: .init(rssiDbm: -120, snrDb: -5, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 0),
            tx: hangMid.tx
        )
        XCTAssertEqual(idle.status, "IDLE")
        XCTAssertFalse(idle.tx.enabled)
        XCTAssertNil(idle.routeAudioGain)
    }

    func testLiveParamUpdatesAffectRepeaterSquelch() {
        let rt = RadioLuaRuntime()
        rt.load(source: RadioLuaRuntime.builtinRepeaterScript, params: ["squelch_dbm": -95.0, "snr_min_db": 6.0])

        let open = rt.step(
            nowMs: 100,
            rx: .init(rssiDbm: -80, snrDb: 15, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 7),
            tx: .init(enabled: false, freqHz: 145_000_000, powerDbm: 40, mode: "FM")
        )
        XCTAssertEqual(open.status, "REPEATING")

        // Tighten squelch dynamically to -70 dBm without reloading script
        rt.updateParams(["squelch_dbm": -70.0, "snr_min_db": 6.0, "hang_ms": 500.0])
        let closed = rt.step(
            nowMs: 200,
            rx: .init(rssiDbm: -80, snrDb: 15, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 7),
            tx: open.tx
        )
        XCTAssertEqual(closed.status, "HANG")
    }

    func testTopLevelLocalsPersistAcrossSteps() {
        let rt = RadioLuaRuntime()
        rt.load(source: """
        local count = 0
        function on_rx_frame(rx, tx, radio)
          count = count + 1
          radio.set_status("CNT_" .. tostring(count))
        end
        """)
        let rx = RadioLuaRuntime.RXSnapshot(rssiDbm: -100, snrDb: 0, freqHz: 100e6, mode: "FM", overloaded: false, sUnits: 0)
        let tx = RadioLuaRuntime.TXControl(enabled: false, freqHz: 101e6, powerDbm: 30, mode: "FM")
        XCTAssertEqual(rt.step(nowMs: 0, rx: rx, tx: tx).status, "CNT_1")
        XCTAssertEqual(rt.step(nowMs: 20, rx: rx, tx: tx).status, "CNT_2")
    }

    func testCWBeaconPeriodicKeying() {
        let rt = RadioLuaRuntime()
        rt.load(source: RadioLuaRuntime.builtinCWBeaconScript, params: ["interval_ms": 5000.0, "tx_ms": 1000.0])
        let rx = RadioLuaRuntime.RXSnapshot(rssiDbm: -120, snrDb: 0, freqHz: 14_100_000, mode: "CW", overloaded: false, sUnits: 0)
        let tx0 = RadioLuaRuntime.TXControl(enabled: false, freqHz: 14_100_000, powerDbm: 37, mode: "CW")

        let s1 = rt.step(nowMs: 0, rx: rx, tx: tx0)
        XCTAssertEqual(s1.status, "BEACON_TX")
        XCTAssertTrue(s1.tx.enabled)

        let s2 = rt.step(nowMs: 500, rx: rx, tx: s1.tx)
        XCTAssertTrue(s2.tx.enabled)

        let s3 = rt.step(nowMs: 1100, rx: rx, tx: s2.tx)
        XCTAssertEqual(s3.status, "BEACON_WAIT")
        XCTAssertFalse(s3.tx.enabled)

        let s4 = rt.step(nowMs: 5100, rx: rx, tx: s3.tx)
        XCTAssertEqual(s4.status, "BEACON_TX")
        XCTAssertTrue(s4.tx.enabled)
    }

    func testSandboxBudgetStopsInfiniteLoop() {
        let rt = RadioLuaRuntime()
        rt.load(source: """
        function on_rx_frame(rx, tx, radio)
          while true do end
        end
        """)
        let rx = RadioLuaRuntime.RXSnapshot(rssiDbm: -80, snrDb: 10, freqHz: 145_600_000, mode: "FM", overloaded: false, sUnits: 5)
        let tx = RadioLuaRuntime.TXControl(enabled: false, freqHz: 145_000_000, powerDbm: 40, mode: "FM")
        let res = rt.step(nowMs: 0, rx: rx, tx: tx)
        XCTAssertEqual(res.status, "LUA_ERR")
        XCTAssertNotNil(res.error)
    }
}
