import XCTest
import SwiftUI
import AnalogImaging
@testable import AnalogGUI

@MainActor
final class ThreeGPDamageWorkspaceTests: XCTestCase {
    func testPresetAppliesResolutionAndGeneration() {
        let damage = ThreeGPDamageModel()
        damage.select(.mms)
        XCTAssertEqual(damage.settings.resolution, .qcif)
        XCTAssertEqual(damage.generation, 2)
        XCTAssertTrue(damage.isSelected(.mms))
        damage.select(.loop)
        XCTAssertEqual(damage.settings.codec, .h264)
        XCTAssertEqual(damage.generation, 5)
        XCTAssertTrue(damage.isSelected(.loop))
    }

    func testLoadedClipBecomesAnExportableGeneration() async throws {
        guard let ffmpeg = executable("ffmpeg") else {
            throw XCTSkip("ffmpeg is not installed")
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("3gp-workspace-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("clip.mp4")
        try run(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
                         "-f", "lavfi", "-i", "testsrc2=size=320x240:rate=30",
                         "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100",
                         "-t", "1", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                         "-c:a", "aac", "-shortest", source.path])

        let damage = ThreeGPDamageModel()
        damage.activate()
        try await damage.load(source, name: "clip.mp4")
        let deadline = ContinuousClock.now + .seconds(30)
        while (damage.rendering || damage.outputURL == nil) && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        let output = try XCTUnwrap(damage.outputURL, damage.status)
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.path))
        XCTAssertTrue(damage.canExport)
        XCTAssertEqual(damage.settings.resolution, .qvga)
        XCTAssertEqual(damage.generation, 1)
        XCTAssertTrue(damage.status.contains("Transcode 1"), damage.status)
        XCTAssertTrue(damage.playing)
        let item = damage.player.currentItem
        let ready = ContinuousClock.now + .seconds(5)
        while item?.status != .readyToPlay && ContinuousClock.now < ready {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(item?.status, .readyToPlay)
        damage.deactivate()
    }

    func testWorkspaceRendersWithTheDesignedWordmark() async throws {
        guard let ffmpeg = executable("ffmpeg") else {
            throw XCTSkip("ffmpeg is not installed")
        }
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("3gp-preview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let clip = directory.appendingPathComponent("clip.mp4")
        try run(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
                         "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30",
                         "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100",
                         "-t", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p",
                         "-c:a", "aac", "-shortest", clip.path])

        let model = PreviewModel()
        model.started = true
        model.tool = .threeGP
        model.load(clip)
        let deadline = ContinuousClock.now + .seconds(30)
        while (model.busy || model.threeGP.rendering || model.threeGP.outputURL == nil)
            && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertNotNil(model.threeGP.outputURL)

        let view = ContentView(languageStore: LanguageStore(), model: model)
            .frame(width: 1200, height: 900)
            .environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1200, height: 900),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(1500))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: root.appendingPathComponent("build/3GP-Damage-preview.png"), options: .atomic)
    }

    private func executable(_ name: String) -> URL? {
        let path = ProcessInfo.processInfo.environment["PATH", default: "/usr/bin:/bin:/usr/sbin:/sbin"]
        let directories = path.split(separator: ":").map(String.init)
            + ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin"]
        for directory in directories {
            let url = URL(fileURLWithPath: directory).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    private func run(_ executable: URL, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
    }
}
