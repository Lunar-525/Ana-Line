import Foundation

/// Shared front end as a pipeline stage: tuning, common IF filter and the
/// optional receiver nonlinearity. It owns every piece of state that pass needs
/// and reads nothing the detector writes, which is what lets a pipeline run it
/// on one frame while detection runs on the previous one.
public struct TVFrontEndStage: Sendable {
    public let system: TerrestrialSystem
    private var frontEnd: TVReceiverFrontEnd

    public init(system: TerrestrialSystem) {
        self.system = system
        frontEnd = TVReceiverFrontEnd(system: system)
    }

    /// One front-end pass. `started` is the frame's start instant so the reported
    /// tuning time keeps covering the whole receive prologue.
    public mutating func process(_ input: TVChannelIQ, settings: TerrestrialSettings,
                                 started: ContinuousClock.Instant) throws -> TVFrontEndOutput {
        try frontEnd.process(input, settings: settings, started: started)
    }
}

/// Split-sound IQ extracted ahead of the vision chain, plus the time that took.
public struct TVSoundExtraction: Sendable {
    public let iq: TVSoundIQ
    public let seconds: Double
    public init(iq: TVSoundIQ, seconds: Double) { self.iq = iq; self.seconds = seconds }
}

/// One companion extraction running on another worker. It is handed to detection
/// and collected where the audio is actually needed — at demodulation, after the
/// vision decode it was overlapping — so the wait lands as late as possible.
public final class TVSoundJob: @unchecked Sendable {
    private let ready = DispatchSemaphore(value: 0)
    private var value: TVSoundExtraction?
    public init() {}

    /// Fill the job. Only the worker that owns the stage calls this.
    func complete(_ extraction: TVSoundExtraction) {
        value = extraction
        ready.signal()
    }

    /// The same stall policy as a frame stage: an extraction that never answers is
    /// a bug, and a hang would be far harder to diagnose than this error.
    public func wait(timeout: DispatchTimeInterval = .seconds(20)) throws -> TVSoundExtraction {
        guard ready.wait(timeout: .now()+timeout) == .success else { throw TVError.pipelineStalled }
        guard let value else { throw TVError.invalidSignal }
        return value
    }
}

/// Companion extraction as a stage of its own.
///
/// Split sound reads nothing but the shared front end's IQ, so it does not have to
/// queue behind carrier recovery, sync and the whole vision decode: the moment a
/// front-end record exists, this pass can run on another worker. What it must not
/// do is demodulate — the demodulator's gain is this frame's AGC result, which only
/// exists after detection — so the two steps stay apart and only the first moves.
///
/// The extractor's state (NCO phase and FIR history) is cross-frame, exactly like
/// the receiver's, so this stage is serial and its frames are extracted in order.
public struct TVSoundStage: Sendable {
    public let system: TerrestrialSystem
    private var extractor: TVSoundExtractor
    private var extractorMode: TVSoundDetectionMode?

    public init(system: TerrestrialSystem) {
        self.system = system
        extractor = TVSoundExtractor(system: system, outputRate: Double(TVTransmitChain.soundRate))
    }

    /// Only a split-sound frame can be extracted here: intercarrier needs the
    /// detected video, which the vision chain has not produced yet.
    public static func extracts(_ settings: TerrestrialSettings, audio: [Float]?) -> Bool {
        return audio != nil && settings.frontEnd.soundDetection == .splitSound
    }

    /// Drop the carried phase and filter history. Called for the frames this stage
    /// does not extract but the sequential engine would have, so a clip that
    /// switches modes mid-run sees the same one-extractor reset sequence.
    public mutating func invalidate() {
        extractor.reset(); extractorMode = nil
    }

    public mutating func extract(_ front: TVFrontEndOutput,
                                 settings: TerrestrialSettings) -> TVSoundExtraction {
        if extractorMode != settings.frontEnd.soundDetection {
            extractor.reset(); extractorMode = settings.frontEnd.soundDetection
        }
        let started = ContinuousClock.now
        let shift = system.soundCarrierHz-Double(settings.tuningOffsetKHz)*1000
        let iq = extractor.extract(i: front.i,q: front.q,frameIndex: front.frameIndex,
            firstSampleIndex: front.firstSampleIndex,sampleRate: front.sampleRate,shiftHz: shift,
            profile: settings.performance)
        return TVSoundExtraction(iq: iq,
            seconds: TerrestrialTimings.seconds(started.duration(to: .now)))
    }
}

/// Detection as a pipeline stage: carrier recovery, the phase loop, AGC, sync,
/// slicing, raster and colour decode, then companion extraction from the same
/// receiver pass. Its state is disjoint from the front end's.
public struct TVDetectStage: Sendable {
    public let system: TerrestrialSystem
    private var receiver: TerrestrialReceiver
    private var extractor: TVSoundExtractor
    private var extractorMode: TVSoundDetectionMode = .splitSound
    private var demodulator: TVSoundDemodulator
    private let soundSpectrumAnalyzer = TVSpectrumAnalyzer(log2Size: 9)

    public init(system: TerrestrialSystem) {
        self.system = system
        receiver = TerrestrialReceiver(system: system)
        extractor = TVSoundExtractor(system: system, outputRate: Double(TVTransmitChain.soundRate))
        demodulator = TVSoundDemodulator(system: system, projectFrontEnd: false)
    }

    /// Detect an already front-ended record and recover the companion audio from
    /// that same pass when a companion frame was supplied. `sound` is an extraction
    /// already running on another worker; it is collected only when the demodulator
    /// needs it, after this pass has decoded vision. Without it the companion is
    /// extracted here, as the sequential path always did.
    public mutating func detect(_ front: TVFrontEndOutput, settings: TerrestrialSettings,
                                audio: [Float]?,
                                started: ContinuousClock.Instant,
                                sound: TVSoundJob? = nil) throws -> TerrestrialReception {
        let frontEndInterval = TVSignpost.begin(.frontEnd)
        var result = try receiver.receiveDetected(front, settings: settings, started: started)
        TVSignpost.end(.frontEnd, frontEndInterval)
        if audio != nil {
            let soundInterval = TVSignpost.begin(.sound)
            let extracted: TVSoundIQ
            if let sound {
                let extraction = try sound.wait()
                extracted = extraction.iq
                result.timings.soundExtraction = extraction.seconds
            } else {
                let extractingStarted = ContinuousClock.now
                if extractorMode != settings.frontEnd.soundDetection {
                    extractor.reset(); extractorMode = settings.frontEnd.soundDetection
                }
                switch settings.frontEnd.soundDetection {
                case .intercarrier:
                    extracted = extractor.extractIntercarrier(receiver.detectedVideo,frameIndex: front.frameIndex,
                        firstSampleIndex: system.video.sampleOffset(frame: front.frameIndex),
                        sampleRate: system.video.sampleRate,carrierHz: system.soundCarrierHz,
                        profile: settings.performance)
                case .splitSound:
                    let shift = system.soundCarrierHz-Double(settings.tuningOffsetKHz)*1000
                    extracted = extractor.extract(i: front.i,q: front.q,frameIndex: front.frameIndex,
                        firstSampleIndex: front.firstSampleIndex,sampleRate: front.sampleRate,shiftHz: shift,
                        profile: settings.performance)
                }
                result.timings.soundExtraction = TerrestrialTimings.seconds(extractingStarted.duration(to: .now))
            }
            let recoveryGain: Float = settings.frontEnd.agcEnabled ? 1 : receiver.currentGain
            let recovered = demodulator.demodulate(extracted,settings: settings,visionCorrectionHz: 0,
                                                   receiverGain: recoveryGain)
            result.audio = recovered.samples
            result.soundCarrierDB = recovered.carrierDB
            result.soundSeconds = recovered.seconds
            result.soundSpectrum = soundSpectrumAnalyzer.analyze(i: extracted.i,q: extracted.q,
                rate: extracted.sampleRate,centerHz: system.soundCarrierHz,
                windows: settings.performance.spectrumWindows)
            TVSignpost.end(.sound, soundInterval)
        }
        return result
    }
}

/// Receive half of the unified channel, composed of the front-end stage and the
/// detection stage. The sequential path uses this facade; a pipeline holds the
/// two stages separately so they can run on different frames.
public struct TVReceiveChain: Sendable {
    public let system: TerrestrialSystem
    private var frontEnd: TVFrontEndStage
    private var detector: TVDetectStage

    public init(system: TerrestrialSystem) {
        self.system = system
        frontEnd = TVFrontEndStage(system: system)
        detector = TVDetectStage(system: system)
    }

    /// One receive pass. The returned reception already carries the recovered
    /// audio, its carrier level, and the companion spectrum when a companion
    /// frame was supplied.
    public mutating func receive(_ input: TVChannelIQ, frameIndex: Int64,
                                 settings: TerrestrialSettings,
                                 audio: [Float]?) throws -> TerrestrialReception {
        let started = ContinuousClock.now
        let front = try frontEnd.process(input, settings: settings, started: started)
        return try detector.detect(front, settings: settings, audio: audio, started: started)
    }
}
