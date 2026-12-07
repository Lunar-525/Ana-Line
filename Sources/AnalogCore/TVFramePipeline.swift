import Foundation

/// One frame to run through the pipeline. Construction of the composite frame
/// (CVBS encoding and the companion PCM) is expressed as a closure so the
/// pipeline can perform it on the transmit thread, where it overlaps the rest of
/// the chain instead of sitting on the caller's critical path.
public struct TVFrameRequest: Sendable {
    public let frameIndex: Int64
    public let settings: TerrestrialSettings
    public let build: @Sendable (Int64) throws -> (CompositeVideo, [Float]?)
    public let injectChannelIQ: (@Sendable (inout TVChannelIQ) -> Void)?
    public init(frameIndex: Int64, settings: TerrestrialSettings,
                injectChannelIQ: (@Sendable (inout TVChannelIQ) -> Void)? = nil,
                build: @escaping @Sendable (Int64) throws -> (CompositeVideo, [Float]?)) {
        self.frameIndex = frameIndex
        self.settings = settings
        self.injectChannelIQ = injectChannelIQ
        self.build = build
    }
}

/// Three-stage frame pipeline.
///
/// Frame N+1 is built and transmitted on one thread, its shared front end runs on
/// a second thread, and detection for frame N runs on the calling thread, so three
/// different frames are in flight at once and the longest single stage — not their
/// sum — sets the frame time. The stages own disjoint state: the transmit chain,
/// the front end (`TVFrontEndStage`) and detection (`TVDetectStage`) share nothing
/// except the values handed between them.
///
/// One thing that does cross frames is the shared front-end gain: frame N+1's
/// front end consumes a gain the detector only measures during frame N. Rather
/// than refuse that combination, the pipeline resolves the gain where it is
/// consumed — inside the front-end pass — and that pass alone waits for the
/// previous frame's measurement. The transmit half never reads it, so frame N+1
/// can still be built, modulated and propagated while frame N is detected.
///
/// Ownership is arranged so no stage can keep the pipeline alive: every submitted
/// frame gets its own `Slot`, and workers capture the state they need without
/// retaining the pipeline. Teardown returns unused permits and wakes any front
/// end waiting for gain. A caller waiting for a frame still has a bounded timeout.
///
/// Usage keeps frames in order:
/// ```swift
/// try pipeline.submit(request0)
/// for n in 0..<count {
///     if pipeline.allowsLookahead, n+1 < count { try pipeline.submit(request(n+1)) }
///     let reception = try pipeline.receive()
///     ...
/// }
/// ```
public final class TVFramePipeline: @unchecked Sendable {
    public let system: TerrestrialSystem
    /// Frames in flight, counted across all three stages. Two is the smallest
    /// depth that lets every stage work on a different frame.
    private let depth = 2
    /// A stalled stage is a bug, not a slow frame; fail loudly.
    private let stepTimeout: DispatchTimeInterval = .seconds(20)

    /// The transmit chain lives in a box so its worker can own it without owning
    /// the pipeline.
    private final class TransmitBox: @unchecked Sendable {
        var chain: TVTransmitChain
        init(_ chain: TVTransmitChain) { self.chain = chain }
    }
    /// Same for the shared front end.
    private final class FrontBox: @unchecked Sendable {
        var stage: TVFrontEndStage
        init(_ stage: TVFrontEndStage) { self.stage = stage }
    }
    /// And for the companion extraction stage, which runs while the caller decodes
    /// vision.
    private final class SoundBox: @unchecked Sendable {
        var stage: TVSoundStage
        init(_ stage: TVSoundStage) { self.stage = stage }
    }
    /// One frame's hand-off. Written by the transmit thread and then the front-end
    /// thread, read by the thread that detects it; the semaphore orders them.
    private final class Slot: @unchecked Sendable {
        struct Payload {
            let identity: TVFrameIdentity
            let frameIndex: Int64
            let sampleCount: Int
            let output: TVTransmitChain.Output
            let settings: TerrestrialSettings
            let audio: [Float]?
        }
        let ready = DispatchSemaphore(value: 0)
        /// Position in the run. The shared gain this frame tunes with is whatever
        /// the detector had measured after this many earlier frames.
        var serial = 0
        var transmit: Payload?
        var front: TVFrontEndOutput?
        var started = ContinuousClock.now
        var failure: Error?
    }

    /// Counters the workers and the caller both touch, kept apart from the
    /// pipeline so no worker block captures the pipeline itself.
    private final class Shared: @unchecked Sendable {
        let lock = NSLock()
        var submitSerial = 0
        var receivedSerial = 0
        var overlapped = 0
    }

    /// The single value that crosses frames. A frame's front-end pass must apply
    /// the gain measured by the previous frame's detection and nothing else in the
    /// chain reads it, so the wait lives here rather than around the whole frame.
    ///
    /// `detected` is both the completion count and the barrier every frame is
    /// measured against: a frame submitted with serial `s` needs `s` detections,
    /// which is exactly the state the sequential engine would have reached before
    /// tuning it.
    private final class GainGate: @unchecked Sendable {
        private let condition = NSCondition()
        private var value: Float = 1
        private var detected = 0
        private var cancelled = false

        var gain: Float { condition.lock(); defer { condition.unlock() }; return value }

        /// Wait for the predecessor's gain even if the consumer pauses before
        /// requesting it. Abandoning the pipeline wakes the waiter.
        private func wait(detected target: Int) -> Float? {
            condition.lock(); defer { condition.unlock() }
            while detected < target && !cancelled {
                condition.wait()
            }
            return cancelled ? nil : value
        }

        /// The settings a frame's front-end pass must tune with: the gain its
        /// predecessor measured, in place of whatever placeholder the submit
        /// carried. Only an automatic AGC has to wait; a manual gain is constant.
        func resolve(_ settings: TerrestrialSettings, serial: Int) -> TerrestrialSettings? {
            guard settings.frontEnd.agcEnabled else { return settings }
            var resolved = settings
            if settings.automaticGain {
                guard let measured = wait(detected: serial) else { return nil }
                resolved.frontEnd.gainDB = 20*log10(max(0.1,min(10_000,measured)))
            } else {
                resolved.frontEnd.gainDB = settings.manualGainDB
            }
            return resolved
        }

        /// Record one completed detection. `next` is the gain the following frame
        /// must use; passing nil leaves the gain as it was and only advances the
        /// barrier, which is what an aborted frame needs so queued stages can leave.
        func complete(next: Float?) {
            condition.lock()
            if let next { value = max(0.1,min(10_000,next)) }
            detected += 1
            condition.broadcast()
            condition.unlock()
        }

        func cancel() {
            condition.lock()
            cancelled = true
            condition.broadcast()
            condition.unlock()
        }
    }

    private let box: TransmitBox
    private let frontBox: FrontBox
    private let soundBox: SoundBox
    private let shared = Shared()
    private let gate = GainGate()
    private let transmitQueue: DispatchQueue
    private let frontQueue: DispatchQueue
    private let soundQueue: DispatchQueue
    // Caller-thread state.
    private var detector: TVDetectStage
    private var slots = [Slot]()
    private let lock = NSLock()
    private let free: DispatchSemaphore
    private var inFlight = 0

    /// Committed progress of every stage of every frame that completed.
    public private(set) var progress = TVProgressLedger()
    /// Refuse a repeated or rewound frame instead of recording it.
    public var strictFrameOrder = false
    /// Run the shared front end on the thread that calls `receive()` instead of on
    /// a third thread. That halves the cross-thread hand-offs per frame, which is
    /// what a latency-sensitive caller wants: the transmit still overlaps, but the
    /// caller waits for one hand-off instead of two, so a frame's tail latency does
    /// not depend on when a second worker thread gets scheduled.
    public var frontEndOnCaller = false
    /// Transmit passes that demonstrably ran while an earlier frame was still
    /// being received: deterministic evidence of overlap.
    public var overlapped: Int { shared.lock.lock(); defer { shared.lock.unlock() }; return shared.overlapped }

    public init(system: TerrestrialSystem, seed: UInt64 = 42, qos: DispatchQoS = .userInitiated) {
        self.system = system
        box = TransmitBox(TVTransmitChain(system: system, seed: seed))
        frontBox = FrontBox(TVFrontEndStage(system: system))
        soundBox = SoundBox(TVSoundStage(system: system))
        detector = TVDetectStage(system: system)
        transmitQueue = DispatchQueue(label: "com.analine.frame.transmit", qos: qos)
        frontQueue = DispatchQueue(label: "com.analine.frame.frontend", qos: qos)
        soundQueue = DispatchQueue(label: "com.analine.frame.sound", qos: qos)
        free = DispatchSemaphore(value: depth)
    }

    deinit {
        gate.cancel()
        // A run can end with frames still in flight: those submissions took a
        // permit that `receive()` will never return, and libdispatch traps when a
        // semaphore is disposed with permits already consumed ("deallocated while
        // in use"). Hand them back so teardown is always legal.
        lock.lock()
        let outstanding = inFlight
        lock.unlock()
        for _ in 0..<outstanding { free.signal() }
    }

    /// True while the stages may run ahead of the caller. The shared-gain coupling
    /// no longer stops this: the gain is resolved inside the front-end pass, so an
    /// AGC frame overlaps exactly like any other.
    public var allowsLookahead: Bool {
        lock.lock(); defer { lock.unlock() }
        return inFlight < depth
    }

    /// Frames submitted but not yet received.
    public var pendingFrames: Int {
        lock.lock(); defer { lock.unlock() }
        return inFlight
    }

    private func prepare(_ input: CompositeVideo, settings: TerrestrialSettings,
                         audio: [Float]?) throws -> TerrestrialSettings {
        var settings = settings
        if settings.frontEnd.agcEnabled {
            settings.frontEnd.gainDB = settings.automaticGain
                ? 20*log10(max(0.1,min(10000,gate.gain))) : settings.manualGainDB
        }
        try settings.validate(rate: input.standard.sampleRate)
        if let audio {
            guard audio.allSatisfy(\.isFinite),
                  audio.count == TVSoundClock.count(frame: input.frameIndex,standard: input.standard) else {
                throw TVError.invalidSignal
            }
        }
        return settings
    }

    /// Queue one frame. Construction, transmission and the front end all run on
    /// the pipeline's threads; only detection runs on the caller.
    public func submit(_ request: TVFrameRequest) throws {
        // Only settings can be validated here; the frame does not exist yet. An
        // AGC frame's gain is a placeholder at this point — the front-end pass
        // resolves the real one when it runs.
        var prepared = request.settings
        if prepared.frontEnd.agcEnabled {
            prepared.frontEnd.gainDB = prepared.automaticGain
                ? 20*log10(max(0.1,min(10000,gate.gain))) : prepared.manualGainDB
        }
        try prepared.validate(rate: system.video.sampleRate)
        try enqueue(prepared: prepared, index: request.frameIndex, input: nil, audio: nil, build: request.build, injectChannelIQ: request.injectChannelIQ)
    }

    /// Queue one frame whose composite already exists, e.g. reused across runs.
    public func submit(_ input: CompositeVideo, settings: TerrestrialSettings, audio: [Float]? = nil) throws {
        let prepared = try prepare(input, settings: settings, audio: audio)
        try enqueue(prepared: prepared, index: input.frameIndex, input: input, audio: audio, build: nil, injectChannelIQ: nil)
    }

    private func enqueue(prepared: TerrestrialSettings, index: Int64,
                         input: CompositeVideo?, audio: [Float]?,
                         build: (@Sendable (Int64) throws -> (CompositeVideo, [Float]?))?,
                         injectChannelIQ: (@Sendable (inout TVChannelIQ) -> Void)?) throws {
        let slot = Slot()
        lock.lock()
        inFlight += 1
        let serial = shared.submitSerial
        shared.submitSerial += 1
        slot.serial = serial
        slots.append(slot)
        let box = self.box, frontBox = self.frontBox, shared = self.shared
        let frontQueue = self.frontQueue
        let gainGate = gate
        let frontOnCallerHere = frontEndOnCaller
        lock.unlock()
        free.wait()
        let frameSystem = system
        transmitQueue.async {
            shared.lock.lock()
            if shared.receivedSerial < serial { shared.overlapped += 1 }
            shared.lock.unlock()
            var candidate = box.chain
            var payload: Slot.Payload?
            do {
                let frame: CompositeVideo
                let frameAudio: [Float]?
                if let build {
                    let made = try build(index)
                    frame = made.0; frameAudio = made.1
                } else {
                    guard let input else { throw TVError.invalidSignal }
                    frame = input; frameAudio = audio
                }
                if let frameAudio {
                    guard frameAudio.allSatisfy(\.isFinite),
                          frameAudio.count == TVSoundClock.count(frame: index,standard: frameSystem.video) else {
                        throw TVError.invalidSignal
                    }
                }
                let identity = TVFrameIdentity(frameIndex: index,
                                               sampleStart: frame.standard.sampleOffset(frame: index),
                                               sampleCount: frame.samples.count)
                var output = try candidate.transmit(frame, settings: prepared, audio: frameAudio,
                                                    measuringFrom: ContinuousClock.now)
                injectChannelIQ?(&output.channel)
                box.chain = candidate
                payload = Slot.Payload(identity: identity,frameIndex: index,sampleCount: frame.samples.count,
                                       output: output,settings: prepared,audio: frameAudio)
            } catch {
                slot.failure = error
            }
            slot.transmit = payload
            guard let payload else {
                slot.ready.signal()
                return
            }
            // Hand the record straight to the front-end stage, which runs on its
            // own thread so three different frames are in flight at once.
            let channel = payload.output.channel
            if frontOnCallerHere {
                // The caller runs the front end itself, right after this returns.
                slot.ready.signal()
                return
            }
            // Only the tuning depends on the previous frame, so this is the one
            // place a prefetched frame can wait: its record is already built,
            // modulated and propagated by the time it gets here.
            frontQueue.async {
                var front = frontBox.stage
                guard let resolved = gainGate.resolve(prepared, serial: serial) else {
                    slot.failure = CancellationError()
                    slot.ready.signal()
                    return
                }
                let started = ContinuousClock.now
                do {
                    let output = try front.process(channel, settings: resolved, started: started)
                    frontBox.stage = front
                    slot.started = started
                    slot.front = output
                } catch {
                    slot.failure = error
                }
                slot.ready.signal()
            }
        }
    }

    @discardableResult
    private func commit(_ stage: TVStage, _ identity: TVFrameIdentity) throws -> TVFrameContinuity {
        let verdict = progress.advance(stage, to: identity)
        if verdict.isViolation, strictFrameOrder { throw TVError.outOfOrderFrame }
        return verdict
    }

    /// Publish the gain this frame measured and release the next frame's front-end
    /// pass in one step, so no pass can ever read a gain without its detection
    /// being counted.
    private func updateSharedGain(_ reception: TerrestrialReception, settings: TerrestrialSettings) {
        guard settings.frontEnd.agcEnabled else {
            gate.complete(next: nil)
            return
        }
        if settings.automaticGain {
            let target = pow(Float(10),reception.agcTargetDB/20)
            gate.complete(next: gate.gain*target)
        } else {
            gate.complete(next: pow(10,settings.manualGainDB/20))
        }
    }

    /// Wait for the next submitted frame's front end, then detect it here. Frames
    /// resolve in submission order.
    public func receive() throws -> TerrestrialReception {
        lock.lock()
        guard !slots.isEmpty else { lock.unlock(); throw TVError.invalidSignal }
        let slot = slots.removeFirst()
        inFlight -= 1
        lock.unlock()
        var counted = false
        do {
            // Bounded: a stage that never signals is a bug, and a hang would be far
            // harder to diagnose than this error.
            guard slot.ready.wait(timeout: .now()+stepTimeout) == .success else {
                free.signal()
                throw TVError.pipelineStalled
            }
            free.signal()
            if let failure = slot.failure { throw failure }
            guard let payload = slot.transmit else { throw TVError.invalidSignal }
            var settings = payload.settings
            let front: TVFrontEndOutput
            if frontEndOnCaller {
                var frontStage = frontBox.stage
                let frontStarted = ContinuousClock.now
                guard let resolved = gate.resolve(settings, serial: slot.serial) else {
                    throw CancellationError()
                }
                front = try frontStage.process(payload.output.channel, settings: resolved,
                                               started: frontStarted)
                frontBox.stage = frontStage
                slot.started = frontStarted
                settings = resolved
            } else {
                guard let ready = slot.front else { throw TVError.invalidSignal }
                front = ready
            }
            // The gain the front end actually applied is the truth this frame was
            // tuned with, whatever placeholder the submit carried.
            if settings.frontEnd.agcEnabled { settings.frontEnd.gainDB = front.gainDB }

            // The companion comes out of this same front-end record, and nothing in
            // the vision chain changes it, so it starts now and is collected after
            // detection has done the expensive part.
            let sound = startSound(front, settings: settings, audio: payload.audio)
            var candidate = detector
            var result = try candidate.detect(front, settings: settings, audio: payload.audio,
                                              started: slot.started, sound: sound)
            // A prefetched front end can finish well before detection starts.
            result.timings.tuner = front.seconds
            detector = candidate
            // Detection is complete, so the next front-end pass may proceed. This
            // happens before the bookkeeping below: a continuity violation still
            // leaves a real detection behind and must not deadlock the stages.
            updateSharedGain(result, settings: settings)
            counted = true
            return try finish(result, payload: payload, settings: settings)
        } catch {
            // A frame that never reached detection frees the next pass with the
            // gain it already has; the caller is aborting the run anyway.
            if !counted { gate.complete(next: nil) }
            throw error
        }
    }

    /// Kick off this frame's companion extraction on its own worker. A frame that
    /// cannot be extracted here — intercarrier needs the detected video — drops the
    /// stage's carried phase and filter history first, because that is exactly where
    /// the one-extractor sequential engine would have reset. A silent frame touches
    /// nothing: the sequential engine never reaches the extractor either, so the
    /// history has to survive it.
    private func startSound(_ front: TVFrontEndOutput, settings: TerrestrialSettings,
                            audio: [Float]?) -> TVSoundJob? {
        guard audio != nil else { return nil }
        let soundBox = self.soundBox
        guard TVSoundStage.extracts(settings, audio: audio) else {
            // Nothing is queued for this frame, and the previous job was collected
            // before this call returned, so the stage is idle here.
            soundQueue.sync { soundBox.stage.invalidate() }
            return nil
        }
        let job = TVSoundJob()
        soundQueue.async {
            var stage = soundBox.stage
            let extraction = stage.extract(front, settings: settings)
            soundBox.stage = stage
            job.complete(extraction)
        }
        return job
    }

    private func finish(_ detected: TerrestrialReception, payload: Slot.Payload,
                        settings: TerrestrialSettings) throws -> TerrestrialReception {
        var result = detected
        let continuity = try commit(.modulation, payload.identity)
        try commit(.combination, payload.identity)
        try commit(.channel, payload.identity)
        try commit(.frontEnd, payload.identity)
        try commit(.carrierEstimation, payload.identity)
        try commit(.carrierPLL, payload.identity)
        try commit(.detection, payload.identity)
        try commit(.decode, payload.identity)
        if payload.audio != nil { try commit(.sound, payload.identity) }
        result.lightningEvents = TVLightningTimeline.events(
            time: Double(payload.frameIndex)*system.video.frameDuration,
            duration: Double(payload.sampleCount)/system.video.sampleRate,
            seed: payload.settings.seed,settings: payload.settings.propagation)
        result.transmitter.forwardPower = payload.output.forwardPower
        result.transmitter.referencePower = payload.audio != nil ? 1.1 : 1
        result.transmitter.saturated = payload.output.saturated
        result.transmitter.overmodulated = payload.output.overmodulated
        result.timings.channelCombination = payload.output.combinationSeconds
        result.timings.modulation = payload.output.modulationSeconds
        result.timings.channel = payload.output.channelSeconds
        result.transmitter.reflectedPower = result.transmitter.forwardPower*payload.settings.transmitter.reflectedFraction
        result.frameIdentity = payload.identity
        result.frameContinuity = continuity
        shared.lock.lock(); shared.receivedSerial += 1; shared.lock.unlock()
        return result
    }
}
