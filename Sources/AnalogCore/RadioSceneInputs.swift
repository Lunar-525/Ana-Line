import Foundation

public struct RadioSceneClip: Sendable {
    public let samples: [Float]
    public let rightSamples: [Float]?
    public let startSample: Int64
    public let loops: Bool
    public init(samples: [Float], rightSamples: [Float]? = nil, startSample: Int64, loops: Bool = true) {
        self.samples = samples
        self.rightSamples = rightSamples
        self.startSample = startSample
        self.loops = loops
    }
    public var durationSeconds: Double { Double(samples.count) / 48_000 }
    public func positionSeconds(at cursorSample: Int64) -> Double {
        let period = samples.count
        guard period > 0 else { return 0 }
        let delta = Int(cursorSample - startSample)
        if !loops { return Double(min(period, max(0, delta))) / 48_000 }
        let index = ((delta % period) + period) % period
        return Double(index) / 48_000
    }
    /// Sequential read from a looping source: one pass, one bounds check, no
    /// modulo per sample. Imported audio is up to 14.4 M samples, so the hot
    /// path must never do per-sample index math it does not need.
    static func block(_ samples: [Float],start: Int,count: Int) -> [Float] {
        guard !samples.isEmpty else { return [Float](repeating: 0,count: count) }
        let period = samples.count
        var output = [Float](repeating: 0,count: count)
        samples.withUnsafeBufferPointer { source in
            output.withUnsafeMutableBufferPointer { destination in
                var index = ((start % period)+period) % period
                for n in 0..<count {
                    destination[n] = source[index]
                    index += 1
                    if index == period { index = 0 }
                }
            }
        }
        return output
    }

    func block(_ channel: [Float], cursor: Int64, count: Int) -> [Float] {
        let start = Int(cursor - startSample)
        if loops { return Self.block(channel, start: start, count: count) }
        return (0..<count).map { index in
            let sample = start + index
            return channel.indices.contains(sample) ? channel[sample] : 0
        }
    }
}

/// Owned by the render thread. The FIFO uses whole stereo frames so an overrun
/// never swaps channels. A discontinuity waits for a fresh jitter reserve.
public struct RadioSceneStreamBuffer: Sendable {
    private var data = [SIMD2<Float>](repeating: .zero, count: 14_400)
    private var head = 0
    private var available = 0
    private var started = false

    public init() {}

    public mutating func enqueue(_ frames: [SIMD2<Float>], reset: Bool) {
        if reset { head = 0; available = 0; started = false }
        for frame in frames {
            data[(head + available) % data.count] = frame
            if available == data.count { head = (head + 1) % data.count }
            else { available += 1 }
        }
    }

    public mutating func pop(count: Int) -> (left: [Float], right: [Float]) {
        if available >= 3_840 { started = true }
        let take = started ? min(available, count) : 0
        var left = [Float](repeating: 0, count: count)
        var right = left
        for index in 0..<take {
            let scale = take < count ? min(1, Float(take - 1 - index) / 32) : 1
            let frame = data[(head + index) % data.count]
            left[index] = frame.x * scale
            right[index] = frame.y * scale
        }
        head = (head + take) % data.count
        available -= take
        if take < count { started = false }
        return (left, right)
    }
}

/// Generates PCM and keyed signals for the local scene at the engine sample cursor.
public struct RadioSceneInputs: Sendable {
    private var morse: [UUID:(text: String, speed: Double, start: Int64, samples: [Float])] = [:]
    private var rtty: [UUID:(text: String, baud: Double, stop: RTTYStopBits, start: Int64, samples: [Float])] = [:]
    private var aprs: [UUID:(settings: APRSSettings, start: Int64, samples: [Float])] = [:]
    private var pocsag: [UUID:(settings: POCSAGSettings, start: Int64, samples: [Float])] = [:]
    private var c4fm: [UUID:(settings: C4FMSettings, start: Int64, samples: [Float])] = [:]
    private var sstv: [UUID:(mode: SSTVMode, pattern: RadioSSTVPattern, start: Int64, samples: [Float])] = [:]

    public init() {}

    public mutating func block(settings: RadioSceneSettings, clips: [UUID: RadioSceneClip],
                               cursor: Int64, count: Int, sourceStarts: [UUID: Int64] = [:],
                               streamed: [UUID: (left: [Float], right: [Float])] = [:])
                               -> (left: [UUID: [Float]], right: [UUID: [Float]]) {
        let ids = Set(settings.transmitters.map(\.id))
        self.morse = self.morse.filter { ids.contains($0.key) }
        self.rtty = self.rtty.filter { ids.contains($0.key) }
        self.aprs = self.aprs.filter { ids.contains($0.key) }
        self.pocsag = self.pocsag.filter { ids.contains($0.key) }
        self.c4fm = self.c4fm.filter { ids.contains($0.key) }
        self.sstv = self.sstv.filter { ids.contains($0.key) }
        var inputs: [UUID:[Float]] = [:]
        var rightInputs: [UUID:[Float]] = [:]
        for tx in settings.transmitters {
            if let stream = streamed[tx.id] {
                inputs[tx.id] = stream.left
                if tx.mode == .wfm { rightInputs[tx.id] = stream.right }
            } else if tx.mode == .cw {
                if self.morse[tx.id]?.text != tx.morseText || self.morse[tx.id]?.speed != tx.wordsPerMinute {
                    self.morse[tx.id] = (tx.morseText,tx.wordsPerMinute,cursor,(try? CWMorse.encode(tx.morseText,wordsPerMinute: tx.wordsPerMinute)) ?? [])
                }
                let key = self.morse[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples,start: Int(cursor-(sourceStarts[tx.id] ?? key.start)),count: count)
            } else if tx.mode == .rtty {
                let baud = tx.parameters.rtty.baudRate
                let stop = tx.parameters.rtty.stopBits
                if self.rtty[tx.id]?.text != tx.rttyText || self.rtty[tx.id]?.baud != baud || self.rtty[tx.id]?.stop != stop {
                    let encoded = (try? RTTYBaudot.encode(tx.rttyText, baudRate: baud, stopBits: stop)) ?? [Float](repeating: 1, count: count)
                    self.rtty[tx.id] = (tx.rttyText, baud, stop, cursor, encoded)
                }
                let key = self.rtty[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - (sourceStarts[tx.id] ?? key.start)), count: count)
            } else if tx.mode == .aprs {
                let s = tx.parameters.aprs
                if self.aprs[tx.id]?.settings != s {
                    let pcm = APRSAX25Codec.synthesizeLoopPCM(settings: s)
                    self.aprs[tx.id] = (s, cursor, pcm)
                }
                let key = self.aprs[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - (sourceStarts[tx.id] ?? key.start)), count: count)
            } else if tx.mode == .pocsag {
                let s = tx.parameters.pocsag
                if self.pocsag[tx.id]?.settings != s {
                    let nrz = POCSAGCodec.synthesizeLoopNRZ(settings: s)
                    self.pocsag[tx.id] = (s, cursor, nrz)
                }
                let key = self.pocsag[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - (sourceStarts[tx.id] ?? key.start)), count: count)
            } else if tx.mode == .c4fm {
                let s = tx.parameters.c4fm
                if self.c4fm[tx.id]?.settings != s {
                    let bb = C4FMCodec.synthesizeLoopBaseband(settings: s)
                    self.c4fm[tx.id] = (s, cursor, bb)
                }
                let key = self.c4fm[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - (sourceStarts[tx.id] ?? key.start)), count: count)
            } else if tx.mode == .sstv, clips[tx.id] == nil {
                let mode = tx.parameters.sstv.sstvMode
                let pattern = tx.parameters.sstv.pattern
                if self.sstv[tx.id]?.mode != mode || self.sstv[tx.id]?.pattern != pattern {
                    let frame = RadioSSTVCodec.generateTestFrame(mode: mode, pattern: pattern)
                    let pcm = RadioSSTVCodec.synthesizeLoopPCM(frame: frame)
                    self.sstv[tx.id] = (mode, pattern, cursor, pcm)
                }
                let key = self.sstv[tx.id]!
                inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - (sourceStarts[tx.id] ?? key.start)), count: count)
            } else if tx.parameters.usesNativeAmateur(tx.mode) {
                continue
            } else if let clip = clips[tx.id], !clip.samples.isEmpty {
                inputs[tx.id] = clip.block(clip.samples, cursor: cursor, count: count)
                if tx.mode == .wfm, let right = clip.rightSamples, !right.isEmpty {
                    rightInputs[tx.id] = clip.block(right, cursor: cursor, count: count)
                }
            } else if tx.mode == .wfm {
                // True stereo test beacon: distinct L/R harmonic tones so STEREO pilot lock & collapse to mono are immediately audible.
                let fL = tx.toneHz
                let fR = tx.toneHz * 1.25
                inputs[tx.id] = (0..<count).map { Float(0.24 * sin(2 * Double.pi * fL * Double(cursor + Int64($0)) / 48_000)) }
                rightInputs[tx.id] = (0..<count).map { Float(0.24 * sin(2 * Double.pi * fR * Double(cursor + Int64($0)) / 48_000)) }
            } else {
                inputs[tx.id] = (0..<count).map { Float(0.18*sin(2 * Double.pi*tx.toneHz*Double(cursor+Int64($0))/48_000)) }
            }
        }
        return (inputs, rightInputs)
    }
}

public enum RadioSceneMonitor: Codable, Equatable, Sendable {
    case single(UUID?)
    case all

    public func selectedReceiver(in receivers: [RadioSceneRX]) -> UUID? {
        guard case .single(let id) = self else { return nil }
        return receivers.first { $0.id == id }?.id ?? receivers.first?.id
    }

    public func samples(from frame: RadioSceneFrame, receivers: [RadioSceneRX], count: Int) -> (left: [Float], right: [Float]) {
        let silence = [Float](repeating: 0, count: count)
        if case .single = self {
            let reception = selectedReceiver(in: receivers).flatMap { frame.receptions[$0] }
            let left = reception?.samples ?? silence
            return (left, reception?.rightSamples ?? left)
        }

        let receptions = receivers.filter(\.enabled).compactMap { frame.receptions[$0.id] }
        guard !receptions.isEmpty else { return (silence, silence) }
        if receptions.count == 1 {
            let reception = receptions[0]
            return (reception.samples, reception.rightSamples ?? reception.samples)
        }

        // Average the enabled receivers for headroom while preserving native stereo.
        let gain = 1 / Float(receptions.count)
        var left = silence, right = silence
        for reception in receptions {
            let rightInput = reception.rightSamples ?? reception.samples
            for index in 0..<count {
                left[index] += reception.samples[index] * gain
                right[index] += rightInput[index] * gain
            }
        }
        return (left, right)
    }
}

