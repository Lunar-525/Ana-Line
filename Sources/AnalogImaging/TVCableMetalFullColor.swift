import Foundation
import AnalogCore

/// Full-GPU S-Video and YPbPr prototype. S-Video keeps Y baseband and C
/// modulated; YPbPr keeps three baseband channels. Encode, shared channel and
/// decode run in one command buffer.
#if canImport(Metal)
import Metal

private struct TVCableColorInterference {
    var kind: UInt32
    var intensity: Float
    var distance: Float
    var padding: Float
}

private struct TVCableColorTiming {
    var width: UInt32
    var height: UInt32
    var length: UInt32
    var channels: UInt32
    var path: UInt32
    var standard: UInt32
    var frame: UInt32
    var framePhase: UInt32
    var linePhaseStep: UInt32
    var activePhase: Float
    var phasePeriod: UInt32
}

public final class TVCableMetalFullColor: @unchecked Sendable {
    private let device: MTLDevice
    private let raster: TVCableMetalRaster
    private let queue: MTLCommandQueue
    private let encodePipeline: MTLComputePipelineState
    private let channelPipeline: MTLComputePipelineState
    private let decodePipeline: MTLComputePipelineState
    private let interferencePipeline: MTLComputePipelineState
    private var inputBuffer: MTLBuffer?
    private var encodedBuffer: MTLBuffer?
    private var damagedBuffer: MTLBuffer?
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
              let encode = library.makeFunction(name: "colorEncode"),
              let channel = library.makeFunction(name: "colorChannel"),
              let decode = library.makeFunction(name: "colorDecode"),
              let interference = library.makeFunction(name: "colorInterference"),
              let encodePipeline = try? device.makeComputePipelineState(function: encode),
              let channelPipeline = try? device.makeComputePipelineState(function: channel),
              let decodePipeline = try? device.makeComputePipelineState(function: decode),
              let interferencePipeline = try? device.makeComputePipelineState(function: interference) else {
            return nil
        }
        self.device = device
        self.raster = raster
        self.queue = queue
        self.encodePipeline = encodePipeline
        self.channelPipeline = channelPipeline
        self.decodePipeline = decodePipeline
        self.interferencePipeline = interferencePipeline
        self.deviceName = device.name
    }

    private func ensureBuffers(rgbBytes: Int, sampleCount: Int) {
        if inputBuffer == nil || inputCapacity < rgbBytes {
            inputCapacity = max(rgbBytes, 1)
            inputBuffer = device.makeBuffer(length: inputCapacity, options: .storageModeShared)
        }
        if encodedBuffer == nil || sampleCapacity < sampleCount {
            sampleCapacity = max(sampleCount, 1)
            encodedBuffer = device.makeBuffer(length: sampleCapacity * 4, options: .storageModeShared)
            damagedBuffer = device.makeBuffer(length: sampleCapacity * 4, options: .storageModeShared)
        }
        if outputBuffer == nil || outputCapacity < rgbBytes {
            outputCapacity = max(rgbBytes, 1)
            outputBuffer = device.makeBuffer(length: outputCapacity, options: .storageModeShared)
        }
    }

    public func process(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                        settings: TVCableSettings, frameIndex: Int64,
                        standard: TVStandard, sync: TVCableSyncState? = nil) throws -> [SIMD3<Float>] {
        if (settings.kind == .sVideo || settings.kind == .component), rgb.count == width * height,
           settings.lines.first?.connected == false {
            return [SIMD3<Float>](repeating: .zero, count: rgb.count)
        }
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
        let path: UInt32
        switch settings.kind {
        case .sVideo: path = 0
        case .component: path = 1
        default: throw TVCableMetalReferenceError.invalidOutput
        }
        guard width > 0, height > 0, rgb.count == width * height, settings.lines[0].connected else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        let channels = settings.kind.lineCount
        let length = max(64, Int((standard.activeDuration * standard.sampleRate).rounded()))
        let samples = height * length
        let total = samples * channels
        let rgbBytes = width * height * MemoryLayout<SIMD3<Float>>.stride
        ensureBuffers(rgbBytes: rgbBytes, sampleCount: total)
        guard let inputBuffer, let encodedBuffer, let damagedBuffer, let outputBuffer else {
            throw TVCableMetalReferenceError.invalidOutput
        }
        rgb.withUnsafeBytes { source in
            inputBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: rgbBytes)
        }
        var timing = TVCableColorTiming(width: UInt32(width), height: UInt32(height),
            length: UInt32(length), channels: UInt32(channels), path: path,
            standard: standard == .pal ? 0 : 1, frame: UInt32(truncatingIfNeeded: frameIndex),
            framePhase: TVCableCarrierPhase.frameUnits(frameIndex, height: height, standard: standard),
            linePhaseStep: TVCableCarrierPhase.lineStep(standard),
            activePhase: Float(TVCableCarrierPhase.activeCycles(standard)),
            phasePeriod: TVCableCarrierPhase.period(standard))
        var parameters = settings.lines.map { TVCableChannelCPU.parameters(for: $0, cable: settings) }
        let sources = settings.interferences.filter(\.enabled).map { source -> TVCableColorInterference in
            let kind: UInt32
            switch source.kind {
            case .mains: kind = 0
            case .microwave: kind = 1
            case .compressor: kind = 2
            case .transformer: kind = 3
            case .groundPotential: kind = 4
            }
            return TVCableColorInterference(kind: kind, intensity: Float(source.intensity),
                distance: Float(source.distance), padding: 0)
        }
        let sourceBytes = sources.count * MemoryLayout<TVCableColorInterference>.stride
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
        for index in 1..<channels where !settings.lines[index].connected {
            parameters[index].gain = 0
            parameters[index].reflection = 0
            parameters[index].gate = 0
            parameters[index].noise = 0
            parameters[index].w0 = 1
            parameters[index].w1 = 0
        }
        guard let command = queue.makeCommandBuffer(), let encoder = command.makeComputeCommandEncoder() else {
            throw TVCableMetalError.commandFailed
        }
        let threads = min(256, encodePipeline.maxTotalThreadsPerThreadgroup)

        encoder.setComputePipelineState(encodePipeline)
        encoder.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder.setBuffer(encodedBuffer, offset: 0, index: 1)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableColorTiming>.stride, index: 2)
        encoder.dispatchThreads(MTLSize(width: total, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))

        encoder.memoryBarrier(scope: .buffers)
        encoder.setComputePipelineState(channelPipeline)
        encoder.setBuffer(encodedBuffer, offset: 0, index: 0)
        encoder.setBuffer(damagedBuffer, offset: 0, index: 1)
        parameters.withUnsafeBytes { bytes in
            encoder.setBytes(bytes.baseAddress!, length: bytes.count, index: 2)
        }
        encoder.setBytes(&timing, length: MemoryLayout<TVCableColorTiming>.stride, index: 3)
        encoder.dispatchThreads(MTLSize(width: total, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))

        if !sources.isEmpty {
            encoder.memoryBarrier(scope: .buffers)
            encoder.setComputePipelineState(interferencePipeline)
            encoder.setBuffer(damagedBuffer, offset: 0, index: 0)
            encoder.setBuffer(damagedBuffer, offset: 0, index: 1)
            encoder.setBuffer(interferenceBuffer, offset: 0, index: 2)
            encoder.setBytes(&sourceCount, length: 4, index: 3)
            encoder.setBytes(&timing, length: MemoryLayout<TVCableColorTiming>.stride, index: 4)
            encoder.dispatchThreads(MTLSize(width: total, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        }

        encoder.memoryBarrier(scope: .buffers)
        encoder.setComputePipelineState(decodePipeline)
        encoder.setBuffer(damagedBuffer, offset: 0, index: 0)
        encoder.setBuffer(outputBuffer, offset: 0, index: 1)
        encoder.setBytes(&timing, length: MemoryLayout<TVCableColorTiming>.stride, index: 2)
        encoder.setBytes(&parameters, length: MemoryLayout<TVCableChannelParameters>.stride * channels, index: 3)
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

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    \(TVCableMetalRaster.shader)

    struct ColorTiming {
        uint width;
        uint height;
        uint length;
        uint channels;
        uint path;
        uint standard;
        uint frame;
        uint framePhase;
        uint linePhaseStep;
        float activePhase;
        uint phasePeriod;
    };

    struct ColorInterference {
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

    static inline float colorHash(uint value) {
        uint x = value * 1664525u + 1013904223u;
        x ^= x >> 13;
        x *= 0x5bd1e995u;
        x ^= x >> 15;
        return float(x & 0xffffu) / 65535.0f;
    }

    static inline float2 colorPhase(ColorTiming t, uint row, uint sample, float sign) {
        uint units = (t.framePhase + row * t.linePhaseStep) % t.phasePeriod;
        float cycles = float(units) / float(t.phasePeriod) + t.activePhase
            + float(sample & 3u) * 0.25f;
        float phase = 6.28318530718f * fract(cycles);
        return float2(cos(phase), sin(phase) * sign);
    }

    kernel void colorEncode(device const float* input [[buffer(0)]],
                            device float* encoded [[buffer(1)]],
                            constant ColorTiming& t [[buffer(2)]],
                            uint id [[thread_position_in_grid]]) {
        uint samples = t.height * t.length;
        if (id >= samples * t.channels) { return; }
        uint channel = id / samples;
        uint offset = id % samples;
        uint row = offset / t.length;
        uint sample = offset % t.length;
        float position = float(sample) * float(t.width - 1) / float(max(1u, t.length - 1));
        uint lower = min(t.width - 1, uint(position));
        uint upper = min(t.width - 1, lower + 1);
        float f = position - float(lower);
        float3 a = float3(input[(row * t.width + lower) * 4 + 0],
                          input[(row * t.width + lower) * 4 + 1],
                          input[(row * t.width + lower) * 4 + 2]);
        float3 b = float3(input[(row * t.width + upper) * 4 + 0],
                          input[(row * t.width + upper) * 4 + 1],
                          input[(row * t.width + upper) * 4 + 2]);
        float3 rgb = mix(a, b, f);
        float luma = dot(rgb, float3(0.299f, 0.587f, 0.114f));
        float cb = (rgb.z - luma) / 1.772f;
        float cr = (rgb.x - luma) / 1.402f;
        uint absoluteLine = row + t.frame * t.height;
        float sign = (t.standard == 0u && (absoluteLine & 1u) == 1u) ? -1.0f : 1.0f;
        if (t.path == 0u) {
            if (channel == 0u) { encoded[id] = luma; }
            else {
                float2 c = colorPhase(t, row, sample, sign);
                encoded[id] = cb * c.x + cr * c.y;
            }
        } else {
            encoded[id] = channel == 0u ? luma : (channel == 1u ? cb : cr);
        }
    }

    kernel void colorChannel(device const float* input [[buffer(0)]],
                             device float* output [[buffer(1)]],
                             constant CableParams* params [[buffer(2)]],
                             constant ColorTiming& t [[buffer(3)]],
                             uint id [[thread_position_in_grid]]) {
        uint samples = t.height * t.length;
        if (id >= samples * t.channels) { return; }
        uint channel = id / samples;
        uint offset = id % samples;
        uint row = offset / t.length;
        uint sample = offset % t.length;
        CableParams p = params[channel];
        uint base = channel * samples + row * t.length;
        int index = int(sample) - p.delay;
        auto fetch = [&](int position) -> float {
            if (position < 0 || position >= int(t.length)) { return 0.0f; }
            return input[base + uint(position)];
        };
        float filtered = fetch(index - 1) * p.w1 + fetch(index) * p.w0 + fetch(index + 1) * p.w1;
        int tap = max(1, abs(p.delay) + 2);
        float delayed = fetch(index - tap - 1) * p.w1 + fetch(index - tap) * p.w0
            + fetch(index - tap + 1) * p.w1;
        float value = p.gain * (filtered + p.reflection * delayed);
        uint block = uint(sample / 24) + row * 97u + channel * 17u;
        if (colorHash(block + t.frame) < p.gate) {
            value *= colorHash(id + 9u + t.frame) < 0.5f ? 0.05f : 0.35f;
        }
        value += (colorHash(id + 17u + t.frame) - 0.5f) * p.noise;
        output[id] = value;
    }

    kernel void colorInterference(device const float* input [[buffer(0)]],
                                  device float* output [[buffer(1)]],
                                  constant ColorInterference* sources [[buffer(2)]],
                                  constant uint& sourceCount [[buffer(3)]],
                                  constant ColorTiming& t [[buffer(4)]],
                                  uint id [[thread_position_in_grid]]) {
        uint samples = t.height * t.length;
        if (id >= samples * t.channels) { return; }
        uint channel = id / samples;
        uint offset = id % samples;
        uint row = offset / t.length;
        float rowValue = float(row) / float(max(1u, t.height));
        float noise = colorHash(id + 17u + t.frame) - 0.5f;
        float value = input[id];
        for (uint index = 0; index < sourceCount; index++) {
            ColorInterference source = sources[index];
            float strength = source.intensity * (1.0f - source.distance * 0.85f);
            if (source.kind == 0u) {
                value += sin((rowValue * 9.0f + float(t.frame) * 0.035f) * 6.2831853f)
                    * 0.10f * strength;
            } else if (source.kind == 1u) {
                float band = sin((rowValue * 31.0f + float(t.frame) * 0.7f) * 6.2831853f);
                value += (band > 0.55f ? noise : noise * 0.35f) * 0.30f * strength;
            } else if (source.kind == 2u) {
                float pulse = max(0.0f, sin((float(t.frame) * 0.09f + rowValue * 2.0f)
                    * 6.2831853f));
                value += (pulse * 0.18f + noise * 0.08f) * strength;
            } else if (source.kind == 3u) {
                value += sin((rowValue * 17.0f + float(t.frame) * 0.02f) * 6.2831853f)
                    * 0.16f * strength;
                value += sin((rowValue * 34.0f + float(t.frame) * 0.04f) * 6.2831853f)
                    * 0.05f * strength;
            } else {
                float roll = sin((rowValue * 2.5f + float(t.frame) * 0.012f) * 6.2831853f);
                value += (roll * 0.14f + noise * 0.05f) * strength;
            }
        }
        output[id] = value;
    }

    kernel void colorDecode(device const float* input [[buffer(0)]],
                            device float* output [[buffer(1)]],
                            constant ColorTiming& t [[buffer(2)]],
                            constant CableParams* params [[buffer(3)]],
                            constant uint* offsets [[buffer(4)]],
                            constant uint2& sync [[buffer(5)]],
                            uint id [[thread_position_in_grid]]) {
        if (id >= t.width * t.height) { return; }
        uint2 source = cableSourcePixel(id, t.width, t.height, offsets, sync);
        uint row = source.y;
        uint x = source.x;
        uint samples = t.height * t.length;
        float position = float(x) * float(t.length - 1) / float(max(1u, t.width - 1));
        int center = int(position);
        const float taps[5] = { 0.10f, 0.20f, 0.40f, 0.20f, 0.10f };
        auto fetch = [&](uint channel, int sample) -> float {
            int clamped = clamp(sample, 0, int(t.length) - 1);
            return input[channel * samples + row * t.length + uint(clamped)];
        };
        float luma = 0.0f;
        for (int j = 0; j < 5; j++) { luma += taps[j] * fetch(0, center + j - 2); }
        uint absoluteLine = row + t.frame * t.height;
        float sign = (t.standard == 0u && (absoluteLine & 1u) == 1u) ? -1.0f : 1.0f;
        float cb = 0.0f, cr = 0.0f;
        if (t.path == 0u) {
            float inPhase = 0.0f, quadrature = 0.0f;
            for (int j = 0; j < 5; j++) {
                int sample = clamp(center + j - 2, 0, int(t.length) - 1);
                float2 carrier = colorPhase(t, row, uint(sample), sign);
                float chroma = fetch(1, sample);
                inPhase += taps[j] * chroma * carrier.x;
                quadrature += taps[j] * chroma * carrier.y;
            }
            cb = inPhase * 2.0f; cr = quadrature * 2.0f;
        } else {
            for (int j = 0; j < 5; j++) {
                cb += taps[j] * fetch(1, center + j - 2);
                cr += taps[j] * fetch(2, center + j - 2);
            }
        }
        float angle = float((1.0f - params[0].gain) * 0.08f);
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
