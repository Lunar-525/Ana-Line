import XCTest
import AnalogCore
@testable import AnalogImaging

final class TVCableRegressionTests: XCTestCase {
    private func maximumDelta(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>]) -> Float {
        zip(a, b).reduce(0) { value, pair in
            let d = pair.0 - pair.1
            return max(value, abs(d.x), abs(d.y), abs(d.z))
        }
    }

    func testCarrierRetainsColorAtLateFramesInBothStandards() throws {
        guard let cvbs = TVCableMetalFullCVBS(), let color = TVCableMetalFullColor() else {
            throw XCTSkip("Metal is not available")
        }
        for standard in TVStandard.allCases {
            let width = standard.width, height = standard.height
            let source = [SIMD3<Float>](repeating: SIMD3(0.8, 0.2, 0.1), count: width * height)
            for kind in [TVCableSettings.Kind.av, .bnc, .sVideo] {
                let settings = TVCableSettings(kind: kind)
                func render(_ index: Int64) throws -> [SIMD3<Float>] {
                    if kind == .sVideo {
                        return try color.process(source, width: width, height: height, settings: settings,
                            frameIndex: index, standard: standard)
                    }
                    return try cvbs.process(source, width: width, height: height, settings: settings,
                        frameIndex: index, standard: standard)
                }
                let first = try render(0)
                let initialMean = first.reduce(SIMD3<Float>.zero, +) / Float(first.count)
                for index: Int64 in [25, 250, 1500, 25_000, 1_000_000_000] {
                    let output = try render(index)
                    let mean = output.reduce(SIMD3<Float>.zero, +) / Float(output.count)
                    XCTAssertGreaterThan(mean.x - mean.z, 0.04, "\(standard) \(kind) lost colour at \(index)")
                    XCTAssertLessThan(abs(mean.x - initialMean.x), 0.015)
                    XCTAssertLessThan(abs(mean.z - initialMean.z), 0.015)
                }
                // Exactly periodic inputs also check the range beyond Float's
                // integer precision and the shader's 32-bit frame counter.
                XCTAssertEqual(try render(5_000_000_000), first)
            }
        }
    }

    func testFullCVBSMatchesReferenceAtLateFrames() throws {
        guard let cvbs = TVCableMetalFullCVBS() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let source = (0..<width * height).map { index in
            index % width < width / 2 ? SIMD3<Float>(0.8, 0.2, 0.1) : SIMD3<Float>(0.1, 0.3, 0.7)
        }
        for standard in TVStandard.allCases {
            for frame: Int64 in [25, 25_000, 1_000_000_000] {
                let settings = TVCableSettings(kind: .av)
                let gpu = try cvbs.process(source, width: width, height: height, settings: settings,
                    frameIndex: frame, standard: standard)
                let cpu = try TVCableMetalReference.process(source, width: width, height: height,
                    settings: settings, frameIndex: frame, standard: standard, backend: .cpu, metal: nil)
                XCTAssertLessThan(maximumDelta(cpu, gpu), 0.002, "\(standard) frame \(frame)")
            }
        }
    }

    func testAllInterferenceSourcesIncludingBeyondSetBytesCapacityAreApplied() throws {
        guard let cvbs = TVCableMetalFullCVBS(), let color = TVCableMetalFullColor() else {
            throw XCTSkip("Metal is not available")
        }
        let width = 48, height = 12
        let source = [SIMD3<Float>](repeating: SIMD3(0.5, 0.4, 0.3), count: width * height)
        for kind in [TVCableSettings.Kind.av, .bnc, .sVideo, .component] {
            func render(_ settings: TVCableSettings) throws -> [SIMD3<Float>] {
                if kind == .av || kind == .bnc {
                    return try cvbs.process(source, width: width, height: height, settings: settings,
                        frameIndex: 2, standard: .pal)
                }
                return try color.process(source, width: width, height: height, settings: settings,
                    frameIndex: 2, standard: .pal)
            }
            let clean = try render(TVCableSettings(kind: kind))
            var settings = TVCableSettings(kind: kind)
            let active = TVCableSettings.Interference(kind: .mains, intensity: 1, distance: 0)
            settings.interferences = [active]
            let expected = try render(settings)
            XCTAssertNotEqual(expected, clean)
            for count in [9, 300] {
                settings.interferences = (0..<count - 1).map { _ in .init(kind: .mains, intensity: 0) } + [active]
                XCTAssertEqual(try render(settings), expected, "Source \(count) ignored for \(kind)")
            }
        }
    }

    func testGPURepeatedFramesAndSeekHaveReproducibleSync() throws {
        let renderer = TVCableGPURenderer()
        guard renderer.available else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 16
        let source = (0..<width * height).map { SIMD3<Float>(Float($0 % width) / Float(width), 0.3, 0.2) }
        var settings = TVCableSettings(kind: .av)
        settings.cableHealth = 0.1
        settings.lines[0].tightness = 0.1
        func render(_ index: Int64) throws -> [SIMD3<Float>] {
            try XCTUnwrap(renderer.process(source, width: width, height: height, settings: settings,
                frameIndex: index, standard: .pal))
        }
        let first = try render(40)
        XCTAssertEqual(try render(40), first)
        _ = try render(41)
        XCTAssertEqual(try render(40), first)
        renderer.reset()
        XCTAssertEqual(try render(40), first)
        renderer.reset()
        var sequential = first
        for frame in 0...40 { sequential = try render(Int64(frame)) }
        XCTAssertEqual(sequential, first)
    }
}
