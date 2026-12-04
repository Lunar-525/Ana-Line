import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

enum ThreeGPPreset: String, CaseIterable {
    case mms = "MMS 2004"
    case street = "Street 2010"
    case loop = "Forum loop"

    var settings: ThreeGPSettings {
        switch self {
        case .mms:
            .init(resolution: .qcif, frameRate: 15, videoBitrate: 50,
                  contrast: 1.35, saturation: 1.3, cast: .green, castStrength: 0.5,
                  sharpen: 1.4, motionBlur: 0.5, audioBitrate: 12, clipMicrophone: true,
                  squeeze43: true, timestamp: "2006-03-11 09:42", codec: .mpeg4)
        case .street:
            .init(resolution: .qvga, frameRate: 15, videoBitrate: 80,
                  contrast: 1.3, saturation: 1.4, cast: .yellow, castStrength: 0.45,
                  sharpen: 1.2, motionBlur: 0.4, audioBitrate: 16, clipMicrophone: true,
                  squeeze43: true, timestamp: "2010-08-14 16:23", codec: .mpeg4)
        case .loop:
            .init(resolution: .qvga, frameRate: 20, videoBitrate: 60,
                  contrast: 1.35, saturation: 1.5, cast: .magenta, castStrength: 0.55,
                  sharpen: 1.5, motionBlur: 0.5, audioBitrate: 16, clipMicrophone: true,
                  squeeze43: true, timestamp: "2012-05-02 21:07", codec: .h264)
        }
    }

    var generation: Int {
        switch self {
        case .mms: 2
        case .street: 1
        case .loop: 5
        }
    }
}

@MainActor
final class ThreeGPDamageModel: ObservableObject {
    struct Output {
        let file: ThreeGPDamageRenderer.Output
        let passes: [ThreeGPSettings]
        let bytes: Int?

        var url: URL { file.url }
        var generation: Int { file.generation }
        var resolution: ThreeGPResolution { passes[generation - 1].encodedResolution }
    }

    @Published private(set) var sourceURL: URL?
    @Published private(set) var output: Output?
    @Published private(set) var sourceSize: CGSize?
    @Published private(set) var sourceDuration = 0.0
    @Published private(set) var rendering = false
    @Published private(set) var audioCodecs: Set<ThreeGPAudioCodec> = [.aacLC]
    @Published private(set) var stageSettings: [Int: ThreeGPSettings] = [:] {
        didSet { if stageSettings != oldValue { schedule() } }
    }
    @Published var status = ""
    @Published var generation = ThreeGPPreset.street.generation {
        didSet { if generation != oldValue { schedule() } }
    }
    @Published var settings = ThreeGPPreset.street.settings {
        didSet { if settings != oldValue { schedule() } }
    }
    @Published var showingOriginal = false {
        didSet {
            guard showingOriginal != oldValue else { return }
            updateBufferDisplay()
            present()
        }
    }
    @Published var muted = false {
        didSet { playback.setMuted(muted) }
    }

    let playback = ThreeGPPlayback()
    var player: AVPlayer { playback.player }
    var playing: Bool { playback.playing }
    var outputURL: URL? { hasCurrentOutput ? output?.url : nil }
    var canExport: Bool { hasCurrentOutput && !rendering }

    private static let segmentLength = 4.0
    private let renderer = ThreeGPDamageRenderer()
    private let previewRenderer = ThreeGPDamageRenderer()
    private let capabilityProbe = ThreeGPDamageRenderer()
    private var source: ThreeGPDamageRenderer.Source?
    private var name = ""
    private var active = false
    private var scratch: URL?
    private var revision = 0
    private var scheduledPasses: [ThreeGPSettings] = []
    private var previews: [Int: ThreeGPDamageRenderer.Preview] = [:]
    private var previousPreviews: [Int: ThreeGPDamageRenderer.Preview] = [:]
    private var failedPlayback: Set<URL> = []
    private var previewTask: Task<Void, Never>?
    private var exportTask: Task<Void, Never>?
    private var renderingIndex: Int?
    private var previewFailed = false

    private var passes: [ThreeGPSettings] {
        let count = min(ThreeGPDamageRenderer.generations.upperBound, max(1, generation))
        return (1...count).map { stageSettings[$0] ?? settings }
    }

    private var hasCurrentOutput: Bool { output?.passes == passes }

    /// Merge a very short tail into the preceding segment so even low frame
    /// rates have at least one video frame in every generated preview file.
    private var segmentCount: Int {
        max(1, Int((max(0, sourceDuration - 0.25) / Self.segmentLength).rounded(.up)))
    }

    init() {
        playback.onTime = { [weak self] in
            guard let self else { return }
            present()
            playback.warmNextSegment { media(at: $0) }
        }
        playback.onEnd = { [weak self] end in
            guard let self else { return }
            seek(to: end >= sourceDuration - 0.001 ? 0 : end)
        }
        playback.onFailure = { [weak self] url in self?.playbackFailed(url) }
    }

    deinit {
        previewTask?.cancel()
        exportTask?.cancel()
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    func select(_ preset: ThreeGPPreset) {
        var next = preset.settings
        next.timestamp = settings.timestamp
        stageSettings.removeAll()
        settings = next
        generation = preset.generation
    }

    func isSelected(_ preset: ThreeGPPreset) -> Bool {
        var match = preset.settings
        match.timestamp = settings.timestamp
        return stageSettings.isEmpty && settings == match && generation == preset.generation
    }

    func settings(for stage: Int?) -> ThreeGPSettings {
        stage.flatMap { stageSettings[$0] } ?? settings
    }

    func setSettings(_ next: ThreeGPSettings, for stage: Int?) {
        if let stage {
            stageSettings[stage] = next
        } else {
            settings = next
        }
    }

    func clearSettings(for stage: Int) {
        stageSettings.removeValue(forKey: stage)
    }

    /// Pasted and dropped items can be temporary. Only replace the retained
    /// original after ffprobe has accepted the new clip.
    func load(_ url: URL, name: String, copySource: Bool = false) async throws {
        let retained = try copySource ? importSource(url) : nil
        let sourceURL = retained?.url ?? url
        let prepared: ThreeGPDamageRenderer.Source
        do {
            prepared = try await previewRenderer.prepare(sourceURL)
        } catch {
            if let retained { try? FileManager.default.removeItem(at: retained.directory) }
            throw error
        }

        cancelRendering()
        playback.reset()
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        scratch = retained?.directory
        source = prepared
        self.sourceURL = sourceURL
        self.name = name
        sourceSize = CGSize(width: prepared.width, height: prepared.height)
        sourceDuration = prepared.duration
        output = nil
        previews.removeAll()
        previousPreviews.removeAll()
        failedPlayback.removeAll()
        scheduledPasses = []
        showingOriginal = false
        status = name
        if active {
            playback.begin()
            playback.setPlaying(true)
            present(at: 0)
            schedule()
        }
    }

    func activate() {
        active = true
        playback.begin()
        if source != nil {
            playback.setPlaying(true)
            present(at: playback.position)
            schedule()
        }
        Task { [weak self, capabilityProbe] in
            if let codecs = try? await capabilityProbe.availableAudioCodecs() {
                self?.audioCodecs = codecs
            }
        }
    }

    func deactivate() {
        active = false
        cancelRendering()
        playback.stop()
    }

    func togglePlayback() {
        guard sourceURL != nil else { return }
        playback.setPlaying(!playback.playing)
        if playback.playing { present() }
    }

    func beginScrubbing() { playback.beginScrubbing() }
    func endScrubbing() { playback.endScrubbing() }

    func seek(to seconds: Double, prioritize: Bool = true) {
        guard seconds.isFinite, sourceDuration > 0 else { return }
        let target = max(0, min(seconds, sourceDuration - 0.001))
        present(at: target)
        if prioritize, !showingOriginal { startPreview(prioritizing: target) }
    }

    private func importSource(_ url: URL) throws -> (url: URL, directory: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnaLine-3GP-source-(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let destination = directory.appendingPathComponent("source." + ext)
            try FileManager.default.copyItem(at: url, to: destination)
            return (destination, directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func export() {
        guard canExport, let output else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "3gp") ?? .movie]
        let stem = (name as NSString).deletingPathExtension
        panel.nameFieldStringValue = String(format: "%@-G%02d.3gp", stem, output.generation)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: output.url, options: .mappedIfSafe)
            try data.write(to: url, options: .atomic)
            status = L("3GP exported") + " · " + url.lastPathComponent
        } catch {
            status = L("Export failed:") + " " + error.localizedDescription
        }
    }

    private func schedule() {
        guard active, source != nil else { return }
        let passes = passes
        if scheduledPasses != passes {
            cancelRendering()
            scheduledPasses = passes
            if !previews.isEmpty { previousPreviews = previews }
            previews.removeAll()
            previewFailed = false
        }
        if hasCurrentOutput {
            updateBufferDisplay()
            present()
            return
        }
        status = name + " · " + String(format: L("Transcode %d"), passes.count)
        rendering = true
        updateBufferDisplay()
        if segmentCount == 1 || previewFailed || !previews.isEmpty {
            startFullRender()
        }
        startPreview()
    }

    private func cancelRendering() {
        revision += 1
        previewTask?.cancel()
        exportTask?.cancel()
        previewTask = nil
        exportTask = nil
        renderingIndex = nil
        rendering = false
    }

    private func startPreview(prioritizing target: Double? = nil) {
        guard active, rendering, !previewFailed, segmentCount > 1,
              previews.count < segmentCount, let source else { return }
        if previewTask != nil {
            guard let target else { return }
            let index = segmentIndex(at: target)
            guard previews[index] == nil, renderingIndex != index else { return }
            previewTask?.cancel()
        }
        let revision = revision
        let passes = scheduledPasses
        renderingIndex = nil
        previewTask = Task { [weak self, previewRenderer] in
            do {
                // Coalesce edits from sliders; dragging the playhead into an
                // unbuffered range bypasses the edit debounce.
                if target == nil { try await Task.sleep(for: .milliseconds(65)) }
                var priority = target
                while let job = self?.nextPreview(near: priority) {
                    try Task.checkCancellation()
                    let preview = try await previewRenderer.renderPreview(source, range: job.range, passes: passes)
                    try Task.checkCancellation()
                    guard let self, self.revision == revision else { return }
                    priority = nil
                    previews[job.index] = preview
                    updateBufferDisplay()
                    present()
                    startFullRender()
                }
            } catch {
                guard !Task.isCancelled, let self, self.revision == revision else { return }
                previewFailed = true
                startFullRender()
            }
            guard !Task.isCancelled, let self, self.revision == revision else { return }
            renderingIndex = nil
            previewTask = nil
        }
    }

    private func nextPreview(near target: Double?) -> (index: Int, range: Range<Double>)? {
        let current = segmentIndex(at: target ?? playback.position)
        let missing = (current..<segmentCount).first { previews[$0] == nil }
            ?? (0..<current).reversed().first { previews[$0] == nil }
        guard let index = missing else { return nil }
        renderingIndex = index
        let start = Double(index) * Self.segmentLength
        let end = index + 1 == segmentCount ? sourceDuration : start + Self.segmentLength
        return (index, start..<end)
    }

    private func segmentIndex(at time: Double) -> Int {
        min(segmentCount - 1, max(0, Int(time / Self.segmentLength)))
    }

    private func startFullRender() {
        guard active, rendering, exportTask == nil, let source else { return }
        let revision = revision
        let passes = scheduledPasses
        exportTask = Task { [weak self, renderer] in
            do {
                try await Task.sleep(for: .milliseconds(65))
                let file = try await renderer.render(source, passes: passes)
                try Task.checkCancellation()
                guard let self, self.revision == revision else { return }
                let attributes = try? FileManager.default.attributesOfItem(atPath: file.url.path)
                output = Output(file: file, passes: passes, bytes: attributes?[.size] as? Int)
                previewTask?.cancel()
                previewTask = nil
                renderingIndex = nil
                previews.removeAll()
                previousPreviews.removeAll()
                status = name + " · " + String(format: L("Transcode %d"), file.generation)
                updateBufferDisplay()
                present()
            } catch {
                guard !Task.isCancelled, let self, self.revision == revision else { return }
                status = L("3GP processing failed:") + " " + error.localizedDescription
            }
            guard !Task.isCancelled, let self, self.revision == revision else { return }
            exportTask = nil
            rendering = false
        }
    }

    private func updateBufferDisplay() {
        let ranges: [Range<Double>]
        if sourceDuration <= 0 {
            ranges = []
        } else if showingOriginal || (hasCurrentOutput && output.map { !failedPlayback.contains($0.file.playbackURL) } == true) {
            ranges = [0..<sourceDuration]
        } else {
            ranges = previews.sorted { $0.key < $1.key }.map(\.value)
                .filter { !failedPlayback.contains($0.url) }.map(\.range)
        }
        var merged: [Range<Double>] = []
        for range in ranges {
            if let last = merged.last, last.upperBound >= range.lowerBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        if playback.buffered != merged { playback.buffered = merged }
    }

    private func present(at target: Double? = nil) {
        guard active, sourceDuration > 0 else { return }
        let time = target ?? min(playback.position, sourceDuration - 0.001)
        if let media = media(at: time) { playback.present(media, at: target) }
    }

    private func media(at time: Double) -> ThreeGPPlaybackMedia? {
        guard let sourceURL, time >= 0, time < sourceDuration else { return nil }
        let fullRange = 0..<sourceDuration
        if !showingOriginal {
            let index = segmentIndex(at: time)
            if hasCurrentOutput, let output, !failedPlayback.contains(output.file.playbackURL) {
                return .init(file: .output(output.file), range: fullRange)
            }
            if let preview = previews[index], !failedPlayback.contains(preview.url) {
                return .init(file: .preview(preview), range: preview.range)
            }
            if let output, !failedPlayback.contains(output.file.playbackURL) {
                return .init(file: .output(output.file), range: fullRange)
            }
            if let preview = previousPreviews[index], !failedPlayback.contains(preview.url) {
                return .init(file: .preview(preview), range: preview.range)
            }
        }
        return failedPlayback.contains(sourceURL) ? nil : .init(file: .source(sourceURL), range: fullRange)
    }

    private func playbackFailed(_ url: URL) {
        failedPlayback.insert(url)
        updateBufferDisplay()
        if url == sourceURL { status = L("Unable to preview the original video") }
        present(at: playback.position)
    }
}
