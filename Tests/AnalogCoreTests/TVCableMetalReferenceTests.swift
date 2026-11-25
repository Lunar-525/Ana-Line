import XCTest
import AnalogImaging
import AnalogCore

final class TVCableMetalReferenceTests: XCTestCase {
    private func pattern(width: Int, height: Int) -> [SIMD3<Float>] {
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let edge = x < width / 2
                rgb[y * width + x] = edge ? SIMD3(0.8, 0.15, 0.1) : SIMD3(0.1, 0.2, 0.8)
            }
        }
        return rgb
    }

    func testCVBSFullFrameCPUAndMetalAgree() throws {
        guard let metal = TVCableMetalChannel() else { throw XCTSkip("Metal is not available") }
        let width = 32, height = 8
        var settings = TVCableSettings(kind: .av)
        settings.lines[0].bandwidthMHz = 5.5
        let cpu = try TVCableMetalReference.process(pattern(width: width, height: height),
            width: width, height: height, settings: settings, frameIndex: 4,
            backend: .cpu, metal: metal)
        let gpu = try TVCableMetalReference.process(pattern(width: width, height: height),
            width: width, height: height, settings: settings, frameIndex: 4,
            backend: .metal, metal: metal)
        var maximum: Float = 0
        for (a, b) in zip(cpu, gpu) {
            maximum = max(maximum, abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
        }
        XCTAssertLessThan(maximum, 1e-3, "Full-frame CPU/Metal mismatch \(maximum)")
    }

    func testCVBSFullFrameTiming() throws {
        guard let metal = TVCableMetalChannel() else { throw XCTSkip("Metal is not available") }
        let width = 720, height = 576
        let rgb = pattern(width: width, height: height)
        let settings = TVCableSettings(kind: .av)
        _ = try TVCableMetalReference.process(rgb, width: width, height: height,
            settings: settings, frameIndex: 1, backend: .metal, metal: metal)

        let cpuStart = ContinuousClock.now
        _ = try TVCableMetalReference.process(rgb, width: width, height: height,
            settings: settings, frameIndex: 1, backend: .cpu, metal: metal)
        let cpu = Double(cpuStart.duration(to: .now).components.seconds)
            + Double(cpuStart.duration(to: .now).components.attoseconds) / 1e18

        let metalStart = ContinuousClock.now
        _ = try TVCableMetalReference.process(rgb, width: width, height: height,
            settings: settings, frameIndex: 1, backend: .metal, metal: metal)
        let gpu = Double(metalStart.duration(to: .now).components.seconds)
            + Double(metalStart.duration(to: .now).components.attoseconds) / 1e18
        print(String(format: "CABLE FULL CVBS CPU %.1f ms, METAL %.1f ms (%@)",
            cpu * 1000, gpu * 1000, metal.deviceName))
    }
}
