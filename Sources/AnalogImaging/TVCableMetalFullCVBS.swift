import Foundation
import AnalogCore

/// Full-CVBS GPU prototype: encode, shared channel and decode in one command
/// buffer. The decode uses a short FIR instead of the CPU reference's one-pole
/// state, so this is a performance prototype, not yet the bit-exact reference.
#if canImport(Metal)
import Metal

private struct TVCableInterferenceGPU {
    var kind: UInt32
    var intensity: Float
    var distance: Float
    var padding: Float
}

private struct TVCableCVBSTiming {
    var width: UInt32
    var height: UInt32
    var length: UInt32
    var framePhase: UInt32
    var linePhaseStep: UInt32
    var activePhase: Float
    var phasePeriod: UInt32
    var standard: UInt32
    var frame: UInt32
}

public final class TVCableMetalFullCVBS: @unchecked Sendable {
    private let device: MTLDevice
    private let raster: TVCableMetalRaster
    private let queue: MTLCommandQueue
    private let encodePipeline: MTLComputePipelineState
    private let channelPipeline: MTLComputePipelineState
    private let prefilterPipeline: MTLComputePipelineState
    private let decodePipeline: MTLComputePipelineState
    private let interferencePipeline: MTLComputePipelineState
    private var inputBuffer: MTLBuffer?
    private var compositeBuffer: MTLBuffer?
    private var prefilterBuffer: MTLBuffer?
    private var channelBuffer: MTLBuffer?
    private var outputBuffer: MTLBuffer?
    private var interferenceBuffer: MTLBuffer?
    private var interferenceCapacity = 0
    private var inputCapacity = 0
    private var sampleCapacity = 0
    private var outputCapacity = 0
    public let deviceName: String

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil),
              let raster = TVCableMetalRaster(device: device, library: library),
              let encode = library.makeFunction(name: "cableEncode"),
              let channel = library.makeFunction(name: "cableChannelFull"),
              let prefilter = library.makeFunction(name: "cablePrefilter"),
              let decode = library.makeFunction(name: "cableDecode"),
              let interference = library.makeFunction(name: "cableInterference"),
              let encodePipeline = try? device.makeComputePipelineState(function: encode),
              let channelPipeline = try? device.makeComputePipelineState(function: channel),
              let prefilterPipeline = try? device.makeComputePipelineState(function: prefilter),
              let decodePipeline = try? device.makeComputePipelineState(function: decode),
              let interferencePipeline = try? device.makeComputePipelineState(function: interference) else {
            return nil
        }
        self.device = device
        self.raster = raster
        self.queue = queue
        self.encodePipeline = encodePipeline
        self.channelPipeline = channelPipeline
        self.prefilterPipeline = prefilterPipeline
        self.decodePipeline = decodePipeline
        self.interferencePipeline = interferencePipeline
        self.deviceName = device.name
    }

    private func ensureBuffers(rgbBytes: Int, samples: Int) {
        if inputBuffer == nil || inputCapacity < rgbBytes {
            inputCapacity = max(rgbBytes, 1)
            inputBuffer = device.makeBuffer(length: inputCapacity, options: .storageModeShared)
        }
        if compositeBuffer == nil || sampleCapacity < samples {
            sampleCapacity = max(samples, 1)
            compositeBuffer = device.makeBuffer(length: sampleCapacity * 4, options: .storageModeShared)
            prefilterBuffer = device.makeBuffer(length: sampleCapacity * 4, options: .storageModeShared)
            channelBuffer = device.makeBuffer(length: sampleCapacity * 4, options: .storageModeShared)
        }
        if outputBuffer == nil || outputCapacity < rgbBytes {
            outputCapacity = max(rgbBytes, 1)
            outputBuffer = device.makeBuffer(length: outputCapacity, options: .storageModeShared)
        }
    }

    public func process(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                        settings: TVCableSettings, frameIndex: Int64,
                        standard: TVStandard, sync: TVCableSyncState? = nil) throws -> [SIMD3<Float>] {
        _ = try render(rgb, width: width, height: height, settings: settings, frameIndex: frameIndex,
            standard: standard, sync: sync, textureOutput: false)
        guard let outputBuffer else { throw TVCableMetalReferenceError.invalidOutput }
        let pointer = outputBuffer.contents().bindMemory(to: SIMD3<Float>.self, capacity: rgb.count)
        return Array(UnsafeBufferPointer(start: pointer, count: rgb.count))
    }

    func processTexture(_ rgb: [SIMD3<Float>], width: Int, height: Int, settings: TVCableSettings,
                        frameIndex: Int64, standard: TVStandard, sync: TVCableSyncState) throws -> MTLTexture? {
        try render(rgb, width: width, height: height, settings: settings, frameIndex: frameIndex,
            standard: standard, sync: sync, textureOutput: true)
    }

    private func render(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                        settings: TVCableSettings, frameIndex: Int64, standard: TVStandard,
                        sync: TVCableSyncState?, textureOutput: Bool) throws -> MTLTexture? {
        var settings = settings
        settings.normalize()
        guard settings.kind == .av || settings.kind == .bnc,
              settings.lines[0].connected,
              width > 0, height > 0, rgb.count == width * height else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        let length = max(64, Int((standard.activeDuration * standard.sampleRate).rounded()))
        let samples = length * height
        let rgbBytes = width * height * MemoryLayout<SIMD3<Float>>.stride
        ensureBuffers(rgbBytes: rgbBytes, samples: samples)
        guard let inputBuffer, let compositeBuffer, let prefilterBuffer, let channelBuffer, let outputBuffer else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        rgb.withUnsafeBytes { source in
            inputBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: rgbBytes)
        }
        let params = TVCableChannelCPU.parameters(for: settings.lines[0], cable: settings)
        var timing = TVCableCVBSTiming(width: UInt32(width), height: UInt32(height),
            length: UInt32(length), framePhase: TVCableCarrierPhase.frameUnits(frameIndex, height: height, standard: standard),
            linePhaseStep: TVCableCarrierPhase.lineStep(standard),
            activePhase: Float(TVCableCarrierPhase.activeCycles(standard)),
            phasePeriod: TVCableCarrierPhase.period(standard),
            standard: standard == .pal ? 0 : 1, frame: UInt32(truncatingIfNeeded: frameIndex))
        var parameters = params
        let sources = settings.interferences.filter(\.enabled).map { source -> TVCableInterferenceGPU in
            let kind: UInt32
            switch source.kind {
            case .mains: kind = 0
            case .microwave: kind = 1
            case .compressor: kind = 2
            case .transformer: kind = 3
            case .groundPotential: kind = 4
            }
            return TVCableInterferenceGPU(kind: kind, intensity: Float(source.intensity),
                distance: Float(source.distance), padding: 0)
        }
        let sourceBytes = sources.count * MemoryLayout<TVCableInterferenceGPU>.stride
        if sourceBytes > interferenceCapacity {
            guard let buffer = device.makeBuffer(length: sourceBytes, options: .storageModeShared) else {
                throw TVCableMetalReferenceError.invalidOutput
            }
            interferenceBuffer = buffer
            interferenceCapacity = sourceBytes
        }
        if !sources.isEmpty, let interferenceBuffer {
            sources.withUnsafeBytes { bytes in
                interferenceBuffer.contents().copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
            }
        }
        var sourceCount = UInt32(sources.count)
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else {
            throw TVCableMetalError.commandFailed
        }
        let threads = min(256, encodePipeline.maxTotalThreadsPerThreadgroup)

        encoder.setComputePipelineState(encodePipeline)
        encoder.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder.setBuffer(compositeBuffer, offset: 0, index: 1)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 2)
        encoder.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))

        encoder.memoryBarrier(scope: .buffers)
        encoder.setComputePipelineState(prefilterPipeline)
        encoder.setBuffer(compositeBuffer, offset: 0, index: 0)
        encoder.setBuffer(prefilterBuffer, offset: 0, index: 1)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 2)
        encoder.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))

        encoder.memoryBarrier(scope: .buffers)
        encoder.setComputePipelineState(channelPipeline)
        encoder.setBuffer(prefilterBuffer, offset: 0, index: 0)
        encoder.setBuffer(channelBuffer, offset: 0, index: 1)
        encoder.setBytes(&parameters, length: MemoryLayout<TVCableChannelParameters>.stride, index: 2)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 3)
        encoder.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))

        if !sources.isEmpty {
            encoder.memoryBarrier(scope: .buffers)
            encoder.setComputePipelineState(interferencePipeline)
            encoder.setBuffer(channelBuffer, offset: 0, index: 0)
            encoder.setBuffer(channelBuffer, offset: 0, index: 1)
            encoder.setBuffer(interferenceBuffer, offset: 0, index: 2)
            encoder.setBytes(&sourceCount, length: 4, index: 3)
            encoder.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 4)
            encoder.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        }

        encoder.memoryBarrier(scope: .buffers)
        encoder.setComputePipelineState(decodePipeline)
        encoder.setBuffer(channelBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputBuffer, offset: 0, index: 1)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 2)
        encoder.setBytes(&parameters, length: MemoryLayout<TVCableChannelParameters>.stride, index: 3)
        try raster.bindSync(sync, width: width, height: height, encoder: encoder)
        encoder.dispatchThreads(MTLSize(width: width * height, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        encoder.endEncoding()
        let texture = textureOutput ? try raster.encodeTexture(from: outputBuffer, width: width, height: height, command: command) : nil
        command.commit()
        command.waitUntilCompleted()
        guard command.status == .completed else { throw TVCableMetalError.commandFailed }
        return texture
    }


    /// Test-only stage dump: encode only. Used to isolate edge differences
    /// between encode, channel and decode instead of guessing.
    public func debugEncodedComposite(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                                      settings: TVCableSettings, frameIndex: Int64,
                                      standard: TVStandard) throws -> [Float] {
        var settings = settings
        settings.normalize()
        let length = max(64, Int((standard.activeDuration * standard.sampleRate).rounded()))
        let samples = length * height
        let rgbBytes = width * height * MemoryLayout<SIMD3<Float>>.stride
        ensureBuffers(rgbBytes: rgbBytes, samples: samples)
        guard let inputBuffer, let compositeBuffer else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        rgb.withUnsafeBytes { source in
            inputBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: rgbBytes)
        }
        var timing = TVCableCVBSTiming(width: UInt32(width), height: UInt32(height),
            length: UInt32(length), framePhase: TVCableCarrierPhase.frameUnits(frameIndex, height: height, standard: standard),
            linePhaseStep: TVCableCarrierPhase.lineStep(standard),
            activePhase: Float(TVCableCarrierPhase.activeCycles(standard)),
            phasePeriod: TVCableCarrierPhase.period(standard),
            standard: standard == .pal ? 0 : 1, frame: UInt32(truncatingIfNeeded: frameIndex))
        let command = queue.makeCommandBuffer()
        let encoder = command?.makeComputeCommandEncoder()
        let threads = min(256, encodePipeline.maxTotalThreadsPerThreadgroup)
        encoder?.setComputePipelineState(encodePipeline)
        encoder?.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder?.setBuffer(compositeBuffer, offset: 0, index: 1)
        encoder?.setBytes(&timing, length: MemoryLayout<TVCableCVBSTiming>.stride, index: 2)
        encoder?.dispatchThreads(MTLSize(width: samples, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        encoder?.endEncoding()
        command?.commit()
        command?.waitUntilCompleted()
        if command?.status == .error { throw TVCableMetalError.commandFailed }
        let pointer = compositeBuffer.contents().bindMemory(to: Float.self, capacity: samples)
        return Array(UnsafeBufferPointer(start: pointer, count: samples))
    }
    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    \(TVCableMetalRaster.shader)

    struct CableTiming {
        uint width;
        uint height;
        uint length;
        uint framePhase;
        uint linePhaseStep;
        float activePhase;
        uint phasePeriod;
        uint standard;
        uint frame;
    };

    struct CableInterference {
        uint kind;
        float intensity;
        float distance;
        float padding;
    };

    struct CableParams {
        float gain;
        int delay;
        float reflection;
        float gate;
        float noise;
        float w0;
        float w1;
        int padding;
    };

    static inline float cableHash(uint value) {
        uint x = value * 1664525u + 1013904223u;
        x ^= x >> 13;
        x *= 0x5bd1e995u;
        x ^= x >> 15;
        return float(x & 0xffffu) / 65535.0f;
    }

    static inline float2 cableLinePhase(CableTiming timing, uint row, uint sample,
                                        float vSign) {
        uint units = (timing.framePhase + row * timing.linePhaseStep) % timing.phasePeriod;
        float cycles = float(units) / float(timing.phasePeriod) + timing.activePhase
            + float(sample & 3u) * 0.25f;
        float phase = 6.28318530718f * fract(cycles);
        return float2(cos(phase), sin(phase) * vSign);
    }

    kernel void cableEncode(device const float* input [[buffer(0)]],
                            device float* composite [[buffer(1)]],
                            constant CableTiming& timing [[buffer(2)]],
                            uint id [[thread_position_in_grid]]) {
        uint row = id / timing.length;
        uint sample = id % timing.length;
        if (id >= timing.length * timing.height) { return; }
        float position = float(sample) * float(timing.width - 1)
            / float(max(1u, timing.length - 1));
        uint lower = min(timing.width - 1, uint(position));
        uint upper = min(timing.width - 1, lower + 1);
        float fraction = position - float(lower);
        float3 a = float3(input[(row * timing.width + lower) * 4 + 0],
                          input[(row * timing.width + lower) * 4 + 1],
                          input[(row * timing.width + lower) * 4 + 2]);
        float3 b = float3(input[(row * timing.width + upper) * 4 + 0],
                          input[(row * timing.width + upper) * 4 + 1],
                          input[(row * timing.width + upper) * 4 + 2]);
        float3 rgb = mix(a, b, fraction);
        float y = dot(rgb, float3(0.299f, 0.587f, 0.114f));
        float cb = (rgb.z - y) / 1.772f;
        float cr = (rgb.x - y) / 1.402f;
        uint absoluteLine = row + timing.frame * timing.height;
        float vSign = (timing.standard == 0u && (absoluteLine & 1u) == 1u) ? -1.0f : 1.0f;
        float2 carrier = cableLinePhase(timing, row, sample, vSign);
        composite[id] = y + cb * carrier.x + cr * carrier.y;
    }

    kernel void cablePrefilter(device const float* input [[buffer(0)]],
                               device float* output [[buffer(1)]],
                               constant CableTiming& timing [[buffer(2)]],
                               uint id [[thread_position_in_grid]]) {
        if (id >= timing.length * timing.height) { return; }
        uint row = id / timing.length;
        uint sample = id % timing.length;
        uint base = row * timing.length;
        const float taps[5] = { 0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f };
        float value = 0.0f;
        for (int tap = -2; tap <= 2; tap++) {
            int at = clamp(int(sample) + tap, 0, int(timing.length) - 1);
            value += taps[tap + 2] * input[base + uint(at)];
        }
        output[base + sample] = value;
    }

    kernel void cableChannelFull(device const float* input [[buffer(0)]],
                                 device float* output [[buffer(1)]],
                                 constant CableParams& p [[buffer(2)]],
                                 constant CableTiming& timing [[buffer(3)]],
                                 uint id [[thread_position_in_grid]]) {
        uint length = timing.length;
        uint row = id / length;
        uint sample = id % length;
        if (id >= length * timing.height) { return; }
        uint base = row * length;
        int index = int(sample) - p.delay;
        auto fetch = [&](int position) -> float {
            if (position < 0 || position >= int(length)) { return 0.0f; }
            return input[base + uint(position)];
        };
        float filtered = fetch(index - 1) * p.w1 + fetch(index) * p.w0 + fetch(index + 1) * p.w1;
        int tap = max(1, abs(p.delay) + 2);
        float delayed = fetch(index - tap - 1) * p.w1 + fetch(index - tap) * p.w0
            + fetch(index - tap + 1) * p.w1;
        float value = p.gain * (filtered + p.reflection * delayed);
        uint block = uint(sample / 24) + row * 97u;
        if (cableHash(block + timing.frame) < p.gate) {
            value *= cableHash(id + 9u + timing.frame) < 0.5f ? 0.05f : 0.35f;
        }
        value += (cableHash(id + 17u + timing.frame) - 0.5f) * p.noise;
        output[id] = value;
    }

    static inline float2 cablePhaseAt(CableTiming timing, uint row, int sample, float vSign) {
        int clamped = clamp(sample, 0, int(timing.length) - 1);
        return cableLinePhase(timing, row, uint(clamped), vSign);
    }

    kernel void cableInterference(device const float* input [[buffer(0)]],
                                  device float* output [[buffer(1)]],
                                  constant CableInterference* sources [[buffer(2)]],
                                  constant uint& sourceCount [[buffer(3)]],
                                  constant CableTiming& timing [[buffer(4)]],
                                  uint id [[thread_position_in_grid]]) {
        uint length = timing.length;
        uint row = id / length;
        if (id >= length * timing.height || row >= timing.height) { return; }
        uint sample = id % length;
        float rowValue = float(row) / float(max(1u, timing.height));
        float noise = cableHash(id + 17u + timing.frame) - 0.5f;
        float value = input[id];
        for (uint index = 0; index < sourceCount; index++) {
            CableInterference source = sources[index];
            float strength = source.intensity * (1.0f - source.distance * 0.85f);
            if (source.kind == 0u) {
                value += sin((rowValue * 9.0f + float(timing.frame) * 0.035f) * 6.2831853f)
                    * 0.10f * strength;
            } else if (source.kind == 1u) {
                float band = sin((rowValue * 31.0f + float(timing.frame) * 0.7f) * 6.2831853f);
                value += (band > 0.55f ? noise : noise * 0.35f) * 0.30f * strength;
            } else if (source.kind == 2u) {
                float pulse = max(0.0f, sin((float(timing.frame) * 0.09f + rowValue * 2.0f)
                    * 6.2831853f));
                value += (pulse * 0.18f + noise * 0.08f) * strength;
            } else if (source.kind == 3u) {
                value += sin((rowValue * 17.0f + float(timing.frame) * 0.02f) * 6.2831853f)
                    * 0.16f * strength;
                value += sin((rowValue * 34.0f + float(timing.frame) * 0.04f) * 6.2831853f)
                    * 0.05f * strength;
            } else {
                float roll = sin((rowValue * 2.5f + float(timing.frame) * 0.012f) * 6.2831853f);
                value += (roll * 0.14f + noise * 0.05f) * strength;
            }
        }
        output[id] = value;
    }

    kernel void cableDecode(device const float* input [[buffer(0)]],
                            device float* output [[buffer(1)]],
                            constant CableTiming& timing [[buffer(2)]],
                            constant CableParams& p [[buffer(3)]],
                            constant uint* offsets [[buffer(4)]],
                            constant uint2& sync [[buffer(5)]],
                            uint id [[thread_position_in_grid]]) {
        uint width = timing.width, height = timing.height, length = timing.length;
        if (id >= width * height) { return; }
        uint2 source = cableSourcePixel(id, width, height, offsets, sync);
        uint row = source.y;
        // Apply the FIR edge guard before moving the decoded line.
        uint x = width > 4u ? clamp(source.x, 2u, width - 3u) : source.x;
        float position = float(x) * float(length - 1) / float(max(1u, width - 1));
        int center = int(position);
        int base = int(row * length);
        const float taps[5] = { 0.10f, 0.20f, 0.40f, 0.20f, 0.10f };
        float luma = 0.0f;
        for (int j = 0; j < 5; j++) {
            int i = clamp(center + j - 2, 0, int(length) - 1);
            luma += taps[j] * input[base + i];
        }
        uint absoluteLine = row + timing.frame * height;
        float vSign = (timing.standard == 0u && (absoluteLine & 1u) == 1u) ? -1.0f : 1.0f;
        float inPhase = 0.0f, quadrature = 0.0f;
        for (int j = 0; j < 5; j++) {
            int i = clamp(center + j - 2, 0, int(length) - 1);
            float localLuma = 0.0f;
            for (int k = 0; k < 5; k++) {
                int n = clamp(i + k - 2, 0, int(length) - 1);
                localLuma += taps[k] * input[base + n];
            }
            float chroma = input[base + i] - localLuma;
            float2 carrier = cablePhaseAt(timing, row, i, vSign);
            inPhase += taps[j] * chroma * carrier.x;
            quadrature += taps[j] * chroma * carrier.y;
        }
        float cb = inPhase * 2.0f, cr = quadrature * 2.0f;
        float angle = float((1.0f - p.gain) * 0.08f);
        float c = cos(angle), s = sin(angle);
        float rotatedCb = cb * c - cr * s;
        float rotatedCr = cb * s + cr * c;
        float r = luma + 1.402f * rotatedCr;
        float bl = luma + 1.772f * rotatedCb;
        float g = (luma - 0.299f * r - 0.114f * bl) / 0.587f;
        output[id * 4 + 0] = clamp(r, 0.0f, 1.0f);
        output[id * 4 + 1] = clamp(g, 0.0f, 1.0f);
        output[id * 4 + 2] = clamp(bl, 0.0f, 1.0f);
        output[id * 4 + 3] = 1.0f;
    }
    """
}
#endif
