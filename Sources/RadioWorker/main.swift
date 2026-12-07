import AnalogCore
import Foundation

private struct Source: Codable, Equatable {
    let id: UUID
    let path: String?
    let kind: String
    let startSample: Int64?
    let seekOffsetSeconds: Double?
    let loop: Bool?
}

private struct Command: Decodable {
    let operation: String
    let settings: RadioSceneSettings?
    let sources: [Source]?
    let soloedTX: [UUID]?
    let monitor: RadioSceneMonitor?
    let environmentRX: UUID?
    let measure: Bool?
    let reset: Bool?
    let preserveReceiverCount: Bool?
    let zoomedRX: [UUID]?
    let freePanorama: Bool?
    let sourceID: UUID?
    let positionSeconds: Double?
    let demo: Int?
    let clockOffsetSamples: Int64?
    let serverSample: Int64?
    let channels: Int?
    let pcm16Base64: Data?
}

private struct Trace: Encodable {
    let slot: Int
    let centerHz: Double
    let sampleRate: Double
    let bins: Int
}

private struct SSTVPreview: Encodable {
    let slot: Int
    let width: Int
    let height: Int
    let bgra: Data
}

private struct ClipPosition: Encodable {
    let id: UUID
    let position: Double
    let duration: Double
}

private struct ReceiverTelemetry: Encodable {
    let history: [String]
    let measurements: [String: Double]
    let indicators: [String: String]
    let scope: [Float]
    let events: [String]
    let raster: Data?
}

private struct Response: Encodable {
    var error: String?
    var settings: RadioSceneSettings?
    var modes: [String]?
    var traces: [Trace]?
    var levels: [Float]?
    var milliseconds: Double?
    var audioCursor: Int64?
    var newReceiver: RadioSceneRX?
    var newInterferer: RadioSceneInterferer?
    var antennas: [RadioAntennaSettings]?
    var messages: [String]?
    var images: [SSTVPreview]?
    var clipPositions: [ClipPosition]?
    var telemetry: [ReceiverTelemetry]?
}

private enum WorkerError: LocalizedError {
    case invalidCommand, invalidMedia

    var errorDescription: String? {
        switch self {
        case .invalidCommand: "The Radio command or scene is invalid."
        case .invalidMedia: "The prepared source has an invalid media format."
        }
    }
}

private struct Worker {
    private static let frames = 1024
    private var scene = Self.complete(RadioSceneSettings.defaultScene())
    private var engine = RadioSceneEngine()
    private var inputs = RadioSceneInputs()
    private var clips: [UUID: RadioSceneClip] = [:]
    private var clipSources: [UUID: Source] = [:]
    private var imageModes: [UUID: SSTVMode] = [:]
    private var monitor = RadioSceneMonitor.single(nil)
    private var environmentRX: UUID?
    private var zoomedRX = Set<UUID>()
    private var freePanorama = false
    private var imageVersions: [UUID: Int] = [:]
    private var streams: [UUID: RadioSceneStreamBuffer] = [:]
    private var clockOffset: Int64 = 0
    private var timelineOrigin: Int64 = 0

    private static func complete(_ requested: RadioSceneSettings, fillReceivers: Bool = true) -> RadioSceneSettings {
        var result = requested
        let defaults = RadioSceneSettings.defaultScene()
        while result.transmitters.count < RadioSceneSettings.transmitterSlots {
            var tx = defaults.transmitters[result.transmitters.count]
            tx.enabled = false
            result.transmitters.append(tx)
        }
        while fillReceivers && result.receivers.count < RadioSceneSettings.receiverSlots {
            var rx = RadioSceneRX()
            rx.tuningHz = result.transmitters[result.receivers.count].carrierHz
            result.receivers.append(rx)
        }
        return result
    }

    mutating func handle(_ command: Command) throws {
        switch command.operation {
        case "hello":
            if command.preserveReceiverCount == true && engine.audioCursor == 0 {
                scene = RadioSceneSettings.defaultScene()
            }
            try send(Response(settings: scene, modes: RadioSceneMode.allCases.map(\.rawValue),
                              newReceiver: RadioSceneRX(), newInterferer: RadioSceneInterferer(),
                              antennas: RadioAntennaType.allCases.map { RadioAntennaSettings(type: $0) }))
        case "configure":
            try configure(command)
        case "render":
            try render(measure: command.measure == true)
        case "validate":
            guard let settings = command.settings else { throw WorkerError.invalidCommand }
            try settings.validate()
            try send(Response())
        case "demo":
            guard let kind = command.demo, (0...13).contains(kind) else { throw WorkerError.invalidCommand }
            let settings = RadioSceneSettings.demo(kind)
            try settings.validate()
            try send(Response(settings: settings))
        case "seekSource":
            guard let id = command.sourceID, let requested = command.positionSeconds, requested.isFinite,
                  let stored = clips[id], clipSources[id]?.kind == "audio", !stored.samples.isEmpty else {
                throw WorkerError.invalidCommand
            }
            let frame = min(stored.samples.count - 1, Int(max(0, min(requested, stored.durationSeconds)) * 48_000))
            clips[id] = RadioSceneClip(samples: stored.samples, rightSamples: stored.rightSamples,
                                       startSample: engine.audioCursor + clockOffset - Int64(frame), loops: stored.loops)
            try send(Response(clipPositions: clipPositions()))
        case "syncClock":
            let requested = command.clockOffsetSamples ?? command.serverSample
            guard let requested, (-100_000_000_000_000...100_000_000_000_000).contains(requested) else { throw WorkerError.invalidCommand }
            let offset = command.clockOffsetSamples == nil ? requested - engine.audioCursor : requested
            if abs(offset - clockOffset) > 2_400 || (offset == 0 && clockOffset != 0) {
                engine = RadioSceneEngine(audioCursor: engine.audioCursor)
                clockOffset = offset
                let period: Int64 = 5_760_000
                timelineOrigin = offset == 0 ? 0 : (offset + engine.audioCursor) / period * period
            }
            try send(Response(audioCursor: engine.audioCursor))
        case "pushStreamAudio":
            guard let id = command.sourceID, streams[id] != nil, let data = command.pcm16Base64,
                  let channels = command.channels, (1...2).contains(channels),
                  data.count <= 65_536, data.count.isMultiple(of: channels * 2) else { throw WorkerError.invalidCommand }
            let frames = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                stride(from: 0, to: data.count, by: channels * 2).map { index in
                    let left = Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: index, as: Int16.self))) / 32_768
                    let right = channels == 1 ? left : Float(Int16(littleEndian: bytes.loadUnaligned(fromByteOffset: index + 2, as: Int16.self))) / 32_768
                    return SIMD2(left, right)
                }
            }
            streams[id]?.enqueue(frames, reset: command.reset == true)
            try send(Response())
        default:
            throw WorkerError.invalidCommand
        }
    }

    private mutating func configure(_ command: Command) throws {
        guard let requested = command.settings else { throw WorkerError.invalidCommand }
        try requested.validate()
        let settings = Self.complete(requested, fillReceivers: command.preserveReceiverCount != true)
        var nextClips: [UUID: RadioSceneClip] = [:]
        var nextSources: [UUID: Source] = [:]
        var nextModes: [UUID: SSTVMode] = [:]
        let cursor = (command.reset == true ? 0 : engine.audioCursor) + clockOffset
        var nextStreams: [UUID: RadioSceneStreamBuffer] = [:]
        for source in command.sources ?? [] {
            guard let tx = settings.transmitters.first(where: { $0.id == source.id }),
                  nextSources[source.id] == nil else { throw WorkerError.invalidCommand }
            let mode = source.kind == "sstvImage" ? tx.parameters.sstv.sstvMode : nil
            if let start = source.startSample, !(-100_000_000_000_000...100_000_000_000_000).contains(start) {
                throw WorkerError.invalidCommand
            }
            if source.kind == "liveStream" || source.kind == "silent" {
                if source.kind == "liveStream", ![.am, .fm, .nbfm, .wfm, .usb, .lsb, .dsbsc, .vsb, .pm, .pwm, .ppm].contains(tx.mode) {
                    throw WorkerError.invalidCommand
                }
                nextStreams[source.id] = command.reset == true || clipSources[source.id] != source
                    ? RadioSceneStreamBuffer() : streams[source.id] ?? RadioSceneStreamBuffer()
            } else if source.kind == "text" {
                // Digital messages are synthesized from the TX descriptor.
            } else if command.reset != true, clipSources[source.id] == source, imageModes[source.id] == mode {
                nextClips[source.id] = clips[source.id]
            } else {
                nextClips[source.id] = try Self.load(source, mode: mode, cursor: cursor)
            }
            nextSources[source.id] = source
            nextModes[source.id] = mode
        }
        if command.reset == true {
            engine = RadioSceneEngine()
            inputs = RadioSceneInputs()
            imageVersions.removeAll()
        }
        clips = nextClips
        streams = nextStreams
        clipSources = nextSources
        imageModes = nextModes
        monitor = command.monitor ?? .single(nil)
        environmentRX = command.environmentRX
        zoomedRX = Set(command.zoomedRX ?? [])
        freePanorama = command.freePanorama == true
        scene = settings
        let soloed = Set(command.soloedTX ?? [])
        if !soloed.isEmpty {
            for index in scene.transmitters.indices {
                scene.transmitters[index].enabled = soloed.contains(scene.transmitters[index].id)
            }
        }
        try send(Response(settings: settings, clipPositions: clipPositions()))
    }

    private static func load(_ source: Source, mode: SSTVMode?, cursor: Int64) throws -> RadioSceneClip {
        guard let path = source.path else { throw WorkerError.invalidMedia }
        let seek = source.seekOffsetSeconds ?? 0
        guard seek.isFinite, (0...300).contains(seek) else { throw WorkerError.invalidMedia }
        let start = (source.startSample ?? cursor) - Int64(seek * 48_000)
        let url = URL(fileURLWithPath: path)
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let maxBytes = 5 * 60 * 48_000 * 8
        guard size > 0, size <= maxBytes else { throw WorkerError.invalidMedia }
        let data = try Data(contentsOf: url)
        if source.kind == "sstvImage", let mode {
            let width = 640, height = 496
            guard data.count == width * height * 4 else { throw WorkerError.invalidMedia }
            let rgb: [SIMD3<Float>] = data.withUnsafeBytes { bytes in
                (0..<(mode.width * mode.height)).map { pixel in
                    let x = (pixel % mode.width) * width / mode.width
                    let y = (pixel / mode.width) * height / mode.height
                    let base = (y * width + x) * 4
                    return SIMD3(Float(bytes[base + 2]), Float(bytes[base + 1]), Float(bytes[base])) / 255
                }
            }
            return RadioSceneClip(samples: RadioSSTVCodec.synthesizeLoopPCM(frame: SSTVFrame(rgb: rgb, mode: mode)), startSample: start)
        }
        guard source.kind == "audio", data.count.isMultiple(of: 8) else { throw WorkerError.invalidMedia }
        let channels: ([Float], [Float]) = data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var left = [Float](), right = [Float]()
            left.reserveCapacity(data.count / 8)
            right.reserveCapacity(data.count / 8)
            for index in stride(from: 0, to: data.count, by: 8) {
                let a = Float(bitPattern: bytes.loadUnaligned(fromByteOffset: index, as: UInt32.self))
                let b = Float(bitPattern: bytes.loadUnaligned(fromByteOffset: index + 4, as: UInt32.self))
                left.append(a.isFinite ? a : 0)
                right.append(b.isFinite ? b : 0)
            }
            return (left, right)
        }
        return RadioSceneClip(samples: channels.0, rightSamples: channels.1, startSample: start, loops: source.loop ?? true)
    }

    private mutating func render(measure: Bool) throws {
        let start = ContinuousClock.now
        let count = Self.frames
        var live: [UUID: (left: [Float], right: [Float])] = [:]
        for id in Array(streams.keys) { live[id] = streams[id]?.pop(count: count) }
        let starts = clipSources.compactMapValues { $0.kind == "text" ? $0.startSample : nil }
        let source = inputs.block(settings: scene, clips: clips, cursor: engine.audioCursor + clockOffset,
                                  count: count, sourceStarts: starts, streamed: live)
        let frame = try engine.process(source.left, rightInputs: source.right, count: count, settings: scene,
                                       measure: measure, timelineOffset: clockOffset - timelineOrigin,
                                       sourceStarts: starts.mapValues { $0 - timelineOrigin })
        let channels = monitor.samples(from: frame, receivers: scene.receivers, count: count)
        var pcm = [Int16]()
        pcm.reserveCapacity(count * 2)
        for index in 0..<count {
            for value in [channels.left[index], channels.right[index]] {
                pcm.append(value.isFinite ? Int16(min(1, max(-1, value)) * 32767) : 0)
            }
        }
        var traces: [Trace] = []
        var values: [Float] = []
        var messages: [String] = []
        var images: [SSTVPreview] = []
        func append(_ spectrum: TVSpectrum?, slot: Int, width: Int) {
            guard let spectrum, !spectrum.powerDB.isEmpty else { return }
            let bins = min(width, spectrum.powerDB.count)
            traces.append(Trace(slot: slot, centerHz: spectrum.centerHz, sampleRate: spectrum.sampleRate, bins: bins))
            for x in 0..<bins {
                let begin = x * spectrum.powerDB.count / bins
                let end = (x + 1) * spectrum.powerDB.count / bins
                values.append(spectrum.powerDB[begin..<end].max() ?? -120)
            }
        }
        if measure {
            for (index, tx) in scene.transmitters.enumerated() {
                append(frame.transmitSpectra[tx.id], slot: index, width: 128)
            }
            for (index, rx) in scene.receivers.enumerated() {
                let received = frame.receptions[rx.id]
                let spectrum = zoomedRX.contains(rx.id) ? (received?.zoomSpectrum ?? received?.spectrum) : received?.spectrum
                append(spectrum, slot: 16 + index, width: 512)
                let samples = received?.samples ?? []
                if !samples.isEmpty {
                    let points = min(160, samples.count)
                    traces.append(Trace(slot: 32 + index, centerHz: 0, sampleRate: 48_000, bins: points))
                    for point in 0..<points { values.append(samples[point * samples.count / points]) }
                }
                messages.append(Self.message(received))
                if let image = received?.sstvDecode?.image, image.width > 0, image.height > 0,
                   imageVersions[rx.id] != image.version || frame.firstAudioSample / 1024 % 48 == 0 {
                    imageVersions[rx.id] = image.version
                    images.append(Self.preview(image, slot: index))
                }
            }
            let id = scene.receivers.first(where: { $0.id == environmentRX })?.id ?? scene.receivers.first?.id
            let wideband = freePanorama ? frame.freePanorama : id.flatMap { frame.receptions[$0]?.environment }
            append(wideband, slot: 20, width: 512)
        }
        let duration = start.duration(to: .now).components
        let milliseconds = Double(duration.seconds) * 1000 + Double(duration.attoseconds) / 1e15
        let levels = measure ? scene.receivers.map { frame.receptions[$0.id]?.levelDB ?? -120 } : nil
        let telemetry = measure ? scene.receivers.map { Self.telemetry(frame.receptions[$0.id]) } : nil
        try send(Response(traces: traces, levels: levels, milliseconds: milliseconds, audioCursor: engine.audioCursor,
                          messages: measure ? messages : nil, images: images.isEmpty ? nil : images,
                          clipPositions: measure ? clipPositions() : nil, telemetry: telemetry), pcm: pcm, values: values)
    }

    private func clipPositions() -> [ClipPosition] {
        clips.compactMap { id, clip in
            guard clipSources[id]?.kind == "audio" else { return nil }
            return ClipPosition(id: id, position: clip.positionSeconds(at: engine.audioCursor + clockOffset), duration: clip.durationSeconds)
        }
    }

    private static func telemetry(_ rx: RadioSceneReception?) -> ReceiverTelemetry {
        var history: [String] = []
        var measurements: [String: Double] = [:]
        var indicators: [String: String] = [:]
        var scope: [Float] = []
        var events: [String] = []
        var raster: Data?
        func locked(_ state: Bool) { indicators["Sync"] = state ? "Locked" : "Searching" }
        if let rx {
            if let v = rx.amateurDecode {
                history = [v.text]; measurements["Slots"] = Double(v.completedSlots)
                indicators["Decoder"] = v.isDecoding ? "Decoding" : "Idle"
                if let remaining = v.secondsToNextSlot { measurements["Next slot s"] = Double(remaining) }
                if !v.raster.isEmpty { raster = Data(v.raster) }
            } else if let v = rx.cwDecode {
                history = [v.text]; locked(v.signalLocked); indicators["Key"] = v.keyDown ? "Down" : "Up"
                indicators["Pending"] = v.pendingCode; measurements["WPM"] = v.estimatedWPM
            } else if let v = rx.rttyDecode {
                history = [v.text]; locked(v.signalLocked); indicators["Symbol"] = v.isMark ? "Mark" : "Space"
                measurements["Mark"] = Double(v.markLevel); measurements["Space"] = Double(v.spaceLevel)
            } else if let v = rx.psk31Decode {
                history = [v.text]; locked(v.signalLocked); measurements["Phase quality"] = Double(v.phaseQuality)
            } else if let v = rx.aprsDecode {
                history = v.packets.map(\.summary); locked(v.dcdActive)
                measurements["Packets"] = Double(v.validPacketCount); measurements["CRC errors"] = Double(v.crcErrorCount)
                measurements["Flags"] = Double(v.flagCount); measurements["Bytes"] = Double(v.currentFrameBytes)
                events = v.recentFrames.map { "\($0.summary) · \($0.hexPreview)" }
            } else if let v = rx.pocsagDecode {
                history = v.messages.map(\.text); locked(v.synced)
                indicators["Partial"] = v.livePartialText; measurements["Corrected"] = Double(v.totalCorrectedErrors)
                measurements["Batch"] = Double(v.currentBatch); measurements["Slot"] = Double(v.currentSlot)
                events = v.recentCodewords.map { "Slot \($0.slot) · " + String($0.rawHex, radix: 16) + " · " + $0.detail }
            } else if let v = rx.ft8Decode {
                history = v.messages.map(\.text); measurements["SNR dB"] = Double(v.snrDB)
                measurements["Valid"] = Double(v.validCount); measurements["CRC errors"] = Double(v.crcErrorCount); scope = v.toneLevels
            } else if let v = rx.loraDecode {
                history = v.packets.map(\.summary); measurements["SNR dB"] = Double(v.snrDB)
                measurements["Preambles"] = Double(v.preambleCount); measurements["CRC errors"] = Double(v.crcErrorCount)
                scope = v.recentSymbols.map { Float($0.symbol) }
            } else if let v = rx.c4fmDecode {
                history = v.frames.map { "\($0.callsign) · \($0.message)" }; locked(v.synced)
                measurements["EVM %"] = Double(v.evmPercent); measurements["CRC errors"] = Double(v.crcErrorCount); scope = v.recentSoftLevels
            } else if let v = rx.wfmDecode {
                history = [v.stationName, v.radioText]; indicators["Audio"] = v.stereoLocked ? "Stereo" : "Mono"
                indicators["RDS"] = v.rdsLocked ? "Locked" : "Searching"; measurements["Pilot"] = Double(v.pilotLevel)
            } else if let v = rx.sstvDecode {
                indicators["Mode"] = v.detectedMode.rawValue; indicators["Phase"] = v.phase.rawValue
                measurements["Line"] = Double(v.currentRow); measurements["Lines"] = Double(v.totalRows)
                measurements["Frames"] = Double(v.completedFrames)
            } else if let v = rx.dsbscDecode {
                locked(v.costasLocked); measurements["Carrier offset Hz"] = v.carrierOffsetHz; measurements["Phase error °"] = v.phaseErrorDeg
            } else if let v = rx.nbfmDecode {
                indicators["Squelch"] = v.squelchOpen ? "Open" : "Closed"; measurements["RSSI dB"] = Double(v.rssiDB)
            }
        }
        return ReceiverTelemetry(history: history.filter { !$0.isEmpty }, measurements: measurements.filter { $0.value.isFinite },
                                 indicators: indicators.filter { !$0.value.isEmpty }, scope: scope.map { $0.isFinite ? $0 : 0 },
                                 events: events, raster: raster)
    }

    private static func message(_ received: RadioSceneReception?) -> String {
        guard let rx = received else { return "" }
        let candidates = [rx.amateurDecode?.text, rx.cwDecode?.text, rx.rttyDecode?.text,
                          rx.psk31Decode?.text, rx.aprsDecode?.latestSummary, rx.pocsagDecode?.latestSummary,
                          rx.ft8Decode?.latestSummary, rx.c4fmDecode?.latestSummary, rx.loraDecode?.latestSummary]
        if let text = candidates.compactMap({ $0 }).first(where: { !$0.isEmpty }) { return String(text.suffix(360)) }
        if let sstv = rx.sstvDecode { return "\(sstv.detectedMode.rawValue) · \(sstv.phase.rawValue)  \(sstv.currentRow)/\(sstv.totalRows)" }
        if let wfm = rx.wfmDecode {
            return (wfm.stereoLocked ? "STEREO" : "MONO") +
                (wfm.stationName.isEmpty ? "" : " · " + wfm.stationName) +
                (wfm.radioText.isEmpty ? "" : " · " + wfm.radioText)
        }
        return ""
    }

    private static func preview(_ image: RadioSSTVImageSnapshot, slot: Int) -> SSTVPreview {
        let width = min(160, image.width)
        let height = max(1, image.height * width / image.width)
        var bytes = [UInt8]()
        bytes.reserveCapacity(width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let source = (y * image.height / height * image.width + x * image.width / width) * 4
                bytes.append(contentsOf: [image.rgba[source + 2], image.rgba[source + 1], image.rgba[source], 255])
            }
        }
        return SSTVPreview(slot: slot, width: width, height: height, bgra: Data(bytes))
    }
}

private func send(_ response: Response, pcm: [Int16] = [], values: [Float] = []) throws {
    let json = try JSONEncoder().encode(response)
    let header: [UInt32] = [UInt32(json.count), UInt32(pcm.count * 2), UInt32(values.count)]
    var packet = header.withUnsafeBytes { Data($0) }
    packet.append(json)
    pcm.withUnsafeBytes { packet.append(contentsOf: $0) }
    values.withUnsafeBytes { packet.append(contentsOf: $0) }
    try FileHandle.standardOutput.write(contentsOf: packet)
}

private var worker = Worker()
while let line = readLine() {
    do {
        let command = try JSONDecoder().decode(Command.self, from: Data(line.utf8))
        try worker.handle(command)
    } catch {
        do { try send(Response(error: error.localizedDescription)) }
        catch { break }
    }
}
