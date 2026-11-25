import XCTest
import SwiftUI
import AppKit
import AnalogImaging
@testable import AnalogGUI

@MainActor
final class TVCablePanelTests: XCTestCase {
    private func wheel(_ delta: Int32, shift: Bool = false, precise: Bool = false, momentum: Bool = false) throws -> NSEvent {
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line,
            wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0))
        if shift { event.flags = .maskShift }
        if precise { event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
        if momentum { event.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
        return try XCTUnwrap(NSEvent(cgEvent: event))
    }

    func testConnectionStatusFollowsSignalBearingLinesAndBypass() {
        var cable = TVCableSettings(kind: .component)
        XCTAssertEqual(cable.connectionStatus, .connected)
        cable.lines[1].connected = false
        XCTAssertEqual(cable.connectionStatus, .partial)
        cable.lines[0].connected = false
        XCTAssertEqual(cable.connectionStatus, .disconnected)
        cable.kind = .off
        XCTAssertEqual(cable.connectionStatus, .bypassed)
        for kind in [TVCableSettings.Kind.av, .bnc, .sVideo] {
            cable.kind = kind
            XCTAssertEqual(cable.connectionStatus, .connected)
            cable.lines[0].connected = false
            XCTAssertEqual(cable.connectionStatus, .disconnected)
        }
    }

    func testFaderWheelFineAdjustmentKeyboardResetAndAccessibility() throws {
        let fader = TVNativeCableFader.Fader()
        fader.minValue = 50; fader.maxValue = 100; fader.doubleValue = 75
        fader.reset = 75; fader.increment = 1; fader.unit = "Ω"
        fader.scrollWheel(with: try wheel(1))
        XCTAssertEqual(fader.doubleValue, 76)
        fader.scrollWheel(with: try wheel(-1, shift: true))
        XCTAssertEqual(fader.doubleValue, 75.9, accuracy: 1e-8)
        fader.scrollWheel(with: try wheel(100, momentum: true))
        XCTAssertEqual(fader.doubleValue, 75.9, accuracy: 1e-8)
        fader.setPosition(1000); XCTAssertEqual(fader.doubleValue, 100)
        XCTAssertTrue(fader.accessibilityPerformDecrement())
        XCTAssertEqual(fader.doubleValue, 99)
        XCTAssertEqual(fader.accessibilityValueDescription(), "99 Ω")
        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
            isARepeat: false, keyCode: 125))
        fader.keyDown(with: down); XCTAssertEqual(fader.doubleValue, 98)
        let doubleClick = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        fader.mouseDown(with: doubleClick); XCTAssertEqual(fader.doubleValue, 75)
        for _ in 0..<7 { fader.scrollWheel(with: try wheel(1, precise: true)) }
        XCTAssertEqual(fader.doubleValue, 75)
        fader.scrollWheel(with: try wheel(1, precise: true)); XCTAssertEqual(fader.doubleValue, 76)
        fader.isEnabled = false
        fader.setPosition(50)
        XCTAssertFalse(fader.accessibilityPerformIncrement())
        XCTAssertEqual(fader.doubleValue, 76)
    }

    func testNativeCableColumnSnapshots() async throws {
        guard ProcessInfo.processInfo.environment["ANALINE_CAPTURE_CABLE"] == "1" else {
            throw XCTSkip("Opt-in native cable layout verification")
        }
        _ = NSApplication.shared
        let model = PreviewModel()
        let original = model.cableSettings
        defer { model.cableSettings = original }
        model.cableSettings = TVCableSettings(kind: .component, cableImpedance: 50)
        model.cableSettings.lines[1].connected = false
        model.cableSettings.lines[2].connectorImpedance = 100
        model.cableSettings.interferences = TVCableSettings.Interference.Kind.allCases.map { .init(kind: $0) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: 410, height: 410),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); window.contentView = nil; window.close() }
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews)
        }
        func capture(_ name: String) throws {
            let view = try XCTUnwrap(window.contentView)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: root.appendingPathComponent("build/\(name).png"))
        }
        for width in [309, 376] {
            window.contentView = NSHostingView(rootView: TVCableColumn(model: model)
                .padding(16).frame(width: CGFloat(width + 32), height: 402)
                .background(Color(white: 0.06)))
            window.setContentSize(NSSize(width: width + 32, height: 402)); window.orderFront(nil)
            try await Task.sleep(for: .milliseconds(200))
            try capture("tv-cable-fixed-\(width)-top")
            let scroll = try XCTUnwrap(scrollViews(try XCTUnwrap(window.contentView)).first)
            let document = try XCTUnwrap(scroll.documentView)
            let bottom = max(0, document.bounds.height - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: document.isFlipped ? bottom : 0))
            scroll.reflectScrolledClipView(scroll.contentView)
            try await Task.sleep(for: .milliseconds(100))
            try capture("tv-cable-fixed-\(width)-bottom")
        }
        model.cableSettings.kind = .off
        try await Task.sleep(for: .milliseconds(100))
        try capture("tv-cable-fixed-bypass")
    }
}
