import MetalKit

/// Holds a completed texture until the next render stage has used it.
public final class TVCableGPUFrame: @unchecked Sendable {
    public let texture: MTLTexture
    init(texture: MTLTexture) { self.texture = texture }
}

final class TVCableMetalRaster {
    private let device: MTLDevice
    private let packing: MTLComputePipelineState
    private var rowOffsets: MTLBuffer?
    private lazy var usesSRGBView: Bool = {
        // Match MetalKit's CGImage upload on this OS. The loader can return
        // unorm for a Core Graphics bitmap even with its sRGB option enabled.
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let bitmap = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8,
            bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let image = bitmap.makeImage(),
              let reference = try? MTKTextureLoader(device: device).newTexture(cgImage: image,
                options: [.SRGB: true, .origin: MTKTextureLoader.Origin.topLeft, .generateMipmaps: true])
        else { return false }
        return reference.pixelFormat == .rgba8Unorm_srgb || reference.pixelFormat == .bgra8Unorm_srgb
    }()

    init?(device: MTLDevice, library: MTLLibrary) {
        guard let kernel = library.makeFunction(name: "cablePackSRGB"),
              let packing = try? device.makeComputePipelineState(function: kernel) else { return nil }
        self.device = device
        self.packing = packing
    }

    func bindSync(_ state: TVCableSyncState?, width: Int, height: Int,
                  encoder: MTLComputeCommandEncoder) throws {
        var parameters = SIMD2<UInt32>(0, 0)
        func wrap(_ offset: Int, _ extent: Int) -> UInt32 {
            let remainder = offset % extent
            return UInt32(remainder < 0 ? remainder + extent : remainder)
        }
        if let state, !state.rowOffsets.isEmpty,
           state.verticalOffset != 0 || state.rowOffsets.contains(where: { $0 != 0 }) {
            let byteCount = height * MemoryLayout<UInt32>.stride
            if (rowOffsets?.length ?? 0) < byteCount {
                rowOffsets = device.makeBuffer(length: byteCount, options: .storageModeShared)
            }
            guard let rowOffsets else { throw TVCableMetalReferenceError.invalidOutput }
            let rows = rowOffsets.contents().bindMemory(to: UInt32.self, capacity: height)
            for y in 0..<height {
                rows[y] = wrap(state.rowOffsets[min(y, state.rowOffsets.count - 1)], width)
            }
            parameters = SIMD2(1, wrap(state.verticalOffset, height))
            encoder.setBuffer(rowOffsets, offset: 0, index: 4)
        } else {
            var zero: UInt32 = 0
            encoder.setBytes(&zero, length: MemoryLayout<UInt32>.stride, index: 4)
        }
        encoder.setBytes(&parameters, length: MemoryLayout<SIMD2<UInt32>>.stride, index: 5)
    }

    func encodeTexture(from rgb: MTLBuffer, width: Int, height: Int, command: MTLCommandBuffer) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
            width: width, height: height, mipmapped: true)
        descriptor.storageMode = .private
        descriptor.usage = usesSRGBView ? [.shaderRead, .shaderWrite, .pixelFormatView] : [.shaderRead, .shaderWrite]
        guard let texture = device.makeTexture(descriptor: descriptor),
              let sampling = usesSRGBView ? texture.makeTextureView(pixelFormat: .rgba8Unorm_srgb) : texture,
              let encoder = command.makeComputeCommandEncoder() else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        encoder.setComputePipelineState(packing)
        encoder.setBuffer(rgb, offset: 0, index: 0)
        encoder.setTexture(texture, index: 0)
        encoder.dispatchThreads(MTLSize(width: width, height: height, depth: 1),
            threadsPerThreadgroup: MTLSize(width: 16, height: 8, depth: 1))
        encoder.endEncoding()
        guard let blit = command.makeBlitCommandEncoder() else { throw TVCableMetalReferenceError.invalidOutput }
        blit.generateMipmaps(for: sampling)
        blit.endEncoding()
        return sampling
    }

    static let shader = """
    inline uint2 cableSourcePixel(uint id, uint width, uint height,
                                 constant uint* offsets, uint2 sync) {
        uint y = id / width;
        uint x = id - y * width;
        if (sync.x) {
            x += offsets[y];
            y += sync.y;
            if (x >= width) x -= width;
            if (y >= height) y -= height;
        }
        return uint2(x, y);
    }

    kernel void cablePackSRGB(device const float4* buffer [[buffer(0)]],
                              texture2d<float, access::write> texture [[texture(0)]],
                              uint2 pixel [[thread_position_in_grid]]) {
        float3 rgb = buffer[pixel.y * texture.get_width() + pixel.x].rgb;
        // Match the 8-bit sRGB byte quantization used by the CGImage path.
        rgb = floor(clamp(rgb, 0.f, 1.f) * 255.f + 0.5f) / 255.f;
        texture.write(float4(rgb, 1.f), pixel);
    }
    """
}
