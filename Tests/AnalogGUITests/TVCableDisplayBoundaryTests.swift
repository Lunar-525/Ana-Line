import XCTest
import AppKit
import MetalKit
import CoreGraphics

final class TVCableDisplayBoundaryTests: XCTestCase {
    func testFrameTextureBoundaryCost() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal unavailable") }
        let width = 720, height = 576
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) {
            bytes[i*4+0] = UInt8(i % 255)
            bytes[i*4+1] = UInt8((i*3) % 255)
            bytes[i*4+2] = UInt8((i*7) % 255)
            bytes[i*4+3] = 255
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let cg = CGImage(width: width, height: height, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!

        func elapsed(_ count: Int, _ body: () throws -> Void) rethrows -> Double {
            let start = ContinuousClock.now
            for _ in 0..<count { try body() }
            let duration = start.duration(to: .now)
            return (Double(duration.components.seconds) + Double(duration.components.attoseconds)/1e18)
                / Double(count) * 1000
        }

        let nsImageMS = try elapsed(10) {
            let image = NSImage(cgImage: cg, size: NSSize(width: width, height: height))
            _ = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        let normalizeMS = try elapsed(10) {
            let bitmap = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            bitmap.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            _ = bitmap.makeImage()
        }
        let normalize = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        normalize.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let normalized = normalize.makeImage()!
        let loader = MTKTextureLoader(device: device)
        let loaderMS = try elapsed(10) {
            _ = try loader.newTexture(cgImage: normalized,
                options: [.SRGB: true, .origin: MTKTextureLoader.Origin.topLeft, .generateMipmaps: true])
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
            width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .shared
        let directMS = try elapsed(10) {
            let texture = device.makeTexture(descriptor: descriptor)!
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                withBytes: bytes, bytesPerRow: width * 4)
        }
        print(String(format: "DISPLAY BOUNDARY NSImage %.3f ms, NORMALIZE %.3f ms, LOADER %.3f ms, DIRECT %.3f ms",
            nsImageMS, normalizeMS, loaderMS, directMS))
    }
}
