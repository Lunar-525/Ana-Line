import Foundation
import AnalogCore
import AnalogImaging

struct TVProductionSample {
    let timestamp: ContinuousClock.Instant
    let index: Int64
    let seconds: Double
    let schedule: TVRenderer.Schedule
    let source: Double
    let encode: Double
    let rf: TerrestrialTimings
    let sound: Double
    let cable: Double
    let image: Double

    init(seconds: Double, schedule: TVRenderer.Schedule, preview: TVRenderer.Preview) {
        timestamp = .now
        index = preview.frameIndex
        self.seconds = seconds
        self.schedule = schedule
        source = preview.sourceSeconds
        encode = preview.encodeSeconds
        rf = preview.reception.timings
        sound = rf.soundExtraction + preview.reception.soundSeconds
        cable = preview.cableSeconds
        image = max(0, preview.outputSeconds - cable)
    }
}

struct TVPerformanceSnapshot {
    let playing: Bool
    let frameDuration: Double
    let metrics: TVPlaybackMetrics
    let queuedFrames: Int
    let bufferCapacity: Int
    let audioPending: Int
    let underrunSamples: Int64
    let underrunEvents: Int64
}

/// Per-run tail measurements, independent of average throughput. Keeping these
/// off @Published avoids invalidating the window for every timing observation.
struct TVPlaybackMetrics {
    private static let historyCapacity = 360
    private var history: [TVProductionSample] = []
    private var presentationTimes: [ContinuousClock.Instant] = []
    private(set) var producedFrames = 0
    private(set) var totalProductionSeconds = 0.0
    private(set) var maximumProductionSeconds = 0.0
    private(set) var maximumRenderSeconds = 0.0
    private(set) var maximumDeliveryOverheadSeconds = 0.0
    private(set) var worstFrameStages = [Double]()
    private(set) var worstRFStages = [Double]()
    private(set) var productionDeadlineMisses = 0
    /// Transmits that ran while an earlier frame was still being received, taken
    /// from the pipeline's own counter. A run that never grows it is not actually
    /// overlapping its stages, however good the timing looks.
    private(set) var overlappedTransmits = 0
    private(set) var presentedFrames = 0
    private(set) var maximumPresentationGap = 0.0
    private(set) var maximumPresentationLateness = 0.0
    private(set) var skippedFrames: Int64 = 0
    private var previousPresentation: ContinuousClock.Instant?
    private var resolvedFrame: Int64?

    init(firstFrame: Int64? = nil) { resolvedFrame = firstFrame.map { $0-1 } }

    /// Mean wall-clock production cost per produced frame. The tail values below
    /// say how bad the worst frame was; this says what the run cost on average,
    /// which is what a paced 1x playback actually spends.
    var meanProductionSeconds: Double {
        producedFrames > 0 ? totalProductionSeconds/Double(producedFrames) : 0
    }

    var latestProduction: TVProductionSample? {
        guard producedFrames > 0 else { return nil }
        return history[(producedFrames - 1) % Self.historyCapacity]
    }

    func productionHistory(since start: ContinuousClock.Instant) -> [TVProductionSample] {
        let count = history.count
        guard count > 0 else { return [] }
        let oldest = (producedFrames - count) % Self.historyCapacity
        return (0..<count).compactMap { offset in
            let sample = history[(oldest + offset) % Self.historyCapacity]
            return sample.timestamp >= start ? sample : nil
        }
    }

    func presentationFPS(at now: ContinuousClock.Instant) -> Double? {
        let start = now.advanced(by: .seconds(-1))
        let recent = presentationTimes.filter { $0 >= start }
        guard let first = recent.first, let last = recent.last, recent.count > 1 else { return nil }
        let elapsed = Self.seconds(first.duration(to: last))
        guard elapsed > 0 else { return nil }
        // Include idle time after the most recent presentation once the gap
        // exceeds one observed frame interval.
        let interval = elapsed / Double(recent.count - 1)
        let span = max(elapsed, Self.seconds(first.duration(to: now)) - interval)
        return Double(recent.count - 1) / span
    }

    mutating func dropped(through frame: Int64) {
        if let resolvedFrame,frame > resolvedFrame {
            skippedFrames += frame-resolvedFrame; self.resolvedFrame = frame
        }
    }

    mutating func produced(seconds: Double, frameDuration: Double, preview: TVRenderer.Preview,
                           schedule: TVRenderer.Schedule) {
        let sample = TVProductionSample(seconds: seconds, schedule: schedule, preview: preview)
        if history.count < Self.historyCapacity { history.append(sample) }
        else { history[producedFrames % Self.historyCapacity] = sample }
        producedFrames += 1
        totalProductionSeconds += seconds
        if seconds > maximumProductionSeconds {
            worstFrameStages = [preview.sourceSeconds,preview.encodeSeconds,preview.decodeSeconds,preview.outputSeconds]
            let t = preview.reception.timings
            worstRFStages = [t.modulation,t.channel,t.tuner,t.carrier,t.synchronization,t.videoDecode,preview.reception.soundSeconds]
        }
        maximumProductionSeconds = max(maximumProductionSeconds,seconds)
        overlappedTransmits = max(overlappedTransmits,preview.overlappedTransmits)
        let renderSeconds = preview.totalSeconds-preview.prerollSeconds
        maximumRenderSeconds = max(maximumRenderSeconds,renderSeconds)
        maximumDeliveryOverheadSeconds = max(maximumDeliveryOverheadSeconds,seconds-renderSeconds)
        if seconds > frameDuration { productionDeadlineMisses += 1 }
    }
    mutating func presented(frame: Int64, lateness: Double, now: ContinuousClock.Instant = .now) {
        if let previousPresentation {
            maximumPresentationGap = max(maximumPresentationGap,Self.seconds(previousPresentation.duration(to: now)))
        }
        if let resolvedFrame { skippedFrames += max(0,frame-resolvedFrame-1) }
        maximumPresentationLateness = max(maximumPresentationLateness,lateness)
        previousPresentation = now; resolvedFrame = frame; presentedFrames += 1
        if presentationTimes.count == 60 { presentationTimes.removeFirst() }
        presentationTimes.append(now)
    }
    static func seconds(_ duration: Duration) -> Double {
        let c = duration.components
        return Double(c.seconds)+Double(c.attoseconds)/1e18
    }
}

/// A bounded lead shared by a background producer and the main-actor presenter.
/// Never hold this lock while rendering, updating UI, or acquiring the PCM lock.
final class TVPlaybackBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = [(start: Double, preview: TVRenderer.Preview)]()
    private var latest: TVRenderer.Preview?
    private var presentedFrame: Int64?
    private var timings = TVPlaybackMetrics()
    private var channel: TerrestrialSettings
    private var cableSetting: TVCableSettings
    private var gpuCableEnabled: Bool
    private let frameRate: Double
    let capacity: Int
    init(settings: TerrestrialSettings, cable: TVCableSettings = .off,
         useGPUCable: Bool = false,
         capacity: Int = 8, firstFrame: Int64 = 0, frameRate: Double = 25) {
        channel = settings; cableSetting = cable; gpuCableEnabled = useGPUCable
        self.capacity = max(1,capacity); self.frameRate = frameRate
        timings = TVPlaybackMetrics(firstFrame: firstFrame)
    }
    var settings: TerrestrialSettings {
        get { lock.withLock { channel } }
        set { lock.withLock { channel = newValue } }
    }
    var cable: TVCableSettings {
        get { lock.withLock { cableSetting } }
        set { lock.withLock { cableSetting = newValue } }
    }
    var useGPUCable: Bool {
        get { lock.withLock { gpuCableEnabled } }
        set { lock.withLock { gpuCableEnabled = newValue } }
    }
    var metrics: TVPlaybackMetrics { lock.withLock { timings } }
    var diagnostics: (metrics: TVPlaybackMetrics, queued: Int) { lock.withLock { (timings, pending.count) } }
    var skippedFrames: Int64 { lock.withLock { timings.skippedFrames } }
    var lastPreview: TVRenderer.Preview? { lock.withLock { latest } }
    var queuedFrames: Int { lock.withLock { pending.count } }
    func append(_ preview: TVRenderer.Preview, frameRate: Double) {
        lock.withLock {
            latest = preview
            pending.append((Double(preview.frameIndex)/frameRate,preview))
            while pending.count > capacity {
                let dropped = pending.removeFirst(); timings.dropped(through: dropped.preview.frameIndex)
            }
        }
    }
    func produced(seconds: Double, frameDuration: Double, preview: TVRenderer.Preview,
                  schedule: TVRenderer.Schedule) {
        lock.withLock { timings.produced(seconds: seconds, frameDuration: frameDuration, preview: preview, schedule: schedule) }
    }
    func visible(at mediaTime: Double) -> TVRenderer.Preview? {
        lock.withLock {
            let expired = Int64(floor(mediaTime*frameRate+1e-7))-1
            while let frame = pending.first,frame.preview.frameIndex <= expired { pending.removeFirst() }
            timings.dropped(through: expired)
            guard let frame = pending.first, frame.start <= mediaTime,
                  presentedFrame != frame.preview.frameIndex else { return nil }
            timings.presented(frame: frame.preview.frameIndex,lateness: mediaTime-frame.start)
            presentedFrame = frame.preview.frameIndex
            pending.removeFirst()
            return frame.preview
        }
    }
}
