import SwiftUI
import AppKit
import Darwin
import UniformTypeIdentifiers
import AnalogCore

// MARK: - Benchmark Model & Host Telemetry

enum RadioBenchmarkPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case quick
    case standard
    case soak

    var id: String { rawValue }

    var title: String {
        switch self {
        case .quick: return L("Quick (~1s)")
        case .standard: return L("Standard (~3s)")
        case .soak: return L("Soak (~10s)")
        }
    }

    var narrowbandBlocks: Int {
        switch self {
        case .quick: return 48
        case .standard: return 140
        case .soak: return 450
        }
    }

    var widebandFrames: Int {
        switch self {
        case .quick: return 60
        case .standard: return 180
        case .soak: return 500
        }
    }

    var tvFrames: Int {
        switch self {
        case .quick: return 20
        case .standard: return 50
        case .soak: return 150
        }
    }
}

enum RadioBenchmarkCaseID: String, CaseIterable, Identifiable, Codable, Sendable {
    case narrowbandBaseline
    case fullMixerLoad
    case widebandPanorama
    case terrestrialTVFast
    case terrestrialTVInject
    case combinedStress
    case currentScene

    var id: String { rawValue }

    static let suiteCases: [RadioBenchmarkCaseID] = [
        .narrowbandBaseline,
        .fullMixerLoad,
        .widebandPanorama,
        .terrestrialTVFast,
        .terrestrialTVInject,
        .combinedStress
    ]

    var title: String {
        switch self {
        case .narrowbandBaseline: return L("Narrowband Baseline")
        case .fullMixerLoad: return L("Full Mixer Load")
        case .widebandPanorama: return L("Wideband Panorama")
        case .terrestrialTVFast: return L("Terrestrial TV Pipeline")
        case .terrestrialTVInject: return L("TV + Co-Channel Injection")
        case .combinedStress: return L("Combined Extreme Stress")
        case .currentScene: return L("Current Scene")
        }
    }

    var detail: String {
        switch self {
        case .narrowbandBaseline: return "4 TX (AM/FM/USB/CW) · 2 RX · 768 kHz"
        case .fullMixerLoad: return "16 TX (Analog+Digital) · 4 RX · 8 JAM · 2D · Probe"
        case .widebandPanorama: return "1.8–3000 MHz Log Sweep · 16 TX · 8 JAM · 2 TVT"
        case .terrestrialTVFast: return "PAL-D/K · TVFramePipeline (3-Stage Overlapped)"
        case .terrestrialTVInject: return "PAL-D/K · Pipeline + Live 768k→17.7M RF Mixing"
        case .combinedStress: return "Parallel 16 TX / 4 RX / 8 JAM + 2× TVR (PAL+NTSC)"
        case .currentScene: return L("Snapshot of active Radio Scene configuration")
        }
    }

    var budgetMS: Double {
        switch self {
        case .narrowbandBaseline, .fullMixerLoad, .combinedStress, .currentScene:
            return 1024.0 / 48_000.0 * 1000.0 // 21.333 ms
        case .widebandPanorama:
            return 1000.0 / 60.0 // 16.667 ms
        case .terrestrialTVFast, .terrestrialTVInject:
            return 40.0 // PAL 25 fps
        }
    }

    var unitLabel: String {
        switch self {
        case .narrowbandBaseline, .fullMixerLoad, .combinedStress, .currentScene: return "block"
        case .widebandPanorama, .terrestrialTVFast, .terrestrialTVInject: return "frame"
        }
    }
}

enum RadioBenchmarkVerdict: String, Codable, Sendable {
    case pass = "PASS"
    case warn = "WARN"
    case over = "OVER"

    var color: Color {
        switch self {
        case .pass: return Color(red: 0.30, green: 0.86, blue: 0.48)
        case .warn: return Color(red: 0.96, green: 0.72, blue: 0.24)
        case .over: return Color(red: 0.96, green: 0.34, blue: 0.34)
        }
    }
}

struct RadioBenchmarkHostInfo: Codable, Sendable {
    let cpuBrand: String
    let logicalCores: Int
    let memoryGB: Int
    let osVersion: String
    let buildConfiguration: String
    let buildID: String
    let isDebugBuild: Bool

    static func current() -> RadioBenchmarkHostInfo {
        var length = 0
        var cpu = "Apple Silicon"
        if sysctlbyname("machdep.cpu.brand_string", nil, &length, nil, 0) == 0, length > 1 {
            var buffer = [UInt8](repeating: 0, count: length)
            if buffer.withUnsafeMutableBytes({ sysctlbyname("machdep.cpu.brand_string", $0.baseAddress, &length, nil, 0) }) == 0 {
                let trimmed = buffer.prefix { $0 != 0 }
                let str = String(decoding: trimmed, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if !str.isEmpty { cpu = str }
            }
        }
        let info = ProcessInfo.processInfo
        let memGB = Int((Double(info.physicalMemory) / 1_073_741_824.0).rounded())
        let osVer = info.operatingSystemVersion
        let osStr = "macOS \(osVer.majorVersion).\(osVer.minorVersion).\(osVer.patchVersion)"
        let plist = Bundle.main.infoDictionary
        let buildID = (plist?["CFBundleVersion"] as? String) ?? "dev"
        #if DEBUG
        let cfg = "Debug"
        let isDebug = true
        #else
        let cfg = (plist?["AnaLineBuildConfiguration"] as? String)?.capitalized ?? "Release"
        let isDebug = false
        #endif
        return RadioBenchmarkHostInfo(
            cpuBrand: cpu,
            logicalCores: info.processorCount,
            memoryGB: memGB,
            osVersion: osStr,
            buildConfiguration: cfg,
            buildID: buildID,
            isDebugBuild: isDebug
        )
    }
}

struct RadioBenchmarkResult: Identifiable, Codable, Sendable {
    let id: RadioBenchmarkCaseID
    let title: String
    let subtitle: String
    let budgetMS: Double
    let samplesMS: [Double]
    let meanMS: Double
    let p50MS: Double
    let p95MS: Double
    let p99MS: Double
    let maxMS: Double
    let realtimeMultiplier: Double
    let budgetPercent: Double
    let verdict: RadioBenchmarkVerdict
    let extraNote: String?

    init(id: RadioBenchmarkCaseID, subtitle: String? = nil, budgetMS: Double? = nil, samplesMS: [Double], extraNote: String? = nil) {
        self.id = id
        self.title = id.title
        self.subtitle = subtitle ?? id.detail
        let budget = budgetMS ?? id.budgetMS
        self.budgetMS = budget
        self.samplesMS = samplesMS
        let sorted = samplesMS.sorted()
        let count = max(1, sorted.count)
        let mean = samplesMS.reduce(0, +) / Double(count)
        func pct(_ p: Double) -> Double {
            guard !sorted.isEmpty else { return 0 }
            let idx = min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * p).rounded())))
            return sorted[idx]
        }
        self.meanMS = mean
        self.p50MS = pct(0.50)
        self.p95MS = pct(0.95)
        self.p99MS = pct(0.99)
        self.maxMS = sorted.last ?? 0
        self.realtimeMultiplier = mean > 1e-6 ? budget / mean : 999
        self.budgetPercent = budget > 1e-6 ? (mean / budget) * 100.0 : 0
        if p95MS > budget {
            self.verdict = .over
        } else if mean > budget * 0.72 || p95MS > budget * 0.90 {
            self.verdict = .warn
        } else {
            self.verdict = .pass
        }
        self.extraNote = extraNote
    }
}

struct RadioBenchmarkReport: Codable, Sendable {
    let generatedAtISO8601: String
    let preset: RadioBenchmarkPreset
    let host: RadioBenchmarkHostInfo
    let rfIndex: Int
    let results: [RadioBenchmarkResult]
}

// MARK: - Benchmark Execution Engine

@MainActor
final class RadioBenchmarkRunner: ObservableObject {
    @Published var preset: RadioBenchmarkPreset = .standard
    @Published var isRunning = false
    @Published var activeCase: RadioBenchmarkCaseID?
    @Published var progress: Double = 0
    @Published var liveSamplesMS: [Double] = []
    @Published var liveBudgetMS: Double = 21.333
    @Published var results: [RadioBenchmarkCaseID: RadioBenchmarkResult] = [:]
    @Published var selectedCase: RadioBenchmarkCaseID?
    @Published var statusText: String = L("Ready to run Radio & TV DSP benchmark.")
    @Published var copiedToast = false

    let host = RadioBenchmarkHostInfo.current()
    private var runTask: Task<Void, Never>?

    var orderedDisplayCases: [RadioBenchmarkCaseID] {
        var list = RadioBenchmarkCaseID.suiteCases
        if results[.currentScene] != nil || activeCase == .currentScene {
            list.append(.currentScene)
        }
        return list
    }

    var rfIndex: Int {
        let suite = RadioBenchmarkCaseID.suiteCases.compactMap { results[$0] }
        guard !suite.isEmpty else { return 0 }
        let geo = exp(suite.map { log(max(0.1, $0.realtimeMultiplier)) }.reduce(0, +) / Double(suite.count))
        return Int((geo * 100.0).rounded())
    }

    func cancel() {
        runTask?.cancel()
        runTask = nil
        isRunning = false
        activeCase = nil
        statusText = L("Benchmark cancelled.")
    }

    func runFullSuite() {
        cancel()
        let selectedPreset = preset
        results.removeAll()
        selectedCase = nil
        liveSamplesMS = []
        isRunning = true
        progress = 0

        runTask = Task { [weak self] in
            guard let self else { return }
            let cases = RadioBenchmarkCaseID.suiteCases
            for (idx, item) in cases.enumerated() {
                if Task.isCancelled { break }
                self.activeCase = item
                self.selectedCase = item
                self.liveSamplesMS = []
                self.liveBudgetMS = item.budgetMS
                self.statusText = String(format: L("Running %@ (%d/%d)…"), item.title, idx + 1, cases.count)
                do {
                    let res = try await self.executeCase(item, preset: selectedPreset, customSettings: nil) { [weak self] sample, frac in
                        Task { @MainActor [weak self] in
                            guard let self, self.activeCase == item else { return }
                            self.liveSamplesMS.append(sample)
                            self.progress = (Double(idx) + frac) / Double(cases.count)
                        }
                    }
                    if Task.isCancelled { break }
                    self.results[item] = res
                    self.liveSamplesMS = res.samplesMS
                } catch is CancellationError {
                    break
                } catch {
                    self.statusText = "\(item.title): \(error.localizedDescription)"
                }
            }
            if !Task.isCancelled {
                self.progress = 1.0
                self.activeCase = nil
                self.isRunning = false
                self.statusText = String(format: L("Benchmark complete · AnaLine RF Index: %d"), self.rfIndex)
            }
        }
    }

    func runCurrentScene(settings: RadioSceneSettings) {
        cancel()
        let selectedPreset = preset
        isRunning = true
        activeCase = .currentScene
        selectedCase = .currentScene
        liveSamplesMS = []
        liveBudgetMS = RadioBenchmarkCaseID.currentScene.budgetMS
        progress = 0
        statusText = L("Benchmarking current Radio Scene configuration…")

        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                let res = try await self.executeCase(.currentScene, preset: selectedPreset, customSettings: settings) { [weak self] sample, frac in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeCase == .currentScene else { return }
                        self.liveSamplesMS.append(sample)
                        self.progress = frac
                    }
                }
                if !Task.isCancelled {
                    self.results[.currentScene] = res
                    self.liveSamplesMS = res.samplesMS
                    self.progress = 1.0
                    self.activeCase = nil
                    self.isRunning = false
                    self.statusText = String(format: L("Current Scene: %.2f ms mean (%.1f× RT)"), res.meanMS, res.realtimeMultiplier)
                }
            } catch is CancellationError {
                // Cancelled cleanly
            } catch {
                self.activeCase = nil
                self.isRunning = false
                self.statusText = error.localizedDescription
            }
        }
    }

    func buildReport() -> RadioBenchmarkReport {
        let fmt = ISO8601DateFormatter()
        let ordered = orderedDisplayCases.compactMap { results[$0] }
        return RadioBenchmarkReport(
            generatedAtISO8601: fmt.string(from: Date()),
            preset: preset,
            host: host,
            rfIndex: rfIndex,
            results: ordered
        )
    }

    func markdownReport() -> String {
        let rep = buildReport()
        var lines: [String] = [
            "### AnaLine Radio & TV Benchmark (`\(rep.preset.rawValue)`)",
            "- **Host**: \(rep.host.cpuBrand) (\(rep.host.logicalCores) cores, \(rep.host.memoryGB) GB RAM) · \(rep.host.osVersion)",
            "- **Build**: `\(rep.host.buildConfiguration)` (`\(rep.host.buildID)`) · **RF Index**: `\(rep.rfIndex)`",
            "",
            "| Benchmark | Mean | P95 | Max | Budget | Speed | Status |",
            "| --- | ---: | ---: | ---: | ---: | ---: | :---: |"
        ]
        for r in rep.results {
            let note = r.extraNote.map { " (\($0))" } ?? ""
            lines.append(String(
                format: "| %@%@ | %.2f ms | %.2f ms | %.2f ms | %.2f ms | %.1f× RT | **%@** |",
                r.title, note, r.meanMS, r.p95MS, r.maxMS, r.budgetMS, r.realtimeMultiplier, r.verdict.rawValue
            ))
        }
        return lines.joined(separator: "\n")
    }

    func copyMarkdown() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(markdownReport(), forType: .string)
        copiedToast = true
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            copiedToast = false
        }
    }

    func exportJSON() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "AnaLine-Benchmark-\(host.buildID).json"
        if panel.runModal() == .OK, let url = panel.url {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(buildReport()) {
                try? data.write(to: url, options: .atomic)
                statusText = String(format: L("Exported JSON report to %@"), url.lastPathComponent)
            }
        }
    }

    // MARK: - Isolated Background Workers

    private nonisolated func executeCase(
        _ id: RadioBenchmarkCaseID,
        preset: RadioBenchmarkPreset,
        customSettings: RadioSceneSettings?,
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> RadioBenchmarkResult {
        try await Task.detached(priority: .userInitiated) {
            switch id {
            case .narrowbandBaseline:
                let scene = Self.makeBaselineScene()
                return try Self.runNarrowband(id: id, settings: scene, blocks: preset.narrowbandBlocks, onSample: onSample)

            case .fullMixerLoad:
                let scene = Self.makeFullMixerScene()
                return try Self.runNarrowband(id: id, settings: scene, blocks: preset.narrowbandBlocks, onSample: onSample)

            case .widebandPanorama:
                let scene = Self.makeFullMixerScene(withTV: true)
                return try Self.runWideband(settings: scene, frames: preset.widebandFrames, onSample: onSample)

            case .terrestrialTVFast:
                return try Self.runTerrestrialTV(id: id, withInjection: false, frames: preset.tvFrames, onSample: onSample)

            case .terrestrialTVInject:
                return try Self.runTerrestrialTV(id: id, withInjection: true, frames: preset.tvFrames, onSample: onSample)

            case .combinedStress:
                return try await Self.runCombinedStress(preset: preset, onSample: onSample)

            case .currentScene:
                let scene = customSettings ?? RadioSceneSettings.defaultScene()
                let onTX = scene.transmitters.filter(\.enabled).count
                let onJAM = scene.interferers.filter(\.enabled).count
                let sub = "\(onTX) TX · \(scene.receivers.count) RX · \(onJAM) JAM · \(scene.tvReceivers.count) TVR"
                return try Self.runNarrowband(id: id, subtitle: sub, settings: scene, blocks: preset.narrowbandBlocks, onSample: onSample)
            }
        }.value
    }

    private nonisolated static func makeBaselineScene() -> RadioSceneSettings {
        var s = RadioSceneSettings.defaultScene()
        let modes: [RadioSceneMode] = [.am, .fm, .usb, .cw]
        for i in s.transmitters.indices {
            s.transmitters[i].enabled = i < 4
            if i < 4 { s.transmitters[i].mode = modes[i] }
        }
        s.interferers = []
        return s
    }

    private nonisolated static func makeFullMixerScene(withTV: Bool = false) -> RadioSceneSettings {
        var s = RadioSceneSettings.defaultScene()
        let modes: [RadioSceneMode] = [
            .am, .fm, .wfm, .usb, .lsb, .cw, .rtty, .psk31,
            .ft8, .aprs, .pocsag, .c4fm, .lora, .sstv, .dsbsc, .pm
        ]
        for i in s.transmitters.indices {
            s.transmitters[i].enabled = true
            s.transmitters[i].mode = modes[i % modes.count]
        }
        while s.receivers.count < RadioSceneSettings.receiverSlots {
            var rx = RadioSceneRX()
            rx.tuningHz = s.transmitters[s.receivers.count].carrierHz
            rx.mode = modes[s.receivers.count % modes.count]
            s.receivers.append(rx)
        }
        let jamKinds = Array(RadioInterfererKind.allCases.prefix(RadioSceneSettings.interfererSlots))
        s.interferers = jamKinds.enumerated().map { idx, kind in
            var j = RadioSceneInterferer()
            j.kind = kind
            j.enabled = true
            j.carrierHz = 99_760_000 + Double(idx) * 60_000
            return j
        }
        s.propagation.dimension = .twoD
        s.propagation.ridgeEnabled = true
        s.propagation.weather.enabled = true
        s.propagation.weather.rainMMHour = 8
        s.panoramaProbe.enabled = true
        if withTV {
            var tv1 = RadioSceneTVTX()
            tv1.system = .palDK
            tv1.carrierHz = 495_250_000
            tv1.enabled = true
            var tv2 = RadioSceneTVTX()
            tv2.system = .ntscM
            tv2.carrierHz = 175_250_000
            tv2.enabled = true
            s.tvTransmitters = [tv1, tv2]
        }
        return s
    }

    private nonisolated static func runNarrowband(
        id: RadioBenchmarkCaseID,
        subtitle: String? = nil,
        settings: RadioSceneSettings,
        blocks: Int,
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) throws -> RadioBenchmarkResult {
        var engine = RadioSceneEngine(audioCursor: 0)
        let blockSize = 1024
        var inputs: [UUID: [Float]] = [:]
        var rightInputs: [UUID: [Float]] = [:]
        let tone = (0..<blockSize).map { Float(0.22 * sin(2.0 * .pi * 660.0 * Double($0) / 48_000.0)) }
        let keying = (0..<blockSize).map { Float(($0 / 128) % 2) }
        for tx in settings.transmitters where tx.enabled {
            if tx.mode == .cw || tx.mode == .rtty {
                inputs[tx.id] = keying
            } else if !tx.parameters.usesNativeAmateur(tx.mode) {
                inputs[tx.id] = tone
                if tx.mode == .wfm { rightInputs[tx.id] = tone }
            }
        }
        // Warm-up 4 blocks
        for _ in 0..<4 {
            try Task.checkCancellation()
            _ = try engine.process(inputs, rightInputs: rightInputs, count: blockSize, settings: settings, measure: true)
        }
        var samples: [Double] = []
        samples.reserveCapacity(blocks)
        for i in 0..<blocks {
            try Task.checkCancellation()
            let t0 = ContinuousClock.now
            _ = try engine.process(inputs, rightInputs: rightInputs, count: blockSize, settings: settings, measure: i % 2 == 0)
            let d = t0.duration(to: .now).components
            let ms = Double(d.seconds) * 1000.0 + Double(d.attoseconds) / 1e15
            samples.append(ms)
            onSample(ms, Double(i + 1) / Double(blocks))
        }
        return RadioBenchmarkResult(id: id, subtitle: subtitle, samplesMS: samples)
    }

    private nonisolated static func runWideband(
        settings: RadioSceneSettings,
        frames: Int,
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) throws -> RadioBenchmarkResult {
        let observer = RadioLocalWidebandSynthesizer.Observer(xKm: 0, yKm: 0, heightM: 15, gainDB: 0, antenna: nil)
        // Warm-up
        for _ in 0..<4 {
            try Task.checkCancellation()
            _ = RadioLocalWidebandSynthesizer.synthesize(settings: settings, soloedTX: [], observer: observer, centerHz: 100_000_000, spanHz: 200_000_000, time: 0, bins: 1024)
        }
        var samples: [Double] = []
        samples.reserveCapacity(frames)
        for i in 0..<frames {
            try Task.checkCancellation()
            let frac = Double(i) / Double(max(1, frames - 1))
            let spanHz = 768_000.0 * pow(2_998_200_000.0 / 768_000.0, frac)
            let centerHz = 100_000_000.0 + frac * 400_000_000.0
            let t0 = ContinuousClock.now
            _ = RadioLocalWidebandSynthesizer.synthesize(settings: settings, soloedTX: [], observer: observer, centerHz: centerHz, spanHz: spanHz, time: Double(i) / 60.0, bins: 1024)
            let d = t0.duration(to: .now).components
            let ms = Double(d.seconds) * 1000.0 + Double(d.attoseconds) / 1e15
            samples.append(ms)
            onSample(ms, Double(i + 1) / Double(frames))
        }
        return RadioBenchmarkResult(id: .widebandPanorama, samplesMS: samples)
    }

    private nonisolated static func runTerrestrialTV(
        id: RadioBenchmarkCaseID,
        withInjection: Bool,
        frames: Int,
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) throws -> RadioBenchmarkResult {
        var scene = RadioSceneSettings.defaultScene()
        var tvTX = RadioSceneTVTX()
        tvTX.system = .palDK
        tvTX.carrierHz = 495_250_000
        tvTX.enabled = true
        var tvRX = RadioSceneTVRX()
        tvRX.system = .palDK
        tvRX.tuningHz = 495_250_000
        let tvRXFixed = tvRX
        let tvTXFixed = tvTX
        scene.tvTransmitters = [tvTXFixed]
        scene.tvReceivers = [tvRXFixed]
        if withInjection {
            var jam = RadioSceneInterferer()
            jam.kind = .pulseRadar
            jam.enabled = true
            jam.carrierHz = 497_000_000
            jam.bandwidthHz = 200_000
            scene.interferers = [jam]
            scene.transmitters[0].enabled = true
            scene.transmitters[0].carrierHz = 496_200_000
        }
        let link = RadioTVLinkEvaluator.evaluate(rx: tvRXFixed, in: scene, soloedTX: [], includeCoChannelAsAWGN: false)
        let pipeline = TVFramePipeline(system: .palDK, seed: link.settings.seed, qos: .userInteractive)
        let injector = RadioTVCoChannelInjector()
        let txSettings = link.settings
        let sceneSnap = scene
        let matchedID: UUID? = tvTXFixed.id

        func makeReq(_ idx: Int64) -> TVFrameRequest {
            let hook: (@Sendable (inout TVChannelIQ) -> Void)? = withInjection ? { @Sendable ch in
                _ = injector.inject(into: &ch, rx: tvRXFixed, matchedTXID: matchedID, visionCarrierHz: tvTXFixed.carrierHz, scene: sceneSnap, soloedTX: [])
            } : nil
            return TVFrameRequest(frameIndex: idx, settings: txSettings, injectChannelIQ: hook) { fIdx in
                let card = RadioTVFrameUtility.animatedTestCard(standard: .pal, frameIndex: fIdx)
                let comp = try TVEngine.encode(card, frameIndex: fIdx, execution: txSettings.execution, damage: txSettings.transmitter.encoder)
                return (comp, nil)
            }
        }

        // Prime pipeline
        try pipeline.submit(makeReq(0))
        if !withInjection && pipeline.allowsLookahead { try pipeline.submit(makeReq(1)) }
        _ = try pipeline.receive()
        var nextIdx: Int64 = withInjection ? 1 : 2

        var samples: [Double] = []
        samples.reserveCapacity(frames)
        for i in 0..<frames {
            try Task.checkCancellation()
            if withInjection {
                let t0 = ContinuousClock.now
                try pipeline.submit(makeReq(nextIdx))
                _ = try pipeline.receive()
                let d = t0.duration(to: .now).components
                let ms = Double(d.seconds) * 1000.0 + Double(d.attoseconds) / 1e15
                samples.append(ms)
                nextIdx += 1
                onSample(ms, Double(i + 1) / Double(frames))
            } else {
                let t0 = ContinuousClock.now
                _ = try pipeline.receive()
                let d = t0.duration(to: .now).components
                let ms = Double(d.seconds) * 1000.0 + Double(d.attoseconds) / 1e15
                samples.append(ms)
                if pipeline.allowsLookahead {
                    try pipeline.submit(makeReq(nextIdx))
                    nextIdx += 1
                }
                onSample(ms, Double(i + 1) / Double(frames))
            }
        }
        return RadioBenchmarkResult(id: id, samplesMS: samples)
    }

    private nonisolated static func runCombinedStress(
        preset: RadioBenchmarkPreset,
        onSample: @escaping @Sendable (Double, Double) -> Void
    ) async throws -> RadioBenchmarkResult {
        let nbScene = makeFullMixerScene(withTV: true)
        let tvTaskPAL = Task.detached(priority: .userInitiated) { () -> Double in
            let r = try? runTerrestrialTV(id: .terrestrialTVFast, withInjection: false, frames: preset.tvFrames) { _, _ in }
            return r?.meanMS ?? 0
        }
        let tvTaskNTSC = Task.detached(priority: .userInitiated) { () -> Double in
            let r = try? runTerrestrialTV(id: .terrestrialTVInject, withInjection: true, frames: max(12, preset.tvFrames / 2)) { _, _ in }
            return r?.meanMS ?? 0
        }
        let nbRes = try runNarrowband(id: .combinedStress, settings: nbScene, blocks: preset.narrowbandBlocks, onSample: onSample)
        let palMS = await tvTaskPAL.value
        let ntscMS = await tvTaskNTSC.value
        let note = String(format: "TV %.1f / %.1f ms", palMS, ntscMS)
        return RadioBenchmarkResult(id: .combinedStress, samplesMS: nbRes.samplesMS, extraNote: note)
    }
}

// MARK: - Benchmark Window Controller

@MainActor
final class RadioBenchmarkWindowController: NSWindowController, NSWindowDelegate {
    static let shared = RadioBenchmarkWindowController()
    private var hostingView: NSHostingView<RadioBenchmarkView>?
    private let runner = RadioBenchmarkRunner()

    init() {
        super.init(window: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(model: PreviewModel) {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        if let window {
            window.delegate = nil
            window.close()
            self.window = nil
            hostingView = nil
        }

        let host = NSHostingView(rootView: RadioBenchmarkView(model: model, runner: runner))
        host.autoresizingMask = [.width, .height]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L("AnaLine — Radio & TV Benchmark")
        window.minSize = NSSize(width: 720, height: 520)
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.center()
        window.delegate = self

        self.window = window
        self.hostingView = host
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        runner.cancel()
        window?.delegate = nil
        window = nil
        hostingView = nil
    }
}

// MARK: - Benchmark Instrument UI

@MainActor
private struct RadioBenchmarkView: View {
    let model: PreviewModel
    @ObservedObject var runner: RadioBenchmarkRunner
    private let accent = EditingTool.radio.logoAccentColor

    private var displayedTrace: (title: String, samples: [Double], budget: Double) {
        if let active = runner.activeCase {
            return (active.title, runner.liveSamplesMS, runner.liveBudgetMS)
        }
        if let sel = runner.selectedCase, let res = runner.results[sel] {
            return (res.title, res.samplesMS, res.budgetMS)
        }
        if let first = runner.orderedDisplayCases.compactMap({ runner.results[$0] }).first {
            return (first.title, first.samplesMS, first.budgetMS)
        }
        return (L("Latency Trace"), [], 21.333)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top Header: Host Info + Preset + Controls
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(accent)
                        Text(L("RADIO & TV BENCHMARK"))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.ink)
                        if runner.host.isDebugBuild {
                            Text("DEBUG BUILD")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Color.orange)
                        }
                    }
                    Text("\(runner.host.cpuBrand) · \(runner.host.logicalCores) Cores · \(runner.host.memoryGB) GB · \(runner.host.osVersion) · \(runner.host.buildConfiguration) (\(runner.host.buildID))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Picker("", selection: $runner.preset) {
                    ForEach(RadioBenchmarkPreset.allCases) { p in
                        Text(p.title).tag(p)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 248)
                .disabled(runner.isRunning)

                if runner.isRunning {
                    Button {
                        runner.cancel()
                    } label: {
                        Label(L("Stop"), systemImage: "stop.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(Color.red.opacity(0.85))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        runner.runCurrentScene(settings: model.radio.effectiveSettings)
                    } label: {
                        Label(L("Current Scene"), systemImage: "waveform.path.ecg")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(TVPropagationPalette.panel)
                            .foregroundStyle(TVPropagationPalette.ink)
                            .overlay(Rectangle().stroke(.white.opacity(0.18), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)

                    Button {
                        runner.runFullSuite()
                    } label: {
                        Label(L("Run Suite"), systemImage: "play.fill")
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(accent)
                            .foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Progress bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.06))
                    Rectangle().fill(accent).frame(width: geo.size.width * CGFloat(min(1, max(0, runner.progress))))
                }
            }
            .frame(height: 3)

            // Live / Selected Latency Trace Canvas
            let trace = displayedTrace
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(trace.title.uppercased())
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(accent)
                    Spacer()
                    Text(String(format: L("Budget: %.2f ms · Samples: %d"), trace.budget, trace.samples.count))
                        .font(.system(size: 9, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                Canvas { context, size in
                    drawLatencyTrace(context: &context, size: size, samples: trace.samples, budget: trace.budget)
                }
                .frame(height: 132)
                .background(Color.black.opacity(0.85))
                .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.75))
            }

            // Benchmark Results Table
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(L("BENCHMARK")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("UTILIZATION")).frame(width: 120, alignment: .leading)
                    Text("MEAN").frame(width: 64, alignment: .trailing)
                    Text("P95").frame(width: 64, alignment: .trailing)
                    Text("MAX").frame(width: 64, alignment: .trailing)
                    Text("SPEED").frame(width: 64, alignment: .trailing)
                    Text(L("STATUS")).frame(width: 54, alignment: .center)
                }
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.white.opacity(0.04))

                Divider().opacity(0.15)

                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(runner.orderedDisplayCases) { item in
                            benchmarkRow(item)
                            Divider().opacity(0.1)
                        }
                    }
                }
            }
            .background(TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.75))

            // Footer: RF Index + Status + Export Buttons
            HStack(spacing: 10) {
                if runner.rfIndex > 0 {
                    HStack(spacing: 5) {
                        Text("RF INDEX")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Text("\(runner.rfIndex)")
                            .font(.system(size: 14, weight: .bold, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(accent)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(accent.opacity(0.12))
                    .overlay(Rectangle().stroke(accent.opacity(0.45), lineWidth: 0.75))
                }

                Text(runner.copiedToast ? L("Copied Markdown report to clipboard.") : runner.statusText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(runner.copiedToast ? Color.green : TVPropagationPalette.muted)
                    .lineLimit(1)

                Spacer()

                Button {
                    runner.copyMarkdown()
                } label: {
                    Label(L("Copy Markdown"), systemImage: "doc.on.doc")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(TVPropagationPalette.panel)
                        .foregroundStyle(TVPropagationPalette.ink)
                        .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .disabled(runner.results.isEmpty || runner.isRunning)

                Button {
                    runner.exportJSON()
                } label: {
                    Label(L("Export JSON…"), systemImage: "square.and.arrow.up")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(TVPropagationPalette.panel)
                        .foregroundStyle(TVPropagationPalette.ink)
                        .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .disabled(runner.results.isEmpty || runner.isRunning)
            }
        }
        .padding(14)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func benchmarkRow(_ item: RadioBenchmarkCaseID) -> some View {
        let res = runner.results[item]
        let isRunning = runner.activeCase == item
        let isSelected = runner.selectedCase == item
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.ink)
                    if let note = res?.extraNote {
                        Text(note)
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(Color(red: 0.96, green: 0.72, blue: 0.24))
                    }
                }
                Text(res?.subtitle ?? item.detail)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Horizontal budget utilization bar
            GeometryReader { geo in
                let pct = min(1.0, max(0, (res?.budgetPercent ?? 0) / 100.0))
                let barColor = res?.verdict.color ?? accent
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.06))
                    if isRunning {
                        Rectangle().fill(accent.opacity(0.5)).frame(width: geo.size.width * 0.35)
                    } else if res != nil {
                        Rectangle().fill(barColor.opacity(0.85)).frame(width: geo.size.width * CGFloat(pct))
                    }
                }
            }
            .frame(width: 120, height: 8)

            Group {
                Text(res.map { String(format: "%.2f ms", $0.meanMS) } ?? "—")
                    .frame(width: 64, alignment: .trailing)
                Text(res.map { String(format: "%.2f ms", $0.p95MS) } ?? "—")
                    .frame(width: 64, alignment: .trailing)
                Text(res.map { String(format: "%.2f ms", $0.maxMS) } ?? "—")
                    .frame(width: 64, alignment: .trailing)
                Text(res.map { String(format: "%.1f× RT", $0.realtimeMultiplier) } ?? "—")
                    .foregroundStyle(res?.verdict.color ?? TVPropagationPalette.muted)
                    .frame(width: 64, alignment: .trailing)
            }
            .font(.system(size: 9.5, design: .monospaced)).monospacedDigit()
            .foregroundStyle(TVPropagationPalette.ink)

            Group {
                if isRunning {
                    ProgressView().controlSize(.mini)
                } else if let v = res?.verdict {
                    Text(v.rawValue)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(v.color)
                } else {
                    Text("IDLE")
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.6))
                }
            }
            .frame(width: 54, alignment: .center)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(isSelected ? accent.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture {
            if res != nil { runner.selectedCase = item }
        }
    }

    private func drawLatencyTrace(context: inout GraphicsContext, size: CGSize, samples: [Double], budget: Double) {
        let w = size.width, h = size.height
        let padTop: CGFloat = 12, padBottom: CGFloat = 14
        let plotH = max(1, h - padTop - padBottom)
        let peakVal = max(budget * 1.25, (samples.max() ?? budget) * 1.12)

        func yFor(_ ms: Double) -> CGFloat {
            padTop + plotH * (1.0 - CGFloat(min(1, max(0, ms / peakVal))))
        }

        // Subtle horizontal grid
        for frac in [0.25, 0.5, 0.75] {
            let y = padTop + plotH * CGFloat(frac)
            var g = Path(); g.move(to: CGPoint(x: 0, y: y)); g.addLine(to: CGPoint(x: w, y: y))
            context.stroke(g, with: .color(.white.opacity(0.06)), lineWidth: 0.5)
        }

        // Budget threshold line
        let by = yFor(budget)
        var bLine = Path(); bLine.move(to: CGPoint(x: 0, y: by)); bLine.addLine(to: CGPoint(x: w, y: by))
        context.stroke(bLine, with: .color(Color.red.opacity(0.75)), style: StrokeStyle(lineWidth: 1.0, dash: [4, 3]))
        context.draw(
            Text(String(format: "BUDGET %.1f ms", budget))
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundColor(Color.red.opacity(0.85)),
            at: CGPoint(x: w - 6, y: max(8, by - 7)),
            anchor: .trailing
        )

        guard !samples.isEmpty else {
            context.draw(
                Text(L("Click 'Run Suite' or 'Current Scene' to measure real-time DSP latency"))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(TVPropagationPalette.muted),
                at: CGPoint(x: w / 2, y: h / 2),
                anchor: .center
            )
            return
        }

        let stepX = samples.count > 1 ? w / CGFloat(samples.count - 1) : w
        var line = Path()
        var fill = Path()
        for (idx, ms) in samples.enumerated() {
            let pt = CGPoint(x: CGFloat(idx) * stepX, y: yFor(ms))
            if idx == 0 {
                line.move(to: pt)
                fill.move(to: CGPoint(x: 0, y: padTop + plotH))
                fill.addLine(to: pt)
            } else {
                line.addLine(to: pt)
                fill.addLine(to: pt)
            }
        }
        fill.addLine(to: CGPoint(x: CGFloat(samples.count - 1) * stepX, y: padTop + plotH))
        fill.closeSubpath()

        context.fill(fill, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.32), accent.opacity(0.02)]),
            startPoint: CGPoint(x: 0, y: padTop),
            endPoint: CGPoint(x: 0, y: padTop + plotH)
        ))
        context.stroke(line, with: .color(accent), lineWidth: 1.35)
    }
}
