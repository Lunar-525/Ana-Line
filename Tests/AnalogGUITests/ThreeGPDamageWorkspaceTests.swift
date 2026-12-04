import AVFoundation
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
        try await assertPreview(damage, plays: output)
        XCTAssertEqual(damage.output?.resolution, .qvga)

        damage.togglePlayback()
        damage.showingOriginal = true
        try await assertPreview(damage, plays: source)
        XCTAssertFalse(damage.playing)
        XCTAssertEqual(damage.player.rate, 0)
        damage.showingOriginal = false
        try await assertPreview(damage, plays: output)
        XCTAssertFalse(damage.playing)
        XCTAssertEqual(damage.player.rate, 0)
        damage.deactivate()
    }

    func testSeekingPrioritizesTheRequestedRangeAndEditsKeepThePlayhead() async throws {
        guard let ffmpeg = executable("ffmpeg") else { throw XCTSkip("ffmpeg is not installed") }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("3gp-playhead-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("long.mp4")
        try run(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
                         "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=30",
                         "-t", "24", "-c:v", "libx264", "-preset", "ultrafast", source.path])

        let damage = ThreeGPDamageModel()
        damage.generation = 4
        damage.activate()
        defer { damage.deactivate() }
        try await damage.load(source, name: "long.mp4")
        damage.togglePlayback()
        damage.seek(to: 13.5)
        try await waitUntil { !damage.playback.buffered.isEmpty }
        let firstRange = try XCTUnwrap(damage.playback.buffered.first)
        XCTAssertEqual(firstRange.lowerBound, 12, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(firstRange.upperBound, 16)
        XCTAssertEqual(damage.playback.position, 13.5, accuracy: 0.05)

        damage.seek(to: 14.5)
        try await waitUntil { !damage.playback.isSeeking }
        XCTAssertTrue(damage.playback.buffered.contains { $0.contains(14.5) })
        XCTAssertEqual(damage.playback.position, 14.5, accuracy: 0.05)
        XCTAssertFalse(damage.playing)

        var stage = damage.settings(for: 2)
        stage.codec = .h263
        damage.setSettings(stage, for: 2)
        XCTAssertFalse(damage.canExport)
        XCTAssertEqual(damage.playback.position, 14.5, accuracy: 0.05)
        XCTAssertNotNil(damage.player.currentItem)
        try await waitUntil(timeout: 30) { damage.canExport }
        XCTAssertTrue(damage.canExport, damage.status)
        XCTAssertEqual(damage.output?.passes.map(\.codec), [.mpeg4, .h263, .mpeg4, .mpeg4])
        XCTAssertEqual(damage.playback.position, 14.5, accuracy: 0.15)
        if let output = damage.output {
            try await assertPreview(damage, plays: output.file.playbackURL)
        }

        damage.togglePlayback()
        try await waitUntil { damage.playback.position > 15 }
        let beforeEdit = damage.playback.position
        let visible = try XCTUnwrap(damage.player.currentItem)
        damage.settings.contrast = 1.65
        XCTAssertTrue(damage.playing)
        XCTAssertTrue(damage.player.currentItem === visible)
        try await waitUntil { damage.playback.position > beforeEdit + 0.25 }
        XCTAssertTrue(damage.canExport || damage.rendering)
        XCTAssertGreaterThan(damage.playback.position, beforeEdit + 0.25)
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

    private func assertPreview(_ damage: ThreeGPDamageModel, plays url: URL,
                               file: StaticString = #filePath, line: UInt = #line) async throws {
        try await waitUntil {
            damage.player.currentItem?.status == .readyToPlay &&
                (damage.player.currentItem?.asset as? AVURLAsset)?.url == url
        }
        XCTAssertEqual(damage.player.currentItem?.status, .readyToPlay, file: file, line: line)
        XCTAssertEqual((damage.player.currentItem?.asset as? AVURLAsset)?.url, url, file: file, line: line)
    }

    private func waitUntil(timeout: Int = 5, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(timeout)
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(15))
        }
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
