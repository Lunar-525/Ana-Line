import Foundation

/// Thread-safe per-TX 48 kHz stereo/mono ring buffer for multiplayer `live_audio` streams.
/// Decoded frames are pushed from the network thread and popped in 1024-sample blocks on the DSP queue.
public final class RadioSceneStreamBuffer: @unchecked Sendable {
    private struct ChannelRing {
        static let capacity = 48_000          // 1.0 s max backing ring
        static let maxBuffered = 14_400       // 300 ms latency cap
        static let primeSamples = 2_880       // 60 ms jitter buffer priming
        static let fadeSamples = 32

        var left = [Float](repeating: 0, count: capacity)
        var right = [Float](repeating: 0, count: capacity)
        var readIndex = 0
        var writeIndex = 0
        var available = 0
        var primed = false
        var lastLeft: Float = 0
        var lastRight: Float = 0
        var stereo = false

        mutating func reset() {
            readIndex = 0
            writeIndex = 0
            available = 0
            primed = false
            lastLeft = 0
            lastRight = 0
        }

        mutating func enqueue(left inLeft: [Float], right inRight: [Float]?) {
            guard !inLeft.isEmpty else { return }
            let count = inLeft.count
            let isStereo = (inRight?.count == count)
            if isStereo { stereo = true }

            // Drop oldest samples if buffer would exceed latency cap.
            let targetMax = Self.maxBuffered
            if available + count > targetMax {
                let drop = min(available, (available + count) - targetMax)
                readIndex = (readIndex + drop) % Self.capacity
                available -= drop
            }

            let toWrite = min(count, Self.capacity)
            let startOffset = count - toWrite
            for i in 0..<toWrite {
                let l = inLeft[startOffset + i]
                let r = isStereo ? inRight![startOffset + i] : l
                left[writeIndex] = l.isFinite ? l : 0
                right[writeIndex] = r.isFinite ? r : 0
                writeIndex += 1
                if writeIndex == Self.capacity { writeIndex = 0 }
            }
            available = min(Self.capacity, available + toWrite)
            if available >= Self.primeSamples {
                primed = true
            }
        }

        mutating func pop(count: Int) -> (left: [Float], right: [Float]?) {
            var outL = [Float](repeating: 0, count: count)
            var outR = stereo ? [Float](repeating: 0, count: count) : nil

            if !primed {
                if available < Self.primeSamples {
                    return (outL, outR)
                }
                primed = true
            }

            let take = min(count, available)
            for i in 0..<take {
                let l = left[readIndex]
                let r = right[readIndex]
                outL[i] = l
                outR?[i] = r
                lastLeft = l
                lastRight = r
                readIndex += 1
                if readIndex == Self.capacity { readIndex = 0 }
            }
            available -= take

            if take < count {
                // Smooth 32-sample linear fade-out on underrun to avoid clicks.
                let fadeCount = min(Self.fadeSamples, count - take)
                if fadeCount > 0 && (abs(lastLeft) > 1e-6 || abs(lastRight) > 1e-6) {
                    for i in 0..<fadeCount {
                        let gain = Float(fadeCount - 1 - i) / Float(fadeCount)
                        outL[take + i] = lastLeft * gain
                        outR?[take + i] = lastRight * gain
                    }
                }
                lastLeft = 0
                lastRight = 0
                primed = false
            }
            return (outL, outR)
        }
    }

    private let lock = NSLock()
    private var rings: [UUID: ChannelRing] = [:]
    private var activeStreams = Set<UUID>()

    public init() {}

    public func setActiveStreams(_ ids: Set<UUID>) {
        lock.lock()
        activeStreams = ids
        rings = rings.filter { ids.contains($0.key) }
        lock.unlock()
    }

    public func isActive(_ txID: UUID) -> Bool {
        lock.lock()
        let result = activeStreams.contains(txID)
        lock.unlock()
        return result
    }

    public func ensureActive(_ txID: UUID) {
        lock.lock()
        activeStreams.insert(txID)
        lock.unlock()
    }

    public func enqueue(txID: UUID, left: [Float], right: [Float]? = nil, reset: Bool = false, immediate: Bool = false) {
        lock.lock()
        activeStreams.insert(txID)
        var ring = rings[txID] ?? ChannelRing()
        if reset { ring.reset() }
        ring.enqueue(left: left, right: right)
        if immediate { ring.primed = true }
        rings[txID] = ring
        lock.unlock()
    }

    public func enqueuePCM16(txID: UUID, pcm16LE: Data, channels: Int, reset: Bool = false) {
        let ch = max(1, min(2, channels))
        let strideBytes = ch * 2
        let frames = pcm16LE.count / strideBytes
        guard frames > 0 else {
            if reset {
                lock.lock()
                rings[txID]?.reset()
                lock.unlock()
            }
            return
        }
        var left = [Float]()
        left.reserveCapacity(frames)
        var right: [Float]? = ch == 2 ? [] : nil
        right?.reserveCapacity(frames)
        pcm16LE.withUnsafeBytes { raw in
            for i in 0..<frames {
                let offset = i * strideBytes
                let l = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: Int16.self))
                left.append(Float(l) / 32768.0)
                if ch == 2 {
                    let r = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: offset + 2, as: Int16.self))
                    right?.append(Float(r) / 32768.0)
                }
            }
        }
        enqueue(txID: txID, left: left, right: right, reset: reset)
    }

    public func pop(txID: UUID, count: Int) -> (left: [Float], right: [Float]?)? {
        lock.lock()
        defer { lock.unlock() }
        guard activeStreams.contains(txID) else { return nil }
        var ring = rings[txID] ?? ChannelRing()
        let result = ring.pop(count: count)
        rings[txID] = ring
        return result
    }

    public func clearAll() {
        lock.lock()
        rings.removeAll()
        activeStreams.removeAll()
        lock.unlock()
    }
}
