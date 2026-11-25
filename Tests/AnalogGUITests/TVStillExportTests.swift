import AppKit
import ImageIO
import XCTest
@testable import AnalogGUI

@MainActor
final class TVStillExportTests: XCTestCase {
    func testWritesPNGAtFourTimesSquarePixelSize() throws {
        let preview = try makePreview()
        let result = try TVStillExport.render(preview, crt: nil)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("still.png")

        try TVStillExport.writePNG(result, to: url)

        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.png")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, 768 * 4)
        XCTAssertEqual(decoded.height, 576 * 4)
    }

    func testCRTStillPreservesFrameOrientationAndAddsPhosphorMask() throws {
        let renderer = TVCRTDisplay.Renderer()
        guard renderer.available else { throw XCTSkip("CRT rendering unavailable") }
        let preview = try makePreview()
        renderer.update(image: preview, hdr: false, brightness: 1, automaticBrightness: false,
            scanlines: 0, crtLines: 240, maskStrength: 0.8, maxLines: 576,
            maskType: TVCRTMaskType.apertureGrille.rawValue)

        let cg = try TVStillExport.render(preview, crt: renderer)
        let crt = NSBitmapImageRep(cgImage: cg)
        XCTAssertEqual(cg.width, 768 * 4)
        XCTAssertEqual(cg.height, 576 * 4)
        let plain = NSBitmapImageRep(cgImage: try TVStillExport.render(preview, crt: nil))
        let x = cg.width / 2
        let y = cg.height / 4
        for row in [y, cg.height - y] {
            let expected = try XCTUnwrap(plain.colorAt(x: x, y: row))
            let colors = try (x..<(x + 36)).map { try XCTUnwrap(crt.colorAt(x: $0, y: row)) }
            let red = colors.map(\.redComponent).max() ?? 0
            let blue = colors.map(\.blueComponent).max() ?? 0
            XCTAssertEqual(red > blue, expected.redComponent > expected.blueComponent)
            let active = red > blue ? colors.map(\.redComponent) : colors.map(\.blueComponent)
            XCTAssertGreaterThan((active.max() ?? 0) - (active.min() ?? 0), 0.3)
        }
    }

    private func makePreview() throws -> NSImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 720, height: 576,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 720, height: 288))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 288, width: 720, height: 288))
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 768, height: 576))
    }
}
