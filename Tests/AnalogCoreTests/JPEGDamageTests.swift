import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import AnalogImaging

final class JPEGDamageTests: XCTestCase {
    private func gray(_ width: Int = 64, _ height: Int = 64) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        bitmap.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private func rgb(_ image: CGImage) throws -> [Int] {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(bitmap.data).assumingMemoryBound(to: UInt8.self)
        return (0..<3).map { Int(bytes[$0]) }
    }

    func testGenerationUsesDecodedPreviousJPEGAndAccumulatesLegacyDrift() async throws {
        let source = try gray()
        let renderer = JPEGDamageRenderer()
        var settings = JPEGDamageSettings(quality: 75, scalePercent: 100)
        let first = try await renderer.render(source, settings: settings, generation: 1)
        let second = try await renderer.render(source, settings: settings, generation: 2)
        let fresh = try await JPEGDamageRenderer().render(first.image, settings: settings, generation: 1)
        XCTAssertEqual(second.jpeg, fresh.jpeg)

        let aged = try await renderer.render(source, settings: settings, generation: 12)
        let green = try rgb(aged.image)
        XCTAssertGreaterThan(green[1] - green[0], 14)
        XCTAssertGreaterThan(green[1] - green[2], 14)
        settings.greenDrift = false
        let neutral = try await renderer.render(source, settings: settings, generation: 12)
        let channels = try rgb(neutral.image)
        XCTAssertLessThanOrEqual(channels.max()! - channels.min()!, 2)
        let file = try XCTUnwrap(CGImageSourceCreateWithData(aged.jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(file) as String?, UTType.jpeg.identifier)
        let exported = try XCTUnwrap(CGImageSourceCreateImageAtIndex(file, 0, nil))
        XCTAssertEqual(try rgb(exported), green)
    }

    func testRewindSettingsAndSourceInvalidateOnlyTheRelevantCopies() async throws {
        let renderer = JPEGDamageRenderer()
        let source = try gray(200, 100)
        var settings = JPEGDamageSettings(scalePercent: 80)
        let third = try await renderer.render(source, settings: settings, generation: 3)
        XCTAssertEqual(third.image.width, 102)
        XCTAssertEqual(third.image.height, 51)
        let first = try await renderer.render(source, settings: settings, generation: 1)
        XCTAssertEqual(first.image.width, 160)
        settings.watermark = "@AnaLine"
        let marked = try await renderer.render(source, settings: settings, generation: 3)
        XCTAssertNotEqual(marked.jpeg, third.jpeg)
        settings.watermark = ""
        let reset = try await renderer.render(source, settings: settings, generation: 3)
        XCTAssertEqual(reset.jpeg, third.jpeg)

        let tiny = try await renderer.render(try gray(1, 3), settings: settings, generation: 12)
        XCTAssertEqual(tiny.image.width, 1)
        XCTAssertEqual(tiny.image.height, 1)
    }
}
