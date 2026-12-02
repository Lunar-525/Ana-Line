import XCTest
import Metal
@testable import AnalogImaging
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

    func testFusedGPUSyncMatchesCPUCoordinatesAndTextureBytes() throws {
        let renderer = TVCableGPURenderer()
        guard renderer.available, let cvbs = TVCableMetalFullCVBS(),
              let color = TVCableMetalFullColor() else { throw XCTSkip("Metal is not available") }
        let width = 32, height = 16
        let rgb: [SIMD3<Float>] = (0..<width * height).map { i in
            SIMD3(Float(i % width) / 32, Float(i / width) / 16, Float(i % 7) / 7)
        }
        for standard in TVStandard.allCases {
            for kind in [TVCableSettings.Kind.av, .bnc, .sVideo, .component] {
                var settings = TVCableSettings(kind: kind)
                settings.cableHealth = 0.08
                settings.lines[0].tightness = 0.2
                let frameIndex: Int64 = 121
                let state = TVCableSyncPLL().update(settings: settings, height: height,
                    standard: standard, frameIndex: frameIndex)
                XCTAssertTrue(state.verticalOffset != 0 || state.rowOffsets.contains(where: { $0 != 0 }))
                let decoded = kind == .av || kind == .bnc
                    ? try cvbs.process(rgb, width: width, height: height, settings: settings,
                        frameIndex: frameIndex, standard: standard)
                    : try color.process(rgb, width: width, height: height, settings: settings,
                        frameIndex: frameIndex, standard: standard)
                let expected = TVCableSyncRenderer.apply(decoded, width: width, height: height, state: state)
                renderer.reset()
                let array = try XCTUnwrap(renderer.process(rgb, width: width, height: height,
                    settings: settings, frameIndex: frameIndex, standard: standard))
                XCTAssertEqual(array, expected)
                let frame = try XCTUnwrap(renderer.processTexture(rgb, width: width, height: height,
                    settings: settings, frameIndex: frameIndex, standard: standard))
                XCTAssertTrue([MTLPixelFormat.rgba8Unorm, .rgba8Unorm_srgb].contains(frame.texture.pixelFormat))
                XCTAssertGreaterThan(frame.texture.mipmapLevelCount, 1)
                let bytesPerRow = 256
                let readback = try XCTUnwrap(frame.texture.device.makeBuffer(
                    length: bytesPerRow * height, options: .storageModeShared))
                let queue = try XCTUnwrap(frame.texture.device.makeCommandQueue())
                let command = try XCTUnwrap(queue.makeCommandBuffer())
                let blit = try XCTUnwrap(command.makeBlitCommandEncoder())
                blit.copy(from: frame.texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: .init(),
                    sourceSize: MTLSize(width: width, height: height, depth: 1), to: readback,
                    destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
                    destinationBytesPerImage: bytesPerRow * height)
                blit.endEncoding()
                command.commit()
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed)
                let bytes = readback.contents().assumingMemoryBound(to: UInt8.self)
                var errors = 0
                for i in expected.indices {
                    let offset = (i / width) * bytesPerRow + (i % width) * 4
                    for channel in 0..<3 where bytes[offset + channel] != UInt8((expected[i][channel] * 255).rounded()) {
                        errors += 1
                    }
                }
                XCTAssertEqual(errors, 0, "\(standard) \(kind)")
            }
        }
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
