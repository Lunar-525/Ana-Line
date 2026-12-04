import Foundation
@preconcurrency import AVFoundation
import AppKit
import UniformTypeIdentifiers
import AnalogCore

struct RadioSceneClip: Sendable {
    let samples: [Float]
    let rightSamples: [Float]?
    let startSample: Int64
    init(samples: [Float], rightSamples: [Float]? = nil, startSample: Int64) {
        self.samples = samples
        self.rightSamples = rightSamples
        self.startSample = startSample
    }
    var durationSeconds: Double { Double(samples.count) / 48_000 }
    func positionSeconds(at cursorSample: Int64) -> Double {
        let period = samples.count
        guard period > 0 else { return 0 }
        let delta = Int(cursorSample - startSample)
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
}

/// The radio's own DSP + display pipeline, running on its own high-priority
/// serial queue instead of the shared cooperative pool.
final class RadioSceneProcessor: @unchecked Sendable {
    private let queue: DispatchQueue
    private var engine: RadioSceneEngine
    private var morse: [UUID:(text: String, speed: Double, start: Int64, samples: [Float])] = [:]
    private var rtty: [UUID:(text: String, baud: Double, stop: RTTYStopBits, start: Int64, samples: [Float])] = [:]
    init(startSample: Int64) {
        queue = DispatchQueue(label: "com.analine.radio.dsp",qos: .userInteractive)
        engine = RadioSceneEngine(audioCursor: startSample)
    }
    func process(settings: RadioSceneSettings,clips: [UUID:RadioSceneClip]) async throws -> (frame: RadioSceneFrame, seconds: Double) {
        try await withCheckedThrowingContinuation { continuation in
            process(settings: settings,clips: clips) { outcome in
                continuation.resume(with: outcome)
            }
        }
    }
    func process(settings: RadioSceneSettings,clips: [UUID:RadioSceneClip],
                 completion: @escaping @Sendable (Result<(frame: RadioSceneFrame, seconds: Double),Error>) -> Void) {
            queue.async {
                do {
                    let start = ContinuousClock.now
                    let cursor = self.engine.audioCursor, count = 1024
                    let ids = Set(settings.transmitters.map(\.id))
                    self.morse = self.morse.filter { ids.contains($0.key) }
                    self.rtty = self.rtty.filter { ids.contains($0.key) }
                    var inputs: [UUID:[Float]] = [:]
                    var rightInputs: [UUID:[Float]] = [:]
                    for tx in settings.transmitters {
                        if tx.mode == .cw {
                            if self.morse[tx.id]?.text != tx.morseText || self.morse[tx.id]?.speed != tx.wordsPerMinute {
                                self.morse[tx.id] = (tx.morseText,tx.wordsPerMinute,cursor,(try? CWMorse.encode(tx.morseText,wordsPerMinute: tx.wordsPerMinute)) ?? [])
                            }
                            let key = self.morse[tx.id]!
                            inputs[tx.id] = RadioSceneClip.block(key.samples,start: Int(cursor-key.start),count: count)
                        } else if tx.mode == .rtty {
                            let baud = tx.parameters.rtty.baudRate
                            let stop = tx.parameters.rtty.stopBits
                            if self.rtty[tx.id]?.text != tx.rttyText || self.rtty[tx.id]?.baud != baud || self.rtty[tx.id]?.stop != stop {
                                let encoded = (try? RTTYBaudot.encode(tx.rttyText, baudRate: baud, stopBits: stop)) ?? [Float](repeating: 1, count: count)
                                self.rtty[tx.id] = (tx.rttyText, baud, stop, cursor, encoded)
                            }
                            let key = self.rtty[tx.id]!
                            inputs[tx.id] = RadioSceneClip.block(key.samples, start: Int(cursor - key.start), count: count)
                        } else if let clip = clips[tx.id], !clip.samples.isEmpty {
                            inputs[tx.id] = RadioSceneClip.block(clip.samples,start: Int(cursor-clip.startSample),count: count)
                            if tx.mode == .wfm, let right = clip.rightSamples, !right.isEmpty {
                                rightInputs[tx.id] = RadioSceneClip.block(right, start: Int(cursor - clip.startSample), count: count)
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
                    let frame = try self.engine.process(inputs, rightInputs: rightInputs, count: count, settings: settings, measure: cursor/1024 % 4 == 0)
                    let d = start.duration(to: .now).components
                    completion(.success((frame,Double(d.seconds)+Double(d.attoseconds)/1e18)))
                } catch { completion(.failure(error)) }
            }
    }
}

/// Stereo output for the scene.
final class RadioSceneAudioOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var left = TVPCMQueue(capacity: 24_000), right = TVPCMQueue(capacity: 24_000)
    private(set) var running = false
    private(set) var startRequested = false
    private(set) var callbackCount: Int64 = 0
    private(set) var ranSeconds = 0.0
    private(set) var overruns = 0
    var snapshotValue: (pending: Int, consumed: Int64, underrun: Int64) { left.snapshot }
    var currentLatency: Double { lock.lock(); defer { lock.unlock() }; return latency }
    var volume: Float = 0.4 { didSet { lock.lock(); let e = engine; lock.unlock(); e?.mainMixerNode.outputVolume = muted ? 0 : volume } }
    var muted = false { didSet { lock.lock(); let e = engine; lock.unlock(); e?.mainMixerNode.outputVolume = muted ? 0 : volume } }
    private var latency = 0.0
    var pending: Int { left.snapshot.pending }
    var consumed: Int64 { left.snapshot.consumed }
    var missing: Int64 { max(left.snapshot.underrun,right.snapshot.underrun) }
    var lowWatermark: Int { lock.lock(); defer { lock.unlock() }; let value = watermark; watermark = left.snapshot.pending; return value }
    private var watermark = Int.max
    var mediaSeconds: Double { lock.lock(); defer { lock.unlock() }; return max(0,Double(consumed)/48_000-latency) }

    func prepare() throws {
        lock.lock(); engine = nil; left = TVPCMQueue(capacity: 24_000); right = TVPCMQueue(capacity: 24_000); latency = 0; watermark = Int.max
        let engine = AVAudioEngine()
        lock.unlock()
        guard engine.outputNode.outputFormat(forBus: 0).sampleRate > 0,
              let format = AVAudioFormat(standardFormatWithSampleRate: 48_000,channels: 2) else { throw TVAudioError.noOutputDevice }
        let source = Self.makeSource(left: left,right: right,format: format, owner: self)
        engine.attach(source); engine.connect(source,to: engine.mainMixerNode,format: format)
        engine.mainMixerNode.outputVolume = muted ? 0 : volume; engine.prepare()
        lock.lock(); self.engine = engine; lock.unlock()
    }
    func bumpCallback() { callbackCount &+= 1 }
    func noteInterval(_ seconds: Double) { ranSeconds += seconds; if seconds > 0.02 { overruns += 1 }; if seconds > 0.05 { print(String(format: "AUDIO_CALLBACK interval %.4f", seconds)) } }
    func append(left: [Float],right: [Float],at sample: Int64) throws {
        lock.lock(); let level = self.left.snapshot.pending; lock.unlock()
        if level < watermark { watermark = level }
        try self.left.append(left.map { max(-1,min(1,$0)) },at: sample)
        try self.right.append(right.map { max(-1,min(1,$0)) },at: sample)
    }
    var hasRoomForBlock: Bool { pending + 1024 <= left.capacity }
    func start() throws {
        lock.lock(); let e = engine; lock.unlock()
        guard let e else { return }
        latency = e.outputNode.presentationLatency
        try e.start()
        lock.lock(); running = true; startRequested = true; lock.unlock()
    }
    func stop() {
        lock.lock(); let e = engine; engine = nil; left = TVPCMQueue(capacity: 24_000); right = TVPCMQueue(capacity: 24_000); latency = 0; watermark = Int.max; running = false; startRequested = false
        lock.unlock()
        e?.stop()
    }
    nonisolated private static func makeSource(left: TVPCMQueue,right: TVPCMQueue,format: AVAudioFormat,owner: RadioSceneAudioOutput) -> AVAudioSourceNode {
        var last = ContinuousClock.now
        return AVAudioSourceNode(format: format) { [weak owner] _,_,count,buffers in
            let now = ContinuousClock.now
            let interval = last.duration(to: now).components
            last = now
            owner?.noteInterval(Double(interval.seconds) + Double(interval.attoseconds) / 1e18)
            owner?.bumpCallback()
            let list = UnsafeMutableAudioBufferListPointer(buffers)
            if let p = list[0].mData?.assumingMemoryBound(to: Float.self) { left.read(into: p,count: Int(count)) }
            if list.count > 1, let p = list[1].mData?.assumingMemoryBound(to: Float.self) { right.read(into: p,count: Int(count)) }
            return noErr
        }
    }
}

final class RadioSceneTXDisplay: ObservableObject, @unchecked Sendable {
    private let lock = NSLock()
    private var _spectrum: TVSpectrum?
    private var _profile: [Float] = []
    var spectrum: TVSpectrum? { lock.lock(); defer { lock.unlock() }; return _spectrum }
    var profile: [Float] { lock.lock(); defer { lock.unlock() }; return _profile }
    static let profileRows = 160
    func apply(_ spectrum: TVSpectrum?) {
        let profile = Self.profile(spectrum)
        lock.lock(); _spectrum = spectrum; _profile = profile; lock.unlock()
    }
    func publish() { objectWillChange.send() }
    static func profile(_ spectrum: TVSpectrum?,rows: Int = profileRows) -> [Float] {
        guard let spectrum, !spectrum.powerDB.isEmpty else { return [] }
        return (0..<rows).map { row in
            let lower = (rows-1-row)*spectrum.powerDB.count/rows
            let upper = min(spectrum.powerDB.count,max(lower+1,(rows-row)*spectrum.powerDB.count/rows))
            return spectrum.powerDB[lower..<upper].max() ?? -120
        }
    }
}

final class RadioSceneRXDisplay: ObservableObject, @unchecked Sendable {
    let history = TVSpectrumHistory()
    let environmentHistory = TVSpectrumHistory(width: 1024)
    private let lock = NSLock()
    private var _overloaded = false
    private var _levelDB: Float = -100
    private var _scope: [Float] = []
    private var _cwDecode: CWDecodeSnapshot?
    private var _cwClearedUpTo = 0
    private var _rttyDecode: RTTYDecodeSnapshot?
    private var _rttyClearedUpTo = 0
    private var _wfmDecode: WFMDecodeSnapshot?
    var overloaded: Bool { lock.lock(); defer { lock.unlock() }; return _overloaded }
    var levelDB: Float { lock.lock(); defer { lock.unlock() }; return _levelDB }
    var scope: [Float] { lock.lock(); defer { lock.unlock() }; return _scope }
    var cwDecode: CWDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _cwDecode }
    var rttyDecode: RTTYDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _rttyDecode }
    var wfmDecode: WFMDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _wfmDecode }
    var visibleCWText: String {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _cwDecode else { return "" }
        if snap.totalEmittedCharacters < _cwClearedUpTo {
            _cwClearedUpTo = 0
        }
        let keep = max(0, snap.totalEmittedCharacters - _cwClearedUpTo)
        guard keep > 0 else { return "" }
        return String(snap.text.suffix(min(snap.text.count, keep)))
    }
    var visibleRTTYText: String {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _rttyDecode else { return "" }
        if snap.totalEmittedCharacters < _rttyClearedUpTo {
            _rttyClearedUpTo = 0
        }
        let keep = max(0, snap.totalEmittedCharacters - _rttyClearedUpTo)
        guard keep > 0 else { return "" }
        return String(snap.text.suffix(min(snap.text.count, keep)))
    }
    func clearCWText() {
        lock.lock()
        _cwClearedUpTo = _cwDecode?.totalEmittedCharacters ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    func clearRTTYText() {
        lock.lock()
        _rttyClearedUpTo = _rttyDecode?.totalEmittedCharacters ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    static let scopeColumns = 96
    func apply(_ reception: RadioSceneReception,time: Double) {
        let scope = Self.envelope(reception.samples)
        lock.lock()
        _overloaded = reception.overloaded; _levelDB = reception.levelDB; _scope = scope
        if let cw = reception.cwDecode, cw.totalEmittedCharacters < _cwClearedUpTo {
            _cwClearedUpTo = 0
        }
        if let rtty = reception.rttyDecode, rtty.totalEmittedCharacters < _rttyClearedUpTo {
            _rttyClearedUpTo = 0
        }
        _cwDecode = reception.cwDecode
        _rttyDecode = reception.rttyDecode
        _wfmDecode = reception.wfmDecode
        lock.unlock()
        history.render(reception.spectrum,time: time)
        environmentHistory.render(reception.environment,time: time)
    }
    func publish() {
        objectWillChange.send()
        history.publish(); environmentHistory.publish()
    }
    func clear() {
        lock.lock()
        _overloaded = false; _levelDB = -100; _scope = []
        _cwDecode = nil; _cwClearedUpTo = 0
        _rttyDecode = nil; _rttyClearedUpTo = 0
        _wfmDecode = nil
        lock.unlock()
        history.reset(); environmentHistory.reset()
    }
    static func envelope(_ samples: [Float],columns: Int = scopeColumns) -> [Float] {
        guard !samples.isEmpty, columns > 0 else { return [] }
        return (0..<columns).map { column in
            let first = column*samples.count/columns
            let end = min(samples.count,max(first+1,(column+1)*samples.count/columns))
            var peak: Float = 0
            for n in first..<end { peak = max(peak,abs(samples[n])) }
            return min(1,peak)
        }
    }
}

final class RadioSceneStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _settings: RadioSceneSettings
    private var _monitor: RadioSceneMonitor
    private var _clips: [UUID:RadioSceneClip]
    private var _recorder: RadioSceneWAVRecorder?
    private var _txDisplays: [UUID:RadioSceneTXDisplay] = [:]
    private var _rxDisplays: [UUID:RadioSceneRXDisplay] = [:]
    let firstSample: Int64
    init(settings: RadioSceneSettings, monitor: RadioSceneMonitor, clips: [UUID:RadioSceneClip],
         recorder: RadioSceneWAVRecorder? = nil, firstSample: Int64) {
        _settings = settings; _monitor = monitor; _clips = clips
        _recorder = recorder; self.firstSample = firstSample
    }
    func snapshot() -> (RadioSceneSettings, RadioSceneMonitor, [UUID:RadioSceneClip], RadioSceneWAVRecorder?) {
        lock.lock(); defer { lock.unlock() }
        return (_settings, _monitor, _clips, _recorder)
    }
    func update(settings: RadioSceneSettings? = nil, monitor: RadioSceneMonitor? = nil, clips: [UUID:RadioSceneClip]? = nil) {
        let began = ContinuousClock.now
        lock.lock()
        if let settings { _settings = settings }
        if let monitor { _monitor = monitor }
        if let clips { _clips = clips }
        lock.unlock()
        let d = began.duration(to: .now).components
        RadioSceneTelemetry.knobDragPushNanos += Int(Double(d.seconds)*1e9+Double(d.attoseconds)/1e9)
        RadioSceneTelemetry.knobDragPushes += 1
    }
    func setRecorder(_ recorder: RadioSceneWAVRecorder?) {
        lock.lock(); _recorder = recorder; lock.unlock()
    }
    func txDisplay(_ id: UUID) -> RadioSceneTXDisplay {
        lock.lock(); defer { lock.unlock() }
        if let existing = _txDisplays[id] { return existing }
        let next = RadioSceneTXDisplay(); _txDisplays[id] = next; return next
    }
    func rxDisplay(_ id: UUID) -> RadioSceneRXDisplay {
        lock.lock(); defer { lock.unlock() }
        if let existing = _rxDisplays[id] { return existing }
        let next = RadioSceneRXDisplay(); _rxDisplays[id] = next; return next
    }
    func removeRX(_ id: UUID) { lock.lock(); _rxDisplays[id] = nil; lock.unlock() }
    func clearDisplays() { lock.lock(); _txDisplays = [:]; _rxDisplays = [:]; lock.unlock() }
    var rxDisplayValues: [RadioSceneRXDisplay] {
        lock.lock(); defer { lock.unlock() }
        return Array(_rxDisplays.values)
    }
    var txDisplayCount: Int { lock.lock(); defer { lock.unlock() }; return _txDisplays.count }
    func publishDisplays() {
        lock.lock()
        let tx = Array(_txDisplays.values), rx = Array(_rxDisplays.values)
        lock.unlock()
        for display in tx { display.publish() }
        for display in rx { display.publish() }
    }
}

final class RadioSceneProducer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.analine.radio.producer",qos: .userInteractive)
    private let processor: RadioSceneProcessor
    private let audio: RadioSceneAudioOutput
    private let firstSample: Int64
    private let lock = NSLock()
    private var _running = false
    private var _processingMS = 0.0, _scheduleMS = 0.0, _fifoMinimum = Int.max
    private var _blocks = 0
    private var _lastError: String?
    var running: Bool { lock.lock(); defer { lock.unlock() }; return _running }
    var lastError: String? { lock.lock(); defer { lock.unlock() }; return _lastError }
    var processingMS: Double { lock.lock(); defer { lock.unlock() }; return _processingMS }
    var scheduleMS: Double { lock.lock(); defer { lock.unlock() }; return _scheduleMS }
    var fifoMinimum: Int { lock.lock(); defer { lock.unlock() }; return _fifoMinimum }
    var blocksProduced: Int { lock.lock(); defer { lock.unlock() }; return _blocks }
    var displayCount: Int { state.txDisplayCount }
    let state: RadioSceneStateBox
    init(state: RadioSceneStateBox, processor: RadioSceneProcessor, audio: RadioSceneAudioOutput) {
        self.state = state
        self.processor = processor; self.audio = audio; self.firstSample = state.firstSample
    }
    func start() {
        lock.lock(); guard !_running else { lock.unlock(); return }; _running = true; lock.unlock()
        queue.async { [self] in self.loop() }
    }
    func stop() { lock.lock(); _running = false; lock.unlock() }
    private func loop() {
        guard running else { return }
        guard audio.hasRoomForBlock else {
            queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in self?.loop() }
            return
        }
        let started = ContinuousClock.now
        let (settings, monitor, clips, recorder) = state.snapshot()
        processor.process(settings: settings, clips: clips) { [weak self] outcome in
            guard let self else { return }
            let result: (frame: RadioSceneFrame, seconds: Double)
            do { result = try outcome.get() } catch {
                self.lock.lock(); self._lastError = "\(error)"; self.lock.unlock()
                self.stop()
                return
            }
            do {
                let frame = result.frame, count = 1024
                let zero = [Float](repeating: 0,count: count)
                let rxIDs = settings.receivers.map(\.id)
                let firstRec = rxIDs.first.flatMap { frame.receptions[$0] }
                let secondRec = rxIDs.dropFirst().first.flatMap { frame.receptions[$0] }
                let first = firstRec?.samples ?? zero
                let firstR = firstRec?.rightSamples ?? first
                let second = secondRec?.samples ?? zero
                let secondR = secondRec?.rightSamples ?? second
                let left: [Float], right: [Float]
                switch monitor {
                case .first: left = first; right = firstR
                case .second: left = second; right = secondR
                case .stereo: left = first; right = rxIDs.count > 1 ? second : firstR
                }
                try audio.append(left: left,right: right,at: frame.firstAudioSample-firstSample)
                recorder?.append(left: left, right: right)
                let time = Double(frame.firstAudioSample)/48_000
                for (station,spectrum) in frame.transmitSpectra where settings.transmitters.contains(where: { $0.id == station }) {
                    state.txDisplay(station).apply(spectrum)
                }
                for (receiver,reception) in frame.receptions where settings.receivers.contains(where: { $0.id == receiver }) {
                    state.rxDisplay(receiver).apply(reception,time: time)
                }
                let d = started.duration(to: .now).components
                let elapsed = Double(d.seconds)+Double(d.attoseconds)/1e18
                self.lock.lock()
                self._processingMS = result.seconds*1000
                self._scheduleMS = elapsed*1000
                self._fifoMinimum = min(self._fifoMinimum,self.audio.pending)
                self._blocks += 1
                self.lock.unlock()
                let sleep = self.audio.pending < 3072 ? 3_000_000 : 1_500_000
                self.queue.asyncAfter(deadline: .now() + .nanoseconds(sleep)) { [weak self] in self?.loop() }
            } catch {
                self.queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in self?.loop() }
            }
        }
    }
}

/// Per-station change signal so editing one transmitter redraws that card alone.
final class RadioSceneStationSignal: ObservableObject {
    func notify() { objectWillChange.send() }
}

/// Isolated hover state observed only by canvas overlays (propagation map and
/// waterfall marker overlays), never by `RadioSceneView` or `RadioSceneTXCard`.
@MainActor
final class RadioHoverState: ObservableObject {
    @Published var stationID: UUID?
}

@MainActor
final class RadioSceneClock: ObservableObject {
    @Published var playing = false
    @Published var seconds = 0.0
    @Published var processingMS = 0.0
    @Published var scheduleMS = 0.0
    @Published var fifoMinimum = Int.max
    @Published var underruns: Int64 = 0
    @Published var recording = false
    @Published var recordingSeconds = 0.0
    @Published var recordingName = ""
    @Published var status = L("Default co-channel scene ready; each TX accepts independent audio.")
}

enum RadioSceneMonitor: String, CaseIterable { case first = "RX 1", second = "RX 2", stereo = "L / R" }

@MainActor
final class RadioSceneModel: ObservableObject {
    private(set) var settings = RadioSceneSettings.defaultScene() { didSet { pushParameters() } }
    @Published private(set) var structureVersion = 0
    let mapSignal = RadioSceneStationSignal()
    /// Dedicated signal for waterfall carrier & IF passband overlays so markers
    /// update immediately even while the scene is paused, without rebuilding cards.
    let markerSignal = RadioSceneStationSignal()
    let hover = RadioHoverState()

    /// Soloed transmitter IDs. Non-empty solos isolate those channels in DSP
    /// while preserving every station's underlying `enabled` power switch.
    private(set) var soloedTX: Set<UUID> = []

    private var signals: [UUID:RadioSceneStationSignal] = [:]
    func stationSignal(_ id: UUID) -> RadioSceneStationSignal {
        if let existing = signals[id] { return existing }
        let next = RadioSceneStationSignal(); signals[id] = next; return next
    }

    func isSoloed(_ id: UUID) -> Bool { soloedTX.contains(id) }

    func isEffectivelyOnAir(_ tx: RadioSceneTX) -> Bool {
        soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
    }

    var effectiveSettings: RadioSceneSettings {
        guard !soloedTX.isEmpty else { return settings }
        var copy = settings
        for i in copy.transmitters.indices {
            copy.transmitters[i].enabled = soloedTX.contains(copy.transmitters[i].id)
        }
        return copy
    }

    func toggleSolo(_ id: UUID) {
        if soloedTX.contains(id) { soloedTX.remove(id) }
        else { soloedTX.insert(id) }
        pushParameters()
        for tx in settings.transmitters { stationSignal(tx.id).notify() }
        mapSignal.notify()
        markerSignal.notify()
    }

    func clearSolo() {
        guard !soloedTX.isEmpty else { return }
        soloedTX.removeAll()
        pushParameters()
        for tx in settings.transmitters { stationSignal(tx.id).notify() }
        mapSignal.notify()
        markerSignal.notify()
    }

    func editTX(_ id: UUID,_ body: (inout RadioSceneTX) -> Void) {
        guard let n = settings.transmitters.firstIndex(where: { $0.id == id }) else { return }
        let before = settings.transmitters[n]
        body(&settings.transmitters[n])
        let after = settings.transmitters[n]
        if soloedTX.contains(id), !after.enabled, before.enabled {
            soloedTX.remove(id)
            for tx in settings.transmitters where tx.id != id { stationSignal(tx.id).notify() }
        }
        stationSignal(id).notify()
        mapSignal.notify()
        if before.carrierHz != after.carrierHz || before.enabled != after.enabled ||
           before.mode != after.mode ||
           before.parameters.bandwidth(before.mode) != after.parameters.bandwidth(after.mode) {
            markerSignal.notify()
        }
    }

    func editRX(_ id: UUID,_ body: (inout RadioSceneRX) -> Void) {
        guard let n = settings.receivers.firstIndex(where: { $0.id == id }) else { return }
        let before = settings.receivers[n]
        body(&settings.receivers[n])
        let after = settings.receivers[n]
        stationSignal(id).notify()
        mapSignal.notify()
        if before.tuningHz != after.tuningHz || before.enabled != after.enabled ||
           before.mode != after.mode ||
           before.parameters.bandwidth(before.mode) != after.parameters.bandwidth(after.mode) {
            markerSignal.notify()
        }
    }

    private func bumpStructure() {
        structureVersion += 1
        mapSignal.notify()
        markerSignal.notify()
    }

    func edit(_ body: (inout RadioSceneSettings) -> Void) {
        body(&settings); bumpStructure()
    }

    func configure(_ body: (inout RadioSceneSettings) -> Void) {
        body(&settings); bumpStructure()
    }

    @Published var monitor: RadioSceneMonitor = .first { didSet { pushParameters() } }
    @Published var muted = false { didSet { audio.muted = muted } }
    @Published var volume: Float = 0.4 { didSet { audio.volume = volume } }
    @Published var sourceNames: [UUID:String] = [:]
    @Published var loading: UUID?
    @Published var environmentRX: UUID?
    let clock = RadioSceneClock()
    private let audio = RadioSceneAudioOutput()
    private var activeRecorder: RadioSceneWAVRecorder?
    private(set) var clips: [UUID:RadioSceneClip] = [:] { didSet { sourcesRevision += 1 } }
    private var sourcesRevision = 0
    private var task: Task<Void,Never>?
    private var generation = 0
    private var playbackStart = 0.0
    private var state: RadioSceneStateBox?
    private var producer: RadioSceneProducer?
    var producerBlocks: Int { producer?.blocksProduced ?? 0 }
    var producerDisplayCount: Int { producer?.displayCount ?? -1 }
    var audioRunning: Bool { audio.running }
    var audioPending: Int { audio.pending }
    var audioConsumed: Int64 { audio.consumed }
    var playbackStarted: Bool { audio.startRequested }
    var audioLatency: Double { audio.currentLatency }
    var audioBlocksConsumed: Int64 { audio.callbackCount }
    var audioSnapshot: (pending: Int, consumed: Int64, underrun: Int64) { audio.snapshotValue }
    var audioRanTime: Double { audio.ranSeconds }
    var audioOverruns: Int { audio.overruns }

    private func pushParameters() {
        state?.update(settings: effectiveSettings, monitor: monitor, clips: clips)
    }

    func txDisplay(_ id: UUID) -> RadioSceneTXDisplay { state?.txDisplay(id) ?? cachedBox.txDisplay(id) }
    func rxDisplay(_ id: UUID) -> RadioSceneRXDisplay { state?.rxDisplay(id) ?? cachedBox.rxDisplay(id) }
    private lazy var cachedBox = RadioSceneStateBox(settings: effectiveSettings, monitor: monitor, clips: clips, firstSample: 0)

    var environmentReceiverID: UUID? {
        if let environmentRX, settings.receivers.contains(where: { $0.id == environmentRX }) { return environmentRX }
        return settings.receivers.first?.id
    }

    func addRX() {
        guard settings.receivers.count < RadioSceneSettings.receiverSlots else { return }
        var next = RadioSceneRX()
        next.tuningHz = settings.transmitters.first(where: \.enabled)?.carrierHz ?? RadioSceneSettings.defaultFrequencyHz
        settings.receivers.append(next); bumpStructure()
    }

    func removeRX(_ id: UUID) {
        let removedIndex = settings.receivers.firstIndex { $0.id == id }
        settings.receivers.removeAll { $0.id == id }
        state?.removeRX(id); cachedBox.removeRX(id)
        if environmentRX == id { environmentRX = nil }
        if settings.receivers.count == 1 && monitor == .second {
            monitor = .first
        } else if removedIndex == 0 && settings.receivers.count == 1 && monitor == .second {
            monitor = .first
        }
        if settings.receivers.isEmpty { pause() }
        bumpStructure()
    }

    func demo(_ kind: Int) {
        let resume = clock.playing; pause(); clock.seconds = 0
        soloedTX.removeAll()
        var next = RadioSceneSettings.defaultScene()
        let baseHz = RadioSceneSettings.defaultFrequencyHz
        for slot in next.transmitters.indices {
            next.transmitters[slot].enabled = slot < 2
            next.transmitters[slot].mode = .am
            next.transmitters[slot].powerDB = slot == 1 ? -3 : 0
            next.transmitters[slot].carrierHz = slot == 1 ? baseHz + 1_500 : baseHz
            next.transmitters[slot].positionKm = slot == 0 ? 1.0 : -1.0
            next.transmitters[slot].positionYKm = 0
        }
        next.transmitters[0].toneHz = 440
        next.transmitters[1].toneHz = 880
        next.receivers[0].mode = .am; next.receivers[0].tuningHz = baseHz
        next.receivers[0].positionKm = 0; next.receivers[0].positionYKm = 0
        var secondRX = RadioSceneRX(); secondRX.mode = .usb; secondRX.tuningHz = baseHz
        secondRX.positionKm = 0.2; secondRX.positionYKm = 0
        next.receivers[1] = secondRX
        if kind == 1 {
            next.transmitters[1].carrierHz = baseHz + 12_000
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = baseHz + 12_000
        } else if kind == 2 {
            for n in next.transmitters.indices { next.transmitters[n].mode = .fm; next.transmitters[n].carrierHz = baseHz }
            next.transmitters[1].powerDB = -12
            for n in next.receivers.indices { next.receivers[n].mode = .fm; next.receivers[n].tuningHz = baseHz }
        } else if kind == 3 {
            next.propagation.dimension = .twoD
            next.propagation.ridgeEnabled = true
            next.propagation.ridgeHeightM = 95
            next.propagation.ridgePositionXKm = 2.0
            next.propagation.ridgePositionYKm = 0.0
            next.propagation.groundReflection = 0.5
            next.transmitters[0].mode = .fm; next.transmitters[0].carrierHz = 50_100_000
            next.transmitters[0].positionKm = 4.0; next.transmitters[0].positionYKm = 0.5; next.transmitters[0].powerDB = 0
            next.transmitters[1].mode = .fm; next.transmitters[1].carrierHz = 2_412_000_000
            next.transmitters[1].positionKm = 4.0; next.transmitters[1].positionYKm = -0.5; next.transmitters[1].powerDB = 0
            next.receivers[0].mode = .fm; next.receivers[0].tuningHz = 50_100_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 2_412_000_000
        } else if kind == 4 {
            // WFM Stereo + RDS broadcast demo (98.5 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .wfm
            next.transmitters[0].carrierHz = 98_500_000
            next.transmitters[0].toneHz = 440
            next.transmitters[0].positionKm = 1.5
            next.transmitters[0].parameters.wfm.stationName = "ANALINE"
            next.transmitters[0].parameters.wfm.radioText = "WFM STEREO 98.5 MHZ"
            next.receivers[0].mode = .wfm; next.receivers[0].tuningHz = 98_500_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 98_500_000
        } else if kind == 5 {
            // RTTY 45.45 baud / 170 Hz shift demo (145.0 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .rtty
            next.transmitters[0].carrierHz = 145_000_000
            next.transmitters[0].rttyText = "RYRYRY CQ DE ANA LINE 73"
            next.transmitters[0].parameters.rtty.baudRate = 45.45
            next.transmitters[0].parameters.rtty.shiftHz = 170
            next.transmitters[0].parameters.rtty.polarity = .normal
            next.transmitters[0].parameters.rtty.stopBits = .onePointFive
            next.receivers[0].mode = .rtty; next.receivers[0].tuningHz = 145_000_000
            next.receivers[0].parameters.rtty.polarity = .normal
            next.receivers[1].mode = .rtty; next.receivers[1].tuningHz = 145_000_000
            next.receivers[1].parameters.rtty.polarity = .reverse
        }
        settings = next
        clips = [:]; sourceNames = [:]; environmentRX = nil
        state?.clearDisplays(); cachedBox.clearDisplays(); bumpStructure()
        clock.status = switch kind {
        case 1: L("Adjacent-channel demo (100.000 / 100.012 MHz): narrow RX IF BW to reject adjacent station.")
        case 2: L("FM capture demo (100.000 MHz): sweep CH 02 power to hear stronger-station capture.")
        case 3: L("Cross-band 2D propagation: RX1 on 50.1 MHz (VHF) vs RX2 on 2412 MHz (S-band); drag ridge to compare diffraction.")
        case 4: L("WFM Stereo + RDS (98.5 MHz): listen to stereo pilot lock & RDS; add noise or ridge to hear stereo collapse to mono.")
        case 5: L("RTTY 45.45 / 170 Hz (145.0 MHz): RX1 Normal decodes cleanly; compare with RX2 Reverse polarity.")
        default: L("Co-channel crosstalk (100.000 / 100.0015 MHz): toggle CH 02 or press S to compare summed RF.")
        }
        if resume { play() }
    }

    func chooseSource(_ id: UUID) {
        guard loading == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importAudioFile(url, for: id)
    }

    func dropSource(_ id: UUID, providers: [NSItemProvider]) -> Bool {
        guard loading == nil,
              let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
            let droppedURL: URL?
            if let data = item as? Data { droppedURL = URL(dataRepresentation: data, relativeTo: nil) }
            else if let nsURL = item as? NSURL { droppedURL = nsURL as URL }
            else { droppedURL = item as? URL }
            guard let url = droppedURL else { return }
            Task { @MainActor [weak self] in
                self?.importAudioFile(url, for: id)
            }
        }
        return true
    }

    private func importAudioFile(_ url: URL, for id: UUID) {
        guard loading == nil else { return }
        loading = id
        Task {
            do {
                let stereo = try await Task.detached { try RadioAudioFile.readStereo(url) }.value
                if settings.transmitters.contains(where: { $0.id == id }) {
                    setSource(id, samples: stereo.left, rightSamples: stereo.right, name: url.lastPathComponent)
                    clock.status = String(format: L("Loaded audio: %@"), url.lastPathComponent)
                }
            } catch {
                clock.status = error.localizedDescription
            }
            loading = nil
        }
    }

    func setSource(_ id: UUID, samples: [Float], rightSamples: [Float]? = nil, name: String) {
        guard !samples.isEmpty else { return }
        clips[id] = RadioSceneClip(samples: samples, rightSamples: rightSamples, startSample: Int64(clock.seconds * 48_000))
        sourceNames[id] = name
        pushParameters()
        stationSignal(id).notify()
    }

    func seekSource(_ id: UUID, toSeconds seconds: Double) {
        guard let existing = clips[id], !existing.samples.isEmpty else { return }
        let clamped = min(existing.durationSeconds, max(0, seconds))
        let currentSample = Int64(clock.seconds * 48_000)
        let targetOffset = Int64((clamped * 48_000).rounded())
        clips[id] = RadioSceneClip(samples: existing.samples, rightSamples: existing.rightSamples, startSample: currentSample - targetOffset)
        pushParameters()
    }

    func clearSource(_ id: UUID) {
        clips[id] = nil
        sourceNames[id] = nil
        pushParameters()
        stationSignal(id).notify()
    }

    // MARK: - Stereo WAV Recording

    func toggleRecording() {
        if activeRecorder != nil {
            stopRecording()
            return
        }
        guard !settings.receivers.isEmpty else {
            clock.status = L("Add an RX receiver before recording.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.wav]
        panel.nameFieldStringValue = "AnaLine-Radio.wav"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try startRecording(to: url)
        } catch {
            clock.status = L("Recording failed:") + " \(error.localizedDescription)"
        }
    }

    func startRecording(to url: URL) throws {
        stopRecording(silent: true)
        let recorder = try RadioSceneWAVRecorder(url: url)
        activeRecorder = recorder
        clock.recording = true
        clock.recordingSeconds = 0
        clock.recordingName = url.lastPathComponent
        if !clock.playing {
            play()
        }
        state?.setRecorder(recorder)
        clock.status = String(format: L("Recording stereo output to %@…"), url.lastPathComponent)
    }

    func stopRecording(silent: Bool = false) {
        guard let recorder = activeRecorder else { return }
        activeRecorder = nil
        state?.setRecorder(nil)
        let fileName = recorder.url.lastPathComponent
        let secs = recorder.recordedSeconds
        clock.recording = false
        clock.recordingSeconds = 0
        clock.recordingName = ""
        recorder.finish()
        if !silent {
            clock.status = String(format: L("Saved WAV recording · %.1f s · %@"), secs, fileName)
        }
    }

    func toggle() { if clock.playing { pause() } else { play() } }

    func pause() {
        if activeRecorder != nil { stopRecording() }
        if clock.playing { clock.seconds = playbackStart+audio.mediaSeconds }
        generation += 1; task?.cancel(); task = nil; clock.playing = false; audio.stop(); state = nil; producer?.stop(); producer = nil
    }

    func resetTime() {
        let resume = clock.playing; pause(); clock.seconds = 0
        for display in (state ?? cachedBox).rxDisplayValues { display.clear() }
        if resume { play() }
    }

    func play() {
        guard !settings.receivers.isEmpty else { clock.status = L("Add an RX receiver first."); return }
        let existingRecorder = activeRecorder
        activeRecorder = nil
        pause()
        activeRecorder = existingRecorder
        if existingRecorder != nil { clock.recording = true; clock.recordingName = existingRecorder?.url.lastPathComponent ?? "" }
        do { try effectiveSettings.validate(); try audio.prepare() } catch { clock.status = L("Scene failed to start:") + " \(error)"; return }
        let id = generation, firstSample = Int64(clock.seconds*48_000)
        playbackStart = Double(firstSample)/48_000; clock.playing = true; clock.underruns = 0
        let box = RadioSceneStateBox(settings: effectiveSettings, monitor: monitor, clips: clips,
                                     recorder: activeRecorder, firstSample: firstSample)
        objectWillChange.send()
        cachedBox = box
        self.state = box
        let producer = RadioSceneProducer(state: box,
            processor: RadioSceneProcessor(startSample: firstSample), audio: audio)
        self.producer = producer
        task = Task { [weak self] in
            guard let self else { return }
            producer.start()
            var published = false, lastUI = ContinuousClock.now
            while !Task.isCancelled, self.generation == id, producer.running {
                let now = ContinuousClock.now
                if !published || now-lastUI >= .milliseconds(50) {
                    published = true; lastUI = now
                    self.clock.seconds = self.playbackStart+self.audio.mediaSeconds
                    self.clock.underruns = self.audio.missing
                    self.clock.processingMS = producer.processingMS
                    self.clock.scheduleMS = producer.scheduleMS
                    self.clock.fifoMinimum = producer.fifoMinimum
                    if let rec = self.activeRecorder {
                        self.clock.recordingSeconds = rec.recordedSeconds
                    }
                    self.state?.publishDisplays()
                }
                if self.audio.pending >= 3072, !self.audio.running { try? self.audio.start() }
                try? await Task.sleep(for: .milliseconds(50))
            }
            producer.stop()
            if self.generation == id, !Task.isCancelled, self.clock.playing {
                let err = producer.lastError
                self.pause()
                if let err { self.clock.status = L("DSP stopped:") + " \(err)" }
            }
        }
        if activeRecorder == nil {
            clock.status = L("Shared I/Q RF scene running; L / R routes RX 1 & RX 2 to stereo ears.")
        }
    }
}
