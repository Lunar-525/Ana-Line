import Foundation
import AnalogCore

/// Full-frame CVBS prototype: CPU encode/decode with a selectable channel
/// backend. It exists to measure the real split between CPU codec and the
/// data-parallel channel, and to compare CPU/Metal on the same 4fsc waveform.
public enum TVCableMetalReference {
    public enum Backend {
        case cpu
        case metal
    }

    public static func process(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                               settings: TVCableSettings, frameIndex: Int64,
                               standard: TVStandard = .pal,
                               backend: Backend,
                               metal: TVCableMetalChannel?) throws -> [SIMD3<Float>] {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off else { return rgb }
        guard settings.kind == .av || settings.kind == .bnc else {
            return TVCableReferenceProcessor.apply(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard)
        }
        guard rgb.count == width * height, width > 1, height > 0, settings.lines[0].connected else {
            return [SIMD3<Float>](repeating: .zero, count: rgb.count)
        }

        let length = max(64, Int((standard.activeDuration * standard.sampleRate).rounded()))
        let sampleRate = standard.sampleRate
        let phaseStep = Double.pi * 2 * standard.subcarrierHz / sampleRate
        let line = settings.lines[0]
        let parameters = TVCableChannelCPU.parameters(for: line, cable: settings)
        var flat = [Float](repeating: 0, count: height * length)

        for row in 0..<height {
            let (y, cb, cr) = upsample(rgb, row: row, width: width, length: length)
            let absoluteLine = Int(frameIndex) * height + row
            let vSign: Float = standard == .pal ? (absoluteLine % 2 == 0 ? 1 : -1) : 1
            let offset = TVCableCarrierPhase.offset(frame: frameIndex, row: row,
                height: height, standard: standard)
            for index in 0..<length {
                let phase = offset + Double(index) * phaseStep
                flat[row * length + index] = y[index]
                    + cb[index] * Float(cos(phase))
                    + vSign * cr[index] * Float(sin(phase))
            }
        }

        for row in 0..<height {
            let base = row * length
            let source = Array(flat[base..<(base + length)])
            let taps: [Float] = [0.0625, 0.25, 0.375, 0.25, 0.0625]
            for index in 0..<length {
                var value: Float = 0
                for tap in -2...2 {
                    let at = min(length - 1, max(0, index + tap))
                    value += taps[tap + 2] * source[at]
                }
                flat[base + index] = value
            }
        }

        let seed = UInt32(truncatingIfNeeded: frameIndex)
        let channel: [Float]
        switch backend {
        case .cpu:
            channel = TVCableChannelCPU.process(flat, channelCount: 1, rows: height,
                length: length, parameters: [parameters], seed: seed)
        case .metal:
            guard let metal else {
                throw TVCableMetalReferenceError.metalUnavailable
            }
            channel = try metal.process(flat, channelCount: 1, rows: height,
                length: length, parameters: [parameters], seed: seed)
        }
        guard channel.count == flat.count else {
            throw TVCableMetalReferenceError.invalidOutput
        }

        var output = [SIMD3<Float>](repeating: .zero, count: rgb.count)
        let taps: [Float] = [0.10, 0.20, 0.40, 0.20, 0.10]
        let hueAngle = Float((1 - parameters.gain) * 0.08)
        let cosine = cos(hueAngle), sine = sin(hueAngle)
        for row in 0..<height {
            let base = row * length
            let absoluteLine = Int(frameIndex) * height + row
            let vSign: Float = standard == .pal ? (absoluteLine % 2 == 0 ? 1 : -1) : 1
            let offset = TVCableCarrierPhase.offset(frame: frameIndex, row: row,
                height: height, standard: standard)
            for x in 0..<width {
                let position = Double(x) * Double(length - 1) / Double(max(1, width - 1))
                let center = Int(position)
                func sample(_ index: Int) -> Float {
                    let clamped = min(length - 1, max(0, index))
                    return channel[base + clamped]
                }
                var luma: Float = 0
                for j in 0..<5 { luma += taps[j] * sample(center + j - 2) }
                var inPhase: Float = 0, quadrature: Float = 0
                for j in 0..<5 {
                    let index = center + j - 2
                    let clamped = min(length - 1, max(0, index))
                    var localLuma: Float = 0
                    for k in 0..<5 { localLuma += taps[k] * sample(clamped + k - 2) }
                    let chroma = sample(clamped) - localLuma
                    let phase = offset + Double(clamped) * phaseStep
                    inPhase += taps[j] * chroma * Float(cos(phase))
                    quadrature += taps[j] * chroma * Float(sin(phase)) * vSign
                }
                let cb = inPhase * 2, cr = quadrature * 2
                let rotatedCb = cb * cosine - cr * sine
                let rotatedCr = cb * sine + cr * cosine
                let r = luma + 1.402 * rotatedCr
                let b = luma + 1.772 * rotatedCb
                let g = (luma - 0.299 * r - 0.114 * b) / 0.587
                output[row * width + x] = SIMD3(min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)))
            }
        }
        return TVCableEdgeGuard.apply(output, width: width, height: height)
    }

    private static func rgbToYCbCr(_ p: SIMD3<Float>) -> (Float, Float, Float) {
        let y = 0.299 * p.x + 0.587 * p.y + 0.114 * p.z
        return (y, (p.z - y) / 1.772, (p.x - y) / 1.402)
    }

    private static func yCbCrToRGB(_ y: Float, _ cb: Float, _ cr: Float) -> SIMD3<Float> {
        let r = y + 1.402 * cr
        let b = y + 1.772 * cb
        let g = (y - 0.299 * r - 0.114 * b) / 0.587
        return SIMD3(min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)))
    }

    private static func onePole(_ input: [Float], cutoff: Double, sampleRate: Double,
                                health: Double) -> [Float] {
        guard !input.isEmpty else { return input }
        let normalized = max(0.001, min(0.45, cutoff / max(1, sampleRate)))
        let base = 1 - exp(-Double.pi * 2 * normalized)
        let alpha = Float(min(0.999, max(0.0001, base * (0.35 + 0.65 * min(1, max(0, health))))))
        var output = [Float](repeating: 0, count: input.count)
        var state = input[0]
        for index in input.indices {
            state += alpha * (input[index] - state)
            output[index] = state
        }
        return output
    }

    private static func upsample(_ rgb: [SIMD3<Float>], row: Int, width: Int,
                                 length: Int) -> (y: [Float], cb: [Float], cr: [Float]) {
        var y = [Float](repeating: 0, count: length)
        var cb = [Float](repeating: 0, count: length)
        var cr = [Float](repeating: 0, count: length)
        let scale = width > 1 ? Double(width - 1) / Double(max(1, length - 1)) : 0
        for index in 0..<length {
            let position = Double(index) * scale
            let lower = min(width - 1, Int(position))
            let upper = min(width - 1, lower + 1)
            let fraction = Float(position - Double(lower))
            let pixel = rgb[row * width + lower] * (1 - fraction)
                + rgb[row * width + upper] * fraction
            let (luma, blue, red) = rgbToYCbCr(pixel)
            y[index] = luma; cb[index] = blue; cr[index] = red
        }
        return (y, cb, cr)
    }

    private static func downsample(_ y: [Float], _ cb: [Float], _ cr: [Float],
                                   width: Int, length: Int) -> [SIMD3<Float>] {
        var output = [SIMD3<Float>](repeating: .zero, count: width)
        let scale = length > 1 ? Double(length - 1) / Double(max(1, width - 1)) : 0
        for x in 0..<width {
            let position = Double(x) * scale
            let lower = min(length - 1, Int(position))
            let upper = min(length - 1, lower + 1)
            let fraction = Float(position - Double(lower))
            output[x] = yCbCrToRGB(
                y[lower] * (1 - fraction) + y[upper] * fraction,
                cb[lower] * (1 - fraction) + cb[upper] * fraction,
                cr[lower] * (1 - fraction) + cr[upper] * fraction)
        }
        return output
    }
}

public enum TVCableMetalReferenceError: Error, LocalizedError {
    case metalUnavailable
    case invalidOutput
    public var errorDescription: String? {
        switch self {
        case .metalUnavailable: return "Metal cable channel is unavailable"
        case .invalidOutput: return "The Metal cable channel returned an incomplete frame"
        }
    }
}
