import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AnalogCore

private let radioTVGold = Color(red: 0.96, green: 0.72, blue: 0.24)

// MARK: - Special Wideband Terrestrial TV Broadcast Transmitter Strip (TVT1–TVT2)

@MainActor
struct RadioSceneTVTXCard: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @ObservedObject var preview: RadioSceneTVTXPreview
    @Binding var tv: RadioSceneTVTX
    let index: Int
    @State private var details = false

    private var color: Color { radioTVGold }

    private var systemShortLabel: String {
        tv.system == .palDK ? "PAL 8M" : "NTSC 6M"
    }

    private var sourceLabel: String {
        if !preview.mediaTitle.isEmpty && tv.sourceKind != .colorBars {
            return preview.mediaTitle
        }
        return L(tv.sourceKind.rawValue)
    }

    var body: some View {
        let active = tv.enabled
        VStack(spacing: 0) {
            Rectangle()
                .fill(active ? color : color.opacity(0.22))
                .frame(height: 3)

            VStack(spacing: 4) {
                // Row 1: TVT badge, antenna, ON/OFF, remove
                HStack(spacing: 2.5) {
                    Text("TVT\(index + 1)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(active ? color : TVPropagationPalette.muted)
                    Spacer(minLength: 1)
                    RadioAntennaButton(antenna: $tv.antenna, frequencyHz: $tv.carrierHz,
                                       station: "TVT\(index + 1)", accent: color, height: 15)
                    Button {
                        tv.enabled.toggle()
                    } label: {
                        Text(active ? "ON" : "OFF")
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .frame(height: 15)
                            .background(active ? color.opacity(0.25) : Color.white.opacity(0.05))
                            .foregroundStyle(active ? color : TVPropagationPalette.muted)
                            .overlay(Rectangle().stroke(active ? color.opacity(0.85) : .white.opacity(0.14), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)

                    Button {
                        model.removeTVTX(tv.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(TVPropagationPalette.muted)
                            .frame(width: 14, height: 15)
                            .background(Color.white.opacity(0.05))
                            .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("Remove TV Transmitter"))
                }

                // Row 2: Broadcast TV System selector (PAL-D/K 8 MHz / NTSC-M 6 MHz)
                Menu {
                    ForEach(TerrestrialSystem.allCases, id: \.self) { sys in
                        Button {
                            tv.system = sys
                        } label: {
                            if tv.system == sys {
                                Label("\(sys.rawValue) (\(Int(sys.channelMHz)) MHz)", systemImage: "checkmark")
                            } else {
                                Text("\(sys.rawValue) (\(Int(sys.channelMHz)) MHz)")
                            }
                        }
                    }
                    Divider()
                    Menu(L("TV Channel Presets")) {
                        ForEach(RadioSceneTVChannelPreset.catalog) { preset in
                            Button(L(preset.title)) {
                                tv.system = preset.system
                                tv.carrierHz = preset.visionHz
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "tv.fill")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(active ? color : TVPropagationPalette.muted)
                        Text(systemShortLabel)
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 6.5, weight: .bold))
                            .foregroundStyle(color.opacity(0.85))
                    }
                    .padding(.horizontal, 5)
                    .frame(maxWidth: .infinity, minHeight: 19, maxHeight: 19)
                    .background(Color.black.opacity(0.55))
                    .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.6))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                // Row 3: Per-digit SDR VFO (Vision carrier)
                RadioVFOControl(
                    frequencyHz: $tv.carrierHz,
                    color: color,
                    enabled: active,
                    decimals: 3,
                    fontSize: 10.0
                ) {
                    ForEach(RadioSceneTVChannelPreset.catalog) { preset in
                        Button(L(preset.title)) {
                            tv.system = preset.system
                            tv.carrierHz = preset.visionHz
                        }
                    }
                }

                // Row 4: Sound Carrier Readout + Source Thumbnail
                HStack(spacing: 4) {
                    ZStack {
                        Color.black
                        if let thumb = preview.thumbnail {
                            Image(decorative: thumb, scale: 1.0)
                                .resizable()
                                .aspectRatio(4.0 / 3.0, contentMode: .fill)
                        }
                        if preview.isLoading {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    .frame(width: 32, height: 23)
                    .clipped()
                    .overlay(Rectangle().stroke(color.opacity(0.45), lineWidth: 0.6))

                    VStack(alignment: .leading, spacing: 0) {
                        Text(String(format: "S +%.1fM", tv.system.soundCarrierHz / 1_000_000))
                            .font(.system(size: 7, weight: .semibold, design: .monospaced))
                            .foregroundStyle(color.opacity(0.9))
                        Text(RadioFrequencyFormat.mhz(tv.soundCarrierHz, digits: 2))
                            .font(.system(size: 7, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(TVPropagationPalette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 23)

                // Row 5: Power Fader + Miniature 6/8 MHz VSB+Chroma+Sound Spectrum Profile
                let hasVideoTimeline = tv.sourceKind == .video && preview.videoDuration > 0.05
                let faderHeight: CGFloat = hasVideoTimeline ? 104 : 118
                HStack(spacing: 4) {
                    RadioMixerFader(value: $tv.powerDBm, range: RadioSceneTVTX.powerRangeDBm, defaultValue: RadioRFCalibration.defaultTVTXPowerDBm, color: color, enabled: active)
                        .frame(width: 36, height: faderHeight)
                    RadioTVTXSpectrumProfile(tv: tv, color: color, active: active)
                        .frame(maxWidth: .infinity).frame(height: faderHeight)
                        .opacity(active ? 1 : 0.28)
                }

                // Inline video progress scrubber (only when a video is loaded, keeps total strip height identical!)
                if hasVideoTimeline {
                    RadioTVTXInlineScrubber(
                        model: model,
                        txID: tv.id,
                        duration: preview.videoDuration,
                        color: active ? color : TVPropagationPalette.muted
                    )
                }

                // Row 6: Source Menu + Details Button (19pt)
                HStack(spacing: 3) {
                    Menu {
                        Button(L("Animated Color Bars")) {
                            model.tvRuntime.useColorBars(for: tv.id, model: model)
                        }
                        Button(L("Import Image…")) {
                            pickImage()
                        }
                        Button(L("Import Video…")) {
                            pickVideo()
                        }
                    } label: {
                        HStack(spacing: 2.5) {
                            Image(systemName: tv.sourceKind == .video ? "film" : (tv.sourceKind == .image ? "photo" : "rectangle.split.3x1"))
                                .font(.system(size: 7.5))
                                .foregroundStyle(active ? color : TVPropagationPalette.muted)
                            Text(sourceLabel)
                                .font(.system(size: 7.5, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 19, maxHeight: 19)
                        .background(active ? color.opacity(0.1) : .white.opacity(0.05))
                        .overlay(Rectangle().stroke(active ? color.opacity(0.45) : .white.opacity(0.12), lineWidth: 0.5))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help(L("Select broadcast video, image or animated test card"))

                    Button {
                        details = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(active ? color : TVPropagationPalette.muted)
                            .frame(width: 22, height: 19)
                            .background(Color.white.opacity(0.05))
                            .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help(L("Configure TV transmitter PA, VSB filter, encoder & tower position"))
                }
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: active ? 0.145 : 0.095, green: active ? 0.125 : 0.09, blue: active ? 0.085 : 0.085))
        .overlay(Rectangle().stroke(active ? color.opacity(0.45) : .white.opacity(0.08), lineWidth: 0.75))
        .overlay { RadioCardHoverBorder(hover: model.hover, id: tv.id, color: color) }
        .onHover { hovering in
            if hovering { model.hover.setHover(tv.id) }
            else if model.hover.stationID == tv.id { model.hover.setHover(nil) }
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: "TVT\(index + 1) · \(tv.system.rawValue) · \(RadioFrequencyFormat.mhz(tv.carrierHz, digits: 3))", width: 500) {
                VStack(alignment: .leading, spacing: 10) {
                    // Row 1: Carrier, Power, Tone, Source buttons
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Vision Carrier")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            RadioVFOControl(
                                frequencyHz: $tv.carrierHz,
                                color: color,
                                enabled: true,
                                decimals: 3,
                                fontSize: 11,
                                showsUnit: true
                            ) {
                                ForEach(RadioSceneTVChannelPreset.catalog) { preset in
                                    Button(L(preset.title)) {
                                        tv.system = preset.system
                                        tv.carrierHz = preset.visionHz
                                    }
                                }
                            }
                            .frame(width: 148)
                        }
                        RadioPowerRotaryControl(name: "TX Power", powerDBm: $tv.powerDBm, range: RadioSceneTVTX.powerRangeDBm, initial: RadioRFCalibration.defaultTVTXPowerDBm)
                        RadioRotaryParameter(name: "Test Tone", value: $tv.toneHz, range: RadioSceneTVTX.toneRange, initial: 1000, step: 50, unit: "Hz", digits: 0)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(String(format: "FM %@", RadioFrequencyFormat.mhz(tv.soundCarrierHz, digits: 2)))
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundStyle(color)
                            HStack(spacing: 4) {
                                Button(L("Image…")) { pickImage() }.buttonStyle(.bordered).controlSize(.mini)
                                Button(L("Video…")) { pickVideo() }.buttonStyle(.bordered).controlSize(.mini)
                            }
                        }
                    }

                    if let err = preview.errorMessage {
                        Text(err).font(.system(size: 9)).foregroundStyle(.red)
                    }

                    if tv.sourceKind == .video && preview.videoDuration > 0.05 {
                        Divider().opacity(0.2)
                        RadioTVTXProgressScrubber(
                            model: model,
                            txID: tv.id,
                            duration: preview.videoDuration,
                            accent: color
                        )
                    }

                    Divider().opacity(0.2)

                    // Row 2: Terrestrial TV PA & VSB Transmitter Controls
                    HStack(spacing: 12) {
                        Toggle(L("PA nonlinearity"), isOn: $tv.transmitter.enabled)
                        Toggle(L("VSB filter damage"), isOn: $tv.transmitter.vsb.enabled)
                        Toggle(L("Encoder burst"), isOn: $tv.transmitter.encoder.enabled)
                    }
                    .font(.system(size: 10))

                    HStack(spacing: 10) {
                        TVRotaryParameter(name: "PA backoff", value: $tv.transmitter.backoffDB, range: -6...24, initial: 6, step: 0.5, unit: "dB", digits: 1, active: tv.transmitter.enabled)
                        TVRotaryParameter(name: "Compression", value: $tv.transmitter.hardness, range: 0...1, initial: 0.5, step: 0.02, digits: 0, percent: true, active: tv.transmitter.enabled)
                        TVRotaryParameter(name: "Load VSWR", value: $tv.transmitter.loadVSWR, range: 1...5, initial: 1, step: 0.1, unit: ":1", digits: 1)
                        TVRotaryParameter(name: "Group delay", value: $tv.transmitter.vsb.groupDelayNS, range: -500...500, initial: 0, step: 10, unit: "ns", digits: 0, active: tv.transmitter.vsb.enabled)
                    }

                    Divider().opacity(0.2)

                    // Row 3: Tower Position & Antenna
                    HStack(spacing: 10) {
                        RadioRotaryParameter(name: "Position X", value: $tv.positionKm, range: -10...10, initial: 2.0, step: 0.1, unit: "km")
                        if model.settings.propagation.dimension == .twoD {
                            RadioRotaryParameter(name: "Position Y", value: $tv.positionYKm, range: -10...10, initial: 0.0, step: 0.1, unit: "km")
                        }
                        RadioRotaryParameter(name: "Antenna Height", value: $tv.heightM, range: 2...300, initial: 120, step: 5, unit: "m", digits: 0)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(L("Antenna")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            RadioAntennaButton(antenna: $tv.antenna, frequencyHz: $tv.carrierHz,
                                               station: "TVT\(index + 1)", accent: color, height: 22)
                        }
                    }

                    Divider().opacity(0.2)

                    HStack {
                        Spacer()
                        Button(role: .destructive) {
                            details = false
                            model.removeTVTX(tv.id)
                        } label: {
                            Label(L("Remove TV Transmitter"), systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 10))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .png, .jpeg, .tiff]
        if panel.runModal() == .OK, let url = panel.url {
            model.tvRuntime.importImage(url: url, for: tv.id, model: model)
        }
    }

    private func pickVideo() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .mpeg4Movie, .quickTimeMovie, .video]
        if panel.runModal() == .OK, let url = panel.url {
            model.tvRuntime.importVideo(url: url, for: tv.id, standard: tv.system.video, model: model)
        }
    }
}

/// Compact inline video scrub bar mounted directly on the TV TX strip when a video is loaded.
@MainActor
private struct RadioTVTXInlineScrubber: View {
    let model: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    let txID: UUID
    let duration: Double
    let color: Color

    init(model: RadioSceneModel, txID: UUID, duration: Double, color: Color) {
        self.model = model
        self.clock = model.clock
        self.txID = txID
        self.duration = duration
        self.color = color
    }

    private func formatCompact(_ sec: Double) -> String {
        let s = max(0, Int(sec.rounded(.down)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        let pos = model.tvVideoPositionSeconds(for: txID, at: clock.seconds)
        let frac = CGFloat(min(1, max(0, duration > 0 ? pos / duration : 0)))
        HStack(spacing: 4) {
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = geo.size.height
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.black.opacity(0.7))
                    Rectangle().fill(color.opacity(0.75)).frame(width: w * frac, height: max(1, h - 2))
                    Rectangle().fill(.white).frame(width: 2, height: h)
                        .offset(x: min(w - 2, max(0, w * frac - 1)))
                }
                .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.5))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let f = min(1, max(0, Double(drag.location.x / w)))
                    model.seekTVTX(txID, toSeconds: f * duration)
                })
            }
            .frame(height: 8)
            Text(formatCompact(pos))
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVPropagationPalette.muted)
                .frame(minWidth: 22, alignment: .trailing)
        }
        .frame(height: 10)
        .help(L("Drag to seek TV broadcast video (synced with TVR and FM sound)"))
    }
}

/// Full video playback progress & seek control inside the TV TX details popover.
@MainActor
private struct RadioTVTXProgressScrubber: View {
    let model: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    let txID: UUID
    let duration: Double
    let accent: Color

    init(model: RadioSceneModel, txID: UUID, duration: Double, accent: Color) {
        self.model = model
        self.clock = model.clock
        self.txID = txID
        self.duration = duration
        self.accent = accent
    }

    private func formatTime(_ sec: Double) -> String {
        let s = max(0, Int(sec.rounded(.down)))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    var body: some View {
        let pos = model.tvVideoPositionSeconds(for: txID, at: clock.seconds)
        let frac = CGFloat(min(1, max(0, duration > 0 ? pos / duration : 0)))
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(L("Video Playback"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(TVPropagationPalette.muted)
                Spacer()
                Button {
                    model.seekTVTX(txID, toSeconds: 0)
                } label: {
                    Image(systemName: "backward.end.fill").font(.system(size: 8))
                }
                .buttonStyle(.bordered).controlSize(.mini)
                .help(L("Restart from 00:00"))
                Button("-5s") {
                    model.seekTVTX(txID, toSeconds: max(0, pos - 5))
                }
                .buttonStyle(.bordered).controlSize(.mini)
                .font(.system(size: 8.5, design: .monospaced))
                Button("+5s") {
                    model.seekTVTX(txID, toSeconds: min(duration - 0.05, pos + 5))
                }
                .buttonStyle(.bordered).controlSize(.mini)
                .font(.system(size: 8.5, design: .monospaced))
                Text("\(formatTime(pos)) / \(formatTime(duration))")
                    .font(.system(size: 9, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(TVPropagationPalette.ink)
            }
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                let h = geo.size.height
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.black.opacity(0.65))
                    Rectangle().fill(accent.opacity(0.75)).frame(width: w * frac, height: h - 2)
                    Rectangle().fill(.white).frame(width: 3, height: h)
                        .offset(x: min(w - 3, max(0, w * frac - 1.5)))
                }
                .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.5))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let f = min(1, max(0, Double(drag.location.x / w)))
                    model.seekTVTX(txID, toSeconds: f * duration)
                })
            }
            .frame(height: 12)
        }
        .help(L("Drag to scrub TV video position (synced across TVR and FM RX)"))
    }
}

/// Miniature vertical 6/8 MHz VSB-AM TV channel silhouette (Vision + Chroma + FM Sound).
@MainActor
private struct RadioTVTXSpectrumProfile: View {
    let tv: RadioSceneTVTX
    let color: Color
    let active: Bool

    var body: some View {
        Canvas { context, size in
            let w = max(1, size.width), h = max(1, size.height)
            let span = max(1.0, Double(RadioSceneTVTX.powerRangeDBm.upperBound - RadioSceneTVTX.powerRangeDBm.lowerBound))
            let level = CGFloat(min(1, max(0.12, Double(tv.powerDBm - RadioSceneTVTX.powerRangeDBm.lowerBound) / span)))
            let peakX = w * level
            // Map channel -1.2 MHz (bottom) to +7.5 MHz (top)
            let loMHz = -1.2, hiMHz = Double(tv.system.channelMHz) + 0.5
            func y(_ mhz: Double) -> CGFloat {
                let f = (mhz - loMHz) / max(1, hiMHz - loMHz)
                return h * (1.0 - CGFloat(f))
            }

            // VSB envelope polygon
            var env = Path()
            env.move(to: CGPoint(x: 0, y: y(-0.75)))
            env.addLine(to: CGPoint(x: peakX * 0.45, y: y(-0.25)))
            env.addLine(to: CGPoint(x: peakX, y: y(0.0)))
            env.addLine(to: CGPoint(x: peakX * 0.52, y: y(0.5)))
            env.addLine(to: CGPoint(x: peakX * 0.32, y: y(tv.system.videoMHz * 0.65)))
            env.addLine(to: CGPoint(x: peakX * 0.48, y: y(tv.system.video.subcarrierHz / 1_000_000)))
            env.addLine(to: CGPoint(x: peakX * 0.14, y: y(tv.system.videoMHz)))
            env.addLine(to: CGPoint(x: 0, y: y(tv.system.videoMHz + 0.25)))
            env.closeSubpath()
            context.fill(env, with: .linearGradient(Gradient(colors: [color.opacity(0.15), color.opacity(0.55)]),
                                                    startPoint: .zero, endPoint: CGPoint(x: peakX, y: 0)))
            context.stroke(env, with: .color(color.opacity(0.9)), lineWidth: 1)

            // Vision carrier line
            var vLine = Path()
            vLine.move(to: CGPoint(x: 0, y: y(0)))
            vLine.addLine(to: CGPoint(x: peakX, y: y(0)))
            context.stroke(vLine, with: .color(color), lineWidth: 1.6)

            // Sound carrier spike (+4.5 / +6.5 MHz)
            let sY = y(tv.system.soundCarrierHz / 1_000_000)
            var sLine = Path()
            sLine.move(to: CGPoint(x: 0, y: sY))
            sLine.addLine(to: CGPoint(x: peakX * 0.72, y: sY))
            context.stroke(sLine, with: .color(.cyan.opacity(0.9)), lineWidth: 1.4)

            context.draw(Text("V").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundColor(color),
                         at: CGPoint(x: w - 6, y: y(0)), anchor: .center)
            context.draw(Text("S").font(.system(size: 7, weight: .bold, design: .monospaced)).foregroundColor(.cyan),
                         at: CGPoint(x: w - 6, y: sY), anchor: .center)
        }
        .background(.black.opacity(0.58))
        .overlay(Rectangle().stroke(.white.opacity(0.08), lineWidth: 0.5))
    }
}

// MARK: - Special Wideband Terrestrial TV Receiver Card (TVR1–TVR2, Direct Raster, No CRT Filter)

@MainActor
struct RadioSceneTVRXCard: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @ObservedObject var display: RadioSceneTVDisplay
    @Binding var rx: RadioSceneTVRX
    let index: Int
    @State private var details = false
    @State private var enlarged = false

    private let color = radioTVGold

    private func lockColor(_ lock: TelevisionLock?) -> Color {
        switch lock {
        case .locked: return Color(red: 0.30, green: 0.90, blue: 0.52)
        case .holding: return color
        default: return Color.white.opacity(0.22)
        }
    }

    var body: some View {
        let link = display.link
        let rec = display.reception
        VStack(spacing: 4) {
            // Header bar: TVR badge, system picker, VFO, audio, antenna, enlarge, settings, remove
            HStack(spacing: 4) {
                HStack(spacing: 3) {
                    Image(systemName: "tv")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(color)
                    Text("TVR\(index + 1)")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(color)
                }

                Menu {
                    ForEach(TerrestrialSystem.allCases, id: \.self) { sys in
                        Button {
                            rx.system = sys
                            rx.rfBandwidthMHz = sys.channelMHz
                        } label: {
                            if rx.system == sys {
                                Label(sys.rawValue, systemImage: "checkmark")
                            } else {
                                Text(sys.rawValue)
                            }
                        }
                    }
                } label: {
                    Text(rx.system == .palDK ? "PAL" : "NTSC")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.ink)
                        .padding(.horizontal, 5)
                        .frame(height: 18)
                        .background(Color.black.opacity(0.55))
                        .overlay(Rectangle().stroke(color.opacity(0.45), lineWidth: 0.6))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)

                RadioVFOControl(
                    frequencyHz: $rx.tuningHz,
                    color: color,
                    enabled: rx.enabled,
                    decimals: 3,
                    fontSize: 10.0,
                    showsUnit: true
                ) {
                    if !model.settings.tvTransmitters.isEmpty {
                        ForEach(Array(model.settings.tvTransmitters.enumerated()), id: \.element.id) { idx, tx in
                            Button(String(format: L("Sync to TVT%d (%@ · %@)"), idx + 1, tx.system.rawValue, RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                rx.system = tx.system
                                rx.rfBandwidthMHz = tx.system.channelMHz
                                rx.tuningHz = tx.carrierHz
                            }
                        }
                        Divider()
                    }
                    ForEach(RadioSceneTVChannelPreset.catalog) { preset in
                        Button(L(preset.title)) {
                            rx.system = preset.system
                            rx.rfBandwidthMHz = preset.system.channelMHz
                            rx.tuningHz = preset.visionHz
                        }
                    }
                }
                .frame(maxWidth: 118)

                Spacer(minLength: 2)

                Button {
                    model.tvRuntime.setAudioEnabled(!display.audioEnabled, for: rx.id, model: model)
                } label: {
                    Image(systemName: display.audioEnabled ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.system(size: 9))
                        .foregroundStyle(display.audioEnabled ? color : TVPropagationPalette.muted)
                        .frame(width: 20, height: 18)
                        .background(display.audioEnabled ? color.opacity(0.2) : Color.black.opacity(0.45))
                        .overlay(Rectangle().stroke(display.audioEnabled ? color.opacity(0.75) : .white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Toggle TV FM sound output"))

                RadioAntennaButton(antenna: $rx.antenna, frequencyHz: $rx.tuningHz,
                                   station: "TVR\(index + 1)", accent: color, height: 18)

                Button {
                    enlarged = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.ink.opacity(0.85))
                        .frame(width: 20, height: 18)
                        .background(Color.black.opacity(0.45))
                        .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Open enlarged TV monitor & RF spectra"))

                Button {
                    details = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.ink.opacity(0.85))
                        .frame(width: 20, height: 18)
                        .background(Color.black.opacity(0.45))
                        .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Configure TV receiver tuner, AFT, AGC, Y/C decoder & sync"))

                Button {
                    model.removeTVRX(rx.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .frame(width: 18, height: 18)
                        .background(Color.black.opacity(0.45))
                        .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Remove TV Receiver"))
            }

            // Direct 4:3 Analog TV Raster Display (No CRT filter)
            HStack(spacing: 6) {
                ZStack {
                    Color.black
                    if let cg = display.image {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: "tv")
                                .font(.system(size: 20))
                                .foregroundStyle(color.opacity(0.45))
                            Text(L("Press Play to tune terrestrial TV"))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                        }
                    }

                    // Subtle top-left badge showing matched station or NO SIGNAL
                    VStack {
                        HStack {
                            if let idx = link?.matchedTXIndex {
                                Text(String(format: "TVT%d · C/N %.0f dB", idx + 1, link?.carrierToNoiseDB ?? 0))
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4).padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 2))
                            } else {
                                Text(L("NO CARRIER · SNOW"))
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(color)
                                    .padding(.horizontal, 4).padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 2))
                            }
                            Spacer()
                            if display.fps > 0.5 {
                                Text(display.dspMS > 0.1
                                     ? String(format: "%.0f fps · %.0f ms", display.fps, display.dspMS)
                                     : String(format: "%.0f fps", display.fps))
                                    .font(.system(size: 7, design: .monospaced))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .padding(.horizontal, 3.5).padding(.vertical, 1)
                                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
                            }
                        }
                        Spacer()
                    }
                    .padding(4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .overlay(Rectangle().stroke(color.opacity(0.35), lineWidth: 0.75))
                .onTapGesture { enlarged = true }

                // Compact side instrument strip (Sync LEDs + RF Telemetry + Quick AFT/AGC)
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("SYNC LOCK"))
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    HStack(spacing: 5) {
                        syncLED("H", rec?.synchronization.horizontal)
                        syncLED("V", rec?.synchronization.vertical)
                        syncLED("C", rec?.synchronization.color)
                    }

                    Divider().opacity(0.18)

                    telemetryRow("SIG", String(format: "%.1f dBm", link?.receivedSignalDB ?? -140))
                    telemetryRow("C/N", String(format: "%.1f dB", link?.carrierToNoiseDB ?? 0))
                    telemetryRow("Δf", String(format: "%+.0f kHz", link?.tuningOffsetKHz ?? 0))
                    telemetryRow("AGC", String(format: "%.1f dB", rec?.agcDB ?? 0))
                    telemetryRow("SND", String(format: "%.0f dB", rec?.soundCarrierDB ?? -120))
                    if let intDB = link?.interferenceDB, intDB > -95 {
                        telemetryRow("INT", String(format: "%.0f dB", intDB), tint: .red)
                    }

                    Spacer(minLength: 0)

                    HStack(spacing: 4) {
                        miniToggle("AFT", active: rx.automaticFineTuning) { rx.automaticFineTuning.toggle() }
                        miniToggle("AGC", active: rx.automaticGain) { rx.automaticGain.toggle() }
                    }
                }
                .frame(width: 84)
            }
            .frame(minHeight: 112, maxHeight: .infinity)
        }
        .padding(6)
        .background(Color(red: 0.105, green: 0.098, blue: 0.088))
        .overlay(Rectangle().stroke(color.opacity(0.32), lineWidth: 0.75))
        .overlay { RadioCardHoverBorder(hover: model.hover, id: rx.id, color: color) }
        .onHover { hovering in
            if hovering { model.hover.setHover(rx.id) }
            else if model.hover.stationID == rx.id { model.hover.setHover(nil) }
        }
        .onAppear {
            if !model.clock.playing && display.image == nil {
                model.tvRuntime.schedulePausedRefresh(model: model)
            }
        }
        .popover(isPresented: $enlarged) {
            enlargedMonitorPopover
        }
        .popover(isPresented: $details) {
            receiverDetailsPopover
        }
    }

    private var popoverTitle: String {
        "TVR\(index + 1) · \(rx.system.rawValue) · \(RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))"
    }

    @ViewBuilder
    private var enlargedMonitorPopover: some View {
        let rec = display.reception
        TVServicePanel(title: popoverTitle, width: 580) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    Color.black
                    if let cg = display.image {
                        Image(decorative: cg, scale: 1.0)
                            .resizable()
                            .aspectRatio(4.0 / 3.0, contentMode: .fit)
                    } else {
                        Text(L("No decoded TV frame yet")).foregroundStyle(TVPropagationPalette.muted)
                    }
                }
                .frame(width: 544, height: 408)
                .overlay(Rectangle().stroke(color.opacity(0.45), lineWidth: 0.8))

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        syncLED("H", rec?.synchronization.horizontal)
                        syncLED("V", rec?.synchronization.vertical)
                        syncLED("CLR", rec?.synchronization.color)
                    }
                    if let rec {
                        Text(String(format: "Lines %d · Color %d · AGC %.1f dB · Err %+.0f Hz · SND %.1f dB",
                                    rec.recoveredLines, rec.colorLockedLines, rec.agcDB, rec.carrierErrorHz, rec.soundCarrierDB))
                            .font(.system(size: 9, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(TVPropagationPalette.muted)
                    }
                    Spacer()
                    Button {
                        saveCurrentPNG()
                    } label: {
                        Label(L("Save PNG…"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(display.image == nil)
                }
            }
        }
    }

    @ViewBuilder
    private var receiverDetailsPopover: some View {
        TVServicePanel(title: popoverTitle, width: 510) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    TVRotaryParameter(name: "RF Gain", value: $rx.gainDB, range: RadioSceneTVRX.gainRange, initial: 0, step: 0.5, unit: "dB", digits: 1)
                    TVRotaryParameter(name: "Noise Fig", value: $rx.noiseFigureDB, range: RadioRFCalibration.rxNoiseFigureRangeDB, initial: RadioRFCalibration.defaultRXNoiseFigureDB, step: 0.5, unit: "dB", digits: 1)
                    TVRotaryParameter(name: "IF BW", value: $rx.rfBandwidthMHz, range: RadioSceneTVRX.rfBandwidthRange, initial: rx.system.channelMHz, step: 0.25, unit: "MHz", digits: 2)
                    TVRotaryParameter(name: "Manual AGC", value: $rx.manualGainDB, range: -20...80, initial: 0, step: 1, unit: "dB", digits: 0, active: !rx.automaticGain)
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(L("AFT"), isOn: $rx.automaticFineTuning)
                        Toggle(L("AGC"), isOn: $rx.automaticGain)
                        Toggle(L("Front-end sat"), isOn: $rx.frontEnd.enabled)
                    }
                    .font(.system(size: 10))
                }

                Divider().opacity(0.2)

                HStack(spacing: 10) {
                    Picker(L("Y/C separation"), selection: $rx.decoder.separation) {
                        Text(L("Notch")).tag(TVSeparation.notch)
                        Text(L("Comb")).tag(TVSeparation.comb)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 150)

                    Picker(L("Sound"), selection: $rx.frontEnd.soundDetection) {
                        Text(L("Split")).tag(TVSoundDetectionMode.splitSound)
                        Text(L("Intercarrier")).tag(TVSoundDetectionMode.intercarrier)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)

                    Toggle(L("PAL delay"), isOn: $rx.decoder.palDelayLine)
                        .disabled(rx.system != .palDK)
                        .font(.system(size: 10))
                }

                HStack(spacing: 10) {
                    TVRotaryParameter(name: "Chroma leak", value: $rx.decoder.chromaLeakage, range: 0...1, initial: 0, step: 0.02, digits: 0, percent: true)
                    TVRotaryParameter(name: "Comb failure", value: $rx.decoder.combFailure, range: 0...1, initial: 0, step: 0.02, digits: 0, percent: true, active: rx.decoder.separation == .comb)
                    TVRotaryParameter(name: "H jitter", value: $rx.receiverDamage.horizontalJitterUS, range: 0...8, initial: 0, step: 0.1, unit: "µs", digits: 1, active: rx.receiverDamage.syncEnabled)
                    TVRotaryParameter(name: "V hold", value: $rx.receiverDamage.verticalHoldHz, range: -2...2, initial: 0, step: 0.05, unit: "Hz", digits: 2, active: rx.receiverDamage.syncEnabled)
                }

                HStack(spacing: 12) {
                    Toggle(L("Sync circuit aging"), isOn: $rx.receiverDamage.syncEnabled)
                    Spacer()
                    Picker(L("DSP Profile"), selection: Binding(
                        get: { rx.performance == .full },
                        set: { rx.performance = $0 ? .full : .mobile }
                    )) {
                        Text(L("Realtime")).tag(false)
                        Text(L("Reference")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
                .font(.system(size: 10))

                Divider().opacity(0.2)

                HStack(spacing: 10) {
                    RadioRotaryParameter(name: "Position X", value: $rx.positionKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                    if model.settings.propagation.dimension == .twoD {
                        RadioRotaryParameter(name: "Position Y", value: $rx.positionYKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                    }
                    RadioRotaryParameter(name: "Antenna Height", value: $rx.heightM, range: 2...150, initial: 15, step: 1, unit: "m", digits: 0)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(L("Antenna")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                        RadioAntennaButton(antenna: $rx.antenna, frequencyHz: $rx.tuningHz,
                                           station: "TVR\(index + 1)", accent: color, height: 22)
                    }
                }

                Divider().opacity(0.2)

                HStack {
                    Spacer()
                    Button(role: .destructive) {
                        details = false
                        model.removeTVRX(rx.id)
                    } label: {
                        Label(L("Remove TV Receiver"), systemImage: "trash")
                    }
                    .buttonStyle(.bordered)
                    .font(.system(size: 10))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func syncLED(_ label: String, _ lock: TelevisionLock?) -> some View {
        HStack(spacing: 2.5) {
            Circle()
                .fill(lockColor(lock))
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundStyle(lock == .locked ? TVPropagationPalette.ink : TVPropagationPalette.muted)
        }
    }

    private func telemetryRow(_ key: String, _ value: String, tint: Color? = nil) -> some View {
        HStack(spacing: 2) {
            Text(key)
                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
            Spacer(minLength: 2)
            Text(value)
                .font(.system(size: 7.5, weight: .medium, design: .monospaced)).monospacedDigit()
                .foregroundStyle(tint ?? TVPropagationPalette.ink.opacity(0.9))
                .lineLimit(1)
        }
    }

    private func miniToggle(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .foregroundStyle(active ? color : TVPropagationPalette.muted)
                .frame(maxWidth: .infinity, minHeight: 16, maxHeight: 16)
                .background(active ? color.opacity(0.2) : Color.white.opacity(0.05))
                .overlay(Rectangle().stroke(active ? color.opacity(0.75) : .white.opacity(0.14), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
    }

    private func saveCurrentPNG() {
        guard let cg = display.image else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "TVR\(index + 1)-\(rx.system.rawValue).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }
}
