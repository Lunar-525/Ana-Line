import Foundation
import AppKit
import CoreGraphics
import AnalogCore
import AnalogImaging

/// Isolated per-TV-RX live display state. Updating decoded frames or sync telemetry
/// repaints only this TV receiver card without invalidating the Radio Scene mixer.
@MainActor
final class RadioSceneTVDisplay: ObservableObject {
    @Published var image: CGImage?
    @Published var reception: TerrestrialReception?
    @Published var link: RadioTVLinkReport?
    @Published var frameIndex: Int64 = 0
    @Published var fps: Double = 0
    @Published var dspMS: Double = 0
    @Published var audioEnabled: Bool = false
    @Published var loadingMessage: String?
}

/// Isolated thumbnail & metadata store for TV TX cards so media import updates only that TV TX strip.
@MainActor
final class RadioSceneTVTXPreview: ObservableObject {
    @Published var thumbnail: CGImage?
    @Published var mediaTitle: String = ""
    @Published var videoDuration: Double = 0
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
}

/// Source media owned by a single `RadioSceneTVTX`.
struct RadioSceneTVTXMedia: Sendable {
    var imagePAL: TVFrame?
    var imageNTSC: TVFrame?
    var videoURL: URL?
    var videoDuration: Double = 0
    var videoRenderer: TVRenderer?
    var title: String = ""

    func stillFrame(for standard: TVStandard) -> TVFrame? {
        standard == .pal ? imagePAL : imageNTSC
    }
}

/// Fast animated broadcast test pattern & direct CGImage rasterizer (no CRT filter).
enum RadioTVFrameUtility {
    static func animatedTestCard(standard: TVStandard, frameIndex: Int64) -> TVFrame {
        let width = standard.width
        let height = standard.height
        let barColors: [SIMD3<Float>] = [
            SIMD3(0.75, 0.75, 0.75), // White
            SIMD3(0.75, 0.75, 0.00), // Yellow
            SIMD3(0.00, 0.75, 0.75), // Cyan
            SIMD3(0.00, 0.75, 0.00), // Green
            SIMD3(0.75, 0.00, 0.75), // Magenta
            SIMD3(0.75, 0.00, 0.00), // Red
            SIMD3(0.00, 0.00, 0.75), // Blue
            SIMD3(0.05, 0.05, 0.05)  // Black
        ]
        // Precompute one horizontal scanline of color bars + one grayscale ramp row.
        var barRow = [SIMD3<Float>](repeating: .zero, count: width)
        var rampRow = [SIMD3<Float>](repeating: .zero, count: width)
        var bottomRow = [SIMD3<Float>](repeating: SIMD3(0.06, 0.06, 0.06), count: width)
        for x in 0..<width {
            barRow[x] = barColors[min(7, (x * 8) / width)]
            let g = Float(x) / Float(max(1, width - 1)) * 0.85
            rampRow[x] = SIMD3(g, g, g)
        }
        // Smooth horizontal sweep pulse along the bottom band so live frame motion & ghosts are unmistakable.
        let phase = Int((frameIndex * 14) % Int64(width))
        let pulseHalf = 22
        for dx in -pulseHalf...pulseHalf {
            let x = (phase + dx + width) % width
            let v: Float = abs(dx) < 10 ? 0.92 : 0.35
            bottomRow[x] = SIMD3(v, v, v)
        }

        let barLimit = Int(Double(height) * 0.72)
        let rampLimit = Int(Double(height) * 0.84)
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        rgb.withUnsafeMutableBufferPointer { dst in
            let base = dst.baseAddress!
            barRow.withUnsafeBufferPointer { bPtr in
                rampRow.withUnsafeBufferPointer { rPtr in
                    bottomRow.withUnsafeBufferPointer { mPtr in
                        for y in 0..<height {
                            let src: UnsafePointer<SIMD3<Float>>
                            if y < barLimit { src = bPtr.baseAddress! }
                            else if y < rampLimit { src = rPtr.baseAddress! }
                            else { src = mPtr.baseAddress! }
                            base.advanced(by: y * width).update(from: src, count: width)
                        }
                    }
                }
            }
        }
        return try! TVFrame(standard: standard, rgb: rgb)
    }

    static func testTonePCM(frameIndex: Int64, standard: TVStandard, toneHz: Double) -> [Float] {
        let count = TVSoundClock.count(frame: frameIndex, standard: standard)
        let start = TVSoundClock.offset(frame: frameIndex, standard: standard)
        let rate = Double(TVSoundClock.pcmRate)
        let step = 2.0 * Double.pi * max(100.0, toneHz) / rate
        let p0 = step * Double(start)
        var x = cos(p0), y = sin(p0)
        let c = cos(step), s = sin(step)
        var pcm = [Float](repeating: 0, count: count)
        pcm.withUnsafeMutableBufferPointer { ptr in
            let p = ptr.baseAddress!
            for n in 0..<count {
                p[n] = Float(y * 0.45)
                let nx = x * c - y * s
                y = x * s + y * c
                x = nx
                if n & 1023 == 0 {
                    let norm = hypot(x, y); x /= norm; y /= norm
                }
            }
        }
        return pcm
    }

    static func makeCGImage(from frame: TVFrame) -> CGImage? {
        let width = frame.standard.width
        let height = frame.standard.height
        let count = width * height
        var rgba = [UInt8](repeating: 255, count: count * 4)
        frame.rgb.withUnsafeBufferPointer { src in
            rgba.withUnsafeMutableBufferPointer { dst in
                let s = src.baseAddress!
                let d = dst.baseAddress!
                for k in 0..<count {
                    let px = s[k]
                    let o = k * 4
                    d[o]     = UInt8(max(0, min(255, Int((px.x * 255.0).rounded()))))
                    d[o + 1] = UInt8(max(0, min(255, Int((px.y * 255.0).rounded()))))
                    d[o + 2] = UInt8(max(0, min(255, Int((px.z * 255.0).rounded()))))
                    d[o + 3] = 255
                }
            }
        }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    static func makeTVFrame(from cgImage: CGImage, standard: TVStandard) throws -> TVFrame {
        let width = standard.width
        let height = standard.height
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw TVError.invalidFrame
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        var rgb = [SIMD3<Float>](repeating: .zero, count: width * height)
        let inv: Float = 1.0 / 255.0
        for k in 0..<(width * height) {
            let o = k * 4
            rgb[k] = SIMD3(Float(rgba[o]) * inv, Float(rgba[o + 1]) * inv, Float(rgba[o + 2]) * inv)
        }
        return try TVFrame(standard: standard, rgb: rgb)
    }
}

/// Off-main-actor worker owning a `TVUnifiedChannelEngine` and real-waveform co-channel injector for one `RadioSceneTVRX`.
private actor RadioTVRXWorker {
    private var pipeline: TVFramePipeline?
    private var pipelineSystem: TerrestrialSystem?
    private var pipelineSeed: UInt64 = 0
    private var pipelineProfile: TVChainProfile = .mobile
    private var hasLookaheadFrame: Bool = false
    private var frameCounter: Int64 = 0
    private var videoFrameIndex: Int64 = 0
    private var videoSynced: Bool = false
    private var videoSourceURL: URL?
    private var videoStandard: TVStandard?
    private let injector = RadioTVCoChannelInjector()

    func reset() {
        pipeline = nil
        pipelineSystem = nil
        hasLookaheadFrame = false
        frameCounter = 0
        videoFrameIndex = 0
        videoSynced = false
        videoSourceURL = nil
        videoStandard = nil
        injector.reset()
    }

    func markUnsynced() {
        videoSynced = false
    }

    struct Output: @unchecked Sendable {
        let image: CGImage?
        let reception: TerrestrialReception
        let link: RadioTVLinkReport
        let frameIndex: Int64
        let dspMS: Double
        let clockDriftFrames: Double
    }

    func renderNext(
        rx: RadioSceneTVRX,
        scene: RadioSceneSettings,
        soloedTX: Set<UUID>,
        media: RadioSceneTVTXMedia?,
        sceneTimeSeconds: Double,
        txStartSeconds: Double,
        isPaused: Bool,
        settleIfReset: Bool
    ) async throws -> Output {
        let started = ContinuousClock.now
        // Real co-channel waveforms are injected directly into TVChannelIQ below,
        // so keep thermal AWGN pure without double-counting co-channel stations as white snow.
        let link = RadioTVLinkEvaluator.evaluate(rx: rx, in: scene, soloedTX: soloedTX, includeCoChannelAsAWGN: false)
        let matchedTX = link.matchedTXID.flatMap { id in scene.tvTransmitters.first(where: { $0.id == id }) }
        let visionCarrierHz = matchedTX?.carrierHz ?? rx.tuningHz
        let inj = injector
        let matchedID = matchedTX?.id
        let hasInterference = inj.hasInBandSources(
            rx: rx,
            matchedTXID: matchedID,
            visionCarrierHz: visionCarrierHz,
            scene: scene,
            soloedTX: soloedTX
        )
        let injectHook: (@Sendable (inout TVChannelIQ) -> Void)? = hasInterference ? { @Sendable channel in
            _ = inj.inject(
                into: &channel,
                rx: rx,
                matchedTXID: matchedID,
                visionCarrierHz: visionCarrierHz,
                scene: scene,
                soloedTX: soloedTX
            )
        } : nil

        // Video file path: step sequentially frame-by-frame so TVRenderer never re-seeks ffmpeg
        // or resets TVFramePipeline, keeping full 25/30 fps and glitch-free audio!
        if let matchedTX,
           matchedTX.sourceKind == .video,
           let renderer = media?.videoRenderer,
           let videoURL = media?.videoURL,
           let duration = media?.videoDuration,
           duration > 0.05 {
            let std = rx.system.video
            if videoSourceURL != videoURL || videoStandard != std {
                videoSourceURL = videoURL
                videoStandard = std
                videoFrameIndex = 0
                videoSynced = false
                _ = try? await renderer.selectStandard(std)
            }
            let totalFrames = max(1, Int64((duration * std.frameRate).rounded(.down)))
            let loopDuration = Double(totalFrames) / std.frameRate
            let rawElapsed = sceneTimeSeconds - txStartSeconds
            var wrappedSec = rawElapsed.truncatingRemainder(dividingBy: loopDuration)
            if wrappedSec < 0 { wrappedSec += loopDuration }
            let exactFramePos = wrappedSec * std.frameRate
            let targetFrame = Int64(exactFramePos.rounded(.down)) % totalFrames

            let playbackTime: Double
            let clockDriftFrames: Double
            if isPaused {
                playbackTime = (Double(targetFrame) + 0.001) / std.frameRate
                videoFrameIndex = targetFrame
                videoSynced = false
                clockDriftFrames = 0
            } else {
                if !videoSynced {
                    videoFrameIndex = targetFrame
                    videoSynced = true
                } else {
                    var delta = targetFrame - videoFrameIndex
                    let half = totalFrames / 2
                    if delta > half { delta -= totalFrames }
                    else if delta < -half { delta += totalFrames }
                    // Stay sequential within ±2 frames (zero ffmpeg re-seek), snap if drifted > 2 frames (seek/stall).
                    if abs(delta) > 2 {
                        videoFrameIndex = targetFrame
                    }
                }
                let idx = videoFrameIndex % totalFrames
                playbackTime = (Double(idx) + 0.001) / std.frameRate
                videoFrameIndex = (idx + 1) % totalFrames
                var fracDrift = exactFramePos - Double(idx)
                let halfF = Double(totalFrames) * 0.5
                if fracDrift > halfF { fracDrift -= Double(totalFrames) }
                else if fracDrift < -halfF { fracDrift += Double(totalFrames) }
                clockDriftFrames = fracDrift
            }
            let preview = try await renderer.render(
                time: playbackTime,
                channel: link.settings,
                settleAfterSeek: settleIfReset,
                cable: .off,
                useGPUCable: false,
                schedule: .paced,
                includeAudio: false,
                buildOriginalImage: false,
                injectChannelIQ: injectHook
            )
            // Use the exact same frame-production timing as Terrestrial TV (excluding next-frame lookahead).
            let ms = max(0, (preview.totalSeconds - preview.prerollSeconds) * 1000.0)
            return Output(image: preview.image, reception: preview.reception, link: link, frameIndex: preview.frameIndex, dspMS: ms, clockDriftFrames: clockDriftFrames)
        }

        // Color Bars / Still Image / Off-Channel Snow path: use 3-stage overlapped TVFramePipeline
        // (same pipeline as TVRenderer!) so transmit+front-end overlap in the inter-frame gap!
        // Audio is handled by RadioSceneEngine's FM RX, so audio is nil (skips 17.734 MHz FM sound DSP).
        let needsReset = pipeline == nil
            || pipelineSystem != rx.system
            || pipelineSeed != link.settings.seed
            || pipelineProfile != link.settings.performance
            || (hasLookaheadFrame && (isPaused || injectHook != nil))
        if needsReset {
            pipeline = TVFramePipeline(
                system: rx.system,
                seed: link.settings.seed,
                qos: DispatchQoS(qosClass: .userInteractive, relativePriority: 0)
            )
            pipelineSystem = rx.system
            pipelineSeed = link.settings.seed
            pipelineProfile = link.settings.performance
            hasLookaheadFrame = false
            frameCounter = 0
        }
        guard let livePipeline = pipeline else { throw TVError.invalidSignal }

        let standard = rx.system.video
        let stillFrame: TVFrame? = (matchedTX?.sourceKind == .image) ? media?.stillFrame(for: standard) : nil
        let hasMatchedTX = matchedTX != nil
        let txSettings = link.settings

        func makeRequest(for idx: Int64, inject: (@Sendable (inout TVChannelIQ) -> Void)?) -> TVFrameRequest {
            TVFrameRequest(frameIndex: idx, settings: txSettings, injectChannelIQ: inject) { fIdx in
                let sourceFrame: TVFrame
                if hasMatchedTX {
                    sourceFrame = stillFrame ?? RadioTVFrameUtility.animatedTestCard(standard: standard, frameIndex: fIdx)
                } else {
                    sourceFrame = TVFrame.colorBars(standard)
                }
                let composite = try TVEngine.encode(
                    sourceFrame,
                    frameIndex: fIdx,
                    execution: txSettings.execution,
                    damage: txSettings.transmitter.encoder
                )
                return (composite, nil)
            }
        }

        // Settle carrier/AGC loops on initial paused render so picture locks cleanly.
        if needsReset && settleIfReset {
            for _ in 0..<2 {
                try livePipeline.submit(makeRequest(for: frameCounter, inject: injectHook))
                _ = try livePipeline.receive()
                frameCounter += 1
            }
        }

        if !hasLookaheadFrame {
            try livePipeline.submit(makeRequest(for: frameCounter, inject: injectHook))
        }
        hasLookaheadFrame = false

        let receiveStart = ContinuousClock.now
        let reception = try livePipeline.receive()
        let image = RadioTVFrameUtility.makeCGImage(from: reception.frame)
        let d = receiveStart.duration(to: .now).components
        let ms = Double(d.seconds) * 1000.0 + Double(d.attoseconds) / 1e15

        let emittedIndex = frameCounter
        frameCounter += 1

        // Paced lookahead: pre-submit next frame so its encode+transmit+front-end run during the sleep gap!
        if !isPaused && injectHook == nil && livePipeline.allowsLookahead {
            try? livePipeline.submit(makeRequest(for: frameCounter, inject: nil))
            hasLookaheadFrame = true
        }

        return Output(image: image, reception: reception, link: link, frameIndex: emittedIndex, dspMS: ms, clockDriftFrames: 0)
    }
}

/// Manages all special Terrestrial TV transmitters & receivers inside `RadioSceneModel`
/// without polluting `RadioSceneModel` with high-frequency `@Published` properties.
@MainActor
final class RadioSceneTVRuntime {
    private var displays: [UUID: RadioSceneTVDisplay] = [:]
    private var txPreviews: [UUID: RadioSceneTVTXPreview] = [:]
    private var mediaByTX: [UUID: RadioSceneTVTXMedia] = [:]
    private var workers: [UUID: RadioTVRXWorker] = [:]
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var pausedRefreshTask: Task<Void, Never>?
    private var isPlaying = false
    private var lastFrameMSByRX: [UUID: Double] = [:]

    var totalTVDSPMS: Double {
        lastFrameMSByRX.values.max() ?? 0
    }

    func display(for rxID: UUID) -> RadioSceneTVDisplay {
        if let existing = displays[rxID] { return existing }
        let fresh = RadioSceneTVDisplay()
        displays[rxID] = fresh
        return fresh
    }

    func txPreview(for txID: UUID) -> RadioSceneTVTXPreview {
        if let existing = txPreviews[txID] { return existing }
        let fresh = RadioSceneTVTXPreview()
        fresh.thumbnail = RadioTVFrameUtility.makeCGImage(from: RadioTVFrameUtility.animatedTestCard(standard: .pal, frameIndex: 0))
        txPreviews[txID] = fresh
        return fresh
    }

    func media(for txID: UUID) -> RadioSceneTVTXMedia? {
        mediaByTX[txID]
    }

    func setAudioEnabled(_ enabled: Bool, for rxID: UUID, model: RadioSceneModel) {
        // Only one TV RX outputs audio at a time; reuse the RadioScene FM RX engine directly
        // so TVR sound and normal RX (TV1·S) are 100% bit-identical, sample-locked, and stutter-free.
        for (id, disp) in displays {
            disp.audioEnabled = (id == rxID) ? enabled : false
        }
        model.setTVAudioReceiver(enabled ? rxID : nil)
    }

    func updateAudioMute(_ muted: Bool) {
        // TVR sound is routed through RadioSceneAudioOutput which already honors model.muted / model.volume.
    }

    func importImage(url: URL, for txID: UUID, model: RadioSceneModel) {
        let preview = txPreview(for: txID)
        preview.isLoading = true
        preview.errorMessage = nil
        Task {
            let loaded: Result<(TVFrame, TVFrame, CGImage), Error> = await Task.detached(priority: .userInitiated) {
                Result {
                    guard let nsImage = NSImage(contentsOf: url),
                          let cg = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        throw TVError.invalidFrame
                    }
                    let pal = try RadioTVFrameUtility.makeTVFrame(from: cg, standard: .pal)
                    let ntsc = try RadioTVFrameUtility.makeTVFrame(from: cg, standard: .ntsc)
                    return (pal, ntsc, cg)
                }
            }.value
            preview.isLoading = false
            switch loaded {
            case .success(let (pal, ntsc, cg)):
                var entry = mediaByTX[txID] ?? RadioSceneTVTXMedia()
                entry.imagePAL = pal
                entry.imageNTSC = ntsc
                entry.title = url.lastPathComponent
                mediaByTX[txID] = entry
                preview.thumbnail = cg
                preview.mediaTitle = url.lastPathComponent
                preview.videoDuration = 0
                model.clearTVVideoTimeline(txID)
                model.editTVTX(txID) { $0.sourceKind = .image }
                if !isPlaying { schedulePausedRefresh(model: model) }
            case .failure(let error):
                preview.errorMessage = error.localizedDescription
            }
        }
    }

    func importVideo(url: URL, for txID: UUID, standard: TVStandard, model: RadioSceneModel) {
        let preview = txPreview(for: txID)
        preview.isLoading = true
        preview.errorMessage = nil
        let renderer = TVRenderer()
        Task {
            do {
                let duration = try await renderer.loadVideo(url, standard: standard)
                let thumbPreview = try? await renderer.render(time: 0, channel: nil, settleAfterSeek: false, schedule: .paced)
                // Align loop length to whole video frames so TVR and normal RX (TV1·S) wrap at the exact same sample!
                let totalFrames = max(1, Int64((duration * standard.frameRate).rounded(.down)))
                let alignedDuration = Double(totalFrames) / standard.frameRate
                let alignedAudioSamples = Int(TVSoundClock.offset(frame: totalFrames, standard: standard))
                // Also load the extracted 48 kHz raw f32le mono PCM video soundtrack into the Radio Scene's clip map
                // so regular FM/WFM receivers tuned to TV1·S (+6.5/+4.5 MHz) decode the real video audio!
                var extractedAudio: [Float]? = nil
                if let audioURL = await renderer.normalizedAudioURL() {
                    let samples: [Float] = await Task.detached(priority: .userInitiated) {
                        guard let data = try? Data(contentsOf: audioURL, options: .mappedIfSafe),
                              data.count >= MemoryLayout<Float>.stride else { return [] }
                        let count = min(data.count / MemoryLayout<Float>.stride, alignedAudioSamples)
                        return data.withUnsafeBytes { raw in
                            Array(raw.bindMemory(to: Float.self).prefix(count))
                        }
                    }.value
                    if !samples.isEmpty { extractedAudio = samples }
                }
                model.setTVVideoTimeline(txID, duration: alignedDuration, audioSamples: extractedAudio)
                var entry = mediaByTX[txID] ?? RadioSceneTVTXMedia()
                entry.videoURL = url
                entry.videoDuration = duration
                entry.videoRenderer = renderer
                entry.title = url.lastPathComponent
                mediaByTX[txID] = entry
                preview.isLoading = false
                preview.mediaTitle = url.lastPathComponent
                preview.videoDuration = alignedDuration
                if let orig = thumbPreview?.original { preview.thumbnail = orig }
                model.editTVTX(txID) { $0.sourceKind = .video }
                if !isPlaying { schedulePausedRefresh(model: model) }
            } catch {
                preview.isLoading = false
                preview.errorMessage = error.localizedDescription
            }
        }
    }

    func useColorBars(for txID: UUID, model: RadioSceneModel) {
        let preview = txPreview(for: txID)
        preview.mediaTitle = ""
        preview.videoDuration = 0
        preview.errorMessage = nil
        preview.thumbnail = RadioTVFrameUtility.makeCGImage(from: RadioTVFrameUtility.animatedTestCard(standard: .pal, frameIndex: 0))
        model.clearTVVideoTimeline(txID)
        model.editTVTX(txID) { $0.sourceKind = .colorBars }
        if !isPlaying { schedulePausedRefresh(model: model) }
    }

    func syncStructure(model: RadioSceneModel) {
        let validTX = Set(model.settings.tvTransmitters.map(\.id))
        let validRX = Set(model.settings.tvReceivers.map(\.id))
        for id in Array(mediaByTX.keys) where !validTX.contains(id) {
            mediaByTX.removeValue(forKey: id)
            txPreviews.removeValue(forKey: id)
        }
        for id in Array(tasks.keys) where !validRX.contains(id) {
            tasks[id]?.cancel()
            tasks.removeValue(forKey: id)
            workers.removeValue(forKey: id)
            displays.removeValue(forKey: id)
        }
        if isPlaying {
            startPlayback(model: model)
        } else if !model.settings.tvReceivers.isEmpty {
            schedulePausedRefresh(model: model)
        }
    }

    func startPlayback(model: RadioSceneModel) {
        isPlaying = true
        pausedRefreshTask?.cancel()
        pausedRefreshTask = nil

        for tvRX in model.settings.tvReceivers {
            let rxID = tvRX.id
            guard tasks[rxID] == nil else { continue }
            let worker = workers[rxID] ?? RadioTVRXWorker()
            workers[rxID] = worker
            let display = display(for: rxID)

            tasks[rxID] = Task { [weak self, weak model] in
                var lastFPSCheck = Date()
                var fpsFrames = 0
                var nextDeadline = ContinuousClock.now
                while !Task.isCancelled {
                    guard let self, let model else { break }
                    let snapshot = model.settings
                    let solo = model.soloedTX
                    guard let currentRX = snapshot.tvReceivers.first(where: { $0.id == rxID }) else { break }
                    let linkPreview = RadioTVLinkEvaluator.evaluate(rx: currentRX, in: snapshot, soloedTX: solo, includeCoChannelAsAWGN: false)
                    let media = linkPreview.matchedTXID.flatMap { self.mediaByTX[$0] }
                    let sceneTime = model.clock.seconds
                    let txStart = linkPreview.matchedTXID.map { model.tvClipStartSeconds(for: $0) } ?? 0
                    var driftFrames = 0.0

                    do {
                        let out = try await worker.renderNext(
                            rx: currentRX,
                            scene: snapshot,
                            soloedTX: solo,
                            media: media,
                            sceneTimeSeconds: sceneTime,
                            txStartSeconds: txStart,
                            isPaused: false,
                            settleIfReset: false
                        )
                        guard !Task.isCancelled else { break }
                        display.image = out.image
                        display.reception = out.reception
                        display.link = out.link
                        display.frameIndex = out.frameIndex
                        display.dspMS = out.dspMS
                        self.lastFrameMSByRX[rxID] = out.dspMS
                        driftFrames = out.clockDriftFrames

                        fpsFrames += 1
                        let now = Date()
                        let dt = now.timeIntervalSince(lastFPSCheck)
                        if dt >= 0.5 {
                            display.fps = Double(fpsFrames) / dt
                            fpsFrames = 0
                            lastFPSCheck = now
                        }
                    } catch {
                        // Ignore cancellation / transient errors during rapid mode switching
                    }

                    // Deadline-based frame pacing with gentle PLL nudge (±4 ms) so TVR stays phase-locked
                    // to the exact 48 kHz RadioScene master clock (matching normal RX TV1·S audio timing!).
                    let nudgeMs = max(-4.0, min(4.0, -driftFrames * 6.0))
                    let periodNs = Int64((currentRX.system.video.frameDuration * 1_000_000_000.0 + nudgeMs * 1_000_000.0).rounded())
                    nextDeadline = nextDeadline.advanced(by: .nanoseconds(periodNs))
                    let nowClock = ContinuousClock.now
                    if nextDeadline > nowClock {
                        try? await Task.sleep(until: nextDeadline, clock: .continuous)
                    } else {
                        let lag = nextDeadline.duration(to: nowClock)
                        if lag > .milliseconds(80) { nextDeadline = nowClock }
                        await Task.yield()
                    }
                }
                self?.lastFrameMSByRX.removeValue(forKey: rxID)
            }
        }
    }

    func stopPlayback() {
        isPlaying = false
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func resetAll(model: RadioSceneModel) {
        let wasPlaying = isPlaying
        stopPlayback()
        for worker in workers.values {
            Task { await worker.reset() }
        }
        if wasPlaying {
            startPlayback(model: model)
        } else if !model.settings.tvReceivers.isEmpty {
            schedulePausedRefresh(model: model)
        }
    }

    func notifySeek(txID: UUID, model: RadioSceneModel) {
        for worker in workers.values {
            Task { await worker.markUnsynced() }
        }
        if !isPlaying, !model.settings.tvReceivers.isEmpty {
            schedulePausedRefresh(model: model)
        }
    }

    func schedulePausedRefresh(model: RadioSceneModel) {
        guard !isPlaying, !model.settings.tvReceivers.isEmpty else { return }
        pausedRefreshTask?.cancel()
        pausedRefreshTask = Task { [weak self, weak model] in
            try? await Task.sleep(nanoseconds: 45_000_000) // 45 ms debounce during knob drags
            guard !Task.isCancelled, let self, let model, !self.isPlaying else { return }
            let snapshot = model.settings
            let solo = model.soloedTX
            for tvRX in snapshot.tvReceivers {
                guard !Task.isCancelled else { return }
                let worker = self.workers[tvRX.id] ?? RadioTVRXWorker()
                self.workers[tvRX.id] = worker
                let display = self.display(for: tvRX.id)
                let linkPreview = RadioTVLinkEvaluator.evaluate(rx: tvRX, in: snapshot, soloedTX: solo)
                let media = linkPreview.matchedTXID.flatMap { self.mediaByTX[$0] }
                let txStart = linkPreview.matchedTXID.map { model.tvClipStartSeconds(for: $0) } ?? 0
                if let out = try? await worker.renderNext(
                    rx: tvRX,
                    scene: snapshot,
                    soloedTX: solo,
                    media: media,
                    sceneTimeSeconds: model.clock.seconds,
                    txStartSeconds: txStart,
                    isPaused: true,
                    settleIfReset: true
                ), !Task.isCancelled {
                    display.image = out.image
                    display.reception = out.reception
                    display.link = out.link
                    display.frameIndex = out.frameIndex
                    self.lastFrameMSByRX[tvRX.id] = out.dspMS
                }
            }
        }
    }
}
