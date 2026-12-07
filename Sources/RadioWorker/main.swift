import AnalogCore
import Foundation

private struct Source: Codable, Equatable {
    let id: UUID
    let path: String
    let kind: String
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
        let cursor = command.reset == true ? 0 : engine.audioCursor
        for source in command.sources ?? [] {
            guard let tx = settings.transmitters.first(where: { $0.id == source.id }),
                  nextSources[source.id] == nil else { throw WorkerError.invalidCommand }
            let mode = source.kind == "sstvImage" ? tx.parameters.sstv.sstvMode : nil
            if command.reset != true, clipSources[source.id] == source, imageModes[source.id] == mode {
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
        try send(Response(settings: settings))
    }

    private static func load(_ source: Source, mode: SSTVMode?, cursor: Int64) throws -> RadioSceneClip {
        let url = URL(fileURLWithPath: source.path)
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
            return RadioSceneClip(samples: RadioSSTVCodec.synthesizeLoopPCM(frame: SSTVFrame(rgb: rgb, mode: mode)), startSample: cursor)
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
        return RadioSceneClip(samples: channels.0, rightSamples: channels.1, startSample: cursor)
    }

    private mutating func render(measure: Bool) throws {
        let start = ContinuousClock.now
        let count = Self.frames
        let source = inputs.block(settings: scene, clips: clips, cursor: engine.audioCursor, count: count)
        let frame = try engine.process(source.left, rightInputs: source.right, count: count, settings: scene, measure: measure)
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
        try send(Response(traces: traces, levels: levels, milliseconds: milliseconds, audioCursor: engine.audioCursor,
                          messages: measure ? messages : nil, images: images.isEmpty ? nil : images), pcm: pcm, values: values)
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
