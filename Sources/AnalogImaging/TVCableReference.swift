import Foundation
import AnalogCore

public enum TVCableReferenceProcessor {
    private static let twoPi = Double.pi * 2

    private static func hash(_ index: Int, _ frame: Int64) -> Float {
        var x = UInt64(bitPattern: Int64(index) &* 2_654_435_761)
        x ^= UInt64(bitPattern: frame &* 40_503)
        x ^= x >> 13; x = x &* 0x5bd1e995; x ^= x >> 15
        return Float(x & 0xffff) / 65535
    }

    private static func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double {
        min(high, max(low, value))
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

    private static func interference(_ settings: TVCableSettings, y: Int, height: Int,
                                     index: Int, frame: Int64, noise: Float) -> Float {
        var value: Float = 0
        let row = Float(y) / Float(max(1, height))
        for source in settings.interferences where source.enabled {
            let strength = Float(source.intensity) * (1 - Float(source.distance) * 0.85)
            switch source.kind {
            case .mains:
                value += sin((row * 9 + Float(frame) * 0.035) * .pi * 2) * 0.10 * strength
            case .microwave:
                let band = sin((row * 31 + Float(frame) * 0.7) * .pi * 2)
                value += (band > 0.55 ? noise : noise * 0.35) * 0.30 * strength
            case .compressor:
                let pulse = max(0, sin((Float(frame) * 0.09 + row * 2) * .pi * 2))
                value += (pulse * 0.18 + noise * 0.08) * strength
            case .transformer:
                value += sin((row * 17 + Float(frame) * 0.02) * .pi * 2) * 0.16 * strength
                value += sin((row * 34 + Float(frame) * 0.04) * .pi * 2) * 0.05 * strength
            case .groundPotential:
                let roll = sin((row * 2.5 + Float(frame) * 0.012) * .pi * 2)
                value += (roll * 0.14 + noise * 0.05) * strength
            }
        }
        return value
    }

    private static func onePole(_ input: [Float], cutoff: Double, sampleRate: Double,
                                health: Double = 1) -> [Float] {
        guard !input.isEmpty else { return input }
        let normalized = max(0.001, min(0.45, cutoff / max(1, sampleRate)))
        let base = 1 - exp(-twoPi * normalized)
        let alpha = Float(min(0.999, max(0.0001, base * (0.35 + 0.65 * clamp(health, 0, 1)))))
        var output = [Float](repeating: 0, count: input.count)
        var state = input[0]
        for index in input.indices {
            state += alpha * (input[index] - state)
            output[index] = state
        }
        return output
    }

    private static func lineHealth(_ line: TVCableSettings.Line, _ cable: TVCableSettings) -> Double {
        cable.cableHealth * line.connectorHealth * (0.35 + 0.65 * line.tightness)
    }

    private static func channel(_ input: [Float], line: TVCableSettings.Line,
                                cable: TVCableSettings, row: Int, height: Int,
                                frame: Int64, channelIndex: Int,
                                sampleRate: Double) -> [Float] {
        guard !input.isEmpty else { return input }
        let health = lineHealth(line, cable)
        let bandwidth = min(line.bandwidthMHz * 1_000_000, sampleRate * 0.45)
        let filtered = onePole(input, cutoff: bandwidth, sampleRate: sampleRate, health: health)

        let delay = Int(line.delaySamples.rounded())
        var shifted = filtered
        if delay > 0 {
            for index in input.indices {
                shifted[index] = index >= delay ? filtered[index - delay] : 0
            }
        } else if delay < 0 {
            for index in input.indices {
                shifted[index] = filtered[min(input.count - 1, index - delay)]
            }
        }

        let impedanceMismatch = (abs(cable.cableImpedance - 75)
            + abs(line.connectorImpedance - 75)) / 100
        let reflection = Float(min(0.38, max(0, impedanceMismatch * 0.28
            + (1 - line.tightness) * 0.12 + (1 - line.connectorHealth) * 0.10)))
        let tap = max(1, abs(delay) + 2)
        if reflection > 0.001, tap < input.count {
            let base = shifted
            for index in tap..<input.count {
                shifted[index] = base[index] + base[index - tap] * reflection
            }
        }

        let cablePenalty = max(0.15, 1 - abs(cable.cableImpedance - 75) / 50)
        let connectorPenalty = max(0.15, 1 - abs(line.connectorImpedance - 75) / 50)
        let gain = Float(min(1.2, max(0, 0.08 + 0.92 * health * cablePenalty * connectorPenalty)))
        let gateProbability = (1 - line.tightness) * 0.12 + (1 - health) * 0.06
        let rowHum = interference(cable, y: row, height: height, index: row * input.count,
            frame: frame, noise: 0)
        let rowNoiseGain = interference(cable, y: row, height: height, index: row * input.count,
            frame: frame, noise: 1) - rowHum
        var output = [Float](repeating: 0, count: input.count)
        var gated = false
        for index in input.indices {
            if index % 24 == 0 {
                let absoluteBlock = Int(frame) &* 1_000_003 &+ row &* 97 &+ index / 24 &+ channelIndex &* 17
                gated = hash(absoluteBlock, frame) < Float(gateProbability)
            }
            let absoluteIndex = Int(frame) &* 1_000_003 &+ row &* input.count &+ index
            var value = shifted[index] * gain
            value += (hash(absoluteIndex, frame &+ Int64(channelIndex &* 31)) - 0.5)
                * Float(1 - health) * 0.18
            value += rowHum + (hash(absoluteIndex &+ 17, frame) - 0.5) * rowNoiseGain
            if gated {
                value *= hash(absoluteIndex &+ 9, frame &+ Int64(channelIndex)) < 0.5 ? 0.05 : 0.35
            }
            output[index] = value
        }
        return output
    }

    private static func hue(_ line: TVCableSettings.Line) -> Float {
        Float((1 - line.connectorHealth) * 0.22 + line.delaySamples * 0.015)
    }

    private static func rotate(_ cb: Float, _ cr: Float, by angle: Float) -> (Float, Float) {
        let c = cos(angle), s = sin(angle)
        return (cb * c - cr * s, cb * s + cr * c)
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
            let luma = y[lower] * (1 - fraction) + y[upper] * fraction
            let blue = cb[lower] * (1 - fraction) + cb[upper] * fraction
            let red = cr[lower] * (1 - fraction) + cr[upper] * fraction
            output[x] = yCbCrToRGB(luma, blue, red)
        }
        return output
    }

    private static func compositeLowpass(_ input: [Float]) -> [Float] {
        guard input.count > 4 else { return input }
        let taps: [Float] = [0.0625, 0.25, 0.375, 0.25, 0.0625]
        var output = input
        for index in input.indices {
            var value: Float = 0
            for tap in -2...2 {
                let source = min(input.count - 1, max(0, index + tap))
                value += taps[tap + 2] * input[source]
            }
            output[index] = value
        }
        return output
    }

    public static func apply(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                             settings: TVCableSettings, frameIndex: Int64,
                             standard: TVStandard = .pal) -> [SIMD3<Float>] {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off, settings.kind.lineCount > 0,
              rgb.count == width * height, width > 1, height > 0 else { return rgb }
        let kind = settings.kind
        let lines = settings.lines
        guard lines[0].connected else {
            return [SIMD3<Float>](repeating: .zero, count: rgb.count)
        }

        let length = max(64, Int((standard.activeDuration * standard.sampleRate).rounded()))
        let sampleRate = standard.sampleRate
        let phaseStep = twoPi * standard.subcarrierHz / sampleRate
        var output = [SIMD3<Float>](repeating: .zero, count: rgb.count)

        for row in 0..<height {
            let (sourceY, sourceCb, sourceCr) = upsample(rgb, row: row, width: width, length: length)
            let absoluteLine = Int(frameIndex) * height + row
            let vSign: Float = standard == .pal ? (absoluteLine % 2 == 0 ? 1 : -1) : 1
            let carrierOffset = TVCableCarrierPhase.offset(frame: frameIndex, row: row,
                height: height, standard: standard)
            var y = [Float](repeating: 0, count: length)
            var cb = [Float](repeating: 0, count: length)
            var cr = [Float](repeating: 0, count: length)

            switch kind {
            case .av, .bnc:
                var composite = [Float](repeating: 0, count: length)
                for index in 0..<length {
                    let phase = carrierOffset + Double(index) * phaseStep
                    composite[index] = sourceY[index]
                        + sourceCb[index] * Float(cos(phase))
                        + vSign * sourceCr[index] * Float(sin(phase))
                }
                let filtered = compositeLowpass(composite)
                let damaged = channel(filtered, line: lines[0], cable: settings,
                    row: row, height: height, frame: frameIndex, channelIndex: 0,
                    sampleRate: sampleRate)
                let luma = onePole(damaged, cutoff: 3.0e6, sampleRate: sampleRate,
                    health: lineHealth(lines[0], settings))
                let chroma = zip(damaged, luma).map { $0 - $1 }
                var inPhase = [Float](repeating: 0, count: length)
                var quadrature = [Float](repeating: 0, count: length)
                for index in 0..<length {
                    let phase = carrierOffset + Double(index) * phaseStep
                    inPhase[index] = chroma[index] * Float(cos(phase))
                    quadrature[index] = chroma[index] * Float(sin(phase)) * vSign
                }
                let demodulatedI = onePole(inPhase, cutoff: 1.3e6, sampleRate: sampleRate,
                    health: lineHealth(lines[0], settings))
                let demodulatedQ = onePole(quadrature, cutoff: 1.3e6, sampleRate: sampleRate,
                    health: lineHealth(lines[0], settings))
                for index in 0..<length {
                    let rotated = rotate(demodulatedI[index] * 2, demodulatedQ[index] * 2,
                        by: hue(lines[0]))
                    y[index] = luma[index]
                    cb[index] = rotated.0
                    cr[index] = rotated.1
                }

            case .sVideo:
                let damagedY = channel(sourceY, line: lines[0], cable: settings,
                    row: row, height: height, frame: frameIndex, channelIndex: 0,
                    sampleRate: sampleRate)
                y = damagedY
                if lines[1].connected {
                    var carrier = [Float](repeating: 0, count: length)
                    for index in 0..<length {
                        let phase = carrierOffset + Double(index) * phaseStep
                        carrier[index] = sourceCb[index] * Float(cos(phase))
                            + vSign * sourceCr[index] * Float(sin(phase))
                    }
                    let damagedC = channel(carrier, line: lines[1], cable: settings,
                        row: row, height: height, frame: frameIndex, channelIndex: 1,
                        sampleRate: sampleRate)
                    var inPhase = [Float](repeating: 0, count: length)
                    var quadrature = [Float](repeating: 0, count: length)
                    for index in 0..<length {
                        let phase = carrierOffset + Double(index) * phaseStep
                        inPhase[index] = damagedC[index] * Float(cos(phase))
                        quadrature[index] = damagedC[index] * Float(sin(phase)) * vSign
                    }
                    let demodulatedI = onePole(inPhase, cutoff: 1.3e6, sampleRate: sampleRate,
                        health: lineHealth(lines[1], settings))
                    let demodulatedQ = onePole(quadrature, cutoff: 1.3e6, sampleRate: sampleRate,
                        health: lineHealth(lines[1], settings))
                    for index in 0..<length {
                        let rotated = rotate(demodulatedI[index] * 2, demodulatedQ[index] * 2,
                            by: hue(lines[1]))
                        cb[index] = rotated.0; cr[index] = rotated.1
                    }
                }

            case .component:
                let damagedY = channel(sourceY, line: lines[0], cable: settings,
                    row: row, height: height, frame: frameIndex, channelIndex: 0,
                    sampleRate: sampleRate)
                y = damagedY
                if lines[1].connected {
                    cb = channel(sourceCb, line: lines[1], cable: settings,
                        row: row, height: height, frame: frameIndex, channelIndex: 1,
                        sampleRate: sampleRate)
                }
                if lines[2].connected {
                    cr = channel(sourceCr, line: lines[2], cable: settings,
                        row: row, height: height, frame: frameIndex, channelIndex: 2,
                        sampleRate: sampleRate)
                }

            case .off:
                return rgb
            }

            let rowPixels = downsample(y, cb, cr, width: width, length: length)
            for x in 0..<width { output[row * width + x] = rowPixels[x] }
        }
        let sync = TVCableSyncRenderer.state(settings: settings, height: height,
            frameIndex: frameIndex)
        return TVCableSyncRenderer.apply(output, width: width, height: height, state: sync)
    }
}
