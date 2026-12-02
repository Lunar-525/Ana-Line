import XCTest
import SwiftUI
import AnalogImaging
@testable import AnalogGUI

@MainActor
final class JPEGDamageWorkspaceTests: XCTestCase {
    func testReopeningAndRapidEditsPresentOnlyTheLatestGeneration() async throws {
        let damage = JPEGDamageModel()
        let input = swatch(.gray, width: 100, height: 50)
        damage.useSharedSource(input, name: "Source")
        damage.activate()
        damage.generation = 11
        damage.deactivate()
        XCTAssertFalse(damage.canExport)
        damage.activate()
        damage.select(.chat)
        damage.generation = 2
        XCTAssertFalse(damage.canExport)
        let result = try await renderedCopy(of: damage)
        XCTAssertEqual(result.generation, 2)
        XCTAssertTrue(damage.canExport)
        damage.deactivate()
        damage.activate()
        XCTAssertTrue(damage.canExport)
        XCTAssertEqual(damage.copy?.jpeg, result.jpeg)
    }

    func testReplacingTheSharedSourceRebuildsTheCopy() async throws {
        let damage = JPEGDamageModel()
        damage.generation = 1
        damage.activate()
        damage.useSharedSource(swatch(.systemRed, width: 100, height: 50), name: "First")
        let first = try await renderedCopy(of: damage)
        XCTAssertEqual(first.image.width, 92)
        XCTAssertEqual(first.image.height, 46)

        damage.useSharedSource(swatch(.systemBlue, width: 60, height: 30), name: "Second")
        let second = try await renderedCopy(of: damage)
        XCTAssertEqual(second.image.width, 55)
        XCTAssertEqual(second.image.height, 28)
        XCTAssertNotEqual(second.jpeg, first.jpeg)
        XCTAssertTrue(damage.status.hasPrefix("Second"), damage.status)
        damage.deactivate()
    }

    func testLoadingAnImageInAnotherModeRefreshesJPEG() async throws {
        _ = NSApplication.shared
        let model = PreviewModel()
        model.jpegDamage.generation = 1
        let first = try temporaryImage(width: 80, height: 40, color: .systemRed)
        let second = try temporaryImage(width: 120, height: 60, color: .systemBlue)
        defer {
            try? FileManager.default.removeItem(at: first)
            try? FileManager.default.removeItem(at: second)
        }

        model.tool = .jpegDamage
        model.load(first)
        try await waitUntil { !model.busy && !model.jpegDamage.rendering }
        XCTAssertEqual(model.original?.size.width, 80)
        XCTAssertEqual(model.jpegDamage.original?.size.width, 80)

        // Loading the next image in a different mode must replace the source
        // the JPEG panel uses as well.
        model.tool = .film
        model.load(second)
        try await waitUntil { !model.busy && !model.jpegDamage.rendering }
        XCTAssertEqual(model.original?.size.width, 120)
        XCTAssertEqual(model.jpegDamage.original?.size.width, 120)

        model.tool = .jpegDamage
        try await waitUntil { !model.jpegDamage.rendering && model.jpegDamage.copy != nil }
        XCTAssertEqual(model.jpegDamage.copy?.image.width, 110)
    }

    private func swatch(_ color: NSColor, width: Int, height: Int) -> NSImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(color.cgColor)
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context?.makeImage() else {
            return NSImage(size: NSSize(width: width, height: height))
        }
        return NSImage(cgImage: image, size: NSSize(width: width, height: height))
    }

    private func renderedCopy(of damage: JPEGDamageModel) async throws -> JPEGDamageRenderer.Copy {
        try await waitUntil { !damage.rendering && damage.copy != nil }
        return try XCTUnwrap(damage.copy, damage.status)
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while !condition() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func temporaryImage(width: Int, height: Int, color: NSColor) throws -> URL {
        let image = swatch(color, width: width, height: height)
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("jpeg-source-\(UUID().uuidString).png")
        try png.write(to: url, options: .atomic)
        return url
    }
}
