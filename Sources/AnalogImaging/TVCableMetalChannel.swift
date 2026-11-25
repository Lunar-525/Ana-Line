import Foundation

/// Parameters for one cable channel in the Metal prototype. The CPU and GPU
/// use the same values and the same deterministic noise/gate hash.
public struct TVCableChannelParameters: Sendable, Equatable {
    public var gain: Float
    public var delay: Int32
    public var reflection: Float
    public var gate: Float
    public var noise: Float
    public var w0: Float
    public var w1: Float
    public var padding: Int32 = 0

    public init(gain: Float, delay: Int32, reflection: Float, gate: Float,
                noise: Float, w0: Float, w1: Float) {
        self.gain = gain
        self.delay = delay
        self.reflection = reflection
        self.gate = gate
        self.noise = noise
        self.w0 = w0
        self.w1 = w1
    }
}

/// CPU twin of the Metal channel kernel. It processes a flat batch laid out as
/// [channel][row][sample], so the prototype can compare the exact same work.
public enum TVCableChannelCPU {
    private static func hash(_ value: UInt32) -> Float {
        var x = value &* 1_664_525 &+ 1_013_904_223
        x ^= x >> 13
        x = x &* 0x5bd1e995
        x ^= x >> 15
        return Float(x & 0xffff) / 65535
    }

    public static func process(_ input: [Float], channelCount: Int, rows: Int,
                               length: Int, parameters: [TVCableChannelParameters],
                               seed: UInt32) -> [Float] {
        guard channelCount > 0, rows > 0, length > 0,
              parameters.count >= channelCount,
              input.count >= channelCount * rows * length else { return [] }
        let perChannel = rows * length
        var output = [Float](repeating: 0, count: perChannel * channelCount)
        for id in 0..<output.count {
            let channel = id / perChannel
            let offset = id % perChannel
            let row = offset / length
            let sample = offset % length
            let p = parameters[channel]
            let base = channel * perChannel + row * length
            let index = sample - Int(p.delay)
            func fetch(_ position: Int) -> Float {
                guard position >= 0, position < length else { return 0 }
                return input[base + position]
            }
            let filtered = fetch(index - 1) * p.w1 + fetch(index) * p.w0 + fetch(index + 1) * p.w1
            let tap = max(1, abs(Int(p.delay)) + 2)
            let delayed = fetch(index - tap - 1) * p.w1 + fetch(index - tap) * p.w0
                + fetch(index - tap + 1) * p.w1
            var value = p.gain * (filtered + p.reflection * delayed)
            let block = UInt32(sample / 24) &+ UInt32(row) &* 97 &+ UInt32(channel) &* 17
            if hash(block &+ seed) < p.gate {
                value *= hash(UInt32(id) &+ 9 &+ seed) < 0.5 ? 0.05 : 0.35
            }
            value += (hash(UInt32(id) &+ 17 &+ seed) - 0.5) * p.noise
            output[id] = value
        }
        return output
    }

    public static func parameters(for line: TVCableSettings.Line,
                                  cable: TVCableSettings) -> TVCableChannelParameters {
        let health = cable.cableHealth * line.connectorHealth * (0.35 + 0.65 * line.tightness)
        let cablePenalty = max(0.15, 1 - abs(cable.cableImpedance - 75) / 50)
        let connectorPenalty = max(0.15, 1 - abs(line.connectorImpedance - 75) / 50)
        let gain = Float(min(1.2, max(0, 0.08 + 0.92 * health * cablePenalty * connectorPenalty)))
        let mismatch = (abs(cable.cableImpedance - 75) + abs(line.connectorImpedance - 75)) / 100
        let reflection = Float(min(0.38, max(0, mismatch * 0.28
            + (1 - line.tightness) * 0.12 + (1 - line.connectorHealth) * 0.10)))
        let gate = Float((1 - line.tightness) * 0.12 + (1 - health) * 0.06)
        let noise = Float((1 - health) * 0.18)
        // A three-tap low-pass. More smoothing for lower bandwidth or health.
        let normalized = min(1, max(0, line.bandwidthMHz / 8))
        let smooth = Float(min(0.44, max(0, (1 - normalized) * 0.35
            + (1 - health) * 0.18)))
        let center = 1 - 2 * smooth
        return TVCableChannelParameters(gain: gain, delay: Int32(line.delaySamples.rounded()),
            reflection: reflection, gate: gate, noise: noise, w0: center, w1: smooth)
    }
}

#if canImport(Metal)
import Metal

/// Prototype Metal channel stage. It deliberately stops at the shared channel:
/// encode/decode remain on the CPU in this step. One command buffer, one
/// dispatch and one wait replace a synchronous call per effect.
public final class TVCableMetalChannel: @unchecked Sendable {
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState
    private var inputBuffer: MTLBuffer?
    private var outputBuffer: MTLBuffer?
    private var inputCapacity = 0
    private var outputCapacity = 0

    public let deviceName: String

    public init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.source, options: nil),
              let function = library.makeFunction(name: "cableChannel"),
              let pipeline = try? device.makeComputePipelineState(function: function) else {
            return nil
        }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.deviceName = device.name
    }

    private func ensureBuffers(inputCount: Int) {
        if inputBuffer == nil || inputCapacity < inputCount {
            inputCapacity = max(inputCount, 1)
            inputBuffer = device.makeBuffer(length: inputCapacity * MemoryLayout<Float>.stride,
                options: .storageModeShared)
        }
        if outputBuffer == nil || outputCapacity < inputCount {
            outputCapacity = max(inputCount, 1)
            outputBuffer = device.makeBuffer(length: outputCapacity * MemoryLayout<Float>.stride,
                options: .storageModeShared)
        }
    }

    public func process(_ input: [Float], channelCount: Int, rows: Int, length: Int,
                        parameters: [TVCableChannelParameters], seed: UInt32) throws -> [Float] {
        let count = channelCount * rows * length
        guard count > 0, input.count >= count, parameters.count >= channelCount else {
            return []
        }
        ensureBuffers(inputCount: count)
        guard let inputBuffer, let outputBuffer else { return [] }
        input.withUnsafeBytes { source in
            inputBuffer.contents().copyMemory(from: source.baseAddress!, byteCount: count * 4)
        }
        var rows32 = UInt32(rows)
        var length32 = UInt32(length)
        var channels32 = UInt32(channelCount)
        var seed32 = seed
        var parameters = parameters
        let command = queue.makeCommandBuffer()
        let encoder = command?.makeComputeCommandEncoder()
        encoder?.setComputePipelineState(pipeline)
        encoder?.setBuffer(inputBuffer, offset: 0, index: 0)
        encoder?.setBuffer(outputBuffer, offset: 0, index: 1)
        parameters.withUnsafeBytes { bytes in
            encoder?.setBytes(bytes.baseAddress!, length: bytes.count, index: 2)
        }
        encoder?.setBytes(&rows32, length: 4, index: 3)
        encoder?.setBytes(&length32, length: 4, index: 4)
        encoder?.setBytes(&channels32, length: 4, index: 5)
        encoder?.setBytes(&seed32, length: 4, index: 6)
        let threads = pipeline.maxTotalThreadsPerThreadgroup
        encoder?.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
            threadsPerThreadgroup: MTLSize(width: min(256, threads), height: 1, depth: 1))
        encoder?.endEncoding()
        command?.commit()
        command?.waitUntilCompleted()
        if command?.status == .error { throw TVCableMetalError.commandFailed }
        let pointer = outputBuffer.contents().bindMemory(to: Float.self, capacity: count)
        return Array(UnsafeBufferPointer(start: pointer, count: count))
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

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

    static inline float cableFetch(device const float* input, uint base,
                                   int position, uint length) {
        if (position < 0 || position >= int(length)) { return 0.0f; }
        return input[base + uint(position)];
    }

    static inline float cableHash(uint value) {
        uint x = value * 1664525u + 1013904223u;
        x ^= x >> 13;
        x *= 0x5bd1e995u;
        x ^= x >> 15;
        return float(x & 0xffffu) / 65535.0f;
    }

    kernel void cableChannel(device const float* input [[buffer(0)]],
                             device float* output [[buffer(1)]],
                             constant CableParams* params [[buffer(2)]],
                             constant uint& rows [[buffer(3)]],
                             constant uint& length [[buffer(4)]],
                             constant uint& channelCount [[buffer(5)]],
                             constant uint& seed [[buffer(6)]],
                             uint id [[thread_position_in_grid]]) {
        uint perChannel = rows * length;
        if (id >= perChannel * channelCount) { return; }
        uint channel = id / perChannel;
        uint offset = id % perChannel;
        uint row = offset / length;
        uint sample = offset % length;
        CableParams p = params[channel];
        int index = int(sample) - p.delay;
        uint base = channel * perChannel + row * length;

        float filtered = cableFetch(input, base, index - 1, length) * p.w1
            + cableFetch(input, base, index, length) * p.w0
            + cableFetch(input, base, index + 1, length) * p.w1;
        int tap = max(1, abs(p.delay) + 2);
        float delayed = cableFetch(input, base, index - tap - 1, length) * p.w1
            + cableFetch(input, base, index - tap, length) * p.w0
            + cableFetch(input, base, index - tap + 1, length) * p.w1;
        float value = p.gain * (filtered + p.reflection * delayed);

        uint block = uint(sample / 24) + row * 97u + channel * 17u;
        if (cableHash(block + seed) < p.gate) {
            value *= cableHash(id + 9u + seed) < 0.5f ? 0.05f : 0.35f;
        }
        value += (cableHash(id + 17u + seed) - 0.5f) * p.noise;
        output[id] = value;
    }
    """
}

public enum TVCableMetalError: Error, LocalizedError {
    case commandFailed
    public var errorDescription: String? { "The cable Metal command failed" }
}
#endif
