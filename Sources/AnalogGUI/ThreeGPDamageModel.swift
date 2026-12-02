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
    @Published private(set) var sourceURL: URL?
    @Published private(set) var outputURL: URL?
    @Published private(set) var sourceSize: CGSize?
    @Published private(set) var sourceDuration = 0.0
    @Published private(set) var outputBytes: Int?
    @Published private(set) var rendering = false
    @Published private(set) var progress = 0.0
    @Published var status = ""
    @Published var generation = ThreeGPPreset.street.generation {
        didSet { if generation != oldValue { schedule() } }
    }
    @Published var settings = ThreeGPPreset.street.settings {
        didSet { if settings != oldValue { schedule() } }
    }
    @Published var showingOriginal = false {
        didSet { if showingOriginal != oldValue { updatePlayer(autoplay: true) } }
    }
    @Published var muted = false {
        didSet { player.isMuted = muted }
    }
    @Published private(set) var playing = false

    let player = AVQueuePlayer()

    private let renderer = ThreeGPDamageRenderer()
    private var source: ThreeGPDamageRenderer.Source?
    private var name = ""
    private var active = false
    private var task: Task<Void, Never>?
    private var looper: AVPlayerLooper?
    private var run = 0
    private var scratch: URL?

    var canExport: Bool { outputURL != nil && !rendering }

    init() {
        player.volume = 0.85
        player.actionAtItemEnd = .pause
    }

    deinit {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }

    func select(_ preset: ThreeGPPreset) {
        var next = preset.settings
        next.timestamp = settings.timestamp
        settings = next
        generation = preset.generation
    }

    func isSelected(_ preset: ThreeGPPreset) -> Bool {
        var match = preset.settings
        match.timestamp = settings.timestamp
        return settings == match && generation == preset.generation
    }

    /// `copySource` is used for dropped/pasted clips whose temporary file is
    /// deleted by the caller right after loading; the renderer and the player
    /// need a path that survives every generation and the Original toggle.
    func load(_ url: URL, name: String, copySource: Bool = false) async throws {
        let sourceURL = copySource ? try importSource(url) : url
        let source = try await renderer.prepare(sourceURL)
        self.source = source
        self.sourceURL = sourceURL
        self.name = name
        sourceSize = CGSize(width: source.width, height: source.height)
        sourceDuration = source.duration
        outputURL = nil
        outputBytes = nil
        showingOriginal = false
        status = name
        updatePlayer(autoplay: active)
        schedule()
    }

    func activate() {
        active = true
        if outputURL == nil, source != nil {
            schedule()
        } else {
            updatePlayer(autoplay: true)
        }
    }

    func deactivate() {
        active = false
        task?.cancel()
        task = nil
        run += 1
        rendering = false
        player.pause()
        playing = false
    }

    func togglePlayback() {
        guard sourceURL != nil else { return }
        if playing {
            player.pause()
            playing = false
        } else {
            player.play()
            playing = true
        }
    }

    private func importSource(_ url: URL) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AnaLine-3GP-source-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let destination = directory.appendingPathComponent("source." + ext)
            try FileManager.default.copyItem(at: url, to: destination)
            if let scratch { try? FileManager.default.removeItem(at: scratch) }
            scratch = directory
            return destination
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    func export() {
        guard canExport, let outputURL else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "3gp") ?? .movie]
        let stem = (name as NSString).deletingPathExtension
        panel.nameFieldStringValue = String(format: "%@-G%02d.3gp", stem, generation)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            try FileManager.default.copyItem(at: outputURL, to: url)
            status = L("3GP exported") + " · " + url.lastPathComponent
        } catch {
            status = L("Export failed:") + " " + error.localizedDescription
        }
    }

    private func schedule() {
        task?.cancel()
        guard active, let source else { return }
        run += 1
        let run = run
        rendering = true
        progress = 0
        status = L("Re-encoding 3GP…")
        let settings = settings, generation = generation
        task = Task {
            do {
                try await Task.sleep(for: .milliseconds(250))
                let output = try await renderer.render(source, settings: settings, generation: generation) { fraction in
                    Task { @MainActor in
                        guard self.rendering, self.run == run else { return }
                        self.progress = fraction
                    }
                }
                try Task.checkCancellation()
                guard run == self.run else { return }
                outputURL = output.url
                if let attributes = try? FileManager.default.attributesOfItem(atPath: output.url.path) {
                    outputBytes = attributes[.size] as? Int
                }
                status = name + " · " + String(format: L("Transcode %d"), output.generation)
                updatePlayer(autoplay: active && !showingOriginal)
            } catch {
                guard !Task.isCancelled, run == self.run else { return }
                status = L("3GP processing failed:") + " " + error.localizedDescription
            }
            guard run == self.run else { return }
            rendering = false
        }
    }

    private func updatePlayer(autoplay: Bool) {
        let url = (showingOriginal ? sourceURL : outputURL) ?? sourceURL
        guard let url else {
            player.removeAllItems()
            looper = nil
            return
        }
        let item = AVPlayerItem(url: url)
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = muted
        if autoplay && active {
            player.play()
            playing = true
        } else {
            player.pause()
            playing = false
        }
    }
}
