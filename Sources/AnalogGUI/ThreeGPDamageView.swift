import AVFoundation
import Combine
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

struct ThreeGPDamageView: View {
    @ObservedObject var damage: ThreeGPDamageModel
    let busy: Bool
    let drop: ([NSItemProvider]) -> Void
    private let accent = DamageHandsetPalette.accent
    @State private var editingStage: Int?

    private var editingSettings: Binding<ThreeGPSettings> {
        Binding(get: { damage.settings(for: editingStage) },
                set: { damage.setSettings($0, for: editingStage) })
    }

    var body: some View {
        DamageWorkspace(accent: accent) {
            DamageMonitor(mediaType: .movie, accent: accent, drop: drop) {
                if damage.sourceURL != nil {
                    ThreeGPPlayerView(playback: damage.playback)
                } else {
                    DamageDropHint(icon: "film.stack", message: "Drop a video here, or press ⌘V to paste")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(DamageHandsetPalette.idleScreen)
                }
            } footer: {
                ThreeGPPlaybackControls(damage: damage)
            }
        } console: {
            DamageConsole(presetTitle: "Phone presets",
                          preset: ThreeGPPreset.allCases.first(where: damage.isSelected),
                          selectPreset: damage.select,
                          generationTitle: "Transcode generation", generationLabel: "Transcode %d",
                          generations: ThreeGPDamageRenderer.generations,
                          generation: $damage.generation, inputSize: inputSize,
                          outputSize: outputSize, outputBytes: damage.canExport ? damage.output?.bytes : nil,
                          exportTitle: "Export 3GP…", canExport: damage.canExport, export: damage.export) {
                EmptyView()
            }
        } modules: {
            encodingModule
            pictureModule
            VStack(spacing: 12) {
                audioModule
                timestampModule
            }
            .frame(maxWidth: .infinity)
        }
        .environment(\.damageAppearance, .handset)
        .disabled(busy)
        .onChange(of: damage.generation) { generation in
            if let editingStage, editingStage > generation { self.editingStage = nil }
        }
    }

    private var encodingModule: some View {
        DamageModule(title: "Video encoding", icon: "video") {
            stageSelector
            Divider()
            let h263 = editingSettings.codec.wrappedValue == .h263
            let resolution = Binding(get: { editingSettings.wrappedValue.encodedResolution },
                                     set: { editingSettings.resolution.wrappedValue = $0 })
            picker("Resolution", selection: resolution, values: h263 ? [.qcif, .cif] : ThreeGPResolution.allCases) {
                $0.rawValue.uppercased()
            }
            picker("Frame rate", selection: editingSettings.frameRate, values: [15, 20, 25]) { "\($0) fps" }
            picker("Codec", selection: editingSettings.codec, values: ThreeGPCodec.allCases) { $0.rawValue }
            DisclosureGroup(L("Advanced encoding")) {
                advancedEncoding
                    .padding(.top, 8)
            }
            if editingSettings.videoEncoding.rateControl.wrappedValue != .fixedQP {
                DamageSlider("Video bitrate", value: editingSettings.videoBitrate, in: 40...120, step: 5, suffix: " kbps")
            }
            Toggle(L("Squeeze to 4:3"), isOn: editingSettings.squeeze43)
        }
    }

    private var stageSelector: some View {
        VStack(alignment: .trailing, spacing: 5) {
            picker("Edit settings for", selection: $editingStage, values: [nil] + (1...damage.generation).map(Optional.some)) { stage in
                guard let stage else { return L("Shared settings") }
                let title = String(format: L("Transcode %d"), stage)
                return damage.stageSettings[stage] == nil ? title : title + " · " + L("Custom")
            }
            if let editingStage, damage.stageSettings[editingStage] != nil {
                Button(L("Use shared settings")) { damage.clearSettings(for: editingStage) }
                    .controlSize(.small)
            }
        }
    }

    private var advancedEncoding: some View {
        VStack(alignment: .leading, spacing: 8) {
            let settings = editingSettings.wrappedValue
            let encoding = editingSettings.videoEncoding
            let quantizers = settings.codec.quantizerRange
            picker("Rate control", selection: encoding.rateControl, values: ThreeGPRateControl.allCases) { L($0.rawValue) }
            let gop = encoding.gopLength.wrappedValue
            Stepper(value: encoding.gopLength, in: 0...250) {
                parameter("GOP length", value: gop == 0 ? L("Automatic") : "\(gop)")
            }
            if settings.videoEncoding.rateControl == .fixedQP {
                let qp = Binding(get: { bounded(encoding.fixedQP.wrappedValue, to: quantizers) },
                                 set: { encoding.fixedQP.wrappedValue = $0 })
                Stepper(value: qp, in: quantizers) {
                    parameter("Fixed QP", value: "\(qp.wrappedValue)")
                }
            } else {
                let manual = Binding(get: { encoding.quantizers.wrappedValue != nil },
                                     set: { encoding.quantizers.wrappedValue = $0 ? quantizers : nil })
                Toggle(L("Quantizer limits"), isOn: manual)
                if let range = settings.videoEncoding.quantizers {
                    let lower = bounded(range.lowerBound, to: quantizers)
                    let upper = bounded(range.upperBound, to: quantizers)
                    Stepper(value: Binding(get: { lower }, set: { encoding.quantizers.wrappedValue = $0...upper }),
                            in: quantizers.lowerBound...upper) {
                        parameter("Qmin", value: "\(lower)")
                    }
                    Stepper(value: Binding(get: { upper }, set: { encoding.quantizers.wrappedValue = lower...$0 }),
                            in: lower...quantizers.upperBound) {
                        parameter("Qmax", value: "\(upper)")
                    }
                }
            }
            picker("Motion estimation", selection: encoding.motionSearch, values: ThreeGPMotionSearch.allCases) {
                L($0.rawValue) + " · " + $0.algorithm(for: settings.codec)
            }
            if settings.codec.h264Profile != nil {
                Toggle(L("Deblocking filter"), isOn: encoding.deblock)
            }
        }
    }

    private func bounded(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(range.upperBound, max(range.lowerBound, value))
    }

    private func parameter(_ title: String, value: String) -> some View {
        HStack {
            Text(L(title))
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(DamageHandsetPalette.value)
        }
        .font(.system(size: 12))
    }

    private var pictureModule: some View {
        DamageModule(title: "Picture", icon: "camera.aperture") {
            HStack(spacing: 14) {
                DamageSlider("Contrast", value: editingSettings.contrast, in: 1...1.8, step: 0.05)
                DamageSlider("Saturation", value: editingSettings.saturation, in: 0.8...2, step: 0.05)
            }
            HStack(spacing: 14) {
                DamageSlider("Sharpening", value: editingSettings.sharpen, in: 0...2, step: 0.05)
                DamageSlider("Motion blur", value: editingSettings.motionBlur, in: 0...1, step: 0.05)
            }
            picker("White balance", selection: editingSettings.cast, values: ThreeGPCast.allCases) { cast in
                switch cast {
                case .off: L("No cast")
                case .green: L("Green")
                case .yellow: L("Yellow")
                case .magenta: L("Magenta")
                }
            }
            DamageSlider("Cast strength", value: editingSettings.castStrength, in: 0...1, step: 0.05)
        }
    }

    private var audioModule: some View {
        DamageModule(title: "Audio", icon: "waveform") {
            HStack {
                Text(L("Audio codec")).font(.system(size: 12))
                Spacer()
                Menu(editingSettings.audioCodec.wrappedValue.rawValue) {
                    ForEach(ThreeGPAudioCodec.allCases, id: \.self) { codec in
                        let available = damage.audioCodecs.contains(codec)
                        let title = available ? codec.rawValue : codec.rawValue + " · " +
                            String(format: L("Requires %@"), codec.externalEncoder ?? "aac")
                        Button(title) { editingSettings.audioCodec.wrappedValue = codec }
                            .disabled(!available)
                    }
                }
                .fixedSize()
                .accessibilityLabel(L("Audio codec"))
            }
            let codec = editingSettings.audioCodec.wrappedValue
            if codec == .amrNB {
                picker("Audio bitrate", selection: editingSettings.amrBitRate, values: ThreeGPAudioCodec.amrBitRates) { rate in
                    (Double(rate) / 1000).formatted(.number.precision(.fractionLength(1...2))) + " kbps"
                }
            } else {
                let range = 12...(codec == .heAAC ? 48 : 24)
                let bitrate = Binding(get: { bounded(editingSettings.audioBitrate.wrappedValue, to: range) },
                                      set: { editingSettings.audioBitrate.wrappedValue = $0 })
                DamageSlider("Audio bitrate", value: bitrate, in: range, suffix: " kbps")
            }
            Toggle(L("Microphone clipping"), isOn: editingSettings.clipMicrophone)
        }
    }

    private var timestampModule: some View {
        DamageModule(title: "Timestamp", icon: "clock") {
            TextField(L("Timestamp"), text: editingSettings.timestamp)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func picker<Value: Hashable>(_ title: String, selection: Binding<Value>, values: [Value],
                                         label: @escaping (Value) -> String) -> some View {
        HStack {
            Text(L(title))
                .font(.system(size: 12))
                .accessibilityHidden(true)
            Spacer()
            Picker(L(title), selection: selection) {
                ForEach(values, id: \.self) { value in
                    Text(label(value)).tag(value)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
    }

    private var inputSize: String? {
        guard let size = damage.sourceSize else { return nil }
        let duration = damage.sourceDuration.formatted(.number.precision(.fractionLength(1)))
        return "\(Int(size.width)) × \(Int(size.height)) px · \(duration) s"
    }

    private var outputSize: String? {
        guard damage.canExport, let size = damage.output?.resolution else { return nil }
        return "\(size.width) × \(size.height) px"
    }
}

struct ThreeGPDamageStatus: View {
    @ObservedObject var damage: ThreeGPDamageModel

    var body: some View {
        Text(damage.status)
            .lineLimit(1)
            .help(damage.status)
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

private struct ThreeGPPlayerView: NSViewRepresentable {
    let playback: ThreeGPPlayback

    func makeNSView(context: Context) -> ThreeGPPlayerLayerView {
        ThreeGPPlayerLayerView(playback: playback)
    }

    func updateNSView(_ view: ThreeGPPlayerLayerView, context: Context) {}
}

private final class ThreeGPPlayerLayerView: NSView {
    private let playerLayers: [AVPlayerLayer]
    private var visibleSlot: AnyCancellable?
    private var readiness: NSKeyValueObservation?
    private var requestedSlot = 0

    init(playback: ThreeGPPlayback) {
        playerLayers = playback.players.map { AVPlayerLayer(player: $0) }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        for videoLayer in playerLayers {
            videoLayer.videoGravity = .resizeAspect
            videoLayer.backgroundColor = NSColor.black.cgColor
            layer?.addSublayer(videoLayer)
        }
        show(playback.visibleSlot)
        visibleSlot = playback.$visibleSlot.sink { [weak self] slot in
            self?.showWhenReady(slot)
        }
    }

    private func showWhenReady(_ slot: Int) {
        requestedSlot = slot
        readiness = nil
        let videoLayer = playerLayers[slot]
        if videoLayer.isReadyForDisplay {
            show(slot)
        } else {
            readiness = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, change in
                guard change.newValue == true else { return }
                Task { @MainActor in
                    guard let self, self.requestedSlot == slot else { return }
                    self.show(slot)
                }
            }
        }
    }

    private func show(_ slot: Int) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, videoLayer) in playerLayers.enumerated() {
            videoLayer.zPosition = index == slot ? 1 : 0
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for videoLayer in playerLayers { videoLayer.frame = bounds }
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }
}
