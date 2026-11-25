import XCTest
import AnalogImaging
import AnalogCore

final class TVCableReferenceTests: XCTestCase {
    private let width = 64, height = 8

    private func pattern() -> [SIMD3<Float>] {
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let edge = x < width / 2
                rgb[y * width + x] = edge ? SIMD3(0.85, 0.1, 0.1) : SIMD3(0.1, 0.15, 0.85)
            }
        }
        return rgb
    }

    private func apply(_ settings: TVCableSettings) -> [SIMD3<Float>] {
        TVCableReferenceProcessor.apply(pattern(), width: width, height: height,
            settings: settings, frameIndex: 3)
    }

    private func mean(_ values: [SIMD3<Float>]) -> Float {
        values.reduce(0) { $0 + ($1.x + $1.y + $1.z) / 3 } / Float(max(1, values.count))
    }

    func testReferenceOffIsIdentity() {
        XCTAssertEqual(apply(.off), pattern())
    }

    func testReferenceCVBSUnplugIsBlack() {
        var settings = TVCableSettings(kind: .av)
        settings.lines[0].connected = false
        XCTAssertEqual(mean(apply(settings)), 0, accuracy: 1e-6)
    }

    func testReferenceSVideoChromaOpenIsMonochrome() {
        var settings = TVCableSettings(kind: .sVideo)
        settings.lines[1].connected = false
        let pixel = apply(settings)[20]
        XCTAssertEqual(pixel.x, pixel.y, accuracy: 1e-3)
        XCTAssertEqual(pixel.y, pixel.z, accuracy: 1e-3)
    }

    func testReferenceSVideoChromaDelayMovesColor() {
        let clean = TVCableSettings(kind: .sVideo)
        var skewed = clean
        skewed.lines[1].delaySamples = 8
        XCTAssertNotEqual(apply(clean), apply(skewed))
    }

    func testReferenceComponentYOpenIsBlack() {
        var settings = TVCableSettings(kind: .component)
        settings.lines[0].connected = false
        XCTAssertEqual(mean(apply(settings)), 0, accuracy: 1e-6)
    }

    func testReferenceComponentPbDelayChangesColorEdges() {
        let clean = TVCableSettings(kind: .component)
        var skewed = clean
        skewed.lines[1].delaySamples = 8
        XCTAssertNotEqual(apply(clean), apply(skewed))
    }

    func testReferenceBandwidthChangesDetail() {
        let wide = TVCableSettings(kind: .component)
        var narrow = wide
        narrow.lines[0].bandwidthMHz = 0.8
        XCTAssertNotEqual(apply(wide), apply(narrow))
    }

    func testReferenceNTSCUsesDifferentTiming() {
        let settings = TVCableSettings(kind: .av)
        let rgb = pattern()
        let pal = TVCableReferenceProcessor.apply(rgb, width: width, height: height,
            settings: settings, frameIndex: 0, standard: .pal)
        let ntsc = TVCableReferenceProcessor.apply(rgb, width: width, height: height,
            settings: settings, frameIndex: 0, standard: .ntsc)
        XCTAssertNotEqual(pal, ntsc)
    }
}
