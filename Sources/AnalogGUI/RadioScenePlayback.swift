import Foundation
@preconcurrency import AVFoundation
import AppKit
import UniformTypeIdentifiers
import AnalogCore
import CRadioDAW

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
    private var aprs: [UUID:(settings: APRSSettings, start: Int64, samples: [Float])] = [:]
    private var pocsag: [UUID:(settings: POCSAGSettings, start: Int64, samples: [Float])] = [:]
    private var c4fm: [UUID:(settings: C4FMSettings, start: Int64, samples: [Float])] = [:]
    private var sstv: [UUID:(mode: SSTVMode, pattern: RadioSSTVPattern, start: Int64, samples: [Float])] = [:]
    init(startSample: Int64) {
        queue = DispatchQueue(label: "com.analine.radio.dsp",qos: .userInteractive)
        engine = RadioSceneEngine(audioCursor: startSample)
    }
    func process(settings: RadioSceneSettings, clips: [UUID:RadioSceneClip],
                 count: Int = 1024,
                 streamBuffer: RadioSceneStreamBuffer? = nil,
                 dawIO: RadioDAWIO? = nil,
                 offlineBounce: Bool = false,
                 clockOffsetSamples: Int64 = 0,
                 sourceStarts: [UUID: Int64] = [:],
                 externalEnvironmentIQ: RadioExternalIQChunk? = nil,
                 externalReceiverIQ: [UUID: RadioExternalIQChunk] = [:]) async throws -> (frame: RadioSceneFrame, seconds: Double) {
        try await withCheckedThrowingContinuation { continuation in
            process(settings: settings, clips: clips,
                    count: count,
                    streamBuffer: streamBuffer,
                    dawIO: dawIO,
                    offlineBounce: offlineBounce,
                    clockOffsetSamples: clockOffsetSamples,
                    sourceStarts: sourceStarts,
                    externalEnvironmentIQ: externalEnvironmentIQ,
                    externalReceiverIQ: externalReceiverIQ) { outcome in
                continuation.resume(with: outcome)
            }
        }
    }
    func process(settings: RadioSceneSettings, clips: [UUID:RadioSceneClip],
                 count: Int = 1024,
                 streamBuffer: RadioSceneStreamBuffer? = nil,
                 dawIO: RadioDAWIO? = nil,
                 offlineBounce: Bool = false,
                 clockOffsetSamples: Int64 = 0,
                 sourceStarts: [UUID: Int64] = [:],
                 externalEnvironmentIQ: RadioExternalIQChunk? = nil,
                 externalReceiverIQ: [UUID: RadioExternalIQChunk] = [:],
                 completion: @escaping @Sendable (Result<(frame: RadioSceneFrame, seconds: Double),Error>) -> Void) {
            queue.async {
                do {
                    let start = ContinuousClock.now
                    let cursor = self.engine.audioCursor + clockOffsetSamples
                    if let externalEnvironmentIQ {
                        let frame = try self.engine.process(
                            [:], rightInputs: [:], count: count, settings: settings,
                            externalEnvironmentIQ: externalEnvironmentIQ,
                            measure: true
                        )
                        let d = start.duration(to: .now).components
                        completion(.success((frame, Double(d.seconds) + Double(d.attoseconds) / 1e18)))
                        return
                    }
                    let ids = Set(settings.transmitters.map(\.id))
                    self.morse = self.morse.filter { ids.contains($0.key) }
                    self.rtty = self.rtty.filter { ids.contains($0.key) }
                    self.aprs = self.aprs.filter { ids.contains($0.key) }
                    self.pocsag = self.pocsag.filter { ids.contains($0.key) }
                    self.c4fm = self.c4fm.filter { ids.contains($0.key) }
                    self.sstv = self.sstv.filter { ids.contains($0.key) }
                    var inputs: [UUID:[Float]] = [:]
                    var rightInputs: [UUID:[Float]] = [:]
                    for (txIndex, tx) in settings.transmitters.enumerated() {
                        if let dawStream = dawIO?.popTXAudio(slot: txIndex, count: count, offlineBounce: offlineBounce) {
                            inputs[tx.id] = dawStream.left
                            if tx.mode == .wfm, let right = dawStream.right {
                                rightInputs[tx.id] = right
                            }
                        } else if let streamed = streamBuffer?.pop(txID: tx.id, count: count) {
                            inputs[tx.id] = streamed.left
                            if tx.mode == .wfm, let right = streamed.right {
                                rightInputs[tx.id] = right
                            }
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
                            let origin = sourceStarts[tx.id] ?? clip.startSample
                            inputs[tx.id] = RadioSceneClip.block(clip.samples,start: Int(cursor-origin),count: count)
                            if tx.mode == .wfm, let right = clip.rightSamples, !right.isEmpty {
                                rightInputs[tx.id] = RadioSceneClip.block(right, start: Int(cursor - origin), count: count)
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
                    // Feed imported TV video soundtracks into TV1·S / TV2·S FM sound carriers!
                    for tv in settings.tvTransmitters where tv.enabled {
                        if let clip = clips[tv.id] {
                            inputs[tv.id] = RadioSceneClip.block(clip.samples, start: Int(cursor - clip.startSample), count: count)
                        }
                    }
                    let measureStride = Int64(max(1, 2048 / max(1, count)))
                    let shouldMeasure = !offlineBounce && ((cursor / Int64(max(1, count))) % measureStride == 0)
                    let frame = try self.engine.process(inputs, rightInputs: rightInputs, count: count, settings: settings, externalReceiverIQ: externalReceiverIQ, measure: shouldMeasure)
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
    private var _dirty = false
    func apply(_ spectrum: TVSpectrum?) {
        let profile = Self.profile(spectrum)
        lock.lock(); _spectrum = spectrum; _profile = profile; _dirty = true; lock.unlock()
    }
    func publish() {
        lock.lock()
        let shouldSend = _dirty
        _dirty = false
        lock.unlock()
        if shouldSend { objectWillChange.send() }
    }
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
    let history: TVSpectrumHistory
    let zoomHistory: TVSpectrumHistory
    let environmentHistory: TVSpectrumHistory
    private let lock = NSLock()
    private var _dirty = false

    init(rowsPerSecond: Double = RadioWaterfallSpeedState.defaultRowsPerSecond) {
        let h = RadioWaterfallSpeedState.waterfallHeight
        let floor = RadioRFCalibration.spectrumFloorDBm
        let ceil = RadioRFCalibration.spectrumCeilingDBm
        self.history = TVSpectrumHistory(width: 1024, height: h, rowsPerSecond: rowsPerSecond, preserveOnRetune: true, fillScrollGaps: true, floorDB: floor, ceilingDB: ceil)
        self.zoomHistory = TVSpectrumHistory(width: 1024, height: h, rowsPerSecond: rowsPerSecond, preserveOnRetune: true, fillScrollGaps: true, floorDB: floor, ceilingDB: ceil)
        self.environmentHistory = TVSpectrumHistory(width: 1024, height: h, rowsPerSecond: rowsPerSecond, preserveOnRetune: true, fillScrollGaps: true, floorDB: floor, ceilingDB: ceil)
    }

    func setWaterfallRowsPerSecond(_ rate: Double) {
        history.rowsPerSecond = rate
        zoomHistory.rowsPerSecond = rate
        environmentHistory.rowsPerSecond = rate
    }

    @MainActor func reproject(centerHz: Double) {
        history.reproject(centerHz: centerHz)
        zoomHistory.reproject(centerHz: centerHz)
        environmentHistory.reproject(centerHz: centerHz)
    }
    private var _overloaded = false
    private var _levelDB: Float = -100
    private var _scope: [Float] = []
    private var _waveform: [Float] = []
    private var _waveformRight: [Float]?
    private var _cwDecode: CWDecodeSnapshot?
    private var _cwClearedUpTo = 0
    private var _rttyDecode: RTTYDecodeSnapshot?
    private var _rttyClearedUpTo = 0
    private var _wfmDecode: WFMDecodeSnapshot?
    private var _aprsDecode: APRSDecodeSnapshot?
    private var _aprsClearedUpTo = 0
    private var _pocsagDecode: POCSAGDecodeSnapshot?
    private var _pocsagClearedUpTo = 0
    private var _amateurDecode: RadioAmateurSnapshot?
    private var _psk31Decode: PSK31DecodeSnapshot?
    private var _psk31ClearedUpTo = 0
    private var _loraDecode: LoRaDecodeSnapshot?
    private var _loraClearedUpTo = 0
    private var _dsbscDecode: DSBSCDecodeSnapshot?
    private var _sstvDecode: RadioSSTVDecodeSnapshot?
    private var _ft8Decode: FT8DecodeSnapshot?
    private var _ft8ClearedUpTo = 0
    private var _c4fmDecode: C4FMDecodeSnapshot?
    private var _c4fmClearedUpTo = 0
    private var _nbfmDecode: NBFMDecodeSnapshot?
    var overloaded: Bool { lock.lock(); defer { lock.unlock() }; return _overloaded }
    var levelDB: Float { lock.lock(); defer { lock.unlock() }; return _levelDB }
    var scope: [Float] { lock.lock(); defer { lock.unlock() }; return _scope }
    var waveform: [Float] { lock.lock(); defer { lock.unlock() }; return _waveform }
    var waveformRight: [Float]? { lock.lock(); defer { lock.unlock() }; return _waveformRight }
    var cwDecode: CWDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _cwDecode }
    var rttyDecode: RTTYDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _rttyDecode }
    var wfmDecode: WFMDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _wfmDecode }
    var aprsDecode: APRSDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _aprsDecode }
    var pocsagDecode: POCSAGDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _pocsagDecode }
    var amateurDecode: RadioAmateurSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return _amateurDecode
    }

    var psk31Decode: PSK31DecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _psk31Decode }
    var loraDecode: LoRaDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _loraDecode }
    var dsbscDecode: DSBSCDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _dsbscDecode }
    var sstvDecode: RadioSSTVDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _sstvDecode }
    var ft8Decode: FT8DecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _ft8Decode }
    var c4fmDecode: C4FMDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _c4fmDecode }
    var nbfmDecode: NBFMDecodeSnapshot? { lock.lock(); defer { lock.unlock() }; return _nbfmDecode }
    var visibleFT8Messages: [FT8Message] {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _ft8Decode else { return [] }
        return snap.messages.filter { $0.id > _ft8ClearedUpTo }
    }
    var visibleC4FMFrames: [C4FMFrame] {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _c4fmDecode else { return [] }
        return snap.frames.filter { $0.id > _c4fmClearedUpTo }
    }
    func clearFT8Messages() {
        lock.lock()
        _ft8ClearedUpTo = _ft8Decode?.messages.last?.id ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    func clearC4FMFrames() {
        lock.lock()
        _c4fmClearedUpTo = _c4fmDecode?.frames.last?.id ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    var visibleAPRSPackets: [APRSPacket] {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _aprsDecode else { return [] }
        return snap.packets.filter { $0.id > _aprsClearedUpTo }
    }
    var visiblePOCSAGMessages: [POCSAGMessage] {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _pocsagDecode else { return [] }
        return snap.messages.filter { $0.id > _pocsagClearedUpTo }
    }
    var visiblePSK31Text: String {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _psk31Decode else { return "" }
        if snap.totalEmittedCharacters < _psk31ClearedUpTo { _psk31ClearedUpTo = 0 }
        let keep = max(0, snap.totalEmittedCharacters - _psk31ClearedUpTo)
        guard keep > 0 else { return "" }
        return String(snap.text.suffix(min(snap.text.count, keep)))
    }
    var visibleLoRaPackets: [LoRaPacket] {
        lock.lock(); defer { lock.unlock() }
        guard let snap = _loraDecode else { return [] }
        return snap.packets.filter { $0.id > _loraClearedUpTo }
    }
    func clearAPRSPackets() {
        lock.lock()
        _aprsClearedUpTo = _aprsDecode?.packets.last?.id ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    func clearPOCSAGMessages() {
        lock.lock()
        _pocsagClearedUpTo = _pocsagDecode?.messages.last?.id ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    func clearPSK31Text() {
        lock.lock()
        _psk31ClearedUpTo = _psk31Decode?.totalEmittedCharacters ?? 0
        lock.unlock()
        objectWillChange.send()
    }
    func clearLoRaPackets() {
        lock.lock()
        _loraClearedUpTo = _loraDecode?.packets.last?.id ?? 0
        lock.unlock()
        objectWillChange.send()
    }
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
    static let waveformSamples = 384
    func apply(_ reception: RadioSceneReception,time: Double) {
        let scope = Self.envelope(reception.samples)
        let (waveL, trig) = Self.triggeredWaveform(reception.samples, count: Self.waveformSamples)
        let waveR: [Float]? = reception.rightSamples.map { right in
            Self.sliceWaveform(right, start: trig, count: Self.waveformSamples)
        }
        lock.lock()
        _overloaded = reception.overloaded; _levelDB = reception.levelDB; _scope = scope
        _waveform = waveL; _waveformRight = waveR
        if let cw = reception.cwDecode, cw.totalEmittedCharacters < _cwClearedUpTo {
            _cwClearedUpTo = 0
        }
        if let rtty = reception.rttyDecode, rtty.totalEmittedCharacters < _rttyClearedUpTo {
            _rttyClearedUpTo = 0
        }
        _cwDecode = reception.cwDecode
        _rttyDecode = reception.rttyDecode
        _wfmDecode = reception.wfmDecode
        if let aprs = reception.aprsDecode, (aprs.packets.last?.id ?? 0) < _aprsClearedUpTo {
            _aprsClearedUpTo = 0
        }
        if let pocsag = reception.pocsagDecode, (pocsag.messages.last?.id ?? 0) < _pocsagClearedUpTo {
            _pocsagClearedUpTo = 0
        }
        _aprsDecode = reception.aprsDecode
        _pocsagDecode = reception.pocsagDecode
        if let psk = reception.psk31Decode, psk.totalEmittedCharacters < _psk31ClearedUpTo {
            _psk31ClearedUpTo = 0
        }
        if let lora = reception.loraDecode, (lora.packets.last?.id ?? 0) < _loraClearedUpTo {
            _loraClearedUpTo = 0
        }
        _amateurDecode = reception.amateurDecode
        _psk31Decode = reception.psk31Decode
        _loraDecode = reception.loraDecode
        _dsbscDecode = reception.dsbscDecode
        _sstvDecode = reception.sstvDecode
        if let ft8 = reception.ft8Decode, (ft8.messages.last?.id ?? 0) < _ft8ClearedUpTo {
            _ft8ClearedUpTo = 0
        }
        if let c4fm = reception.c4fmDecode, (c4fm.frames.last?.id ?? 0) < _c4fmClearedUpTo {
            _c4fmClearedUpTo = 0
        }
        _ft8Decode = reception.ft8Decode
        _c4fmDecode = reception.c4fmDecode
        _nbfmDecode = reception.nbfmDecode
        _dirty = true
        lock.unlock()
        history.render(reception.spectrum,time: time)
        zoomHistory.render(reception.zoomSpectrum ?? reception.spectrum, time: time)
        environmentHistory.render(reception.environment,time: time)
    }
    @MainActor func publish() {
        let shouldSend: Bool = lock.withLock {
            guard _dirty else { return false }
            _dirty = false
            return true
        }
        if shouldSend { objectWillChange.send() }
        history.publishIfDirty()
        zoomHistory.publishIfDirty()
        environmentHistory.publishIfDirty()
    }
    func clear() {
        lock.lock()
        _overloaded = false; _levelDB = -100; _scope = []
        _waveform = []; _waveformRight = nil
        _cwDecode = nil; _cwClearedUpTo = 0
        _rttyDecode = nil; _rttyClearedUpTo = 0
        _wfmDecode = nil
        _aprsDecode = nil; _aprsClearedUpTo = 0
        _pocsagDecode = nil; _pocsagClearedUpTo = 0
        _amateurDecode = nil
        _psk31Decode = nil; _psk31ClearedUpTo = 0
        _loraDecode = nil; _loraClearedUpTo = 0
        _dsbscDecode = nil
        _sstvDecode = nil
        _ft8Decode = nil; _ft8ClearedUpTo = 0
        _c4fmDecode = nil; _c4fmClearedUpTo = 0
        _nbfmDecode = nil
        lock.unlock()
        history.reset(); zoomHistory.reset(); environmentHistory.reset()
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
    static func triggeredWaveform(_ samples: [Float], count: Int = waveformSamples) -> ([Float], Int) {
        guard !samples.isEmpty, count > 0 else { return ([], 0) }
        let searchLimit = max(0, samples.count - count)
        var trigger = 0
        if searchLimit > 2 {
            for i in 1..<searchLimit {
                if samples[i - 1] <= 0 && samples[i] > 0 {
                    trigger = i
                    break
                }
            }
        }
        return (sliceWaveform(samples, start: trigger, count: count), trigger)
    }
    static func sliceWaveform(_ samples: [Float], start: Int, count: Int) -> [Float] {
        guard !samples.isEmpty, count > 0 else { return [] }
        let begin = min(max(0, start), max(0, samples.count - 1))
        let end = min(samples.count, begin + count)
        return Array(samples[begin..<end])
    }
}

final class RadioSceneFreePanoramaDisplay: ObservableObject, @unchecked Sendable {
    private let lock = NSLock()
    private var pendingSpectrum: TVSpectrum?
    private var pendingTime: Double = 0
    private var hasPending = false
    let history: TVSpectrumHistory

    init(rowsPerSecond: Double = RadioWaterfallSpeedState.defaultRowsPerSecond) {
        self.history = TVSpectrumHistory(
            width: 1024,
            height: RadioWaterfallSpeedState.waterfallHeight,
            rowsPerSecond: rowsPerSecond,
            preserveOnRetune: true,
            fillScrollGaps: true,
            floorDB: RadioRFCalibration.spectrumFloorDBm,
            ceilingDB: RadioRFCalibration.spectrumCeilingDBm
        )
    }

    func setWaterfallRowsPerSecond(_ rate: Double) {
        history.rowsPerSecond = rate
    }

    func apply(_ spectrum: TVSpectrum, time: Double) {
        lock.lock()
        pendingSpectrum = spectrum
        pendingTime = time
        hasPending = true
        lock.unlock()
    }

    @MainActor func publish() {
        lock.lock()
        guard hasPending, let spec = pendingSpectrum else {
            lock.unlock()
            return
        }
        let time = pendingTime
        hasPending = false
        lock.unlock()
        history.update(spec, time: time)
        objectWillChange.send()
    }

    @MainActor func clear() {
        lock.lock()
        pendingSpectrum = nil
        hasPending = false
        lock.unlock()
        history.reset()
        objectWillChange.send()
    }
}

final class RadioSceneStateBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _settings: RadioSceneSettings
    private var _monitor: RadioSceneMonitor
    private var _clips: [UUID:RadioSceneClip]
    private var _clockOffsetSamples: Int64 = 0
    private var _sourceStarts: [UUID: Int64] = [:]
    let streamBuffer: RadioSceneStreamBuffer
    private var _tvAudioRXID: UUID?
    private var _recorder: RadioSceneWAVRecorder?
    private var _txDisplays: [UUID:RadioSceneTXDisplay] = [:]
    private var _rxDisplays: [UUID:RadioSceneRXDisplay] = [:]
    private var _waterfallRowsPerSecond: Double
    let freePanoramaDisplay: RadioSceneFreePanoramaDisplay
    let firstSample: Int64
    init(settings: RadioSceneSettings, monitor: RadioSceneMonitor, clips: [UUID:RadioSceneClip],
         streamBuffer: RadioSceneStreamBuffer = RadioSceneStreamBuffer(),
         clockOffsetSamples: Int64 = 0,
         sourceStarts: [UUID: Int64] = [:],
         tvAudioRXID: UUID? = nil,
         recorder: RadioSceneWAVRecorder? = nil, firstSample: Int64,
         waterfallRowsPerSecond: Double = RadioWaterfallSpeedState.defaultRowsPerSecond) {
        _settings = settings; _monitor = monitor; _clips = clips
        self.streamBuffer = streamBuffer
        _clockOffsetSamples = clockOffsetSamples
        _sourceStarts = sourceStarts
        _tvAudioRXID = tvAudioRXID
        _recorder = recorder; self.firstSample = firstSample
        _waterfallRowsPerSecond = waterfallRowsPerSecond
        self.freePanoramaDisplay = RadioSceneFreePanoramaDisplay(rowsPerSecond: waterfallRowsPerSecond)
    }
    func setWaterfallRowsPerSecond(_ rate: Double) {
        lock.lock()
        _waterfallRowsPerSecond = rate
        let rxs = Array(_rxDisplays.values)
        lock.unlock()
        for rx in rxs { rx.setWaterfallRowsPerSecond(rate) }
        freePanoramaDisplay.setWaterfallRowsPerSecond(rate)
    }
    func snapshot() -> (RadioSceneSettings, RadioSceneMonitor, [UUID:RadioSceneClip], RadioSceneWAVRecorder?, UUID?, Int64, [UUID: Int64]) {
        lock.lock(); defer { lock.unlock() }
        return (_settings, _monitor, _clips, _recorder, _tvAudioRXID, _clockOffsetSamples, _sourceStarts)
    }
    func update(settings: RadioSceneSettings? = nil, monitor: RadioSceneMonitor? = nil, clips: [UUID:RadioSceneClip]? = nil, tvAudioRXID: UUID?? = nil, clockOffsetSamples: Int64? = nil, sourceStarts: [UUID: Int64]? = nil) {
        let began = ContinuousClock.now
        lock.lock()
        if let settings { _settings = settings }
        if let monitor { _monitor = monitor }
        if let clips { _clips = clips }
        if let tvAudioRXID { _tvAudioRXID = tvAudioRXID }
        if let clockOffsetSamples { _clockOffsetSamples = clockOffsetSamples }
        if let sourceStarts { _sourceStarts = sourceStarts }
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
        let next = RadioSceneRXDisplay(rowsPerSecond: _waterfallRowsPerSecond)
        _rxDisplays[id] = next
        return next
    }
    func removeRX(_ id: UUID) { lock.lock(); _rxDisplays[id] = nil; lock.unlock() }
    func clearDisplays() {
        lock.lock(); _txDisplays = [:]; _rxDisplays = [:]; lock.unlock()
        Task { @MainActor [freePanoramaDisplay] in freePanoramaDisplay.clear() }
    }
    var rxDisplayValues: [RadioSceneRXDisplay] {
        lock.lock(); defer { lock.unlock() }
        return Array(_rxDisplays.values)
    }
    var txDisplayCount: Int { lock.lock(); defer { lock.unlock() }; return _txDisplays.count }
    @MainActor func publishDisplays() {
        lock.lock()
        let tx = Array(_txDisplays.values), rx = Array(_rxDisplays.values)
        lock.unlock()
        for display in tx { display.publish() }
        for display in rx { display.publish() }
        freePanoramaDisplay.publish()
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
    let webSDR: RadioWebSDRManager?
    let dawIO: RadioDAWIO?
    let mcHost: RadioMCHostManager?
    private var nextDAWTick: ContinuousClock.Instant?
    private var lastTXDataTime: ContinuousClock.Instant?
    private var activeBounceSessionId: Int32 = -1
    private var offlineSettings: RadioSceneSettings?
    init(state: RadioSceneStateBox, processor: RadioSceneProcessor, audio: RadioSceneAudioOutput, webSDR: RadioWebSDRManager? = nil, dawIO: RadioDAWIO? = nil, mcHost: RadioMCHostManager? = nil) {
        self.state = state
        self.webSDR = webSDR
        self.dawIO = dawIO
        self.mcHost = mcHost
        self.processor = processor; self.audio = audio; self.firstSample = state.firstSample
    }
    func start() {
        lock.lock(); guard !_running else { lock.unlock(); return }; _running = true; lock.unlock()
        nextDAWTick = nil
        lastTXDataTime = nil
        activeBounceSessionId = -1
        offlineSettings = nil
        queue.async { [self] in self.loop() }
    }
    func stop() { lock.lock(); _running = false; lock.unlock() }
    private func loop() {
        guard running else { return }

        let dawActive = dawIO?.isActive == true
        var blockCount = 1024
        var offlineSeq: Int64? = nil

        if dawActive, let dawIO {
            if dawIO.isOfflineBounceActive() {
                // Offline Bounce: strict lock-step driven by DAW RX block requests (0 drift, 0 jitter).
                let sid = dawIO.currentBounceSessionId()
                if sid != activeBounceSessionId {
                    activeBounceSessionId = sid
                    offlineSettings = nil
                }
                guard let req = dawIO.pendingOfflineRequest() else {
                    queue.asyncAfter(deadline: .now() + .microseconds(150)) { [weak self] in self?.loop() }
                    return
                }
                offlineSeq = req.seq
                blockCount = req.samples
                nextDAWTick = nil
            } else {
                offlineSettings = nil
                // Real-Time DAW Mode: 256-sample low-latency block (5.33 ms @ 48 kHz),
                // decoupled from local AVAudioEngine backpressure.
                blockCount = Int(RADIO_DAW_BLOCK_SIZE)
                let now = ContinuousClock.now
                let blockDuration = Duration.microseconds(Int64(blockCount) * 1_000_000 / 48_000)
                if let maxTX = dawIO.maxConnectedTXAvailable() {
                    if maxTX >= blockCount {
                        // TX data is ready: process immediately locked 1:1 to DAW sample flow.
                        lastTXDataTime = now
                        nextDAWTick = now + blockDuration
                    } else if let lastTX = lastTXDataTime, now - lastTX < .milliseconds(80) {
                        // DAW is actively streaming TX blocks; wait for the next DAW block instead
                        // of firing early on wall-clock and injecting silence gaps between blocks!
                        queue.asyncAfter(deadline: .now() + .microseconds(500)) { [weak self] in self?.loop() }
                        return
                    } else {
                        // DAW transport has been paused/idle >80 ms: gently pace RX ambient floor.
                        if let target = nextDAWTick, now < target {
                            queue.asyncAfter(deadline: .now() + .microseconds(500)) { [weak self] in self?.loop() }
                            return
                        }
                        let base = nextDAWTick ?? now
                        nextDAWTick = (now - base > .milliseconds(40)) ? (now + blockDuration) : (base + blockDuration)
                    }
                } else {
                    lastTXDataTime = nil
                    if let target = nextDAWTick, now < target {
                        let wait = now.duration(to: target)
                        let ns = max(250_000, Int(wait.components.seconds * 1_000_000_000 + wait.components.attoseconds / 1_000_000_000))
                        queue.asyncAfter(deadline: .now() + .nanoseconds(min(ns, 1_000_000))) { [weak self] in self?.loop() }
                        return
                    }
                    let base = nextDAWTick ?? now
                    nextDAWTick = (now - base > .milliseconds(40)) ? (now + blockDuration) : (base + blockDuration)
                }
            }
        } else {
            nextDAWTick = nil
            guard audio.hasRoomForBlock else {
                queue.asyncAfter(deadline: .now() + .milliseconds(2)) { [weak self] in self?.loop() }
                return
            }
        }

        let started = ContinuousClock.now
        let (snapSettings, monitor, clips, recorder, tvAudioRXID, clockOffsetSamples, sourceStarts) = state.snapshot()
        let runCount = blockCount
        let runOfflineSeq = offlineSeq
        let isOffline = runOfflineSeq != nil
        var activeSettings = snapSettings
        if isOffline, let dawIO {
            var s = offlineSettings ?? snapSettings
            _ = dawIO.pullAutomation(into: &s)
            offlineSettings = s
            activeSettings = s
        }
        let settings = activeSettings
        let fallbackCenterHz = settings.receivers.first?.tuningHz ?? settings.panoramaProbe.centerHz
        let envIQ = dawActive ? nil : webSDR?.pullEnvironmentIQ(rfCount: runCount * 16, fallbackCenterHz: fallbackCenterHz)
        processor.process(
            settings: settings,
            clips: clips,
            count: runCount,
            streamBuffer: state.streamBuffer,
            dawIO: dawIO,
            offlineBounce: isOffline,
            clockOffsetSamples: clockOffsetSamples,
            sourceStarts: sourceStarts,
            externalEnvironmentIQ: envIQ
        ) { [weak self] outcome in
            guard let self else { return }
            let result: (frame: RadioSceneFrame, seconds: Double)
            do { result = try outcome.get() } catch {
                if let seq = runOfflineSeq { self.dawIO?.completeOfflineRequest(seq: seq) }
                self.lock.lock(); self._lastError = "\(error)"; self.lock.unlock()
                self.stop()
                return
            }
            do {
                let frame = result.frame
                let normalReceivers = tvAudioRXID == nil ? settings.receivers : settings.receivers.filter { $0.id != tvAudioRXID }
                if let dawIO = self.dawIO, dawIO.isActive {
                    for (rxIdx, rx) in normalReceivers.enumerated() {
                        if let rec = frame.receptions[rx.id] {
                            dawIO.pushRXAudio(
                                slot: rxIdx,
                                left: rec.samples,
                                right: rec.rightSamples,
                                levelDB: rec.levelDB,
                                overloaded: rec.overloaded,
                                enabled: rx.enabled
                            )
                        }
                    }
                    if let seq = runOfflineSeq {
                        dawIO.completeOfflineRequest(seq: seq)
                    }
                }
                if let mcHost = self.mcHost, mcHost.isEngineStreaming {
                    for tx in settings.transmitters where tx.enabled {
                        if let spec = frame.transmitSpectra[tx.id] {
                            mcHost.pushTXFrame(txID: tx.id, spectrum: spec, powerDBm: tx.powerDBm)
                        }
                    }
                    for rx in normalReceivers {
                        if let rec = frame.receptions[rx.id] {
                            mcHost.pushRXFrame(
                                rxID: rx.id,
                                samples: rec.samples,
                                levelDB: rec.levelDB,
                                overloaded: rec.overloaded,
                                spectrum: rec.spectrum
                            )
                        }
                    }
                }
                if !isOffline {
                    var (left, right) = monitor.samples(from: frame, receivers: normalReceivers, count: runCount)
                    if let tvID = tvAudioRXID, let tvRec = frame.receptions[tvID], tvRec.samples.count == runCount {
                        for i in 0..<runCount {
                            let s = tvRec.samples[i]
                            left[i] = max(-1, min(1, left[i] + s))
                            right[i] = max(-1, min(1, right[i] + s))
                        }
                    }
                    if !dawActive || self.audio.hasRoomForBlock {
                        try? self.audio.append(left: left, right: right, at: frame.firstAudioSample - self.firstSample)
                    }
                    recorder?.append(left: left, right: right)
                    let time = Double(frame.firstAudioSample)/48_000
                    for (station,spectrum) in frame.transmitSpectra where settings.transmitters.contains(where: { $0.id == station }) {
                        self.state.txDisplay(station).apply(spectrum)
                    }
                    for (receiver,reception) in frame.receptions where normalReceivers.contains(where: { $0.id == receiver }) {
                        self.state.rxDisplay(receiver).apply(reception,time: time)
                    }
                    if let freeSpec = frame.freePanorama {
                        self.state.freePanoramaDisplay.apply(freeSpec, time: time)
                    }
                }
                let d = started.duration(to: .now).components
                let elapsed = Double(d.seconds)+Double(d.attoseconds)/1e18
                self.lock.lock()
                self._processingMS = result.seconds*1000
                self._scheduleMS = elapsed*1000
                self._fifoMinimum = min(self._fifoMinimum,self.audio.pending)
                self._blocks += 1
                self.lock.unlock()
                if isOffline {
                    self.queue.async { [weak self] in self?.loop() }
                } else if dawActive {
                    if let maxTX = self.dawIO?.maxConnectedTXAvailable(), maxTX >= runCount {
                        self.queue.async { [weak self] in self?.loop() }
                    } else {
                        self.queue.asyncAfter(deadline: .now() + .microseconds(500)) { [weak self] in self?.loop() }
                    }
                } else {
                    let sleep = self.audio.pending < 3072 ? 3_000_000 : 1_500_000
                    self.queue.asyncAfter(deadline: .now() + .nanoseconds(sleep)) { [weak self] in self?.loop() }
                }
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
    private var pendingTask: Task<Void, Never>?

    /// Coalesced hover update so rapid horizontal scrolling across 16 mixer strips
    /// does not broadcast 25+ border/map/waterfall redraws per second.
    func setHover(_ id: UUID?) {
        pendingTask?.cancel()
        pendingTask = nil
        if id == stationID { return }
        if id == nil {
            stationID = nil
            return
        }
        pendingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.stationID != id { self.stationID = id }
        }
    }
}

@MainActor
final class RadioSceneClock: ObservableObject {
    @Published var playing = false
    @Published var seconds = 0.0
    @Published var processingMS = 0.0
    @Published var scheduleMS = 0.0
    @Published var tvDSPMS = 0.0
    @Published var tvBudgetMS = 0.0
    @Published var fifoMinimum = Int.max
    @Published var underruns: Int64 = 0
    @Published var recording = false
    @Published var recordingSeconds = 0.0
    @Published var recordingName = ""
    @Published var status = L("Default co-channel scene ready; each TX accepts independent audio.")
}

enum RadioSceneMonitor: Codable, Equatable, Sendable {
    case single(UUID?)
    case all

    func selectedReceiver(in receivers: [RadioSceneRX]) -> UUID? {
        guard case .single(let id) = self else { return nil }
        return receivers.first { $0.id == id }?.id ?? receivers.first?.id
    }

    func samples(from frame: RadioSceneFrame, receivers: [RadioSceneRX], count: Int) -> (left: [Float], right: [Float]) {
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

enum RadioEnvironmentMode: String, CaseIterable, Equatable, Sendable {
    case local
    case webSDR
    case daw
    case mcHost

    /// True when the local 16-TX / 4-RX RF simulation engine is active (Local RF, DAW Mode, and MC Host).
    var usesLocalRF: Bool { self == .local || self == .daw || self == .mcHost }
}

@MainActor
final class RadioSessionBadgeState: ObservableObject {
    @Published var dirty = false
}

/// Isolated, UserDefaults-backed vertical waterfall speed (time-axis zoom) state
/// shared across all RX waterfalls, Local/Free Panorama, and WebSDR `/W/F` wideband.
@MainActor
final class RadioWaterfallSpeedState: ObservableObject {
    nonisolated static let waterfallHeight: Int = 120
    nonisolated static let defaultRowsPerSecond: Double = 12.0 // 120 rows / 12 rps = 10.0 s default
    nonisolated static let minMultiplier: Double = 0.25
    /// Up to 25× (300 rows/s = 0.40 s window), providing >5× redundancy over the 46.875 Hz engine block rate.
    nonisolated static let maxMultiplier: Double = 25.0
    nonisolated static let presets: [Double] = [0.25, 0.5, 1.0, 2.0, 5.0, 10.0, 25.0]
    private static let defaultsKey = "radioWaterfallSpeedMultiplier"

    @Published var speedMultiplier: Double {
        didSet {
            let clamped = Self.clamp(speedMultiplier)
            if abs(clamped - speedMultiplier) > 1e-6 {
                speedMultiplier = clamped
                return
            }
            UserDefaults.standard.set(clamped, forKey: Self.defaultsKey)
        }
    }

    init() {
        let saved = UserDefaults.standard.double(forKey: Self.defaultsKey)
        self.speedMultiplier = saved > 0 ? Self.clamp(saved) : 1.0
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1.0 }
        return min(maxMultiplier, max(minMultiplier, value))
    }

    var rowsPerSecond: Double { Self.defaultRowsPerSecond * speedMultiplier }
    var visibleSeconds: Double { Double(Self.waterfallHeight) / max(1.0, rowsPerSecond) }

    var kiwiWaterfallSpeed: Int {
        if speedMultiplier < 0.4 { return 2 }
        if speedMultiplier < 0.85 { return 3 }
        return 4 // KiwiSDR fast waterfall (~23 fps)
    }

    var badgeText: String {
        if abs(speedMultiplier - speedMultiplier.rounded()) < 0.05 {
            return String(format: "%.0f×", speedMultiplier)
        }
        return String(format: "%.2g×", speedMultiplier)
    }

    var timeSpanBadge: String {
        Self.formatTimeSpan(visibleSeconds)
    }

    static func formatTimeSpan(_ seconds: Double) -> String {
        if seconds >= 9.95 { return String(format: "−%.0f s", seconds) }
        if seconds >= 1.0 { return String(format: "−%.1f s", seconds) }
        return String(format: "−%.0f ms", seconds * 1_000.0)
    }
}

@MainActor
final class RadioSceneModel: ObservableObject {
    private(set) var settings = RadioSceneSettings.defaultScene() { didSet { pushParameters() } }
    @Published private(set) var structureVersion = 0
    @Published private(set) var environmentMode: RadioEnvironmentMode = .local
    let mapSignal = RadioSceneStationSignal()
    /// Dedicated signal for waterfall carrier & IF passband overlays so markers
    /// update immediately even while the scene is paused, without rebuilding cards.
    let markerSignal = RadioSceneStationSignal()
    let hover = RadioHoverState()
    let sessionState = RadioSessionBadgeState()
    let undoState = RadioSceneUndoState()
    let waterfallSpeed = RadioWaterfallSpeedState()
    let webSDR = RadioWebSDRManager()
    let daw = RadioDAWManager()
    let multiplayer = RadioMultiplayerManager()
    let mcHost = RadioMCHostManager()
    let multiplayerStreamBuffer = RadioSceneStreamBuffer()
    private(set) var multiplayerClockOffsetSamples: Int64 = 0
    private(set) var multiplayerSourceStarts: [UUID: Int64] = [:]
    let tvRuntime = RadioSceneTVRuntime()
    private var applyingDAWAutomation = false
    private var savedMuteBeforeDAW: Bool?

    init() {
        multiplayer.attach(to: self)
        daw.attach(to: self)
        mcHost.attach(to: self)
    }

    func applyDAWAutomation(from io: RadioDAWIO) -> (changedTX: [Int], changedRX: [Int]) {
        applyingDAWAutomation = true
        let result = io.pullAutomation(into: &settings)
        applyingDAWAutomation = false
        if !result.changedTX.isEmpty || !result.changedRX.isEmpty {
            pushParameters()
            for idx in result.changedTX where idx < settings.transmitters.count {
                stationSignal(settings.transmitters[idx].id).notify()
            }
            for idx in result.changedRX where idx < settings.receivers.count {
                stationSignal(settings.receivers[idx].id).notify()
            }
            markerSignal.notify()
            mapSignal.notify()
        }
        return result
    }

    func setMultiplayerClock(offsetSamples: Int64, sourceStarts: [UUID: Int64]) {
        multiplayerClockOffsetSamples = offsetSamples
        multiplayerSourceStarts = sourceStarts
        state?.update(clockOffsetSamples: offsetSamples, sourceStarts: sourceStarts)
    }

    func applyMultiplayerScene(_ next: RadioSceneSettings) {
        settings = next
        pushParameters()
        bumpStructure()
        for tx in settings.transmitters { stationSignal(tx.id).notify() }
        for rx in settings.receivers { stationSignal(rx.id).notify() }
    }

    func setMultiplayerRemoteClip(_ id: UUID, samples: [Float], rightSamples: [Float]?, startSample: Int64, name: String) {
        guard !samples.isEmpty else { return }
        clips[id] = RadioSceneClip(samples: samples, rightSamples: rightSamples, startSample: startSample)
        sourceNames[id] = name
        multiplayerSourceStarts[id] = startSample
        pushParameters()
        stationSignal(id).notify()
    }
    lazy var localWidebandHistory = TVSpectrumHistory(
        width: 1024,
        height: RadioWaterfallSpeedState.waterfallHeight,
        rowsPerSecond: waterfallSpeed.rowsPerSecond,
        preserveOnRetune: true,
        fillScrollGaps: true,
        floorDB: RadioRFCalibration.spectrumFloorDBm,
        ceilingDB: RadioRFCalibration.spectrumCeilingDBm
    )
    private var localWidebandActive = false
    private var localWidebandCenterHz: Double = RadioSceneSettings.defaultFrequencyHz
    private var localWidebandSpanHz: Double = RadioLocalWidebandViewport.iqSpanHz
    private var undoStack = RadioSceneUndoStack()
    private var undoBatchDepth = 0

    func setWaterfallSpeed(_ multiplier: Double) {
        let clamped = RadioWaterfallSpeedState.clamp(multiplier)
        waterfallSpeed.speedMultiplier = clamped
        let rps = waterfallSpeed.rowsPerSecond
        state?.setWaterfallRowsPerSecond(rps)
        cachedBox.setWaterfallRowsPerSecond(rps)
        localWidebandHistory.rowsPerSecond = rps
        webSDR.setWidebandWaterfallSpeed(rowsPerSecond: rps, kiwiSpeed: waterfallSpeed.kiwiWaterfallSpeed)
    }

    func setLocalWidebandWindow(active: Bool, centerHz: Double, spanHz: Double) {
        let clampedSpan = RadioLocalWidebandViewport.clampSpan(spanHz)
        let clampedCenter = RadioLocalWidebandViewport.clampCenter(centerHz, spanHz: clampedSpan)
        localWidebandActive = active
        localWidebandCenterHz = clampedCenter
        localWidebandSpanHz = clampedSpan
        guard active, environmentMode.usesLocalRF else { return }
        localWidebandHistory.reproject(centerHz: clampedCenter, sampleRate: clampedSpan)
        // Synthesize one immediate snapshot so even while paused or on initial entry the band is populated live.
        let t = clock.playing ? (playbackStart + audio.mediaSeconds) : clock.seconds
        tickLocalWidebandIfNeeded(time: t)
    }

    func tickLocalWidebandIfNeeded(time: Double) {
        guard localWidebandActive, environmentMode.usesLocalRF else { return }
        let observer: RadioLocalWidebandSynthesizer.Observer
        if environmentFreeMode || environmentReceiverID == nil {
            let p = settings.panoramaProbe
            observer = .init(xKm: p.positionKm, yKm: p.positionYKm, heightM: p.heightM, gainDB: Double(p.gainDB), noiseFigureDB: Double(p.noiseFigureDB), antenna: nil)
        } else if let id = environmentReceiverID, let rx = settings.receivers.first(where: { $0.id == id }) {
            observer = .init(xKm: rx.positionKm, yKm: rx.positionYKm, heightM: rx.heightM,
                             gainDB: Double(rx.gainDB), noiseFigureDB: Double(rx.noiseFigureDB), antenna: rx.antenna)
        } else {
            observer = .init(xKm: 0, yKm: 0, heightM: 25, gainDB: Double(RadioRFCalibration.defaultRXGainDB), antenna: nil)
        }
        let spec = RadioLocalWidebandSynthesizer.synthesize(
            settings: settings,
            soloedTX: soloedTX,
            observer: observer,
            centerHz: localWidebandCenterHz,
            spanHz: localWidebandSpanHz,
            time: time
        )
        localWidebandHistory.render(spec, time: time)
        localWidebandHistory.publishIfDirty()
    }

    @discardableResult
    func jumpToLocalWidebandPeak(direction: RadioSpectrumPeakFinder.Direction) -> Double? {
        guard let spectrum = localWidebandHistory.spectrum else { return nil }
        let currentHz: Double
        if environmentFreeMode || environmentReceiverID == nil {
            currentHz = settings.panoramaProbe.centerHz
        } else if let id = environmentReceiverID, let rx = settings.receivers.first(where: { $0.id == id }) {
            currentHz = rx.tuningHz
        } else {
            currentHz = localWidebandCenterHz
        }
        guard let peak = RadioSpectrumPeakFinder.stepPeak(
            in: spectrum,
            from: currentHz,
            direction: direction,
            thresholdAboveFloorDB: 8.0
        ) else {
            clock.status = L("No strong carrier peak detected in current panorama span.")
            return nil
        }
        let targetHz = RadioFrequencyFormat.clamped(peak.frequencyHz)
        if environmentFreeMode || environmentReceiverID == nil {
            editPanoramaProbe { $0.centerHz = targetHz }
        } else if let id = environmentReceiverID {
            editRX(id) { $0.tuningHz = targetHz }
        }
        clock.status = String(format: L("Locked onto strong peak at %@ (+%.0f dB)"), RadioFrequencyFormat.mhz(targetHz, digits: 3), peak.snrDB)
        return targetHz
    }

    private func markSessionDirty() {
        if !sessionState.dirty { sessionState.dirty = true }
    }

    private func currentSnapshot() -> RadioSceneSnapshot {
        RadioSceneSnapshot(
            settings: settings,
            soloedTX: soloedTX,
            monitor: monitor,
            environmentRX: environmentRX,
            environmentFreeMode: environmentFreeMode
        )
    }

    @discardableResult
    private func withUndoRecord<T>(
        _ actionName: String,
        coalesceKey: String? = nil,
        _ body: () -> T
    ) -> T {
        if undoBatchDepth > 0 {
            return body()
        }
        let before = currentSnapshot()
        undoBatchDepth += 1
        let result = body()
        undoBatchDepth -= 1
        let after = currentSnapshot()
        undoStack.record(before: before, after: after, actionName: actionName, coalesceKey: coalesceKey)
        undoState.sync(from: undoStack)
        return result
    }

    @discardableResult
    func undo() -> Bool {
        guard let entry = undoStack.undo(current: currentSnapshot()) else { return false }
        applySnapshot(entry.snapshot)
        undoState.sync(from: undoStack)
        clock.status = String(format: L("Undid %@"), entry.actionName)
        return true
    }

    @discardableResult
    func redo() -> Bool {
        guard let entry = undoStack.redo(current: currentSnapshot()) else { return false }
        applySnapshot(entry.snapshot)
        undoState.sync(from: undoStack)
        clock.status = String(format: L("Redid %@"), entry.actionName)
        return true
    }

    func clearUndoHistory() {
        undoStack.clear()
        undoState.sync(from: undoStack)
    }

    private func applySnapshot(_ snapshot: RadioSceneSnapshot) {
        let oldRXIDs = settings.receivers.map(\.id)
        let oldJamIDs = settings.interferers.map(\.id)
        let oldTVTXIDs = settings.tvTransmitters.map(\.id)
        let oldTVRXIDs = settings.tvReceivers.map(\.id)
        let oldPrimaryFreq = settings.receivers.first?.tuningHz
        let oldTX = settings.transmitters
        let oldRX = settings.receivers
        let oldJam = settings.interferers
        let oldTVTX = settings.tvTransmitters
        let oldTVRX = settings.tvReceivers

        undoBatchDepth += 1
        settings = snapshot.settings
        soloedTX = snapshot.soloedTX
        monitor = snapshot.monitor
        environmentRX = snapshot.environmentRX
        environmentFreeMode = snapshot.environmentFreeMode
        undoBatchDepth -= 1

        let newRXIDs = settings.receivers.map(\.id)
        let removedRX = Set(oldRXIDs).subtracting(newRXIDs)
        for rxID in removedRX {
            state?.removeRX(rxID)
            cachedBox.removeRX(rxID)
        }
        if settings.receivers.isEmpty && !settings.panoramaProbe.enabled {
            pause()
        }

        if environmentMode == .webSDR,
           let newPrimaryFreq = settings.receivers.first?.tuningHz,
           oldPrimaryFreq != newPrimaryFreq {
            webSDR.retune(frequencyHz: newPrimaryFreq)
        }

        markSessionDirty()
        pushParameters()

        let structureChanged = oldRXIDs != newRXIDs
            || oldJamIDs != settings.interferers.map(\.id)
            || oldTVTXIDs != settings.tvTransmitters.map(\.id)
            || oldTVRXIDs != settings.tvReceivers.map(\.id)
        if structureChanged {
            bumpStructure()
            tvRuntime.syncStructure(model: self)
        } else {
            for (idx, tx) in settings.transmitters.enumerated() {
                if idx >= oldTX.count || oldTX[idx] != tx {
                    stationSignal(tx.id).notify()
                }
            }
            for (idx, rx) in settings.receivers.enumerated() {
                if idx >= oldRX.count || oldRX[idx] != rx {
                    stationSignal(rx.id).notify()
                }
            }
            for (idx, jam) in settings.interferers.enumerated() {
                if idx >= oldJam.count || oldJam[idx] != jam {
                    stationSignal(jam.id).notify()
                }
            }
            for (idx, tv) in settings.tvTransmitters.enumerated() {
                if idx >= oldTVTX.count || oldTVTX[idx] != tv {
                    stationSignal(tv.id).notify()
                }
            }
            for (idx, tvRX) in settings.tvReceivers.enumerated() {
                if idx >= oldTVRX.count || oldTVRX[idx] != tvRX {
                    stationSignal(tvRX.id).notify()
                }
            }
            mapSignal.notify()
            markerSignal.notify()
            tvRuntime.schedulePausedRefresh(model: self)
        }
        // Notify all TX cards when solo state changed
        for tx in settings.transmitters {
            if soloedTX.contains(tx.id) || !soloedTX.isEmpty {
                stationSignal(tx.id).notify()
            }
        }
    }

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
        let activeTVSoundRX = tvAudioReceiverID.flatMap { id in settings.tvReceivers.first(where: { $0.id == id }) }
        guard !soloedTX.isEmpty || activeTVSoundRX != nil else { return settings }
        var copy = settings
        if !soloedTX.isEmpty {
            for i in copy.transmitters.indices {
                copy.transmitters[i].enabled = soloedTX.contains(copy.transmitters[i].id)
            }
        }
        if let tvRX = activeTVSoundRX, !copy.receivers.contains(where: { $0.id == tvRX.id }) {
            // Reuse the exact RadioScene FM receiver engine for TVR sound at tvRX.soundCarrierHz:
            // bit-identical RF demodulation, sample-exact 48 kHz lock with normal FM RX, zero audio stutter!
            var soundRX = RadioSceneRX(id: tvRX.id)
            soundRX.enabled = true
            soundRX.mode = .fm
            soundRX.tuningHz = min(RadioSceneSettings.maxFrequencyHz, max(RadioSceneSettings.minFrequencyHz, tvRX.tuningHz + tvRX.system.soundCarrierHz))
            soundRX.gainDB = min(RadioRFCalibration.rxGainRangeDB.upperBound,
                                 max(RadioRFCalibration.rxGainRangeDB.lowerBound, tvRX.gainDB + RadioRFCalibration.defaultRXGainDB))
            soundRX.noiseFigureDB = tvRX.noiseFigureDB
            soundRX.positionKm = tvRX.positionKm
            soundRX.positionYKm = tvRX.positionYKm
            soundRX.heightM = tvRX.heightM
            soundRX.antenna = tvRX.antenna
            soundRX.parameters.fm.oversampling = 8
            soundRX.parameters.fm.deviationHz = tvRX.system.soundDeviationHz
            soundRX.parameters.fm.audioBandwidthHz = 15_000
            soundRX.parameters.fm.emphasisSeconds = tvRX.system.video == .ntsc ? 75e-6 : 50e-6
            copy.receivers.append(soundRX)
        }
        return copy
    }

    func toggleSolo(_ id: UUID) {
        withUndoRecord(L("Solo TX")) {
            if soloedTX.contains(id) { soloedTX.remove(id) }
            else { soloedTX.insert(id) }
            markSessionDirty()
            pushParameters()
            for tx in settings.transmitters { stationSignal(tx.id).notify() }
            mapSignal.notify()
            markerSignal.notify()
        }
    }

    func clearSolo() {
        guard !soloedTX.isEmpty else { return }
        withUndoRecord(L("Clear Solo")) {
            soloedTX.removeAll()
            markSessionDirty()
            pushParameters()
            for tx in settings.transmitters { stationSignal(tx.id).notify() }
            mapSignal.notify()
            markerSignal.notify()
        }
    }

    func editTX(_ id: UUID,_ body: (inout RadioSceneTX) -> Void) {
        guard let n = settings.transmitters.firstIndex(where: { $0.id == id }) else { return }
        if multiplayer.connected && !multiplayer.isOwnedTX(id) { return }
        withUndoRecord(String(format: "TX %02d", n + 1), coalesceKey: "tx:\(id.uuidString)") {
            let before = settings.transmitters[n]
            body(&settings.transmitters[n])
            let after = settings.transmitters[n]
            if before != after {
                markSessionDirty()
                multiplayer.onLocalTXEdited(after)
            }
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
            if !settings.tvReceivers.isEmpty { tvRuntime.schedulePausedRefresh(model: self) }
        }
    }

    func resetTX(_ id: UUID) {
        guard let n = settings.transmitters.firstIndex(where: { $0.id == id }) else { return }
        withUndoRecord(String(format: L("Reset TX %02d"), n + 1)) {
            let defaultScene = RadioSceneSettings.defaultScene()
            var fresh = n < defaultScene.transmitters.count ? defaultScene.transmitters[n] : RadioSceneTX()
            fresh.id = id
            settings.transmitters[n] = fresh
            soloedTX.remove(id)
            clearSource(id)
            markSessionDirty()
            stationSignal(id).notify()
            mapSignal.notify()
            markerSignal.notify()
        }
    }

    func syncReceiver(_ receiverID: UUID, to txID: UUID, matchMode: Bool) {
        guard let tx = settings.transmitters.first(where: { $0.id == txID }) else { return }
        withUndoRecord(L("Sync RX")) {
            if matchMode && tx.parameters.usesNativeAmateur(tx.mode) {
                editRX(receiverID) { rx in
                    rx.mode = tx.mode
                    rx.tuningHz = tx.carrierHz
                    if tx.mode == .ft8 { rx.parameters.ft8.speedMode = tx.parameters.ft8.speedMode }
                }
                return
            }
            editRX(receiverID) { rx in
                rx.tuningHz = tx.carrierHz
                guard matchMode else { return }
                rx.mode = tx.mode
                switch tx.mode {
                case .rtty:
                    rx.parameters.rtty.baudRate = tx.parameters.rtty.baudRate
                    rx.parameters.rtty.shiftHz = tx.parameters.rtty.shiftHz
                    rx.parameters.rtty.stopBits = tx.parameters.rtty.stopBits
                case .lora:
                    rx.parameters.lora.spreadingFactor = tx.parameters.lora.spreadingFactor
                    rx.parameters.lora.bandwidth = tx.parameters.lora.bandwidth
                case .pocsag:
                    rx.parameters.pocsag.baudRate = tx.parameters.pocsag.baudRate
                case .c4fm:
                    rx.parameters.c4fm.symbolRate = tx.parameters.c4fm.symbolRate
                case .sstv:
                    rx.parameters.sstv.sstvMode = tx.parameters.sstv.sstvMode
                case .ft8:
                    rx.parameters.ft8.speedMode = tx.parameters.ft8.speedMode
                default:
                    break
                }
            }
        }
    }

    func matchAmateurTransmitter(_ txID: UUID, to receiverID: UUID) {
        guard let tx = settings.transmitters.first(where: { $0.id == txID }),
              tx.parameters.usesNativeAmateur(tx.mode), isEffectivelyOnAir(tx) else { return }
        withUndoRecord(L("Sync RX")) {
            editRX(receiverID) { rx in
                rx.mode = tx.mode
                rx.tuningHz = tx.carrierHz
                if tx.mode == .ft8 { rx.parameters.ft8.speedMode = tx.parameters.ft8.speedMode }
            }
        }
    }

    func editRX(_ id: UUID,_ body: (inout RadioSceneRX) -> Void) {
        guard let n = settings.receivers.firstIndex(where: { $0.id == id }) else { return }
        withUndoRecord("RX \(n + 1)", coalesceKey: "rx:\(id.uuidString)") {
            let before = settings.receivers[n]
            body(&settings.receivers[n])
            let after = settings.receivers[n]
            if before != after { markSessionDirty() }
            if before.tuningHz != after.tuningHz {
                // Instantly shift/rescale existing RX & panorama waterfalls (0 ms visual lag).
                rxDisplay(id).reproject(centerHz: after.tuningHz)
                if environmentMode == .webSDR, n == 0 {
                    webSDR.retune(frequencyHz: after.tuningHz)
                }
                multiplayer.onLocalRXTuningChanged(settings.receivers)
            }
            stationSignal(id).notify()
            mapSignal.notify()
            if before.tuningHz != after.tuningHz || before.enabled != after.enabled ||
               before.mode != after.mode ||
               before.parameters.bandwidth(before.mode) != after.parameters.bandwidth(after.mode) {
                markerSignal.notify()
            }
        }
    }

    func setEnvironmentMode(_ mode: RadioEnvironmentMode) {
        guard environmentMode != mode else { return }
        let previous = environmentMode
        environmentMode = mode
        webSDR.setEnvironmentActive(mode == .webSDR)
        daw.setActive(mode == .daw)
        if mode == .mcHost {
            mcHost.startHost()
        } else if previous == .mcHost {
            mcHost.stopHost()
        }

        if mode == .daw {
            if daw.muteLocalMonitorInDAW {
                savedMuteBeforeDAW = muted
                muted = true
            }
            if !clock.playing {
                play()
            }
            clock.status = L("DAW Mode active · Connect AnaLine Radio TX/RX VST3/AU plugins.")
        } else {
            if previous == .daw, let saved = savedMuteBeforeDAW {
                muted = saved
                savedMuteBeforeDAW = nil
            }
            if mode == .webSDR {
                state?.clearDisplays()
                cachedBox.clearDisplays()
                RadioWebSDRDirectoryStore.shared.refreshIfStale()
                clock.status = L("Switched electromagnetic environment to Online WebSDR.")
            } else if mode == .mcHost {
                if previous == .webSDR {
                    state?.clearDisplays()
                    cachedBox.clearDisplays()
                }
                clock.status = L("MC Host active · Waiting for Minecraft worlds on 127.0.0.1:19841.")
            } else {
                if previous == .webSDR {
                    state?.clearDisplays()
                    cachedBox.clearDisplays()
                }
                clock.status = L("Switched electromagnetic environment to Local RF simulation.")
            }
        }
        markerSignal.notify()
    }

    func toggleEnvironmentMode() {
        switch environmentMode {
        case .local: setEnvironmentMode(.webSDR)
        case .webSDR: setEnvironmentMode(.daw)
        case .daw: setEnvironmentMode(.mcHost)
        case .mcHost: setEnvironmentMode(.local)
        }
    }

    func connectWebSDREnvironment(to server: RadioWebSDRServer) {
        if environmentMode != .webSDR {
            environmentMode = .webSDR
        }
        if settings.receivers.isEmpty {
            addRX()
        }
        // Auto-tune RX1 into HF (10.000 MHz) when connecting to an HF-only WebSDR
        // if RX1 is still sitting at the default VHF/UHF local frequency.
        if let first = settings.receivers.first {
            let isHFOnly = server.platform == .kiwiSDR || server.platform == .web888 || server.platform == .phantomSDRPlus
            if isHFOnly && first.tuningHz > 30_000_000 {
                editRX(first.id) { rx in
                    rx.tuningHz = 10_000_000
                    if rx.mode == .wfm { rx.mode = .am }
                }
            }
        }
        let targetHz = settings.receivers.first?.tuningHz ?? 10_000_000
        webSDR.connect(to: server, tuningHz: targetHz,
                       waterfallRowsPerSecond: waterfallSpeed.rowsPerSecond,
                       kiwiWaterfallSpeed: waterfallSpeed.kiwiWaterfallSpeed)
        state?.clearDisplays()
        cachedBox.clearDisplays()
        clock.status = String(format: L("Connecting environment to %@ (%@)…"), server.name, server.platform.rawValue)
        if !clock.playing { play() }
    }

    func disconnectWebSDREnvironment() {
        webSDR.disconnect()
        state?.clearDisplays()
        cachedBox.clearDisplays()
        clock.status = L("Disconnected from WebSDR server.")
    }

    func applyWebSDRBandPreset(_ preset: RadioWebSDRBandPreset) {
        webSDR.setWidebandView(centerHz: preset.centerHz, zoom: preset.kiwiZoom, force: true)
        withUndoRecord(preset.label) {
            if let first = settings.receivers.first {
                editRX(first.id) { rx in
                    rx.tuningHz = RadioFrequencyFormat.clamped(preset.tuningHz)
                    if let mode = preset.suggestedMode {
                        rx.mode = mode
                    }
                }
            }
        }
        clock.status = String(format: L("Jumped to %@ (%@)"), preset.detail, RadioFrequencyFormat.mhz(preset.tuningHz, digits: 3))
    }

    @discardableResult
    func jumpToWebSDRPeak(direction: RadioSpectrumPeakFinder.Direction) -> Double? {
        guard let spectrum = webSDR.widebandHistory.spectrum ?? settings.receivers.first.flatMap({ rxDisplay($0.id).environmentHistory.spectrum }),
              let first = settings.receivers.first else { return nil }
        guard let peak = RadioSpectrumPeakFinder.stepPeak(
            in: spectrum,
            from: first.tuningHz,
            direction: direction
        ) else {
            clock.status = L("No strong carrier peak detected in current panorama span.")
            return nil
        }
        let targetHz = RadioFrequencyFormat.clamped(peak.frequencyHz)
        withUndoRecord(L("Peak Jump")) {
            editRX(first.id) { $0.tuningHz = targetHz }
        }
        clock.status = String(format: L("Locked onto strong peak at %@ (+%.0f dB)"), RadioFrequencyFormat.mhz(targetHz, digits: 3), peak.snrDB)
        return targetHz
    }

    private func bumpStructure() {
        structureVersion += 1
        mapSignal.notify()
        markerSignal.notify()
    }

    func edit(_ body: (inout RadioSceneSettings) -> Void) {
        withUndoRecord(L("RF Environment"), coalesceKey: "env") {
            body(&settings); markSessionDirty(); bumpStructure()
            multiplayer.onLocalEnvironmentEdited(settings)
            tvRuntime.schedulePausedRefresh(model: self)
        }
    }

    func configure(_ body: (inout RadioSceneSettings) -> Void) {
        body(&settings); bumpStructure()
        tvRuntime.syncStructure(model: self)
    }

    @Published var monitor: RadioSceneMonitor = .single(nil) { didSet { pushParameters() } }
    @Published var muted = false { didSet { audio.muted = muted; tvRuntime.updateAudioMute(muted) } }
    @Published var volume: Float = 0.4 { didSet { audio.volume = volume } }
    @Published var sourceNames: [UUID:String] = [:]
    @Published var loading: UUID?
    @Published var environmentRX: UUID?
    @Published var environmentFreeMode = false
    @Published var sessionURL: URL?
    private var sourceFiles: [UUID: (url: URL, kind: RadioSessionDocument.SourceKind)] = [:]
    let clock = RadioSceneClock()
    private let audio = RadioSceneAudioOutput()
    private var activeRecorder: RadioSceneWAVRecorder?
    private(set) var clips: [UUID:RadioSceneClip] = [:] { didSet { sourcesRevision += 1 } }
    private var tvVideoStartSeconds: [UUID: Double] = [:]
    private var tvVideoDurations: [UUID: Double] = [:]
    private(set) var tvAudioReceiverID: UUID? = nil

    func setTVAudioReceiver(_ rxID: UUID?) {
        guard tvAudioReceiverID != rxID else { return }
        tvAudioReceiverID = rxID
        pushParameters()
    }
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
        state?.update(
            settings: effectiveSettings,
            monitor: monitor,
            clips: clips,
            tvAudioRXID: .some(tvAudioReceiverID),
            clockOffsetSamples: multiplayerClockOffsetSamples,
            sourceStarts: multiplayerSourceStarts
        )
        if !applyingDAWAutomation {
            daw.notifyHostSettingsChanged(settings)
        }
    }

    func txDisplay(_ id: UUID) -> RadioSceneTXDisplay { state?.txDisplay(id) ?? cachedBox.txDisplay(id) }
    func rxDisplay(_ id: UUID) -> RadioSceneRXDisplay { state?.rxDisplay(id) ?? cachedBox.rxDisplay(id) }
    var freePanoramaDisplay: RadioSceneFreePanoramaDisplay { state?.freePanoramaDisplay ?? cachedBox.freePanoramaDisplay }
    private lazy var cachedBox = RadioSceneStateBox(
        settings: effectiveSettings, monitor: monitor, clips: clips,
        streamBuffer: multiplayerStreamBuffer,
        clockOffsetSamples: multiplayerClockOffsetSamples,
        sourceStarts: multiplayerSourceStarts,
        firstSample: 0, waterfallRowsPerSecond: waterfallSpeed.rowsPerSecond
    )

    func setEnvironmentFreeMode(_ enabled: Bool) {
        withUndoRecord(L("Panorama Mode")) {
            if enabled && !environmentFreeMode {
                // Initialize probe frequency near the currently observed RX if it hasn't been used yet.
                if !settings.panoramaProbe.enabled,
                   let id = environmentReceiverID,
                   let rx = settings.receivers.first(where: { $0.id == id }) {
                    settings.panoramaProbe.centerHz = rx.tuningHz
                    settings.panoramaProbe.positionKm = rx.positionKm
                    settings.panoramaProbe.positionYKm = rx.positionYKm
                }
            }
            environmentFreeMode = enabled
            settings.panoramaProbe.enabled = enabled
            pushParameters()
            mapSignal.notify()
            markerSignal.notify()
        }
    }

    func editPanoramaProbe(_ body: (inout RadioScenePanoramaProbe) -> Void) {
        withUndoRecord(L("Free Panorama"), coalesceKey: "probe") {
            let before = settings.panoramaProbe
            body(&settings.panoramaProbe)
            let after = settings.panoramaProbe
            if before != after { markSessionDirty() }
            if before.centerHz != after.centerHz {
                freePanoramaDisplay.history.reproject(centerHz: after.centerHz)
            }
            mapSignal.notify()
            if before.centerHz != after.centerHz || before.enabled != after.enabled {
                markerSignal.notify()
            }
        }
    }

    @discardableResult
    func addInterferer(kind: RadioInterfererKind = .bandNoise, nearHz: Double? = nil) -> RadioSceneInterferer? {
        guard settings.interferers.count < RadioSceneSettings.interfererSlots else { return nil }
        return withUndoRecord(L("Add Interferer")) {
            let slot = settings.interferers.count
            var jam = RadioSceneInterferer()
            jam.applyKindDefaults(kind, preservePower: false)
            let baseFreq = resolvedNewInterfererFrequency(nearHz: nearHz)
            let offsets: [Double] = [0, 18_000, -18_000, 42_000, -42_000, 80_000, -80_000, 120_000]
            jam.carrierHz = RadioFrequencyFormat.clamped(baseFreq + offsets[slot % offsets.count])
            let angle = Double(slot) * (.pi / 4) + 0.4
            let radius = 0.7 + Double(slot % 3) * 0.45
            jam.positionKm = (cos(angle) * radius * 10).rounded() / 10
            jam.positionYKm = (sin(angle) * radius * 10).rounded() / 10
            jam.heightM = 25
            settings.interferers.append(jam)
            markSessionDirty()
            bumpStructure()
            return jam
        }
    }

    @discardableResult
    func addInterferer(preset: RadioInterfererPreset, nearHz: Double? = nil, useSuggestedFrequency: Bool = false) -> RadioSceneInterferer? {
        guard settings.interferers.count < RadioSceneSettings.interfererSlots else { return nil }
        return withUndoRecord(L("Add Interferer")) {
            let slot = settings.interferers.count
            var jam = RadioSceneInterferer()
            jam.applyPreset(preset, applySuggestedFrequency: useSuggestedFrequency)
            jam.customName = String(L(preset.title).prefix(40))
            if !useSuggestedFrequency || preset.suggestedFrequencyHz == nil {
                let baseFreq = resolvedNewInterfererFrequency(nearHz: nearHz)
                let offsets: [Double] = [0, 18_000, -18_000, 42_000, -42_000, 80_000, -80_000, 120_000]
                jam.carrierHz = RadioFrequencyFormat.clamped(baseFreq + offsets[slot % offsets.count])
            }
            let angle = Double(slot) * (.pi / 4) + 0.4
            let radius = 0.7 + Double(slot % 3) * 0.45
            jam.positionKm = (cos(angle) * radius * 10).rounded() / 10
            jam.positionYKm = (sin(angle) * radius * 10).rounded() / 10
            jam.heightM = 25
            settings.interferers.append(jam)
            markSessionDirty()
            bumpStructure()
            return jam
        }
    }

    @discardableResult
    func duplicateInterferer(_ id: UUID) -> RadioSceneInterferer? {
        guard settings.interferers.count < RadioSceneSettings.interfererSlots,
              let source = settings.interferers.first(where: { $0.id == id }) else { return nil }
        return withUndoRecord(L("Duplicate Interferer")) {
            var copy = source
            copy.id = UUID()
            copy.carrierHz = RadioFrequencyFormat.clamped(source.carrierHz + max(12_000, min(80_000, source.bandwidthHz * 0.5)))
            copy.positionKm = min(10, max(-10, ((source.positionKm + 0.4) * 10).rounded() / 10))
            settings.interferers.append(copy)
            markSessionDirty()
            bumpStructure()
            return copy
        }
    }

    private func resolvedNewInterfererFrequency(nearHz: Double?) -> Double {
        if let nearHz { return nearHz }
        if environmentFreeMode { return settings.panoramaProbe.centerHz }
        if let id = environmentReceiverID,
           let rx = settings.receivers.first(where: { $0.id == id }) {
            return rx.tuningHz
        }
        return settings.transmitters.first(where: \.enabled)?.carrierHz ?? RadioSceneSettings.defaultFrequencyHz
    }

    func editInterferer(_ id: UUID, _ body: (inout RadioSceneInterferer) -> Void) {
        guard let n = settings.interferers.firstIndex(where: { $0.id == id }) else { return }
        withUndoRecord("JAM \(n + 1)", coalesceKey: "jam:\(id.uuidString)") {
            let before = settings.interferers[n]
            body(&settings.interferers[n])
            let after = settings.interferers[n]
            if before != after { markSessionDirty() }
            stationSignal(id).notify()
            mapSignal.notify()
            if before.carrierHz != after.carrierHz || before.enabled != after.enabled ||
               before.kind != after.kind || before.effectiveBandwidthHz != after.effectiveBandwidthHz ||
               before.customName != after.customName {
                markerSignal.notify()
            }
            if !settings.tvReceivers.isEmpty { tvRuntime.schedulePausedRefresh(model: self) }
        }
    }

    func removeInterferer(_ id: UUID) {
        guard settings.interferers.contains(where: { $0.id == id }) else { return }
        withUndoRecord(L("Remove Interferer")) {
            settings.interferers.removeAll { $0.id == id }
            markSessionDirty()
            bumpStructure()
        }
    }

    func clearInterferers() {
        guard !settings.interferers.isEmpty else { return }
        withUndoRecord(L("Clear Interferers")) {
            settings.interferers.removeAll()
            markSessionDirty()
            bumpStructure()
            tvRuntime.schedulePausedRefresh(model: self)
        }
    }

    // MARK: - Dedicated Terrestrial Analog TV Broadcast TX / RX Slots

    @discardableResult
    func addTVTX(system: TerrestrialSystem = .palDK, carrierHz: Double? = nil) -> RadioSceneTVTX? {
        guard settings.tvTransmitters.count < RadioSceneSettings.tvTransmitterSlots else { return nil }
        return withUndoRecord(L("Add TV Transmitter")) {
            let slot = settings.tvTransmitters.count
            var tv = RadioSceneTVTX()
            tv.system = system
            if let carrierHz {
                tv.carrierHz = RadioFrequencyFormat.clamped(carrierHz)
            } else {
                let defaults: [Double] = system == .palDK ? [495_250_000, 168_250_000] : [83_250_000, 471_250_000]
                tv.carrierHz = defaults[slot % defaults.count]
            }
            tv.positionKm = slot == 0 ? 2.0 : -2.4
            tv.positionYKm = slot == 0 ? 0.5 : -0.8
            tv.heightM = 120
            settings.tvTransmitters.append(tv)
            markSessionDirty()
            bumpStructure()
            tvRuntime.syncStructure(model: self)
            return tv
        }
    }

    func editTVTX(_ id: UUID, _ body: (inout RadioSceneTVTX) -> Void) {
        guard let n = settings.tvTransmitters.firstIndex(where: { $0.id == id }) else { return }
        withUndoRecord("TV TX \(n + 1)", coalesceKey: "tvtx:\(id.uuidString)") {
            let before = settings.tvTransmitters[n]
            body(&settings.tvTransmitters[n])
            let after = settings.tvTransmitters[n]
            if before != after { markSessionDirty() }
            stationSignal(id).notify()
            mapSignal.notify()
            if before.carrierHz != after.carrierHz || before.enabled != after.enabled || before.system != after.system {
                markerSignal.notify()
            }
            tvRuntime.schedulePausedRefresh(model: self)
        }
    }

    func removeTVTX(_ id: UUID) {
        guard settings.tvTransmitters.contains(where: { $0.id == id }) else { return }
        withUndoRecord(L("Remove TV Transmitter")) {
            settings.tvTransmitters.removeAll { $0.id == id }
            clips.removeValue(forKey: id)
            tvVideoStartSeconds.removeValue(forKey: id)
            tvVideoDurations.removeValue(forKey: id)
            markSessionDirty()
            bumpStructure()
            tvRuntime.syncStructure(model: self)
        }
    }

    func setTVVideoTimeline(_ id: UUID, duration: Double, audioSamples: [Float]?) {
        let nowSec = clock.seconds
        tvVideoStartSeconds[id] = nowSec
        tvVideoDurations[id] = max(0, duration)
        if let audioSamples, !audioSamples.isEmpty {
            let startSample = Int64((nowSec * 48_000.0).rounded())
            clips[id] = RadioSceneClip(samples: audioSamples, startSample: startSample)
        } else {
            clips.removeValue(forKey: id)
        }
        pushParameters()
    }

    func tvClipStartSeconds(for id: UUID) -> Double {
        if let start = tvVideoStartSeconds[id] { return start }
        if let clip = clips[id] { return Double(clip.startSample) / 48_000.0 }
        return 0
    }

    func tvVideoDuration(for id: UUID) -> Double {
        tvVideoDurations[id] ?? 0
    }

    func tvVideoPositionSeconds(for id: UUID, at sceneSeconds: Double) -> Double {
        guard let dur = tvVideoDurations[id], dur > 0.05 else { return 0 }
        let elapsed = sceneSeconds - tvClipStartSeconds(for: id)
        let mod = elapsed.truncatingRemainder(dividingBy: dur)
        return mod >= 0 ? mod : (mod + dur)
    }

    func seekTVTX(_ id: UUID, toSeconds seconds: Double) {
        guard let dur = tvVideoDurations[id], dur > 0.05 else { return }
        let clamped = min(max(0, seconds), max(0, dur - 0.001))
        let nowSec = clock.seconds
        tvVideoStartSeconds[id] = nowSec - clamped
        if let existing = clips[id], !existing.samples.isEmpty {
            let currentSample = Int64((nowSec * 48_000.0).rounded())
            let targetOffset = Int64((clamped * 48_000.0).rounded())
            clips[id] = RadioSceneClip(samples: existing.samples, rightSamples: existing.rightSamples, startSample: currentSample - targetOffset)
        }
        pushParameters()
        tvRuntime.notifySeek(txID: id, model: self)
    }

    func clearTVVideoTimeline(_ id: UUID) {
        tvVideoStartSeconds.removeValue(forKey: id)
        tvVideoDurations.removeValue(forKey: id)
        if clips.removeValue(forKey: id) != nil {
            pushParameters()
        }
    }

    @discardableResult
    func addTVRX(system: TerrestrialSystem? = nil, tuningHz: Double? = nil) -> RadioSceneTVRX? {
        guard settings.tvReceivers.count < RadioSceneSettings.tvReceiverSlots else { return nil }
        return withUndoRecord(L("Add TV Receiver")) {
            let slot = settings.tvReceivers.count
            var rx = RadioSceneTVRX()
            let matchingTX = settings.tvTransmitters.indices.contains(slot)
                ? settings.tvTransmitters[slot]
                : settings.tvTransmitters.first
            rx.system = system ?? matchingTX?.system ?? .palDK
            rx.rfBandwidthMHz = rx.system.channelMHz
            if let tuningHz {
                rx.tuningHz = RadioFrequencyFormat.clamped(tuningHz)
            } else if let matchingTX {
                rx.tuningHz = matchingTX.carrierHz
            } else {
                rx.tuningHz = rx.system == .palDK ? 495_250_000 : 83_250_000
            }
            rx.positionKm = slot == 0 ? 0.0 : 0.6
            rx.positionYKm = slot == 0 ? 0.0 : -0.5
            rx.heightM = 15
            settings.tvReceivers.append(rx)
            markSessionDirty()
            bumpStructure()
            tvRuntime.syncStructure(model: self)
            return rx
        }
    }

    func editTVRX(_ id: UUID, _ body: (inout RadioSceneTVRX) -> Void) {
        guard let n = settings.tvReceivers.firstIndex(where: { $0.id == id }) else { return }
        withUndoRecord("TV RX \(n + 1)", coalesceKey: "tvrx:\(id.uuidString)") {
            let before = settings.tvReceivers[n]
            body(&settings.tvReceivers[n])
            let after = settings.tvReceivers[n]
            if before != after { markSessionDirty() }
            stationSignal(id).notify()
            mapSignal.notify()
            if before.tuningHz != after.tuningHz || before.enabled != after.enabled || before.system != after.system {
                markerSignal.notify()
            }
            tvRuntime.schedulePausedRefresh(model: self)
        }
    }

    func removeTVRX(_ id: UUID) {
        guard settings.tvReceivers.contains(where: { $0.id == id }) else { return }
        withUndoRecord(L("Remove TV Receiver")) {
            settings.tvReceivers.removeAll { $0.id == id }
            if tvAudioReceiverID == id { tvAudioReceiverID = nil }
            markSessionDirty()
            bumpStructure()
            tvRuntime.syncStructure(model: self)
        }
    }

    @discardableResult
    func addTVPair(system: TerrestrialSystem = .palDK) -> (tx: RadioSceneTVTX?, rx: RadioSceneTVRX?) {
        withUndoRecord(L("Add TV Broadcast Pair")) {
            let tx = addTVTX(system: system)
            let rx = addTVRX(system: system, tuningHz: tx?.carrierHz)
            return (tx, rx)
        }
    }

    var environmentReceiverID: UUID? {
        if let environmentRX, settings.receivers.contains(where: { $0.id == environmentRX }) { return environmentRX }
        return settings.receivers.first?.id
    }

    var monitorLabel: String {
        if monitor == .all { return L("Listen to All") }
        guard let id = monitor.selectedReceiver(in: settings.receivers),
              let index = settings.receivers.firstIndex(where: { $0.id == id }) else { return "RX –" }
        return "RX \(index + 1)"
    }

    func addRX() {
        guard settings.receivers.count < RadioSceneSettings.receiverSlots else { return }
        withUndoRecord(L("Add RX")) {
            var next = RadioSceneRX()
            next.tuningHz = settings.transmitters.first(where: \.enabled)?.carrierHz ?? RadioSceneSettings.defaultFrequencyHz
            settings.receivers.append(next); markSessionDirty(); bumpStructure()
        }
    }

    func removeRX(_ id: UUID) {
        guard settings.receivers.contains(where: { $0.id == id }) else { return }
        withUndoRecord(L("Remove RX")) {
            settings.receivers.removeAll { $0.id == id }
            state?.removeRX(id); cachedBox.removeRX(id)
            if environmentRX == id { environmentRX = nil }
            if settings.receivers.isEmpty { pause() }
            markSessionDirty()
            bumpStructure()
        }
    }

    func demo(_ kind: Int) {
        let resume = clock.playing; pause(); clock.seconds = 0
        setEnvironmentMode(.local)
        withUndoRecord(L("Load Demo")) {
            soloedTX.removeAll()
        var next = RadioSceneSettings.defaultScene()
        let baseHz = RadioSceneSettings.defaultFrequencyHz
        for slot in next.transmitters.indices {
            next.transmitters[slot].enabled = slot < 2
            next.transmitters[slot].mode = .am
            next.transmitters[slot].powerDBm = slot == 1 ? 37 : 40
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
            next.transmitters[1].powerDBm = 28
            for n in next.receivers.indices { next.receivers[n].mode = .fm; next.receivers[n].tuningHz = baseHz }
        } else if kind == 3 {
            next.propagation.dimension = .twoD
            next.propagation.ridgeEnabled = true
            next.propagation.ridgeHeightM = 95
            next.propagation.ridgePositionXKm = 2.0
            next.propagation.ridgePositionYKm = 0.0
            next.propagation.groundReflection = 0.5
            next.transmitters[0].mode = .fm; next.transmitters[0].carrierHz = 50_100_000
            next.transmitters[0].positionKm = 4.0; next.transmitters[0].positionYKm = 0.5; next.transmitters[0].powerDBm = 40
            next.transmitters[1].mode = .fm; next.transmitters[1].carrierHz = 2_412_000_000
            next.transmitters[1].positionKm = 4.0; next.transmitters[1].positionYKm = -0.5; next.transmitters[1].powerDBm = 40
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
        } else if kind == 6 {
            // APRS 1200 Bell 202 / AX.25 packet demo (144.800 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .aprs
            next.transmitters[0].carrierHz = 144_800_000
            next.transmitters[0].positionKm = 1.2
            next.transmitters[0].parameters.aprs.sourceCallsign = "BG1ANA-9"
            next.transmitters[0].parameters.aprs.destinationCallsign = "APRS"
            next.transmitters[0].parameters.aprs.digipeaterPath = "WIDE1-1"
            next.transmitters[0].parameters.aprs.payload = "!3954.25N/11623.85E>AnaLine APRS Beacon"
            next.transmitters[0].parameters.aprs.repeatIntervalSeconds = 2.5
            next.receivers[0].mode = .aprs; next.receivers[0].tuningHz = 144_800_000
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 144_800_000
        } else if kind == 7 {
            // POCSAG 1200 bps pager demo (152.480 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .pocsag
            next.transmitters[0].carrierHz = 152_480_000
            next.transmitters[0].positionKm = 1.0
            next.transmitters[0].parameters.pocsag.baudRate = .baud1200
            next.transmitters[0].parameters.pocsag.ric = 1_234_560
            next.transmitters[0].parameters.pocsag.functionBits = 3
            next.transmitters[0].parameters.pocsag.encoding = .alphanumeric
            next.transmitters[0].parameters.pocsag.message = "ANA-LINE PAGER TEST 73"
            next.transmitters[0].parameters.pocsag.repeatIntervalSeconds = 2.5
            next.receivers[0].mode = .pocsag; next.receivers[0].tuningHz = 152_480_000
            next.receivers[0].parameters.pocsag.baudRate = .baud1200
            next.receivers[0].parameters.pocsag.encoding = .alphanumeric
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 152_480_000
        } else if kind == 8 {
            // BPSK31 Varicode ultra-narrowband demo (145.070 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .psk31
            next.transmitters[0].carrierHz = 145_070_000
            next.transmitters[0].parameters.psk31.baudRate = .psk31
            next.transmitters[0].parameters.psk31.text = "CQ CQ DE ANA-LINE PSK31 K "
            next.receivers[0].mode = .psk31; next.receivers[0].tuningHz = 145_070_000
            next.receivers[0].parameters.psk31.baudRate = .psk31
            next.receivers[1].mode = .usb; next.receivers[1].tuningHz = 145_069_000
        } else if kind == 9 {
            // LoRa SF7 / 128 kHz CSS demo (433.920 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .lora
            next.transmitters[0].carrierHz = 433_920_000
            next.transmitters[0].positionKm = 2.0
            next.transmitters[0].parameters.lora.spreadingFactor = .sf7
            next.transmitters[0].parameters.lora.bandwidth = .bw128k
            next.transmitters[0].parameters.lora.payload = "ANA-LINE LORA CSS 73"
            next.transmitters[0].parameters.lora.repeatIntervalSeconds = 2.0
            next.receivers[0].mode = .lora; next.receivers[0].tuningHz = 433_920_000
            next.receivers[0].parameters.lora.spreadingFactor = .sf7
            next.receivers[0].parameters.lora.bandwidth = .bw128k
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = 433_920_000
        } else if kind == 10 {
            // DSB-SC Costas Loop carrier recovery demo (100.000 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .dsbsc
            next.transmitters[0].carrierHz = baseHz
            next.transmitters[0].toneHz = 660
            next.receivers[0].mode = .dsbsc; next.receivers[0].tuningHz = baseHz
            next.receivers[0].parameters.dsbsc.costasEnabled = true
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = baseHz
        } else if kind == 11 {
            // SSTV Robot36 ISS 145.800 MHz FM image transmission demo
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .sstv
            next.transmitters[0].carrierHz = 145_800_000
            next.transmitters[0].positionKm = 1.5
            next.transmitters[0].parameters.sstv.sstvMode = .robot36
            next.transmitters[0].parameters.sstv.pattern = .colorBars
            next.receivers[0].mode = .sstv; next.receivers[0].tuningHz = 145_800_000
            next.receivers[0].parameters.sstv.sstvMode = .robot36
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 145_800_000
        } else if kind == 12 {
            // FT8 8-FSK Weak Signal demo (50.313 MHz 6m FT8)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .ft8
            next.transmitters[0].carrierHz = 50_313_000
            next.transmitters[0].positionKm = 3.0
            next.transmitters[0].parameters.ft8.speedMode = .fast
            next.transmitters[0].parameters.ft8.message = "CQ BG1ANA OM89"
            next.receivers[0].mode = .ft8; next.receivers[0].tuningHz = 50_313_000
            next.receivers[0].parameters.ft8.speedMode = .fast
            next.receivers[1].mode = .usb; next.receivers[1].tuningHz = 50_311_500
        } else if kind == 13 {
            // 4-FSK / C4FM 9600 bps digital demo (439.500 MHz)
            next.transmitters[0].enabled = true
            next.transmitters[1].enabled = false
            next.transmitters[0].mode = .c4fm
            next.transmitters[0].carrierHz = 439_500_000
            next.transmitters[0].positionKm = 1.2
            next.transmitters[0].parameters.c4fm.symbolRate = .baud4800
            next.transmitters[0].parameters.c4fm.callsign = "BG1ANA"
            next.transmitters[0].parameters.c4fm.message = "C4FM 9600 BPS 4-FSK DIGITAL TEST"
            next.receivers[0].mode = .c4fm; next.receivers[0].tuningHz = 439_500_000
            next.receivers[0].parameters.c4fm.symbolRate = .baud4800
            next.receivers[1].mode = .fm; next.receivers[1].tuningHz = 439_500_000
        } else if kind == 14 {
            // Analog Terrestrial TV (PAL-D/K UHF Ch 24 495.25 MHz + 501.75 MHz FM Sound)
            for i in next.transmitters.indices { next.transmitters[i].enabled = false }
            var tvTX = RadioSceneTVTX()
            tvTX.system = .palDK
            tvTX.carrierHz = 495_250_000
            tvTX.powerDBm = RadioRFCalibration.defaultTVTXPowerDBm
            tvTX.positionKm = 2.0
            tvTX.positionYKm = 0.4
            tvTX.heightM = 120
            tvTX.sourceKind = .colorBars
            tvTX.toneHz = 1_000
            var tvRX = RadioSceneTVRX()
            tvRX.system = .palDK
            tvRX.tuningHz = 495_250_000
            tvRX.rfBandwidthMHz = 8.0
            tvRX.positionKm = 0.0
            tvRX.positionYKm = 0.0
            tvRX.heightM = 15
            next.tvTransmitters = [tvTX]
            next.tvReceivers = [tvRX]
            // Tune narrowband RX1 to the +6.5 MHz TV FM sound carrier & RX2 to the vision carrier!
            next.receivers[0].mode = .wfm; next.receivers[0].tuningHz = tvTX.soundCarrierHz
            next.receivers[1].mode = .am; next.receivers[1].tuningHz = tvTX.carrierHz
        }
        settings = next
        clips = [:]; sourceNames = [:]; sourceFiles = [:]; environmentRX = nil; environmentFreeMode = false; sessionURL = nil
        sessionState.dirty = false
        state?.clearDisplays(); cachedBox.clearDisplays(); bumpStructure()
        tvRuntime.syncStructure(model: self)
        }
        clock.status = switch kind {
        case 1: L("Adjacent-channel demo (100.000 / 100.012 MHz): narrow RX IF BW to reject adjacent station.")
        case 2: L("FM capture demo (100.000 MHz): sweep CH 02 power to hear stronger-station capture.")
        case 3: L("Cross-band 2D propagation: RX1 on 50.1 MHz (VHF) vs RX2 on 2412 MHz (S-band); drag ridge to compare diffraction.")
        case 4: L("WFM Stereo + RDS (98.5 MHz): listen to stereo pilot lock & RDS; add noise or ridge to hear stereo collapse to mono.")
        case 5: L("RTTY 45.45 / 170 Hz (145.0 MHz): RX1 Normal decodes cleanly; compare with RX2 Reverse polarity.")
        case 6: L("APRS 1200 Packet (144.800 MHz): Bell 202 AFSK + AX.25 UI frames with CRC-16 FCS verification.")
        case 7: L("POCSAG 1200 Pager (152.480 MHz): 2-FSK ±4.5 kHz with BCH(31,21) error correction.")
        case 8: L("BPSK31 Varicode (145.070 MHz): ultra-narrowband 31.25 Bd differential BPSK with live Varicode decoding.")
        case 9: L("LoRa SF7 / 128 kHz CSS (433.920 MHz): Chirp Spread Spectrum FFT de-chirp decoding below the noise floor.")
        case 10: L("DSB-SC Costas Loop (100.000 MHz): suppressed-carrier AM; compare RX1 Costas Lock vs RX2 AM envelope distortion.")
        case 11: L("SSTV Robot36 (145.800 MHz): click RX1 SSTV strip to watch live line-by-line RF image decoding.")
        case 12: L("FT8 8-FSK (50.313 MHz): 3×7 Costas sync + Hamming(7,4) FEC weak-signal decoding.")
        case 13: L("4-FSK / C4FM (439.500 MHz): click RX1 C4FM strip to watch the live 4-level symbol eye scatter plot.")
        case 14: L("Terrestrial TV (PAL-D/K 495.25 MHz): watch TVR1 decode live VSB vision & tune RX1 to 501.75 MHz for FM TV sound.")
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

    func chooseSSTVImage(_ id: UUID) {
        guard loading == nil,
              let tx = settings.transmitters.first(where: { $0.id == id }) else { return }
        let mode = tx.parameters.sstv.sstvMode
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loading = id
        Task {
            do {
                let pcm = try await Task.detached { () throws -> [Float] in
                    let data = try Data(contentsOf: url)
                    let w = mode.width, h = mode.height
                    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    else { throw CocoaError(.fileReadCorruptFile) }
                    ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    let scale = min(Double(w) / Double(image.width), Double(h) / Double(image.height))
                    let rw = Double(image.width) * scale, rh = Double(image.height) * scale
                    ctx.interpolationQuality = .high
                    ctx.draw(image, in: CGRect(x: (Double(w) - rw) / 2, y: (Double(h) - rh) / 2, width: rw, height: rh))
                    guard let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
                        throw CocoaError(.coderInvalidValue)
                    }
                    var rgb = [SIMD3<Float>]()
                    rgb.reserveCapacity(w * h)
                    for i in 0..<(w * h) {
                        rgb.append(SIMD3(Float(ptr[i * 4]) / 255, Float(ptr[i * 4 + 1]) / 255, Float(ptr[i * 4 + 2]) / 255))
                    }
                    let frame = SSTVFrame(rgb: rgb, mode: mode)
                    return RadioSSTVCodec.synthesizeLoopPCM(frame: frame)
                }.value
                if settings.transmitters.contains(where: { $0.id == id }) {
                    sourceFiles[id] = (url, .sstvImage)
                    setSource(id, samples: pcm, name: url.lastPathComponent)
                    multiplayer.onLocalMediaLoaded(txID: id, url: url, kind: .sstvImage, durationSeconds: Double(pcm.count) / 48_000.0)
                    clock.status = String(format: L("Encoded SSTV image (%@): %@"), mode.rawValue, url.lastPathComponent)
                }
            } catch {
                clock.status = error.localizedDescription
            }
            loading = nil
        }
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
                    sourceFiles[id] = (url, .audio)
                    setSource(id, samples: stereo.left, rightSamples: stereo.right, name: url.lastPathComponent)
                    multiplayer.onLocalMediaLoaded(txID: id, url: url, kind: .audio, durationSeconds: Double(stereo.left.count) / 48_000.0)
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
        markSessionDirty()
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
        sourceFiles[id] = nil
        markSessionDirty()
        multiplayer.onLocalSourceCleared(txID: id)
        pushParameters()
        stationSignal(id).notify()
    }

    // MARK: - Radio Project Session Save / Restore

    func sessionSnapshot(at url: URL) -> RadioSessionDocument {
        let validTXIDs = Set(settings.transmitters.map(\.id))
        let refs: [RadioSessionDocument.TXSourceReference] = settings.transmitters.compactMap { tx in
            guard validTXIDs.contains(tx.id), let file = sourceFiles[tx.id] else { return nil }
            return RadioSessionDocument.TXSourceReference(txID: tx.id, kind: file.kind, file: file.url, session: url)
        }
        return RadioSessionDocument(
            settings: settings,
            soloedTX: Array(soloedTX),
            monitor: monitor,
            muted: muted,
            volume: volume,
            environmentRX: environmentRX,
            sources: refs
        )
    }

    func writeSession(to url: URL) throws {
        guard loading == nil else { throw RadioSessionDocument.SessionError.busy }
        try sessionSnapshot(at: url).write(to: url)
        sessionURL = url
        sessionState.dirty = false
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        clock.status = String(format: L("Saved radio session: %@"), url.lastPathComponent)
    }

    func saveSession(asNew: Bool = false) {
        guard loading == nil else { return }
        var destination = asNew ? nil : sessionURL
        if destination == nil {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.anaLineSession]
            panel.nameFieldStringValue = sessionURL?.lastPathComponent ?? "Radio.analine"
            guard panel.runModal() == .OK, let picked = panel.url else { return }
            destination = picked
        }
        do {
            try writeSession(to: destination!)
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Could not save radio session")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    func chooseSession() {
        guard loading == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.anaLineSession]
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openSession(url)
    }

    func openSession(_ url: URL) {
        do {
            let doc = try RadioSessionDocument.read(from: url)
            try restoreSession(doc, from: url)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        } catch {
            let alert = NSAlert()
            alert.messageText = L("Could not open radio session")
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    func restoreSession(_ document: RadioSessionDocument, from url: URL) throws {
        try document.validate()
        let resume = clock.playing
        pause()
        setEnvironmentMode(.local)
        clock.seconds = 0
        settings = document.settings
        soloedTX = Set(document.soloedTX.filter { id in document.settings.transmitters.contains { $0.id == id } })
        monitor = document.monitor
        muted = document.muted
        volume = document.volume
        environmentRX = document.environmentRX
        environmentFreeMode = document.settings.panoramaProbe.enabled
        clips = [:]
        sourceNames = [:]
        sourceFiles = [:]
        sessionURL = url
        sessionState.dirty = false
        clearUndoHistory()
        state?.clearDisplays()
        cachedBox.clearDisplays()
        bumpStructure()
        tvRuntime.syncStructure(model: self)

        // Reload external audio clips & SSTV images referenced by this session.
        var missingNames: [String] = []
        var pendingLoads: [(txID: UUID, kind: RadioSessionDocument.SourceKind, file: URL, mode: SSTVMode)] = []
        for ref in document.sources {
            guard let tx = settings.transmitters.first(where: { $0.id == ref.txID }) else { continue }
            if let resolved = ref.resolve(relativeTo: url) {
                pendingLoads.append((ref.txID, ref.kind, resolved, tx.parameters.sstv.sstvMode))
            } else {
                missingNames.append(ref.name)
            }
        }

        if !pendingLoads.isEmpty {
            let loads = pendingLoads
            Task {
                for item in loads {
                    do {
                        switch item.kind {
                        case .audio:
                            let stereo = try await Task.detached { try RadioAudioFile.readStereo(item.file) }.value
                            if settings.transmitters.contains(where: { $0.id == item.txID }) {
                                sourceFiles[item.txID] = (item.file, .audio)
                                setSource(item.txID, samples: stereo.left, rightSamples: stereo.right, name: item.file.lastPathComponent)
                            }
                        case .sstvImage:
                            let mode = item.mode
                            let pcm = try await Task.detached { () throws -> [Float] in
                                let data = try Data(contentsOf: item.file)
                                let w = mode.width, h = mode.height
                                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
                                      let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                                else { throw CocoaError(.fileReadCorruptFile) }
                                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                                let scale = min(Double(w) / Double(image.width), Double(h) / Double(image.height))
                                let rw = Double(image.width) * scale, rh = Double(image.height) * scale
                                ctx.interpolationQuality = .high
                                ctx.draw(image, in: CGRect(x: (Double(w) - rw) / 2, y: (Double(h) - rh) / 2, width: rw, height: rh))
                                guard let ptr = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
                                    throw CocoaError(.coderInvalidValue)
                                }
                                var rgb = [SIMD3<Float>]()
                                rgb.reserveCapacity(w * h)
                                for i in 0..<(w * h) {
                                    rgb.append(SIMD3(Float(ptr[i * 4]) / 255, Float(ptr[i * 4 + 1]) / 255, Float(ptr[i * 4 + 2]) / 255))
                                }
                                return RadioSSTVCodec.synthesizeLoopPCM(frame: SSTVFrame(rgb: rgb, mode: mode))
                            }.value
                            if settings.transmitters.contains(where: { $0.id == item.txID }) {
                                sourceFiles[item.txID] = (item.file, .sstvImage)
                                setSource(item.txID, samples: pcm, name: item.file.lastPathComponent)
                            }
                        }
                    } catch {
                        // Keep rest of session intact even if one media file fails
                    }
                }
            }
        }

        if missingNames.isEmpty {
            clock.status = String(format: L("Loaded radio session: %@"), url.lastPathComponent)
        } else {
            clock.status = String(format: L("Loaded session %@ (missing media: %@)"), url.lastPathComponent, missingNames.joined(separator: ", "))
        }
        if resume { play() }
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
        tvRuntime.stopPlayback()
    }

    func resetTime() {
        let resume = clock.playing; pause(); clock.seconds = 0
        for tv in settings.tvTransmitters {
            if tvVideoStartSeconds[tv.id] != nil { tvVideoStartSeconds[tv.id] = 0 }
            if let existing = clips[tv.id] {
                clips[tv.id] = RadioSceneClip(samples: existing.samples, rightSamples: existing.rightSamples, startSample: 0)
            }
        }
        for display in (state ?? cachedBox).rxDisplayValues { display.clear() }
        (state ?? cachedBox).freePanoramaDisplay.clear()
        tvRuntime.resetAll(model: self)
        if resume { play() }
    }

    func play() {
        guard !settings.receivers.isEmpty || !settings.tvReceivers.isEmpty || settings.panoramaProbe.enabled else { clock.status = L("Add an RX receiver first."); return }
        let existingRecorder = activeRecorder
        activeRecorder = nil
        pause()
        activeRecorder = existingRecorder
        if existingRecorder != nil { clock.recording = true; clock.recordingName = existingRecorder?.url.lastPathComponent ?? "" }
        do { try effectiveSettings.validate(); try audio.prepare() } catch { clock.status = L("Scene failed to start:") + " \(error)"; return }
        let id = generation, firstSample = Int64(clock.seconds*48_000)
        playbackStart = Double(firstSample)/48_000; clock.playing = true; clock.underruns = 0
        let box = RadioSceneStateBox(settings: effectiveSettings, monitor: monitor, clips: clips,
                                     streamBuffer: multiplayerStreamBuffer,
                                     clockOffsetSamples: multiplayerClockOffsetSamples,
                                     sourceStarts: multiplayerSourceStarts,
                                     tvAudioRXID: tvAudioReceiverID,
                                     recorder: activeRecorder, firstSample: firstSample,
                                     waterfallRowsPerSecond: waterfallSpeed.rowsPerSecond)
        objectWillChange.send()
        cachedBox = box
        self.state = box
        let producer = RadioSceneProducer(state: box,
            processor: RadioSceneProcessor(startSample: firstSample), audio: audio, webSDR: webSDR, dawIO: daw.io, mcHost: mcHost)
        self.producer = producer
        tvRuntime.startPlayback(model: self)
        task = Task { [weak self] in
            guard let self else { return }
            producer.start()
            var publishedClock = false
            var lastClockUpdate = ContinuousClock.now
            while !Task.isCancelled, self.generation == id, producer.running {
                let now = ContinuousClock.now
                // 60 FPS (16 ms) smooth display publishing for waterfalls, traces, waveforms & meters.
                // Only dirty displays notify SwiftUI, avoiding wasted repaints.
                self.state?.publishDisplays()
                self.tickLocalWidebandIfNeeded(time: self.playbackStart + self.audio.mediaSeconds)
                // Keep clock/telemetry text coarse (~16.7 Hz, < 30 Hz) to avoid transport re-layout overhead.
                if !publishedClock || now - lastClockUpdate >= .milliseconds(60) {
                    publishedClock = true
                    lastClockUpdate = now
                    self.clock.seconds = self.playbackStart + self.audio.mediaSeconds
                    self.clock.underruns = self.audio.missing
                    self.clock.processingMS = producer.processingMS
                    self.clock.scheduleMS = producer.scheduleMS
                    self.clock.tvDSPMS = self.tvRuntime.totalTVDSPMS
                    self.clock.tvBudgetMS = self.settings.tvReceivers.first.map { $0.system.video.frameDuration * 1000.0 } ?? 0
                    self.clock.fifoMinimum = producer.fifoMinimum
                    if let rec = self.activeRecorder {
                        self.clock.recordingSeconds = rec.recordedSeconds
                    }
                }
                if self.audio.pending >= 3072, !self.audio.running { try? self.audio.start() }
                try? await Task.sleep(for: .milliseconds(16))
            }
            producer.stop()
            if self.generation == id, !Task.isCancelled, self.clock.playing {
                let err = producer.lastError
                self.pause()
                if let err { self.clock.status = L("DSP stopped:") + " \(err)" }
            }
        }
        if activeRecorder == nil {
            clock.status = L("Shared I/Q RF scene running.")
        }
    }
}
