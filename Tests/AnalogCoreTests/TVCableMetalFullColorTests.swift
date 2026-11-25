import XCTest
import AnalogImaging
import AnalogCore

final class TVCableMetalFullColorTests: XCTestCase {
    private func pattern(width: Int, height: Int) -> [SIMD3<Float>] {
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        for y in 0..<height { for x in 0..<width {
            let edge = x < width / 2
            rgb[y*width+x] = edge ? SIMD3(0.85,0.15,0.1) : SIMD3(0.1,0.2,0.85)
        } }
        return rgb
    }

    func testSVideoAndComponentProduceFiniteImages() throws {
        guard let full = TVCableMetalFullColor() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        for kind in [TVCableSettings.Kind.sVideo, .component] {
            let output = try full.process(pattern(width: width, height: height),
                width: width, height: height, settings: TVCableSettings(kind: kind),
                frameIndex: 2, standard: .pal)
            XCTAssertEqual(output.count, width * height)
            XCTAssertTrue(output.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
            XCTAssertGreaterThan(output.reduce(0) { $0 + $1.x + $1.y + $1.z }, 0.1)
        }
    }

    func testColorInterferenceChangesImage() throws {
        guard let full = TVCableMetalFullColor() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let source = pattern(width: width, height: height)
        for kind in [TVCableSettings.Kind.sVideo, .component] {
            let clean = try full.process(source, width: width, height: height,
                settings: TVCableSettings(kind: kind), frameIndex: 2, standard: .pal)
            var noisy = TVCableSettings(kind: kind)
            noisy.interferences = [
                TVCableSettings.Interference(kind: .mains, intensity: 0.8, distance: 0.1),
                TVCableSettings.Interference(kind: .microwave, intensity: 0.5, distance: 0.2),
            ]
            let changed = try full.process(source, width: width, height: height,
                settings: noisy, frameIndex: 2, standard: .pal)
            XCTAssertNotEqual(clean, changed, "\(kind.rawValue) interference must change the image")
            XCTAssertTrue(changed.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        }
    }

    func testColorOpenLines() throws {
        guard let full = TVCableMetalFullColor() else { throw XCTSkip("Metal is not available") }
        let width = 48, height = 8
        let source = pattern(width: width, height: height)
        var sVideo = TVCableSettings(kind: .sVideo)
        sVideo.lines[1].connected = false
        let mono = try full.process(source, width: width, height: height,
            settings: sVideo, frameIndex: 2, standard: .pal)
        for pixel in mono {
            XCTAssertEqual(pixel.x, pixel.y, accuracy: 1e-3)
            XCTAssertEqual(pixel.y, pixel.z, accuracy: 1e-3)
        }
        var component = TVCableSettings(kind: .component)
        component.lines[1].connected = false
        let cast = try full.process(source, width: width, height: height,
            settings: component, frameIndex: 2, standard: .pal)
        XCTAssertGreaterThan(abs(cast[20].x - cast[20].y) + abs(cast[20].y - cast[20].z), 0.01)
        var black = component
        black.lines[0].connected = false
        let noY = try full.process(source, width: width, height: height,
            settings: black, frameIndex: 2, standard: .pal)
        XCTAssertEqual(noY.reduce(0) { $0 + $1.x + $1.y + $1.z }, 0, accuracy: 1e-6)
    }

    func testColorTiming() throws {
        guard let full = TVCableMetalFullColor() else { throw XCTSkip("Metal is not available") }
        let width = 720, height = 576
        let rgb = pattern(width: width, height: height)
        for kind in [TVCableSettings.Kind.sVideo, .component] {
            let settings = TVCableSettings(kind: kind)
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
            print(String(format: "%@ GPU %.2f ms/frame (%@)",
                kind.rawValue, seconds / Double(count) * 1000, full.deviceName))
        }
    }
}
