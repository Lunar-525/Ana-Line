import XCTest
import AnalogImaging
import AnalogCore

final class TVCableMetalFullCVBSTests: XCTestCase {
    private func pattern(width: Int, height: Int) -> [SIMD3<Float>] {
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let edge = x < width / 2
                rgb[y * width + x] = edge ? SIMD3(0.85, 0.15, 0.1) : SIMD3(0.1, 0.2, 0.85)
            }
        }
        return rgb
    }

    func testFullCVBSProducesFiniteImage() throws {
        guard let full = TVCableMetalFullCVBS() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let output = try full.process(pattern(width: width, height: height),
            width: width, height: height, settings: TVCableSettings(kind: .av),
            frameIndex: 2, standard: .pal)
        XCTAssertEqual(output.count, width * height)
        XCTAssertTrue(output.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        XCTAssertGreaterThan(output.reduce(0) { $0 + $1.x + $1.y + $1.z }, 0.1)
    }

    func testCVBSCrossColorAndDetailLoss() throws {
        guard let full = TVCableMetalFullCVBS() else { throw XCTSkip("Metal is not available") }
        let width = 96, height = 16
        var source = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height { for x in 0..<width {
            let value: Float = (x / 2 + y) % 2 == 0 ? 0.9 : 0.1
            source[y*width+x] = SIMD3(value, value, value)
        } }
        let output = try full.process(source, width: width, height: height,
            settings: TVCableSettings(kind: .av), frameIndex: 2, standard: .pal)
        func luma(_ p: SIMD3<Float>) -> Float { 0.299*p.x + 0.587*p.y + 0.114*p.z }
        let sourceContrast = source.map(luma).max()! - source.map(luma).min()!
        let outputContrast = output.map(luma).max()! - output.map(luma).min()!
        XCTAssertLessThan(outputContrast, sourceContrast * 0.98, "CVBS should soften high-frequency luma detail")
        let colour = output.reduce(Float(0)) { max($0, max($1.x, $1.y, $1.z) - min($1.x, $1.y, $1.z)) }
        XCTAssertGreaterThan(colour, 0.01, "luma edges should leak into chroma (cross-colour)")
    }

    func testGPUInterferenceChangesImage() throws {
        guard let full = TVCableMetalFullCVBS() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let source = pattern(width: width, height: height)
        let clean = try full.process(source, width: width, height: height,
            settings: TVCableSettings(kind: .av), frameIndex: 2, standard: .pal)
        var noisy = TVCableSettings(kind: .av)
        noisy.interferences = [
            TVCableSettings.Interference(kind: .mains, intensity: 0.8, distance: 0.1),
            TVCableSettings.Interference(kind: .microwave, intensity: 0.5, distance: 0.2),
        ]
        let changed = try full.process(source, width: width, height: height,
            settings: noisy, frameIndex: 2, standard: .pal)
        XCTAssertNotEqual(clean, changed)
        XCTAssertTrue(changed.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
    }

    func testFullGPUMatchesCPUReference() throws {
        guard let full = TVCableMetalFullCVBS(),
              let channel = TVCableMetalChannel() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let source = pattern(width: width, height: height)
        let settings = TVCableSettings(kind: .av)
        let gpu = try full.process(source, width: width, height: height,
            settings: settings, frameIndex: 2, standard: .pal)
        let cpu = try TVCableMetalReference.process(source, width: width, height: height,
            settings: settings, frameIndex: 2, standard: .pal,
            backend: .cpu, metal: channel)
        var maximum: Float = 0
        var worst = 0
        for (index, pair) in zip(cpu, gpu).enumerated() {
            let delta = max(abs(pair.0.x - pair.1.x), abs(pair.0.y - pair.1.y), abs(pair.0.z - pair.1.z))
            if delta > maximum { maximum = delta; worst = index }
        }
        _ = worst
        XCTAssertLessThan(maximum, 0.002, "Full GPU/CPU mismatch \(maximum)")
    }

    func testFullCVBSTiming() throws {
        guard let full = TVCableMetalFullCVBS() else { throw XCTSkip("Metal is not available") }
        let width = 720, height = 576
        let rgb = pattern(width: width, height: height)
        let settings = TVCableSettings(kind: .av)
        _ = try full.process(rgb, width: width, height: height, settings: settings,
            frameIndex: 1, standard: .pal)
        let start = ContinuousClock.now
        let count = 5
        for _ in 0..<count {
            _ = try full.process(rgb, width: width, height: height, settings: settings,
                frameIndex: 1, standard: .pal)
        }
        let seconds = Double(start.duration(to: .now).components.seconds)
            + Double(start.duration(to: .now).components.attoseconds) / 1e18
        print(String(format: "FULL CVBS GPU %.2f ms/frame (%@)",
            seconds / Double(count) * 1000, full.deviceName))
    }
}
