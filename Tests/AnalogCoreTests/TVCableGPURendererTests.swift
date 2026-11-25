import XCTest
import AnalogImaging
import AnalogCore

final class TVCableGPURendererTests: XCTestCase {
    func testAllPathsReturnFiniteImages() throws {
        let renderer = TVCableGPURenderer()
        guard renderer.available else { throw XCTSkip("Metal is not available") }
        let width = 32, height = 8
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height { for x in 0..<width {
            rgb[y*width+x] = x < width/2 ? SIMD3(0.8,0.2,0.1) : SIMD3(0.1,0.2,0.8)
        } }
        for kind in [TVCableSettings.Kind.av, .bnc, .sVideo, .component] {
            let output = try XCTUnwrap(renderer.process(rgb, width: width, height: height,
                settings: TVCableSettings(kind: kind), frameIndex: 3, standard: .pal))
            XCTAssertEqual(output.count, rgb.count)
            XCTAssertTrue(output.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            XCTAssertGreaterThan(output.reduce(0) { $0 + $1.x + $1.y + $1.z }, 0.05, "\(kind) is black")
        }
    }

    func testWeakCableAdvancesGPUSyncState() throws {
        let renderer = TVCableGPURenderer()
        guard renderer.available else { throw XCTSkip("Metal is not available") }
        let width = 32, height = 16
        let rgb = [SIMD3<Float>](repeating: SIMD3(0.6, 0.4, 0.2), count: width * height)
        var settings = TVCableSettings(kind: .av)
        settings.cableHealth = 0.05
        settings.lines[0].connectorHealth = 0.1
        settings.lines[0].tightness = 0.1
        var changed = false
        for frame in 0..<8 {
            let output = try XCTUnwrap(renderer.process(rgb, width: width, height: height,
                settings: settings, frameIndex: Int64(frame), standard: .pal))
            if output != rgb { changed = true }
        }
        XCTAssertTrue(changed, "weak cable must move the line state")
    }

    func testOffAndUnpluggedYFallBackToBlack() throws {
        let renderer = TVCableGPURenderer()
        guard renderer.available else { throw XCTSkip("Metal is not available") }
        let width = 8, height = 4
        let rgb = [SIMD3<Float>](repeating: SIMD3(0.5, 0.4, 0.3), count: width * height)
        XCTAssertNil(renderer.process(rgb, width: width, height: height,
            settings: .off, frameIndex: 0, standard: .pal))
        var settings = TVCableSettings(kind: .av)
        settings.lines[0].connected = false
        let black = try XCTUnwrap(renderer.process(rgb, width: width, height: height,
            settings: settings, frameIndex: 0, standard: .pal))
        XCTAssertEqual(black.reduce(0) { $0 + $1.x + $1.y + $1.z }, 0, accuracy: 1e-6)
    }
}
