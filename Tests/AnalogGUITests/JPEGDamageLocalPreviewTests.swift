import XCTest
import SwiftUI
@testable import AnalogGUI

@MainActor
final class JPEGDamageLocalPreviewTests: XCTestCase {
    func testDesignInWorkspace() async throws {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let model = PreviewModel()
        model.started = true
        model.tool = .jpegDamage
        model.load(root.appendingPathComponent("Assets/bliss.jpg"))
        let deadline = ContinuousClock.now + .seconds(30)
        while (model.busy || model.jpegDamage.rendering) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(model.jpegDamage.copy)
        let green = try XCTUnwrap(NSColor(EditingTool.jpegDamage.logoAccentColor).usingColorSpace(.sRGB))
        XCTAssertEqual(green.redComponent, 126.0 / 255, accuracy: 0.001)
        XCTAssertEqual(green.greenComponent, 235.0 / 255, accuracy: 0.001)
        XCTAssertEqual(green.blueComponent, 102.0 / 255, accuracy: 0.001)
        let view = ContentView(languageStore: LanguageStore(), model: model)
            .frame(width: 1200, height: 820)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1200, height: 820),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(1000))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let bytes = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try bytes.write(to: root.appendingPathComponent("build/JPEG-Damage-preview.png"), options: .atomic)
    }
}
