import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

enum JPEGDamagePreset: String, CaseIterable {
    case chat = "Chat attachment", forum = "Forum repost", android = "Old Android"

    var settings: JPEGDamageSettings {
        switch self {
        case .chat: .init(quality: 72, scalePercent: 96, greenDrift: false)
        case .forum: .init()
        case .android: .init(quality: 75, scalePercent: 100, greenDrift: true)
        }
    }

    var generation: Int {
        switch self {
        case .chat: 3
        case .forum: 6
        case .android: 12
        }
    }
}

@MainActor
final class JPEGDamageModel: ObservableObject {
    @Published private(set) var original: NSImage?
    @Published private(set) var copy: JPEGDamageRenderer.Copy?
    @Published private(set) var rendering = false
    @Published var status = ""
    @Published var generation = JPEGDamagePreset.forum.generation { didSet { if generation != oldValue { schedule() } } }
    @Published var settings = JPEGDamagePreset.forum.settings { didSet { if settings != oldValue { schedule() } } }

    private let renderer = JPEGDamageRenderer()
    private var source: CGImage?
    private var name = ""
    private var active = false
    private var task: Task<Void, Never>?
    var canExport: Bool { copy != nil && !rendering }

    func select(_ preset: JPEGDamagePreset) {
        var next = preset.settings
        next.watermark = settings.watermark
        settings = next
        generation = preset.generation
    }

    func isSelected(_ preset: JPEGDamagePreset) -> Bool {
        var match = preset.settings
        match.watermark = settings.watermark
        return settings == match && generation == preset.generation
    }

    func activate() {
        active = true
        if copy == nil { schedule() }
    }

    func deactivate() {
        active = false
        task?.cancel()
        if rendering { copy = nil }
        rendering = false
    }

    /// The workspace owns a single loaded image. Every mode receives it, so
    /// loading a picture anywhere (or switching modes afterwards) always
    /// refreshes this panel instead of keeping an older source around.
    func useSharedSource(_ image: NSImage, name: String) {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        setSource(cg, name: name)
    }

    private func setSource(_ cg: CGImage, name: String) {
        source = cg
        self.name = name
        original = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        copy = nil
        schedule()
    }

    private func schedule() {
        task?.cancel()
        guard active, let source else { copy = nil; return }
        rendering = true
        status = L("Recompressing JPEG…")
        let settings = settings, generation = generation
        task = Task {
            do {
                try await Task.sleep(for: .milliseconds(75))
                let result = try await renderer.render(source, settings: settings, generation: generation)
                try Task.checkCancellation()
                copy = result
                status = name + " · " + String(format: L("Generation %d"), result.generation)
            } catch {
                guard !Task.isCancelled else { return }
                copy = nil
                status = L("JPEG processing failed:") + " " + error.localizedDescription
            }
            rendering = false
        }
    }

    func export() {
        guard canExport, let copy else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        let stem = (name as NSString).deletingPathExtension
        panel.nameFieldStringValue = String(format: "%@-G%02d.jpg", stem, copy.generation)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try copy.jpeg.write(to: url, options: .atomic)
            status = L("JPEG exported") + " · " + url.lastPathComponent
        } catch {
            status = L("Export failed:") + " " + error.localizedDescription
        }
    }
}
