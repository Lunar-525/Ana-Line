import Foundation

public enum RadioSSTVPattern: String, CaseIterable, Codable, Sendable {
    case colorBars = "Color Bars"
    case earthISS = "ISS Horizon"
    case grid = "Test Grid"
}

public enum RadioSSTVPhase: String, Sendable, Equatable {
    case idle = "IDLE"
    case leader = "1900Hz"
    case vis = "VIS"
    case receiving = "SCAN"
    case complete = "DONE"
}

public struct RadioSSTVSettings: Sendable, Codable, Equatable {
    public var audioSampleRate = 48_000
    public var oversampling = 2
    public var sstvMode: SSTVMode = .robot36
    public var deviationHz: Double = 3_500.0
    public var pattern: RadioSSTVPattern = .colorBars
    public var tuningOffsetHz = 0.0
    public var noiseAmplitude: Float = 0
    public var iqSampleRate: Double { Double(audioSampleRate * oversampling) }

    public init() {}

    public func validate() throws {
        guard (8_000...192_000).contains(audioSampleRate),
              (2...32).contains(oversampling),
              deviationHz.isFinite, (1_500...7_500).contains(deviationHz),
              tuningOffsetHz.isFinite,
              abs(tuningOffsetHz) + deviationHz + 3_500 < iqSampleRate / 2,
              noiseAmplitude.isFinite, (0...2).contains(noiseAmplitude) else {
            throw FMError.invalidSettings
        }
    }
}

/// Immutable RGBA8 frame snapshot shared with UI without per-block copies.
public final class RadioSSTVImageSnapshot: @unchecked Sendable, Equatable {
    public let version: Int
    public let width: Int
    public let height: Int
    public let rgba: [UInt8]

    public init(version: Int, width: Int, height: Int, rgba: [UInt8]) {
        self.version = version
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    public static func == (lhs: RadioSSTVImageSnapshot, rhs: RadioSSTVImageSnapshot) -> Bool {
        lhs.version == rhs.version && lhs.width == rhs.width && lhs.height == rhs.height
    }
}

public struct RadioSSTVDecodeSnapshot: Sendable, Equatable {
    public let phase: RadioSSTVPhase
    public let detectedMode: SSTVMode
    public let currentRow: Int
    public let totalRows: Int
    public let visCode: Int?
    public let instantFreqHz: Float
    public let completedFrames: Int
    public let image: RadioSSTVImageSnapshot?

    public var progress: Double {
        totalRows > 0 ? min(1.0, Double(currentRow) / Double(totalRows)) : 0
    }

    public init(phase: RadioSSTVPhase = .idle, detectedMode: SSTVMode = .robot36,
                currentRow: Int = 0, totalRows: Int = 240, visCode: Int? = nil,
                instantFreqHz: Float = 1900, completedFrames: Int = 0,
                image: RadioSSTVImageSnapshot? = nil) {
        self.phase = phase
        self.detectedMode = detectedMode
        self.currentRow = currentRow
        self.totalRows = totalRows
        self.visCode = visCode
        self.instantFreqHz = instantFreqHz
        self.completedFrames = completedFrames
        self.image = image
    }
}

extension SSTVMode: Codable {}

/// Procedural test-card generator and 48 kHz real audio SSTV baseband synthesizer.
public enum RadioSSTVCodec {
    public static func generateTestFrame(mode: SSTVMode, pattern: RadioSSTVPattern) -> SSTVFrame {
        let w = mode.width, h = mode.height
        var rgb = [SIMD3<Float>](repeating: .zero, count: w * h)

        switch pattern {
        case .colorBars:
            // Classic SMPTE-style 7-bar top + chroma gradient bottom
            let bars: [SIMD3<Float>] = [
                SIMD3(0.92, 0.92, 0.92), // White
                SIMD3(0.92, 0.90, 0.12), // Yellow
                SIMD3(0.10, 0.88, 0.90), // Cyan
                SIMD3(0.12, 0.88, 0.16), // Green
                SIMD3(0.88, 0.14, 0.88), // Magenta
                SIMD3(0.90, 0.12, 0.12), // Red
                SIMD3(0.12, 0.16, 0.90)  // Blue
            ]
            for y in 0..<h {
                let fy = Float(y) / Float(max(1, h - 1))
                for x in 0..<w {
                    let fx = Float(x) / Float(max(1, w - 1))
                    if fy < 0.72 {
                        let idx = min(bars.count - 1, Int(fx * Float(bars.count)))
                        rgb[y * w + x] = bars[idx]
                    } else if fy < 0.86 {
                        // Smooth luminance ramp
                        rgb[y * w + x] = SIMD3(repeating: fx)
                    } else {
                        // Deep contrast blocks
                        let idx = min(bars.count - 1, Int((1 - fx) * Float(bars.count)))
                        rgb[y * w + x] = bars[idx] * 0.55
                    }
                }
            }

        case .earthISS:
            // Deep space starfield + glowing atmospheric horizon + curved Earth limb
            for y in 0..<h {
                let fy = Float(y) / Float(max(1, h - 1))
                for x in 0..<w {
                    let fx = Float(x) / Float(max(1, w - 1))
                    let dx = fx - 0.5
                    let curve = 0.52 + 0.28 * dx * dx
                    if fy < curve - 0.04 {
                        // Deep space + deterministic stars
                        let hVal = SSTVEngine.hash(UInt32(y * 1021 + x * 37))
                        rgb[y * w + x] = hVal > 0.994 ? SIMD3(0.95, 0.96, 1.0) : SIMD3(0.03, 0.04, 0.09)
                    } else if fy < curve + 0.025 {
                        // Cyan atmospheric limb glow
                        let t = 1 - abs(fy - curve) / 0.04
                        rgb[y * w + x] = SIMD3(0.18, 0.68, 0.98) * max(0.25, t)
                    } else {
                        // Ocean blue + sunlit cloud swirls
                        let wave = 0.5 + 0.5 * sin(fx * 18 + fy * 9) * cos(fx * 7 - fy * 14)
                        let ocean = SIMD3<Float>(0.08, 0.28, 0.68)
                        let cloud = SIMD3<Float>(0.92, 0.94, 0.96)
                        rgb[y * w + x] = ocean + (cloud - ocean) * max(0, (wave - 0.45) * 1.6)
                    }
                }
            }

        case .grid:
            // Crisp calibration grid + center circle
            let cx = Float(w) * 0.5, cy = Float(h) * 0.5
            let radius = min(cx, cy) * 0.72
            for y in 0..<h {
                for x in 0..<w {
                    let isGrid = (x % 32 == 0) || (y % 32 == 0)
                    let dist = hypot(Float(x) - cx, Float(y) - cy)
                    let isCircle = abs(dist - radius) < 2.2
                    if isCircle {
                        rgb[y * w + x] = SIMD3(1.0, 0.75, 0.15)
                    } else if isGrid {
                        rgb[y * w + x] = SIMD3(0.85, 0.90, 0.95)
                    } else {
                        rgb[y * w + x] = SIMD3(0.10, 0.12, 0.16)
                    }
                }
            }
        }
        return SSTVFrame(rgb: rgb, mode: mode)
    }

    /// Synthesize 48 kHz real audio SSTV waveform (loopable with 1.2s inter-frame gap).
    public static func synthesizeLoopPCM(frame: SSTVFrame, gapSeconds: Double = 1.2) -> [Float] {
        guard let tx = try? SSTVEngine.encode(frame) else { return [Float](repeating: 0, count: 48_000) }
        let env = tx.samples // 12 kHz complex envelope around 1900 Hz
        let ratio = 4 // 48_000 / 12_000
        let activeSamples = env.count * ratio
        let gapSamples = Int((gapSeconds * 48_000.0).rounded())
        var pcm = [Float](repeating: 0, count: activeSamples + gapSamples)

        let twoPi = 2.0 * Double.pi
        let carrierStep = twoPi * 1900.0 / 48_000.0
        var phase = 0.0
        let lastIdx = max(0, env.count - 1)
        for n in 0..<activeSamples {
            let base = n / ratio
            let frac = Float(n % ratio) / Float(ratio)
            let a = env[min(lastIdx, base)]
            let b = env[min(lastIdx, base + 1)]
            let re = a.x + (b.x - a.x) * frac
            let im = a.y + (b.y - a.y) * frac
            let c = Float(cos(phase)), s = Float(sin(phase))
            pcm[n] = 0.72 * (re * c - im * s)
            phase += carrierStep
            if phase >= twoPi { phase -= twoPi }
        }
        return pcm
    }

    public static func mode(forVIS code: Int) -> SSTVMode? {
        SSTVMode.allCases.first { $0.vis == code }
    }
}

/// Narrowband FM transmitter for 48 kHz SSTV audio baseband (e.g. 145.800 MHz ISS FM SSTV).
public struct RadioSSTVTransmitter: Sendable {
    public let settings: RadioSSTVSettings
    private var interpFilter: TelevisionFIR
    private var phase = 0.0
    private var cursor: Int64 = 0

    public init(settings: RadioSSTVSettings = RadioSSTVSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ratio = Double(settings.oversampling)
        let k = TVSoundFilterDesign.lowpass(3_200, rate: settings.iqSampleRate, radius: settings.oversampling * 16)
            .map { $0 * Float(ratio) }
        self.interpFilter = TelevisionFIR(k)
    }

    public mutating func transmit(_ audioPCM: [Float]) throws -> FMIQ {
        guard audioPCM.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        let ratio = settings.oversampling
        let iqCount = audioPCM.count * ratio
        guard iqCount > 0 else {
            return FMIQ(sampleRate: settings.iqSampleRate, firstSampleIndex: cursor, i: [], q: [])
        }
        var up = [Float](repeating: 0, count: iqCount)
        for n in audioPCM.indices { up[n * ratio] = audioPCM[n] }
        let shaped = interpFilter.process(up)
        let iqRate = settings.iqSampleRate
        let kf = 2.0 * Double.pi * settings.deviationHz / iqRate
        var outI = [Float](repeating: 0, count: iqCount)
        var outQ = [Float](repeating: 0, count: iqCount)
        for idx in 0..<iqCount {
            let clamped = max(-1.2, min(1.2, Double(shaped[idx])))
            phase = (phase + kf * clamped).remainder(dividingBy: 2.0 * .pi)
            outI[idx] = Float(cos(phase))
            outQ[idx] = Float(sin(phase))
        }
        let first = cursor
        cursor += Int64(iqCount)
        return FMIQ(sampleRate: iqRate, firstSampleIndex: first, i: outI, q: outQ)
    }
}

/// Real-time streaming SSTV audio decoder (12 kHz instantaneous frequency -> VIS auto-detect -> live scanline RGBA).
public final class RadioSSTVDecoder: @unchecked Sendable {
    public let settings: RadioSSTVSettings
    private let sstvRate = 12_000.0
    private var mixPhase = 0.0
    private var lpfI: TelevisionFIR
    private var lpfQ: TelevisionFIR
    private var prevZ = SIMD2<Float>(1, 0)
    private var sampleMod4 = 0

    // VIS & Sync detection state (at 12 kHz)
    private var leader1900Count = 0
    private var visStart1200Count = 0
    private var syncPulseCount = 0
    private var sampleIndex12k = 0
    private var lastSyncEndSample = -1
    private var instantFreqSmooth: Float = 1900

    private enum State {
        case searching
        case readingVIS(bitIndex: Int, sampleInBit: Int, freqSum: Float, bits: Int)
        case receiving(mode: SSTVMode, row: Int, lineFreqs: [Float], expectedLineSamples: Double, fracAccum: Double)
    }
    private var state: State = .searching

    // Live image buffer
    private var activeMode: SSTVMode
    private var rgba: [UInt8]
    private var currentRow = 0
    private var imageVersion = 0
    private var latestImage: RadioSSTVImageSnapshot?
    private var detectedVIS: Int?
    private var completedFrames = 0
    private var phase: RadioSSTVPhase = .idle

    // Robot36 half-rate chroma memory (Cr on even lines, Cb on odd lines)
    private var lastCr: [Float] = []
    private var lastCb: [Float] = []

    public init(settings: RadioSSTVSettings) {
        self.settings = settings
        self.activeMode = settings.sstvMode
        let k = TVSoundFilterDesign.lowpass(1_150, rate: 48_000, radius: 48)
        self.lpfI = TelevisionFIR(k)
        self.lpfQ = TelevisionFIR(k)
        self.rgba = [UInt8](repeating: 0, count: settings.sstvMode.width * settings.sstvMode.height * 4)
        self.lastCr = [Float](repeating: 0.5, count: settings.sstvMode.width)
        self.lastCb = [Float](repeating: 0.5, count: settings.sstvMode.width)
    }

    public var snapshot: RadioSSTVDecodeSnapshot {
        RadioSSTVDecodeSnapshot(
            phase: phase,
            detectedMode: activeMode,
            currentRow: currentRow,
            totalRows: activeMode.height,
            visCode: detectedVIS,
            instantFreqHz: instantFreqSmooth,
            completedFrames: completedFrames,
            image: latestImage
        )
    }

    public func processAudio48k(_ audio: [Float]) {
        guard !audio.isEmpty else { return }
        let twoPi = 2.0 * Double.pi
        let mixStep = twoPi * 1900.0 / 48_000.0
        let freqScale = Float(sstvRate / (2.0 * Double.pi))

        var rawI = [Float](repeating: 0, count: audio.count)
        var rawQ = [Float](repeating: 0, count: audio.count)
        for idx in audio.indices {
            let x = audio[idx]
            let c = Float(cos(mixPhase)), s = Float(sin(mixPhase))
            mixPhase += mixStep
            if mixPhase >= twoPi { mixPhase -= twoPi }
            rawI[idx] = 2.0 * x * c
            rawQ[idx] = -2.0 * x * s
        }
        let fi = lpfI.process(rawI)
        let fq = lpfQ.process(rawQ)

        for idx in fi.indices {
            sampleMod4 += 1
            if sampleMod4 == 4 {
                sampleMod4 = 0
                let z = SIMD2<Float>(fi[idx], fq[idx])
                let mag2 = z.x * z.x + z.y * z.y
                let freq: Float
                if mag2 > 1e-6 {
                    let cross = z.y * prevZ.x - z.x * prevZ.y
                    let dot = z.x * prevZ.x + z.y * prevZ.y
                    freq = max(800, min(2800, 1900.0 + atan2(cross, dot) * freqScale))
                    prevZ = z
                } else {
                    freq = 1900.0
                }
                instantFreqSmooth += (freq - instantFreqSmooth) * 0.08
                consume12kSample(freq: freq, hasSignal: mag2 > 0.002)
                sampleIndex12k += 1
            }
        }
    }

    private func startReceiving(mode: SSTVMode, vis: Int?) {
        activeMode = mode
        detectedVIS = vis
        currentRow = 0
        rgba = [UInt8](repeating: 0, count: mode.width * mode.height * 4)
        // Initialize alpha channel to opaque dark canvas so progressive top-to-bottom paint looks crisp
        for p in stride(from: 3, to: rgba.count, by: 4) { rgba[p] = 255 }
        lastCr = [Float](repeating: 0.5, count: mode.width)
        lastCb = [Float](repeating: 0.5, count: mode.width)
        let lineSamples = mode.lineSeconds * sstvRate
        state = .receiving(mode: mode, row: 0, lineFreqs: [], expectedLineSamples: lineSamples, fracAccum: 0)
        phase = .receiving
    }

    private func consume12kSample(freq: Float, hasSignal: Bool) {
        switch state {
        case .searching:
            if !hasSignal {
                leader1900Count = 0
                visStart1200Count = 0
                syncPulseCount = 0
                if phase != .complete { phase = .idle }
                return
            }

            // 1. Track 1900 Hz VIS leader tone (~300 ms = 3600 samples)
            if abs(freq - 1900) < 120 {
                leader1900Count = min(4000, leader1900Count + 1)
                if leader1900Count > 1200 { phase = .leader }
            } else if leader1900Count > 0 && abs(freq - 1200) >= 120 {
                leader1900Count = max(0, leader1900Count - 8)
            }

            // 2. Detect 1200 Hz VIS start bit (30 ms = 360 samples) after leader
            if abs(freq - 1200) < 75 {
                visStart1200Count += 1
                syncPulseCount += 1
                if leader1900Count > 1500 && visStart1200Count >= 340 {
                    // Enter 8-bit VIS + stop bit reader (each bit = 360 samples = 30 ms)
                    state = .readingVIS(bitIndex: 0, sampleInBit: 0, freqSum: 0, bits: 0)
                    phase = .vis
                    leader1900Count = 0
                    visStart1200Count = 0
                    syncPulseCount = 0
                    return
                }
            } else {
                // Fallback mid-frame horizontal sync lock if tuning in after VIS passed
                let minSync = Int(settings.sstvMode.syncSeconds * sstvRate * 0.65)
                if syncPulseCount >= minSync && syncPulseCount <= Int(settings.sstvMode.syncSeconds * sstvRate * 1.6) {
                    let expected = settings.sstvMode.lineSeconds * sstvRate
                    if lastSyncEndSample >= 0 {
                        let delta = Double(sampleIndex12k - lastSyncEndSample)
                        if abs(delta - expected) < expected * 0.04 {
                            startReceiving(mode: settings.sstvMode, vis: nil)
                            lastSyncEndSample = -1
                            syncPulseCount = 0
                            return
                        }
                    }
                    lastSyncEndSample = sampleIndex12k
                }
                syncPulseCount = 0
                visStart1200Count = 0
            }

        case .readingVIS(var bitIndex, var sampleInBit, var freqSum, var bits):
            let bitSamples = 360 // 30 ms at 12 kHz
            // Sample center 60% of each 30 ms VIS bit to avoid edge transitions
            if sampleInBit >= 72 && sampleInBit < 288 {
                freqSum += freq
            }
            sampleInBit += 1
            if sampleInBit >= bitSamples {
                let avgFreq = freqSum / 216.0
                if bitIndex < 7 {
                    // 1100 Hz = 1, 1300 Hz = 0 (LSB first)
                    if avgFreq < 1200 { bits |= (1 << bitIndex) }
                } else if bitIndex == 8 {
                    // Stop bit completed -> launch line decoder!
                    let mode = RadioSSTVCodec.mode(forVIS: bits) ?? settings.sstvMode
                    startReceiving(mode: mode, vis: bits)
                    return
                }
                bitIndex += 1
                sampleInBit = 0
                freqSum = 0
            }
            state = .readingVIS(bitIndex: bitIndex, sampleInBit: sampleInBit, freqSum: freqSum, bits: bits)

        case .receiving(let mode, var row, var lineFreqs, let expectedLineSamples, var fracAccum):
            // Continuously watch for a new SSTV header (1900 Hz leader + 30 ms 1200 Hz VIS start bit).
            // A 30 ms (~360 sample) 1200 Hz pulse strictly exceeds every mode's h-sync (max 20 ms = 240 samples),
            // so a new TX header preempts the in-progress frame cleanly with zero false triggers on gray images.
            if hasSignal {
                if abs(freq - 1900) < 90 {
                    leader1900Count = min(4000, leader1900Count + 1)
                    visStart1200Count = 0
                } else if abs(freq - 1200) < 75 {
                    visStart1200Count += 1
                    if leader1900Count >= 2200 && visStart1200Count >= 330 {
                        state = .readingVIS(bitIndex: 0, sampleInBit: 0, freqSum: 0, bits: 0)
                        phase = .vis
                        currentRow = 0
                        leader1900Count = 0
                        visStart1200Count = 0
                        syncPulseCount = 0
                        return
                    }
                } else {
                    leader1900Count = max(0, leader1900Count - 12)
                    visStart1200Count = 0
                }
            } else {
                leader1900Count = 0
                visStart1200Count = 0
            }

            lineFreqs.append(freq)
            let needed = Int((expectedLineSamples + fracAccum).rounded())
            if lineFreqs.count >= needed {
                fracAccum = (expectedLineSamples + fracAccum) - Double(needed)
                decodeLine(mode: mode, row: row, freqs: lineFreqs)
                row += mode.rowsPerLine
                currentRow = min(mode.height, row)
                imageVersion += 1
                latestImage = RadioSSTVImageSnapshot(
                    version: imageVersion,
                    width: mode.width,
                    height: mode.height,
                    rgba: rgba
                )
                lineFreqs.removeAll(keepingCapacity: true)
                if row >= mode.height {
                    completedFrames += 1
                    phase = .complete
                    state = .searching
                    leader1900Count = 0
                    visStart1200Count = 0
                    syncPulseCount = 0
                    lastSyncEndSample = -1
                    return
                }
            }
            state = .receiving(mode: mode, row: row, lineFreqs: lineFreqs,
                               expectedLineSamples: expectedLineSamples, fracAccum: fracAccum)
        }
    }

    private func decodeLine(mode: SSTVMode, row: Int, freqs: [Float]) {
        let w = mode.width
        let totalSecs = mode.lineSeconds
        let count = freqs.count
        guard count > 0, row < mode.height else { return }

        var rCh = [Float](repeating: 0, count: w)
        var gCh = [Float](repeating: 0, count: w)
        var bCh = [Float](repeating: 0, count: w)
        var y0 = [Float](repeating: 0, count: w)
        var y1 = [Float](repeating: 0, count: w)
        var cr = [Float](repeating: 0.5, count: w)
        var cb = [Float](repeating: 0.5, count: w)
        var hasRGB = false

        var cursorSec = 0.0
        for seg in mode.segments(row: row) {
            if let comp = seg.component {
                let startIdx = cursorSec / totalSecs * Double(count)
                let segLen = seg.seconds / totalSecs * Double(count)
                for x in 0..<w {
                    let pos = startIdx + (Double(x) + 0.5) / Double(w) * segLen
                    let i0 = min(count - 1, max(0, Int(pos)))
                    let val = min(1, max(0, (freqs[i0] - 1500.0) / 800.0))
                    switch comp {
                    case .red: rCh[x] = val; hasRGB = true
                    case .green: gCh[x] = val; hasRGB = true
                    case .blue: bCh[x] = val; hasRGB = true
                    case .y: y0[x] = val
                    case .yNext: y1[x] = val
                    case .cr: cr[x] = val
                    case .cb: cb[x] = val
                    }
                }
            }
            cursorSec += seg.seconds
        }

        func writePixel(x: Int, yRow: Int, r: Float, g: Float, b: Float) {
            guard yRow >= 0 && yRow < mode.height else { return }
            let idx = (yRow * w + x) * 4
            rgba[idx] = UInt8(min(255, max(0, Int((r * 255).rounded()))))
            rgba[idx + 1] = UInt8(min(255, max(0, Int((g * 255).rounded()))))
            rgba[idx + 2] = UInt8(min(255, max(0, Int((b * 255).rounded()))))
            rgba[idx + 3] = 255
        }

        func yccToRGB(_ y: Float, _ cbV: Float, _ crV: Float) -> (Float, Float, Float) {
            let r = y + 1.402 * (crV - 0.5)
            let g = y - 0.344136 * (cbV - 0.5) - 0.714136 * (crV - 0.5)
            let b = y + 1.772 * (cbV - 0.5)
            return (min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)))
        }

        if hasRGB {
            for x in 0..<w {
                writePixel(x: x, yRow: row, r: rCh[x], g: gCh[x], b: bCh[x])
            }
        } else if mode == .robot36 {
            if row % 2 == 0 {
                lastCr = cr
            } else {
                lastCb = cb
            }
            for x in 0..<w {
                let (r, g, b) = yccToRGB(y0[x], lastCb[x], lastCr[x])
                writePixel(x: x, yRow: row, r: r, g: g, b: b)
            }
        } else if mode == .pd120 {
            for x in 0..<w {
                let (r0, g0, b0) = yccToRGB(y0[x], cb[x], cr[x])
                writePixel(x: x, yRow: row, r: r0, g: g0, b: b0)
                let (r1, g1, b1) = yccToRGB(y1[x], cb[x], cr[x])
                writePixel(x: x, yRow: row + 1, r: r1, g: g1, b: b1)
            }
        }
    }
}

/// Complete FM SSTV receiver: IF filter + polar FM discriminator + live streaming SSTV image decoder.
public struct RadioSSTVReceiver: Sendable {
    public let settings: RadioSSTVSettings
    private var ifI: TelevisionFIR
    private var ifQ: TelevisionFIR
    private var audioFilter: TelevisionFIR
    private var prevI: Float = 1
    private var prevQ: Float = 0
    private var tunerPhase = 0.0
    private var cursor: Int64 = 0
    private let decoder: RadioSSTVDecoder

    public var decoded: RadioSSTVDecodeSnapshot { decoder.snapshot }

    public init(settings: RadioSSTVSettings = RadioSSTVSettings()) throws {
        try settings.validate()
        self.settings = settings
        let ifCutoff = min(settings.iqSampleRate * 0.42, max(6_500, settings.deviationHz + 3_500))
        let k = TVSoundFilterDesign.lowpass(ifCutoff, rate: settings.iqSampleRate, radius: 96)
        self.ifI = TelevisionFIR(k)
        self.ifQ = TelevisionFIR(k)
        self.audioFilter = TelevisionFIR(TVSoundFilterDesign.lowpass(
            3_200,
            rate: settings.iqSampleRate,
            radius: settings.oversampling * 16
        ))
        self.decoder = RadioSSTVDecoder(settings: settings)
    }

    public mutating func receive(_ iq: FMIQ) throws -> [Float] {
        guard iq.sampleRate == settings.iqSampleRate, iq.i.count == iq.q.count,
              iq.i.allSatisfy(\.isFinite), iq.q.allSatisfy(\.isFinite) else { throw FMError.invalidSignal }
        guard iq.firstSampleIndex == cursor else { throw FMError.discontinuity }
        guard !iq.i.isEmpty else { return [] }

        var tunedI = iq.i, tunedQ = iq.q
        let iqRate = settings.iqSampleRate
        let shiftInc = -2.0 * Double.pi * settings.tuningOffsetHz / iqRate
        if settings.tuningOffsetHz != 0 {
            for idx in tunedI.indices {
                let a = Double(tunedI[idx]), b = Double(tunedQ[idx])
                let c = cos(tunerPhase), sn = sin(tunerPhase)
                tunedI[idx] = Float(a * c - b * sn)
                tunedQ[idx] = Float(a * sn + b * c)
                tunerPhase = (tunerPhase + shiftInc).remainder(dividingBy: 2.0 * .pi)
            }
        }

        let fi = ifI.process(tunedI)
        let fq = ifQ.process(tunedQ)
        let scale = Float(iqRate / (2.0 * Double.pi * settings.deviationHz))
        var baseband = [Float](repeating: 0, count: fi.count)
        for idx in fi.indices {
            let ci = fi[idx], cq = fq[idx]
            let re = ci * prevI + cq * prevQ
            let im = cq * prevI - ci * prevQ
            if ci * ci + cq * cq > 1e-12 {
                prevI = ci; prevQ = cq
            } else {
                prevI = 1; prevQ = 0
            }
            baseband[idx] = max(-2.0, min(2.0, atan2(im, re) * scale))
        }

        let filtered = audioFilter.process(baseband)
        let ratio = Int64(settings.oversampling)
        var audio: [Float] = []
        audio.reserveCapacity(filtered.count / settings.oversampling + 1)
        for idx in filtered.indices where (cursor + Int64(idx)) % ratio == 0 {
            audio.append(filtered[idx])
        }
        cursor += Int64(fi.count)
        decoder.processAudio48k(audio)
        return audio.map { $0 * 0.45 }
    }
}

public struct RadioSSTVEngine: Sendable {
    public private(set) var transmitter: RadioSSTVTransmitter
    public private(set) var receiver: RadioSSTVReceiver

    public var decoded: RadioSSTVDecodeSnapshot { receiver.decoded }

    public init(settings: RadioSSTVSettings = RadioSSTVSettings()) throws {
        transmitter = try RadioSSTVTransmitter(settings: settings)
        receiver = try RadioSSTVReceiver(settings: settings)
    }

    public mutating func process(_ audioPCM: [Float]) throws -> [Float] {
        let iq = try transmitter.transmit(audioPCM)
        return try receiver.receive(iq)
    }
}
