import XCTest
import AnalogImaging

final class TVCableSyncTests: XCTestCase {
    func testHealthyCableIsLockedAndCentred() {
        let state = TVCableSyncRenderer.state(settings: TVCableSettings(kind: .av),
            height: 16, frameIndex: 3)
        XCTAssertTrue(state.locked)
        XCTAssertEqual(state.verticalOffset, 0)
        XCTAssertEqual(state.rowOffsets, Array(repeating: 0, count: 16))
    }

    func testBadCableLosesLockAndOffsetsRows() {
        var settings = TVCableSettings(kind: .av)
        settings.cableHealth = 0.05
        settings.lines[0].connectorHealth = 0.1
        settings.lines[0].tightness = 0.1
        let state = TVCableSyncRenderer.state(settings: settings, height: 16, frameIndex: 5)
        XCTAssertFalse(state.locked)
        XCTAssertTrue(state.rowOffsets.contains { $0 != 0 })
    }

    func testPLLRecoversAndLosesLock() {
        let pll = TVCableSyncPLL()
        var bad = TVCableSettings(kind: .av)
        bad.cableHealth = 0.05
        bad.lines[0].connectorHealth = 0.1
        bad.lines[0].tightness = 0.1
        for _ in 0..<20 { _ = pll.update(settings: bad, height: 8) }
        let lost = pll.update(settings: bad, height: 8)
        XCTAssertLessThan(lost.lock, 0.5)
        for _ in 0..<30 { _ = pll.update(settings: TVCableSettings(kind: .av), height: 8) }
        let recovered = pll.update(settings: TVCableSettings(kind: .av), height: 8)
        XCTAssertGreaterThan(recovered.lock, 0.9)
    }

    func testFrameIndexDoesNotDependOnRepeatedRendersAndSeek() {
        var settings = TVCableSettings(kind: .av)
        settings.cableHealth = 0.08
        settings.lines[0].tightness = 0.1
        let pll = TVCableSyncPLL()
        let first = pll.update(settings: settings, height: 576, frameIndex: 40)
        XCTAssertEqual(pll.update(settings: settings, height: 576, frameIndex: 40), first)
        _ = pll.update(settings: settings, height: 576, frameIndex: 41)
        XCTAssertEqual(pll.update(settings: settings, height: 576, frameIndex: 40), first)
        pll.reset()
        var sequential = TVCableSyncState()
        for index in 0...40 {
            sequential = pll.update(settings: settings, height: 576, frameIndex: Int64(index))
        }
        XCTAssertEqual(sequential.rowOffsets, first.rowOffsets)
        XCTAssertEqual(sequential.verticalOffset, first.verticalOffset)
        XCTAssertEqual(sequential.lock, first.lock, accuracy: 1e-12)
    }

    func testPausedEditsReplaceRatherThanAdvanceTheFrame() {
        var settings = TVCableSettings(kind: .av)
        let pll = TVCableSyncPLL()
        _ = pll.update(settings: settings, height: 32, frameIndex: 100)
        settings.cableHealth = 0.1
        let edited = pll.update(settings: settings, height: 32, frameIndex: 100)
        XCTAssertEqual(pll.update(settings: settings, height: 32, frameIndex: 100), edited)
        settings.cableHealth = 1
        let healthy = pll.update(settings: settings, height: 32, frameIndex: 100)
        XCTAssertTrue(healthy.locked)
        XCTAssertEqual(healthy.rowOffsets, [Int](repeating: 0, count: 32))
    }

    func testResetCanExplicitlyStartUnlocked() {
        let pll = TVCableSyncPLL()
        pll.reset(locked: false)
        let state = pll.update(settings: TVCableSettings(kind: .av), height: 8, frameIndex: 0)
        XCTAssertEqual(state.lock, 0.28, accuracy: 1e-12)
        XCTAssertFalse(state.locked)
    }

    func testRendererShiftsImage() {
        let width = 4, height = 2
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for x in 0..<width { rgb[x] = SIMD3(Float(x), Float(x), Float(x)) }
        var state = TVCableSyncState(rowOffsets: [0, 1], verticalOffset: 0)
        state.lock = 0.3
        let shifted = TVCableSyncRenderer.apply(rgb, width: width, height: height, state: state)
        XCTAssertEqual(shifted[width + 0], rgb[width + 1])
        XCTAssertEqual(shifted[width + 3], rgb[width + 0])
    }
}
