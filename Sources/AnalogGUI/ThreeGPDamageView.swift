import AVFoundation
import QuartzCore
import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

struct ThreeGPDamageView: View {
    @ObservedObject var damage: ThreeGPDamageModel
    let busy: Bool
    let paste: () -> Void
    let drop: ([NSItemProvider]) -> Void
    @State private var dropTarget = false
    private let accent = EditingTool.threeGP.logoAccentColor

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("3GP Damage").font(.title.bold())
                    Spacer()
                    if let size = damage.sourceSize {
                        Text("\(Int(size.width)) × \(Int(size.height)) · " +
                             String(format: "%.1f s", damage.sourceDuration))
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ZStack {
                    Color.black.opacity(0.65)
                    if damage.sourceURL != nil {
                        ThreeGPPlayerView(player: damage.player)
                            .padding(10)
                    } else {
                        Label(L("Drop a video here, or press ⌘V to paste"), systemImage: "film.stack")
                            .foregroundStyle(.secondary)
                    }
                    if damage.rendering {
                        VStack(spacing: 8) {
                            ProgressView(value: damage.progress)
                                .frame(width: 220)
                            Text(String(format: L("Encoding %.0f%%"), damage.progress * 100))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        .padding(14)
                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .overlay(alignment: .topLeading) {
                    if damage.sourceURL != nil {
                        HStack(spacing: 8) {
                            Picker("", selection: $damage.showingOriginal) {
                                Text(L("Original")).tag(true)
                                Text("3GP").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 150)
                            .labelsHidden()
                            Button {
                                damage.togglePlayback()
                            } label: {
                                Image(systemName: damage.playing ? "pause.fill" : "play.fill")
                                    .frame(width: 28, height: 24)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .help(L(damage.playing ? "Pause" : "Play"))
                            Button {
                                damage.muted.toggle()
                            } label: {
                                Image(systemName: damage.muted ? "speaker.slash" : "speaker.wave.2")
                                    .frame(width: 28, height: 24)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                            .help(L(damage.muted ? "Unmute" : "Mute"))
                        }
                        .padding(18)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { if dropTarget { RoundedRectangle(cornerRadius: 8).stroke(accent, lineWidth: 2) } }
                .onDrop(of: [.fileURL, .movie], isTargeted: $dropTarget) { providers in
                    drop(providers)
                    return true
                }
                generationSelector
            }
            settingsPanel
        }
        .disabled(busy)
        .tint(accent)
    }

    private var settingsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L("Phone presets")).font(.headline)
                    VStack(spacing: 5) {
                        ForEach(ThreeGPPreset.allCases, id: \.self) { preset in
                            let selected = damage.isSelected(preset)
                            Button { damage.select(preset) } label: {
                                HStack {
                                    Text(L(preset.rawValue))
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected ? accent : .secondary)
                                }
                                .padding(.horizontal, 12).frame(height: 34)
                                .background(.white.opacity(selected ? 0.12 : 0.045), in: RoundedRectangle(cornerRadius: 5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }

                    Divider()
                    Text(L("Per generation")).font(.headline)
                    labeledPicker("Resolution", selection: $damage.settings.resolution,
                                  values: ThreeGPResolution.allCases) { $0.rawValue.uppercased() }
                    labeledPicker("Frame rate", selection: $damage.settings.frameRate,
                                  values: [15, 20, 25]) { "\($0) fps" }
                    slider("Video bitrate", value: $damage.settings.videoBitrate, range: 40...120, step: 5, suffix: " kbps")
                    slider("Contrast", value: $damage.settings.contrast, range: 1...1.8, step: 0.05)
                    slider("Saturation", value: $damage.settings.saturation, range: 0.8...2, step: 0.05)
                    labeledPicker("White balance", selection: $damage.settings.cast,
                                  values: ThreeGPCast.allCases) { cast in
                        switch cast {
                        case .off: L("No cast")
                        case .green: L("Green")
                        case .yellow: L("Yellow")
                        case .magenta: L("Magenta")
                        }
                    }
                    slider("Cast strength", value: $damage.settings.castStrength, range: 0...1, step: 0.05)
                    slider("Sharpening", value: $damage.settings.sharpen, range: 0...2, step: 0.05)
                    slider("Motion blur", value: $damage.settings.motionBlur, range: 0...1, step: 0.05)
                    slider("Audio bitrate", value: $damage.settings.audioBitrate, range: 12...24, step: 1, suffix: " kbps")
                    Toggle(L("Microphone clipping"), isOn: $damage.settings.clipMicrophone)
                    Toggle(L("Squeeze to 4:3"), isOn: $damage.settings.squeeze43)
                    labeledPicker("Codec", selection: $damage.settings.codec,
                                  values: ThreeGPCodec.allCases) { $0.rawValue }
                    TextField(L("Timestamp"), text: $damage.settings.timestamp)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(18)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if damage.outputURL != nil {
                    Text(String(format: L("Transcode %d"), damage.generation)).font(.headline)
                    Text("\(damage.settings.resolution.width) × \(damage.settings.resolution.height) px  ·  " +
                         (damage.outputBytes.map {
                             ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
                         } ?? "—"))
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { damage.export() } label: {
                    Label(L("Export 3GP…"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .disabled(!damage.canExport)
            }
            .padding(18)
        }
        .frame(width: 300)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
    }

    private var generationSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Transcode generation")).font(.headline)
            HStack(spacing: 4) {
                ForEach(ThreeGPDamageRenderer.generations, id: \.self) { pass in
                    let selected = pass == damage.generation
                    Button { damage.generation = pass } label: {
                        Text(String(format: "%02d", pass))
                            .font(.system(.body, design: .monospaced).weight(.medium))
                            .foregroundStyle(selected ? Color.black : Color.primary)
                            .frame(width: 64, height: 32)
                            .background(selected ? accent : Color.white.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(format: L("Transcode %d"), pass))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func labeledPicker<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                                values: [Value],
                                                label: @escaping (Value) -> String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L(title))
            Picker("", selection: selection) {
                ForEach(values, id: \.self) { value in
                    Text(label(value)).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                        step: Double, suffix: String = "") -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(L(title))
                Spacer()
                Text(String(format: "%.2f", value.wrappedValue) + suffix)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(L(title))
        }
    }

    private func slider(_ title: String, value: Binding<Int>, range: ClosedRange<Int>,
                        step: Int, suffix: String = "") -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(L(title))
                Spacer()
                Text("\(value.wrappedValue)" + suffix)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(value.wrappedValue) },
                                  set: { value.wrappedValue = Int($0.rounded()) }),
                   in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step))
                .accessibilityLabel(L(title))
        }
    }
}

struct ThreeGPDamageStatus: View {
    @ObservedObject var damage: ThreeGPDamageModel

    var body: some View {
        HStack(spacing: 6) {
            if damage.rendering {
                ProgressView(value: damage.progress).frame(width: 90)
            }
            Text(damage.status).lineLimit(1).help(damage.status)
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

private struct ThreeGPPlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> ThreeGPPlayerLayerView {
        ThreeGPPlayerLayerView(player: player)
    }

    func updateNSView(_ view: ThreeGPPlayerLayerView, context: Context) {
        view.playerLayer.player = player
    }
}

private final class ThreeGPPlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    init(player: AVPlayer) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.player = player
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }

    required init?(coder: NSCoder) { fatalError("not supported") }
}
