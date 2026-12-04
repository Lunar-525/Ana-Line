import SwiftUI
import UniformTypeIdentifiers
import AnalogCore

enum RadioMixerViewFilter: CaseIterable, Hashable {
    case all16, first8, activeOnly

    var title: String {
        switch self {
        case .all16: L("16 Ch")
        case .first8: L("8 Ch")
        case .activeOnly: L("Active")
        }
    }
}

enum RadioEnvironmentTab: CaseIterable, Hashable {
    case channel, terrain, weather

    var title: String {
        switch self {
        case .channel: L("RF & Echo")
        case .terrain: L("Terrain")
        case .weather: L("Weather")
        }
    }
}

@MainActor
struct RadioSceneView: View {
    @ObservedObject var model: RadioSceneModel
    var bottomHeight: CGFloat = 368
    @State private var environmentPresented = false
    @State private var environmentTab: RadioEnvironmentTab = .channel
    @State private var mixerFilter: RadioMixerViewFilter = .all16

    var body: some View {
        RadioSceneTelemetry.sceneBodies += 1
        return VStack(alignment: .leading, spacing: 6) {
            RadioSceneTransport(
                model: model,
                onOpenEnvironment: {
                    environmentTab = .channel
                    environmentPresented = true
                }
            )

            RadioSceneMixerHeader(
                model: model,
                markerSignal: model.markerSignal,
                filter: $mixerFilter
            )

            // 16-slot DAW-style horizontal mixer rack (16 underlying slots preserved)
            RadioSceneMixerRack(model: model, markerSignal: model.markerSignal, filter: mixerFilter)
                .frame(height: 262)

            // Bottom 3-column workspace: Propagation | Stacked RX1 & RX2 | 768 kHz Panorama
            HStack(alignment: .top, spacing: 8) {
                RadioScenePropagationView(
                    model: model,
                    signal: model.mapSignal,
                    onOpenWeatherInspector: {
                        environmentTab = .weather
                        environmentPresented = true
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        Text("RX \(model.settings.receivers.count) / \(RadioSceneSettings.receiverSlots)")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        Spacer(minLength: 4)
                        if let lastRX = model.settings.receivers.last, model.settings.receivers.count > 1 {
                            Button {
                                model.removeRX(lastRX.id)
                            } label: {
                                HStack(spacing: 2) {
                                    Image(systemName: "minus")
                                    Text("RX\(model.settings.receivers.count)")
                                }
                                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                                .padding(.horizontal, 6).padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.45))
                                .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .help(L("Remove second receiver"))
                        }
                        Button {
                            model.addRX()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus")
                                Text(L("Add RX"))
                            }
                            .font(.system(size: 8, weight: .semibold, design: .monospaced))
                            .foregroundStyle(model.settings.receivers.count < 2 ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                            .padding(.horizontal, 6).padding(.vertical, 2.5)
                            .background(Color.black.opacity(0.45))
                            .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.settings.receivers.count >= RadioSceneSettings.receiverSlots)
                    }
                    .frame(height: 19)

                    if model.settings.receivers.isEmpty {
                        Text(L("Click “+ Add RX” to create a receiver"))
                            .font(.system(size: 10))
                            .foregroundStyle(TVPropagationPalette.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .modifier(RadioPanelSurface())
                    } else {
                        ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { index, receiver in
                            RadioSceneRXCard(
                                model: model,
                                signal: model.stationSignal(receiver.id),
                                station: rxBinding(receiver.id),
                                index: index
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                RadioSceneEnvironmentPanel(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(height: max(368, bottomHeight))

            RadioSceneStatus(clock: model.clock)
                .frame(height: 14)
        }
        .padding(6)
        .popover(isPresented: $environmentPresented) {
            RadioEnvironmentInspector(model: model, tab: $environmentTab)
        }
    }

    private func rxBinding(_ id: UUID) -> Binding<RadioSceneRX> {
        Binding(get: { model.settings.receivers.first { $0.id == id } ?? RadioSceneRX(id: id) },
                set: { value in model.editRX(id) { $0 = value } })
    }
}

// MARK: - Unified Compact Transport & Monitor Bar (Zero Rotary Overflow)

@MainActor
private struct RadioSceneTransport: View {
    @ObservedObject var model: RadioSceneModel
    let onOpenEnvironment: () -> Void
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        HStack(spacing: 8) {
            RadioScenePlayButton(model: model)
                .frame(width: 122)

            RadioActionButton(title: L("Reset"), symbol: "arrow.counterclockwise", height: 36, action: model.resetTime)
                .frame(width: 88)

            Menu {
                Button(L("Co-Channel Crosstalk (100 MHz)")) { model.demo(0) }
                Button(L("Adjacent-Channel Selectivity (100 / 100.012 MHz)")) { model.demo(1) }
                Button(L("FM Capture Effect (100 MHz)")) { model.demo(2) }
                Divider()
                Button(L("Cross-Band 2D Propagation (50.1 vs 2412 MHz)")) { model.demo(3) }
                Divider()
                Button(L("WFM Stereo + RDS (98.5 MHz)")) { model.demo(4) }
                Button(L("RTTY 45.45 / 170 Hz (145.0 MHz)")) { model.demo(5) }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "sparkles.tv")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(L("Demos"))
                        .font(.system(size: 10.5, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                .foregroundStyle(TVPropagationPalette.ink)
                .padding(.horizontal, 9)
                .frame(height: 36)
                .background(TVPropagationPalette.panel)
                .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.75))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            RadioSelectionStrip(
                options: RadioSceneMonitor.allCases,
                selection: $model.monitor,
                label: { $0.rawValue },
                height: 36
            )
            .frame(width: 186)
            .accessibilityLabel(L("Monitor RX routing; L / R splits RX 1 and RX 2 to stereo channels"))

            HStack(spacing: 6) {
                Button {
                    model.muted.toggle()
                } label: {
                    Image(systemName: model.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(model.muted ? Color.orange : TVPropagationPalette.ink)
                        .frame(width: 26, height: 26)
                        .background(model.muted ? Color.orange.opacity(0.18) : Color.white.opacity(0.05))
                        .overlay(Rectangle().stroke(model.muted ? Color.orange.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.muted ? L("Unmute") : L("Mute"))

                RadioHorizontalBar(
                    title: L("MON VOL"),
                    value: Binding(get: { Double(model.volume) }, set: { model.volume = Float($0) }),
                    range: 0...1,
                    initial: 0.4,
                    step: 0.01,
                    formatValue: { String(format: "%.0f%%", $0 * 100) },
                    accent: accent,
                    enabled: !model.muted
                )
                .frame(width: 106)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.75))

            Spacer(minLength: 4)

            Button(action: onOpenEnvironment) {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(L("Channel & Weather"))
                        .font(.system(size: 10, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(TVPropagationPalette.ink)
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(TVPropagationPalette.panel)
                .overlay(Rectangle().stroke(accent.opacity(0.45), lineWidth: 0.75))
            }
            .buttonStyle(.plain)

            RadioSceneTimer(clock: model.clock)
        }
        .frame(height: 36)
    }
}

@MainActor
private struct RadioScenePlayButton: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    init(model: RadioSceneModel) { self.model = model; clock = model.clock }
    var body: some View {
        RadioActionButton(
            title: clock.playing ? L("Pause Scene") : L("Start Scene"),
            symbol: clock.playing ? "pause.fill" : "play.fill",
            active: clock.playing,
            height: 36,
            action: model.toggle
        )
        .keyboardShortcut(.space, modifiers: [])
        .disabled(model.settings.receivers.isEmpty)
    }
}

@MainActor
private struct RadioSceneTimer: View {
    @ObservedObject var clock: RadioSceneClock
    var body: some View {
        HStack(spacing: 5) {
            if clock.recording {
                Circle().fill(Color.red).frame(width: 6, height: 6)
            }
            Text(String(format: "%02d:%02d", Int(clock.seconds) / 60, Int(clock.seconds) % 60))
                .font(.system(size: 12, weight: .semibold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(clock.playing ? TVPropagationPalette.ink : TVPropagationPalette.muted)
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .background(TVPropagationPalette.panel)
        .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.75))
        .accessibilityLabel(L("Scene time"))
        .accessibilityValue(String(format: "%.1f s", clock.seconds))
    }
}

// MARK: - TX Mixer Header & 16-Slot Rack

@MainActor
private struct RadioSceneMixerHeader: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    @Binding var filter: RadioMixerViewFilter

    var body: some View {
        let onCount = model.settings.transmitters.filter(\.enabled).count
        return HStack(spacing: 8) {
            Text(String(format: L("TX MIXER · ON %d / %d"), onCount, RadioSceneSettings.transmitterSlots))
                .font(.system(size: 9.5, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVPropagationPalette.ink)

            RadioDarkTabStrip(
                options: RadioMixerViewFilter.allCases,
                selection: $filter,
                label: { $0.title },
                height: 18
            )
            .frame(width: 148)
            .help(L("Filter displayed mixer strips (all 16 transmitter slots stay intact)"))

            if !model.soloedTX.isEmpty {
                Button {
                    model.clearSolo()
                } label: {
                    HStack(spacing: 3) {
                        Text("SOLO (\(model.soloedTX.count))")
                        Image(systemName: "xmark")
                    }
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.orange)
                }
                .buttonStyle(.plain)
                .help(L("Clear Solo and restore all powered transmitters"))
            }

            Spacer(minLength: 4)

            Text(L("30–3000 MHz · Scroll/drag digits to tune · Drop audio onto any CH"))
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
                .lineLimit(1)
        }
        .frame(height: 20)
    }
}

@MainActor
private struct RadioSceneMixerRack: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    let filter: RadioMixerViewFilter

    private var visibleEnumerated: [(offset: Int, element: RadioSceneTX)] {
        let all = Array(model.settings.transmitters.enumerated())
        switch filter {
        case .all16:
            return all
        case .first8:
            return Array(all.prefix(8))
        case .activeOnly:
            return all.filter { $0.element.enabled || model.isSoloed($0.element.id) }
        }
    }

    var body: some View {
        let items = visibleEnumerated
        ZStack(alignment: .trailing) {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 4) {
                    if items.isEmpty {
                        HStack(spacing: 10) {
                            Text(L("All 16 transmitters are currently powered off."))
                                .font(.system(size: 10))
                                .foregroundStyle(TVPropagationPalette.muted)
                            if let first = model.settings.transmitters.first {
                                Button(L("Power On CH 01")) {
                                    model.editTX(first.id) { $0.enabled = true }
                                }
                                .buttonStyle(.bordered)
                                .font(.system(size: 9.5))
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 254)
                    } else {
                        ForEach(items, id: \.element.id) { index, station in
                            RadioSceneTXCard(
                                model: model,
                                signal: model.stationSignal(station.id),
                                station: txBinding(station.id),
                                index: index
                            )
                            .frame(width: 102, height: 254)
                        }
                    }
                }
                .padding(.vertical, 3)
                .padding(.horizontal, 3)
            }

            if filter == .all16 {
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.58)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: 16)
                .allowsHitTesting(false)
            }
        }
        .background(Color.black.opacity(0.32))
        .overlay(Rectangle().stroke(.white.opacity(0.09), lineWidth: 0.5))
    }

    private func txBinding(_ id: UUID) -> Binding<RadioSceneTX> {
        Binding(get: { model.settings.transmitters.first { $0.id == id } ?? RadioSceneTX(id: id) },
                set: { value in model.editTX(id) { $0 = value } })
    }
}

@MainActor
private struct RadioSceneStatus: View {
    @ObservedObject var clock: RadioSceneClock
    var body: some View {
        HStack {
            Text(clock.status).font(.system(size: 9.5)).textSelection(.enabled).lineLimit(1)
            Spacer()
            Text(String(format: L("DSP %.2f · Sched %.2f / 21.33 ms · FIFO %lld · Underrun %lld"),
                        clock.processingMS, clock.scheduleMS,
                        clock.fifoMinimum == Int.max ? -1 : Int64(clock.fifoMinimum), clock.underruns))
                .font(.system(size: 8.5, design: .monospaced)).monospacedDigit()
        }
        .foregroundStyle(TVPropagationPalette.muted)
    }
}

// MARK: - Imported Audio Clip Progress Scrubber (Popover + Inline Strip Fill)

@MainActor
private struct RadioClipScrubber: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    let txID: UUID
    let accent: Color

    init(model: RadioSceneModel, txID: UUID, accent: Color) {
        self.model = model
        self.clock = model.clock
        self.txID = txID
        self.accent = accent
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    var body: some View {
        if let clip = model.clips[txID], clip.durationSeconds > 0 {
            let duration = clip.durationSeconds
            let currentSample = Int64(clock.seconds * 48_000)
            let position = clip.positionSeconds(at: currentSample)
            let fraction = CGFloat(min(1, max(0, position / duration)))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(L("Clip Progress"))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    Spacer()
                    Text("\(formatTime(position)) / \(formatTime(duration))")
                        .font(.system(size: 9, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVPropagationPalette.ink)
                }
                GeometryReader { geometry in
                    let w = max(1, geometry.size.width)
                    let h = geometry.size.height
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.black.opacity(0.65))
                        Rectangle()
                            .fill(accent.opacity(0.75))
                            .frame(width: w * fraction, height: h - 2)
                        Rectangle()
                            .fill(.white)
                            .frame(width: 3, height: h)
                            .offset(x: min(w - 3, max(0, w * fraction - 1.5)))
                    }
                    .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.5))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        let frac = min(1, max(0, Double(drag.location.x / w)))
                        model.seekSource(txID, toSeconds: frac * duration)
                    })
                }
                .frame(height: 12)
            }
            .help(L("Drag to scrub imported audio loop position"))
        }
    }
}

/// Lightweight inline progress fill rendered only on strips that hold an imported clip.
@MainActor
private struct RadioTXInlineClipFill: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    let txID: UUID
    let color: Color

    init(model: RadioSceneModel, txID: UUID, color: Color) {
        self.model = model
        self.clock = model.clock
        self.txID = txID
        self.color = color
    }

    var body: some View {
        GeometryReader { geo in
            if let clip = model.clips[txID], clip.durationSeconds > 0 {
                let pos = clip.positionSeconds(at: Int64(clock.seconds * 48_000))
                let frac = CGFloat(min(1, max(0, pos / clip.durationSeconds)))
                Rectangle()
                    .fill(color.opacity(0.28))
                    .frame(width: geo.size.width * frac, height: geo.size.height)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Isolated hover border overlay so pointer movement never rebuilds `RadioSceneTXCard`.
@MainActor
private struct RadioCardHoverBorder: View {
    @ObservedObject var hover: RadioHoverState
    let id: UUID
    let color: Color

    var body: some View {
        Rectangle()
            .stroke(color, lineWidth: hover.stationID == id ? 1.5 : 0)
            .allowsHitTesting(false)
    }
}

// MARK: - DAW Mixer Channel Strip (16-Slot TX, SDR VFO + Solo + Drop Audio)

@MainActor
private struct RadioSceneTXCard: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @Binding var station: RadioSceneTX
    let index: Int
    @State private var details = false
    @State private var dropTargeted = false
    private var color: Color { stationColor(index) }

    var body: some View {
        RadioSceneTelemetry.cardBodies += 1
        let soloed = model.isSoloed(station.id)
        let effectiveOn = model.isEffectivelyOnAir(station)
        let mutedBySolo = !soloed && !model.soloedTX.isEmpty && station.enabled

        return VStack(spacing: 0) {
            Rectangle()
                .fill(soloed ? Color.orange : (effectiveOn ? color : color.opacity(0.2)))
                .frame(height: 3)

            VStack(spacing: 4) {
                // Header: CH index, Solo (S), Power (ON/OFF)
                HStack(spacing: 3) {
                    Text(String(format: "CH%02d", index + 1))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(effectiveOn ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                    Spacer(minLength: 1)
                    Button {
                        model.toggleSolo(station.id)
                    } label: {
                        Text("S")
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .frame(width: 15, height: 15)
                            .background(soloed ? Color.orange : Color.white.opacity(0.05))
                            .foregroundStyle(soloed ? Color.black : TVPropagationPalette.muted)
                            .overlay(Rectangle().stroke(soloed ? Color.orange : .white.opacity(0.14), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("Solo this transmitter"))
                    .accessibilityLabel("TX \(index + 1) Solo")

                    Button {
                        station.enabled.toggle()
                    } label: {
                        Text(station.enabled ? "ON" : "OFF")
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 4)
                            .frame(height: 15)
                            .background(station.enabled ? color.opacity(mutedBySolo ? 0.1 : 0.25) : Color.white.opacity(0.05))
                            .foregroundStyle(station.enabled ? (mutedBySolo ? color.opacity(0.55) : color) : TVPropagationPalette.muted)
                            .overlay(Rectangle().stroke(station.enabled ? color.opacity(mutedBySolo ? 0.35 : 0.8) : .white.opacity(0.14), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(format: L("TX %d Power"), index + 1))
                }

                // Mode selector
                Picker(L("Modulation"), selection: $station.mode) {
                    ForEach(RadioSceneMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .font(.system(size: 9))
                .frame(height: 19)
                .accessibilityLabel(String(format: L("TX %d Modulation"), index + 1))

                // SDR Per-Digit VFO (single chevron, zero double-arrow glitch)
                RadioVFOControl(
                    frequencyHz: $station.carrierHz,
                    color: color,
                    enabled: effectiveOn,
                    decimals: 3,
                    fontSize: 10.0
                ) {
                    ForEach(RadioBandPreset.allCases) { preset in
                        Button(preset.localizedTitle) { station.carrierHz = preset.frequencyHz }
                    }
                    if !model.settings.receivers.isEmpty {
                        Divider()
                        ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                            Button(String(format: L("Sync to RX %d (%@)"), idx + 1, RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))) {
                                station.carrierHz = rx.tuningHz
                            }
                        }
                    }
                }

                // Endless VFO Vernier Wheel + Occupied Bandwidth Readout (zero 7-segment overflow!)
                HStack(spacing: 4) {
                    RadioVernierDial(
                        frequencyHz: $station.carrierHz,
                        stepHz: 500,
                        enabled: true,
                        accent: NSColor(color)
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(L("VFO FINE"))
                            .font(.system(size: 6.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Text(String(format: "BW %.1fk", station.parameters.bandwidth(station.mode) / 1000))
                            .font(.system(size: 7.5, weight: .medium, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(effectiveOn ? TVPropagationPalette.ink.opacity(0.85) : TVPropagationPalette.muted)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 23)

                // DAW Power Fader + Zero-IF Vertical Spectrum
                HStack(spacing: 4) {
                    RadioMixerFader(value: $station.powerDB, range: -60...12, color: color, enabled: effectiveOn)
                        .frame(width: 36, height: 118)
                    RadioTXVerticalSpectrum(display: model.txDisplay(station.id), station: $station, color: color, active: effectiveOn)
                        .frame(maxWidth: .infinity).frame(height: 118)
                        .opacity(effectiveOn ? 1 : 0.28)
                }

                // Audio Source / Morse / Clip Progress Button
                Button {
                    details = true
                } label: {
                    ZStack(alignment: .leading) {
                        if model.clips[station.id] != nil {
                            RadioTXInlineClipFill(model: model, txID: station.id, color: color)
                        }
                        HStack(spacing: 3) {
                            Image(systemName: station.mode == .cw ? "ellipsis.rectangle"
                                  : station.mode == .rtty ? "text.alignleft"
                                  : (model.sourceNames[station.id] != nil ? "waveform" : (station.mode == .wfm ? "dot.radiowaves.left.and.right" : "tuningfork")))
                                .font(.system(size: 7.5))
                                .foregroundStyle(effectiveOn ? color : TVPropagationPalette.muted)
                            Text(sourceButtonLabel)
                                .font(.system(size: 8, design: .monospaced))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(height: 19)
                    .background(model.sourceNames[station.id] != nil ? color.opacity(0.12) : .white.opacity(0.05))
                    .overlay(Rectangle().stroke(model.sourceNames[station.id] != nil ? color.opacity(0.45) : .white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help(L("Click to configure audio source, position & modulation · or drop an audio file onto this strip"))
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
        }
        .background(Color(white: effectiveOn ? 0.125 : 0.088))
        .overlay(
            Rectangle().stroke(
                dropTargeted ? color : (soloed ? Color.orange.opacity(0.75) : (effectiveOn ? color.opacity(0.3) : .white.opacity(0.08))),
                lineWidth: dropTargeted ? 2 : 0.75
            )
        )
        .overlay { RadioCardHoverBorder(hover: model.hover, id: station.id, color: color) }
        .onHover { hovering in
            if hovering {
                model.hover.stationID = station.id
            } else if model.hover.stationID == station.id {
                model.hover.stationID = nil
            }
        }
        .onDrop(of: [UTType.fileURL, UTType.audio], isTargeted: $dropTargeted) { providers in
            model.dropSource(station.id, providers: providers)
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: "CH \(index + 1) · \(station.mode.rawValue) · \(RadioFrequencyFormat.mhz(station.carrierHz, digits: 3))") {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Carrier Frequency")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            RadioVFOControl(
                                frequencyHz: $station.carrierHz,
                                color: color,
                                enabled: true,
                                decimals: 4,
                                fontSize: 11,
                                showsUnit: true
                            ) {
                                ForEach(RadioBandPreset.allCases) { preset in
                                    Button(preset.localizedTitle) { station.carrierHz = preset.frequencyHz }
                                }
                            }
                            .frame(width: 148)
                        }
                        TVRotaryParameter(name: "TX Power", value: $station.powerDB, range: -60...12, initial: 0, step: 0.5, unit: "dB", digits: 1)
                    }
                    HStack {
                        RadioRotaryParameter(name: "Position X", value: $station.positionKm, range: -10...10, initial: 1, step: 0.1, unit: "km")
                        if model.settings.propagation.dimension == .twoD {
                            RadioRotaryParameter(name: "Position Y", value: $station.positionYKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                        }
                        RadioRotaryParameter(name: "Antenna Height", value: $station.heightM, range: 2...300, initial: 40, step: 2, unit: "m", digits: 0)
                    }
                    if station.mode == .cw {
                        TextField(L("Morse Text"), text: Binding(get: { station.morseText }, set: { station.morseText = String($0.prefix(140)) }))
                            .textFieldStyle(.roundedBorder)
                        Text(L("Supports letters, digits & standard Morse punctuation."))
                            .font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                        RadioRotaryParameter(name: "Morse Speed", value: $station.wordsPerMinute, range: 5...60, initial: 20, step: 1, unit: "WPM", digits: 0)
                    } else if station.mode == .rtty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("RTTY Text")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            TextField(L("RTTY Text"), text: Binding(get: { station.rttyText }, set: { station.rttyText = String($0.prefix(200)) }))
                                .textFieldStyle(.roundedBorder)
                            Text(L("ITA2 5-bit Baudot: A–Z, 0–9 & standard punctuation."))
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                        }
                    } else {
                        HStack {
                            Button(model.loading == station.id ? L("Loading…") : L("Choose Audio File…")) {
                                model.chooseSource(station.id)
                            }
                            .disabled(model.loading != nil)
                            Button(L("Use Test Tone")) { model.clearSource(station.id) }
                        }
                        if let name = model.sourceNames[station.id] {
                            Text(name).font(.system(size: 10)).lineLimit(1)
                            RadioClipScrubber(model: model, txID: station.id, accent: color)
                        } else {
                            RadioRotaryParameter(name: "Tone Frequency", value: $station.toneHz, range: 100...5000, initial: 440, step: 10, unit: "Hz", digits: 0)
                        }
                    }
                    RadioSceneModeParameters(parameters: $station.parameters, mode: station.mode, receiver: false)
                }
            }
        }
    }

    private var sourceButtonLabel: String {
        if model.loading == station.id { return L("Loading…") }
        if station.mode == .cw { return station.morseText.isEmpty ? "CW" : station.morseText }
        if station.mode == .rtty { return station.rttyText.isEmpty ? "RTTY" : station.rttyText }
        if let name = model.sourceNames[station.id] { return name }
        return "\(Int(station.toneHz)) Hz"
    }
}

/// DAW-style vertical power fader (-60 to +12 dB) with 0 dB unity detent mark.
@MainActor
private struct RadioMixerFader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    let color: Color
    let enabled: Bool

    private func normalized(_ v: Float) -> CGFloat {
        CGFloat(min(1, max(0, (v - range.lowerBound) / (range.upperBound - range.lowerBound))))
    }

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geometry in
                let h = max(1, geometry.size.height)
                let w = geometry.size.width
                let capH: CGFloat = 15
                let travel = max(1, h - capH)
                let norm = normalized(value)
                let capY = travel * (1 - norm)
                let zeroY = travel * (1 - normalized(0)) + capH / 2

                ZStack(alignment: .top) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.black.opacity(0.75))
                        .frame(width: 6, height: h - 4)
                        .offset(y: 2)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(.white.opacity(0.1), lineWidth: 0.5))

                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(enabled ? color.opacity(0.6) : .white.opacity(0.15))
                        .frame(width: 4, height: max(2, h - capY - capH / 2 - 2))
                        .offset(y: capY + capH / 2)

                    HStack(spacing: 0) {
                        Rectangle().fill(.white.opacity(0.45)).frame(width: 4, height: 1)
                        Spacer()
                        Rectangle().fill(.white.opacity(0.45)).frame(width: 4, height: 1)
                    }
                    .frame(width: w - 6)
                    .offset(y: zeroY)

                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(
                            colors: [Color(white: 0.42), Color(white: 0.24), Color(white: 0.34)],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .frame(width: w - 6, height: capH)
                        .overlay(Rectangle().fill(enabled ? color : .white.opacity(0.45)).frame(height: 1.5))
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(.black.opacity(0.8), lineWidth: 0.75))
                        .shadow(color: .black.opacity(0.5), radius: 1.5, y: 1)
                        .offset(y: capY)
                }
                .frame(width: w, height: h)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    let frac = 1 - min(1, max(0, (drag.location.y - capH / 2) / travel))
                    let raw = range.lowerBound + Float(frac) * (range.upperBound - range.lowerBound)
                    value = (raw * 2).rounded() / 2
                })
                .onTapGesture(count: 2) { value = 0 }
            }
            Text(String(format: "%+.1f", value))
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)
        }
        .help(L("TX carrier drive fader (−60 to +12 dB) · double-click for 0 dB"))
    }
}

@MainActor
private struct RadioTXVerticalSpectrum: View {
    @ObservedObject var display: RadioSceneTXDisplay
    @Binding var station: RadioSceneTX
    let color: Color
    let active: Bool
    @State private var dragStartCarrier: Double?
    private let floor: Float = -100, ceiling: Float = 16, footer: CGFloat = 9
    private nonisolated var span: Double { RadioSceneSettings.sampleRate }

    var body: some View {
        RadioSceneTelemetry.spectrumBodies += 1
        return GeometryReader { geometry in
            Canvas { context, size in
                RadioSceneTelemetry.canvasDraws += 1
                let plot = max(1, size.height - footer), width = max(1, size.width)
                func y(_ offsetHz: Double) -> CGFloat { CGFloat(0.5 - offsetHz / span) * plot }
                func x(_ db: Float) -> CGFloat { width * CGFloat(min(1, max(0, (db - floor) / (ceiling - floor)))) }

                let half = station.parameters.bandwidth(station.mode) / 2
                let top = y(half), bottom = y(-half)
                if bottom > 0, top < plot {
                    context.fill(Path(CGRect(x: 0, y: top, width: width, height: max(1, bottom - top))),
                                 with: .color(color.opacity(0.18)))
                }

                var centerLine = Path()
                centerLine.move(to: CGPoint(x: 0, y: plot / 2))
                centerLine.addLine(to: CGPoint(x: width, y: plot / 2))
                context.stroke(centerLine, with: .color(active ? color.opacity(0.55) : .white.opacity(0.18)),
                               style: StrokeStyle(lineWidth: 0.75, dash: display.profile.isEmpty ? [2, 2] : []))

                let profile = display.profile
                if !profile.isEmpty {
                    let step = plot / CGFloat(max(1, profile.count))
                    var xs = [CGFloat](repeating: 0, count: profile.count)
                    for (row, power) in profile.enumerated() { xs[row] = x(power) }
                    var fill = Path(); fill.move(to: CGPoint(x: 0, y: 0))
                    for row in xs.indices { fill.addLine(to: CGPoint(x: xs[row], y: CGFloat(row) * step)) }
                    fill.addLine(to: CGPoint(x: 0, y: CGFloat(xs.count - 1) * step)); fill.closeSubpath()
                    context.fill(fill, with: .linearGradient(Gradient(colors: [color.opacity(0.08), color.opacity(0.48)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: width, y: 0)))
                    var trace = Path()
                    for row in xs.indices {
                        let point = CGPoint(x: xs[row], y: CGFloat(row) * step)
                        if row == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                    }
                    context.stroke(trace, with: .color(color), lineWidth: 1)
                } else if active {
                    // Idle preview silhouette showing nominal drive level & occupied bandwidth before playback starts
                    let driveX = x(station.powerDB)
                    var idleSpike = Path()
                    idleSpike.move(to: CGPoint(x: 0, y: plot / 2))
                    idleSpike.addLine(to: CGPoint(x: driveX, y: plot / 2))
                    context.stroke(idleSpike, with: .color(color.opacity(0.65)), lineWidth: 1.5)
                }

                let barWidth = max(8, width - 6)
                context.fill(Path(CGRect(x: 3, y: size.height - 5, width: barWidth, height: 2.5)),
                             with: .linearGradient(Gradient(colors: [.black, color.opacity(0.4), color]),
                                                   startPoint: CGPoint(x: 3, y: 0), endPoint: CGPoint(x: 3 + barWidth, y: 0)))
            }
            .background(.black.opacity(0.55))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        if dragStartCarrier == nil { dragStartCarrier = station.carrierHz }
                        let deltaHz = -Double(value.translation.height) * 250.0
                        station.carrierHz = RadioFrequencyFormat.clamped((dragStartCarrier ?? station.carrierHz) + deltaHz)
                    }
                    .onEnded { _ in dragStartCarrier = nil }
            )
        }
        .overlay(Rectangle().stroke(.white.opacity(0.08), lineWidth: 0.5))
        .help(L("Zero-IF channel RF spectrum (±384 kHz) · drag vertically to nudge carrier continuously"))
    }
}

// MARK: - Stacked Receiver Card (SDR 100 Hz VFO + Inline IF BW & RF Gain + Stateful Monitor)

@MainActor
private struct RadioSceneRXCard: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @Binding var station: RadioSceneRX
    let index: Int
    @State private var details = false
    private let accent = EditingTool.radio.logoAccentColor

    private var isMonitored: Bool {
        switch model.monitor {
        case .first: return index == 0
        case .second: return index == 1
        case .stereo: return true
        }
    }

    private var monitorBadgeLabel: String {
        switch model.monitor {
        case .stereo:
            return model.settings.receivers.count > 1 ? (index == 0 ? "● L" : "● R") : "● L/R"
        case .first:
            return index == 0 ? L("● MON") : L("MON")
        case .second:
            return index == 1 ? L("● MON") : L("MON")
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            // Header: RX index, mode, 100 Hz SDR VFO + single chevron, overload LED, stateful Monitor pill, settings, power
            HStack(spacing: 4) {
                Text("RX\(index + 1)")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(station.enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)

                Picker(L("Demodulation"), selection: $station.mode) {
                    ForEach(RadioSceneMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden()
                .frame(width: 58)
                .font(.system(size: 9))
                .accessibilityLabel(String(format: L("RX %d Demodulation"), index + 1))

                RadioVFOControl(
                    frequencyHz: $station.tuningHz,
                    color: accent,
                    enabled: station.enabled,
                    decimals: 4,
                    fontSize: 10.0,
                    showsUnit: false
                ) {
                    ForEach(RadioBandPreset.allCases) { preset in
                        Button(preset.localizedTitle) { station.tuningHz = preset.frequencyHz }
                    }
                    let activeTX = Array(model.settings.transmitters.enumerated()).filter { model.isEffectivelyOnAir($0.element) }
                    if !activeTX.isEmpty {
                        Divider()
                        ForEach(activeTX, id: \.element.id) { idx, tx in
                            Button(String(format: L("Tune to CH %02d (%@)"), idx + 1, RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                station.tuningHz = tx.carrierHz
                            }
                        }
                    }
                }
                .frame(maxWidth: 118)

                Spacer(minLength: 2)

                RadioSceneRFIndicator(display: model.rxDisplay(station.id), enabled: station.enabled)

                Button {
                    model.monitor = index == 0 ? .first : .second
                } label: {
                    Text(monitorBadgeLabel)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isMonitored && station.enabled ? Color.black : TVPropagationPalette.muted)
                        .padding(.horizontal, 5)
                        .frame(height: 19)
                        .background(isMonitored && station.enabled ? accent : Color.white.opacity(0.06))
                        .overlay(Rectangle().stroke(isMonitored ? accent : .white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Solo-monitor this receiver (or select L / R above for stereo split)"))

                Button {
                    details = true
                } label: {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 9.5))
                        .foregroundStyle(TVPropagationPalette.ink.opacity(0.8))
                        .frame(width: 22, height: 19)
                        .background(Color.white.opacity(0.05))
                        .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help(L("Advanced RX front-end, position & demodulator parameters"))
                .accessibilityLabel(String(format: L("RX %d Parameters"), index + 1))

                Button {
                    station.enabled.toggle()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(station.enabled ? accent : TVPropagationPalette.muted)
                        .frame(width: 22, height: 19)
                        .background(station.enabled ? accent.opacity(0.16) : Color.white.opacity(0.04))
                        .overlay(Rectangle().stroke(station.enabled ? accent.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Receiver power"))
            }

            // Narrowband Waterfall with live Paused-Safe Marker Layer + Direct Passband Edge Resize
            RadioSceneWaterfall(
                model: model,
                history: model.rxDisplay(station.id).history,
                station: $station,
                onBandwidthDelta: { deltaHz in
                    adjustBandwidth(by: deltaHz)
                }
            )
            .frame(maxHeight: .infinity)
            .opacity(station.enabled ? 1 : 0.3)

            // Audio Envelope & Peak Meter
            RadioSceneLevelMeter(display: model.rxDisplay(station.id), enabled: station.enabled)
                .frame(height: 15)

            // Live Adaptive Decoder / Telemetry Strip for CW, RTTY & WFM Stereo/RDS
            if station.mode == .cw {
                RadioSceneCWDecoderStrip(display: model.rxDisplay(station.id), enabled: station.enabled)
                    .frame(height: 20)
            } else if station.mode == .rtty {
                RadioSceneRTTYDecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: $station.parameters.rtty,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .wfm {
                RadioSceneWFMStrip(
                    display: model.rxDisplay(station.id),
                    settings: $station.parameters.wfm,
                    enabled: station.enabled
                )
                .frame(height: 20)
            }

            // Zero-Overflow Bottom Controls: Endless Fine Vernier + IF BW Bar + RF Gain Bar (+ AM AGC)
            HStack(spacing: 6) {
                RadioVernierDial(
                    frequencyHz: $station.tuningHz,
                    stepHz: 100,
                    enabled: station.enabled,
                    accent: NSColor(accent)
                )
                .frame(width: 24, height: 24)

                RadioHorizontalBar(
                    title: bandwidthShortLabel,
                    value: bandwidth,
                    range: bandwidthRange,
                    initial: initialBandwidth,
                    step: station.mode == .cw ? 50 : (station.mode == .rtty ? 10 : 100),
                    formatValue: { station.mode == .rtty ? String(format: "%.0fHz", $0) : String(format: "%.1fk", $0 / 1000) },
                    accent: .cyan,
                    enabled: station.enabled,
                    centerZero: false
                )
                .frame(maxWidth: .infinity)
                .help(L("Receiver IF / audio selectivity bandwidth · double-click to reset"))

                RadioHorizontalBar(
                    title: "RF GAIN",
                    value: Binding(get: { Double(station.gainDB) }, set: { station.gainDB = Float($0) }),
                    range: -24...24,
                    initial: 0,
                    step: 0.5,
                    formatValue: { String(format: "%+.1fdB", $0) },
                    accent: accent,
                    enabled: station.enabled,
                    centerZero: true
                )
                .frame(maxWidth: .infinity)
                .help(L("Receiver RF gain (−24 to +24 dB) · double-click for 0 dB"))

                if station.mode == .am {
                    Button {
                        station.parameters.am.agcEnabled.toggle()
                    } label: {
                        Text("AGC")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .frame(height: 20)
                            .background(station.parameters.am.agcEnabled ? accent.opacity(0.24) : Color.white.opacity(0.05))
                            .foregroundStyle(station.parameters.am.agcEnabled ? accent : TVPropagationPalette.muted)
                            .overlay(Rectangle().stroke(station.parameters.am.agcEnabled ? accent.opacity(0.85) : .white.opacity(0.14), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("AM Automatic Gain Control (AGC)"))
                }
            }
            .frame(height: 25)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .modifier(RadioPanelSurface())
        .overlay { RadioCardHoverBorder(hover: model.hover, id: station.id, color: accent) }
        .onHover { hovering in
            if hovering {
                model.hover.stationID = station.id
            } else if model.hover.stationID == station.id {
                model.hover.stationID = nil
            }
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: "RX \(index + 1) · \(RadioFrequencyFormat.mhz(station.tuningHz, digits: 4))") {
                VStack(spacing: 10) {
                    HStack {
                        RadioRotaryParameter(name: bandwidthLabel, value: bandwidth, range: bandwidthRange,
                                             initial: initialBandwidth, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                        RadioRotaryParameter(name: "Position X", value: $station.positionKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                        if model.settings.propagation.dimension == .twoD {
                            RadioRotaryParameter(name: "Position Y", value: $station.positionYKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                        }
                        RadioRotaryParameter(name: "Antenna Height", value: $station.heightM, range: 2...150, initial: 15, step: 1, unit: "m", digits: 0)
                    }
                    Toggle(L("RF Front-End Overload / AM-PM Nonlinearity"), isOn: $station.overloadEnabled)
                    RadioSceneModeParameters(parameters: $station.parameters, mode: station.mode, receiver: true)
                    if model.settings.receivers.count > 1 {
                        Divider().opacity(0.2)
                        HStack {
                            Spacer()
                            Button(role: .destructive) {
                                details = false
                                model.removeRX(station.id)
                            } label: {
                                Label(String(format: L("Remove RX %d"), index + 1), systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .font(.system(size: 10))
                        }
                    }
                }
            }
        }
    }

    private func adjustBandwidth(by deltaHz: Double) {
        let scale: Double = (station.mode == .usb || station.mode == .lsb) ? 1.0 : 2.0
        let next = bandwidth.wrappedValue + deltaHz * scale
        bandwidth.wrappedValue = min(bandwidthRange.upperBound, max(bandwidthRange.lowerBound, next))
    }

    private var bandwidthShortLabel: String {
        switch station.mode {
        case .cw: "CW BW"
        case .rtty: "SHIFT"
        case .usb, .lsb: "SSB BW"
        case .wfm: "WFM BW"
        default: "IF BW"
        }
    }

    private var bandwidthLabel: String {
        switch station.mode {
        case .cw: "CW Bandwidth"
        case .rtty: "RTTY Shift"
        case .usb, .lsb: "Sideband BW"
        case .fm, .wfm: "Audio / IF BW"
        default: "Audio Bandwidth"
        }
    }

    private var bandwidthRange: ClosedRange<Double> {
        switch station.mode {
        case .cw: 100...2000
        case .rtty: 50...1200
        case .usb, .lsb: 1500...5000
        default: 2000...15000
        }
    }

    private var initialBandwidth: Double {
        switch station.mode {
        case .am: 5000
        case .fm, .wfm: 15000
        case .usb, .lsb: 3000
        case .cw: 800
        case .rtty: 170
        case .pm: 10000
        }
    }

    private var bandwidth: Binding<Double> {
        Binding(get: {
            switch station.mode {
            case .am: station.parameters.am.audioBandwidthHz
            case .fm: station.parameters.fm.audioBandwidthHz
            case .wfm: station.parameters.wfm.audioBandwidthHz
            case .usb, .lsb: station.parameters.ssb.audioBandwidthHz
            case .cw: station.parameters.cw.receiveBandwidthHz
            case .rtty: station.parameters.rtty.shiftHz
            case .pm: station.parameters.pm.audioBandwidthHz
            }
        }, set: { value in
            switch station.mode {
            case .am: station.parameters.am.audioBandwidthHz = value
            case .fm: station.parameters.fm.audioBandwidthHz = value
            case .wfm: station.parameters.wfm.audioBandwidthHz = value
            case .usb, .lsb: station.parameters.ssb.audioBandwidthHz = value
            case .cw: station.parameters.cw.receiveBandwidthHz = value
            case .rtty: station.parameters.rtty.shiftHz = value
            case .pm: station.parameters.pm.audioBandwidthHz = value
            }
        })
    }
}

@MainActor
private struct RadioSceneRFIndicator: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let enabled: Bool
    var body: some View {
        HStack(spacing: 2) {
            Circle()
                .fill(enabled && display.overloaded ? Color.orange : TVPropagationPalette.muted.opacity(0.28))
                .frame(width: 5.5, height: 5.5)
            if enabled && display.overloaded {
                Text("OVL")
                    .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.orange)
            }
        }
        .help(L("RF front-end overload indicator"))
        .accessibilityLabel(L("RF front-end overload"))
        .accessibilityValue(enabled && display.overloaded ? L("Overloaded") : L("Normal"))
    }
}

@MainActor
private struct RadioSceneLevelMeter: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let enabled: Bool
    private let accent = EditingTool.radio.logoAccentColor
    var body: some View {
        HStack(spacing: 5) {
            Canvas { context, size in
                let values = display.scope
                guard values.count > 1 else { return }
                var envelope = Path()
                envelope.move(to: CGPoint(x: 0, y: size.height / 2))
                for (n, value) in values.enumerated() {
                    envelope.addLine(to: CGPoint(x: CGFloat(n) / CGFloat(values.count - 1) * size.width,
                                                 y: size.height / 2 - CGFloat(min(1, value)) * size.height * 0.45))
                }
                for (n, value) in values.enumerated().reversed() {
                    envelope.addLine(to: CGPoint(x: CGFloat(n) / CGFloat(values.count - 1) * size.width,
                                                 y: size.height / 2 + CGFloat(min(1, value)) * size.height * 0.45))
                }
                envelope.closeSubpath()
                context.fill(envelope, with: .color(accent.opacity(enabled ? 0.5 : 0.15)))
                context.stroke(envelope, with: .color(accent.opacity(enabled ? 0.95 : 0.3)), lineWidth: 0.75)
            }
            .frame(width: 76, height: 14)
            .background(.black.opacity(0.5))
            .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))

            GeometryReader { geometry in
                let fraction = CGFloat(min(1, max(0, (display.levelDB + 60) / 60)))
                ZStack(alignment: .leading) {
                    Rectangle().fill(.black.opacity(0.5))
                    Rectangle().fill(accent.opacity(0.85)).frame(width: geometry.size.width * fraction)
                }
                .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
            .frame(height: 7)

            Circle()
                .fill(enabled && display.levelDB > -0.5 ? Color.orange : Color.white.opacity(0.1))
                .frame(width: 5, height: 5)

            Text(String(format: "%+.0f dB", Double(display.levelDB)))
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                .frame(width: 36, alignment: .trailing)
        }
        .help(L("Demodulated audio peak level & 21.33 ms beat envelope"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Demodulated output level"))
        .accessibilityValue(enabled ? String(format: "%.0f dBFS", Double(display.levelDB)) : L("Off"))
    }
}

@MainActor
private struct RadioSceneCWDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let enabled: Bool
    private let phosphor = Color(red: 0.42, green: 0.94, blue: 0.62)

    var body: some View {
        let snap = display.cwDecode
        let decoded = display.visibleCWText
        let pending = snap?.pendingCode ?? ""
        let wpm = snap?.estimatedWPM ?? 0
        let keyDown = enabled && (snap?.keyDown ?? false)
        let locked = enabled && (snap?.signalLocked ?? false)

        return HStack(spacing: 5) {
            Circle()
                .fill(keyDown ? phosphor : (locked ? phosphor.opacity(0.28) : Color.white.opacity(0.14)))
                .frame(width: 6, height: 6)
                .shadow(color: keyDown ? phosphor.opacity(0.8) : .clear, radius: 3)

            Text(locked && wpm > 0 ? String(format: "%2.0f WPM", wpm) : "CW DEC")
                .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(locked ? phosphor : TVPropagationPalette.muted)
                .frame(width: 38, alignment: .leading)

            ZStack(alignment: .trailing) {
                if decoded.isEmpty && pending.isEmpty {
                    Text(L("Listening for Morse…"))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(spacing: 2) {
                        Text(decoded)
                            .foregroundStyle(enabled ? phosphor : TVPropagationPalette.muted)
                        if !pending.isEmpty {
                            Text(pending)
                                .foregroundStyle(Color.orange.opacity(enabled ? 0.9 : 0.4))
                        }
                    }
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(locked ? phosphor.opacity(0.4) : .white.opacity(0.1), lineWidth: 0.5))

            Button {
                let text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(decoded.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(decoded.isEmpty)
            .help(L("Copy decoded Morse text"))

            Button {
                display.clearCWText()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(decoded.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(decoded.isEmpty)
            .help(L("Clear decoded Morse tape"))
        }
        .help(L("Real-time adaptive CW Morse decoder (5–60 WPM) from IF baseband I/Q"))
    }
}

@MainActor
private struct RadioSceneRTTYDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    @Binding var settings: RTTYSettings
    let enabled: Bool
    private let markColor = Color.orange
    private let spaceColor = Color.cyan

    var body: some View {
        let snap = display.rttyDecode
        let decoded = display.visibleRTTYText
        let locked = enabled && (snap?.signalLocked ?? false)
        let isMark = snap?.isMark ?? true

        return HStack(spacing: 4) {
            // Twin Mark / Space FSK tuning LEDs
            HStack(spacing: 2) {
                Circle()
                    .fill(locked && isMark ? markColor : markColor.opacity(0.18))
                    .frame(width: 5.5, height: 5.5)
                Circle()
                    .fill(locked && !isMark ? spaceColor : spaceColor.opacity(0.18))
                    .frame(width: 5.5, height: 5.5)
            }
            .help(L("Mark (amber) / Space (cyan) FSK tone lock"))

            Text(String(format: "%.0f·%.0f", settings.baudRate, settings.shiftHz))
                .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(locked ? markColor : TVPropagationPalette.muted)
                .frame(width: 36, alignment: .leading)

            ZStack(alignment: .trailing) {
                if decoded.isEmpty {
                    Text(L("Listening for RTTY…"))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(decoded)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(enabled ? markColor : TVPropagationPalette.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(locked ? markColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))

            Button {
                settings.polarity = settings.polarity == .normal ? .reverse : .normal
            } label: {
                Text(settings.polarity == .normal ? "NOR" : "REV")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(settings.polarity == .reverse ? Color.black : TVPropagationPalette.ink)
                    .padding(.horizontal, 4)
                    .frame(height: 18)
                    .background(settings.polarity == .reverse ? Color.orange : Color.white.opacity(0.06))
                    .overlay(Rectangle().stroke(settings.polarity == .reverse ? Color.orange : .white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Toggle RTTY Mark/Space polarity (Normal / Reverse)"))

            Button {
                let text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(decoded.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(decoded.isEmpty)
            .help(L("Copy decoded RTTY text"))

            Button {
                display.clearRTTYText()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(decoded.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(decoded.isEmpty)
            .help(L("Clear decoded RTTY tape"))
        }
        .help(L("Real-time RTTY FSK Baudot decoder (configured Baud, Shift, Polarity & Stop Bits)"))
    }
}

@MainActor
private struct RadioSceneWFMStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    @Binding var settings: WFMSettings
    let enabled: Bool
    private let stereoColor = Color(red: 1.0, green: 0.72, blue: 0.28)
    private let rdsColor = Color(red: 0.42, green: 0.94, blue: 0.62)

    var body: some View {
        let snap = display.wfmDecode
        let stereoLocked = enabled && (snap?.stereoLocked ?? false)
        let rdsLocked = enabled && (snap?.rdsLocked ?? false)
        let ps = snap?.stationName ?? ""
        let rt = snap?.radioText ?? ""

        return HStack(spacing: 5) {
            HStack(spacing: 3) {
                Circle()
                    .fill(stereoLocked ? stereoColor : Color.white.opacity(0.15))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: stereoLocked ? stereoColor.opacity(0.75) : .clear, radius: 2.5)
                Text(stereoLocked ? "STEREO" : "MONO")
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(stereoLocked ? stereoColor : TVPropagationPalette.muted)
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
            .background(stereoLocked ? stereoColor.opacity(0.14) : Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(stereoLocked ? stereoColor.opacity(0.55) : .white.opacity(0.1), lineWidth: 0.5))

            HStack(spacing: 4) {
                Text("RDS")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(rdsLocked ? rdsColor : TVPropagationPalette.muted.opacity(0.6))
                if !ps.isEmpty {
                    Text(ps)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(rdsColor)
                }
                Text(rt.isEmpty ? (rdsLocked ? "" : L("Waiting for 57 kHz RDS…")) : rt)
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(rdsLocked ? TVPropagationPalette.ink.opacity(0.85) : TVPropagationPalette.muted.opacity(0.7))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(rdsLocked ? rdsColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))

            Button {
                settings.stereoEnabled.toggle()
            } label: {
                Text("ST")
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(settings.stereoEnabled ? Color.black : TVPropagationPalette.muted)
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .background(settings.stereoEnabled ? stereoColor : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(settings.stereoEnabled ? stereoColor : .white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Enable/disable 19 kHz + 38 kHz WFM stereo decoding"))
        }
        .help(L("Broadcast WFM 19 kHz stereo pilot lock & 57 kHz RDS station readout"))
    }
}

@MainActor
private struct RadioSceneWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var history: TVSpectrumHistory
    @Binding var station: RadioSceneRX
    let onBandwidthDelta: (Double) -> Void
    private var rate: Double { history.spectrum?.sampleRate ?? station.parameters.sampleRate(station.mode) }
    private var center: Double { history.spectrum?.centerHz ?? station.tuningHz }
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geometry in
                let traceHeight: CGFloat = 22
                let axisCenter = center, axisRate = max(1, rate)
                ZStack(alignment: .topLeading) {
                    TVInstrumentPalette.screen
                    if let image = history.image {
                        Image(decorative: image, scale: 1).resizable().interpolation(.none)
                            .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight))
                            .offset(y: traceHeight)
                    }
                    Canvas { context, size in
                        for tick in 0...4 {
                            let column = size.width * CGFloat(tick) / 4
                            var grid = Path()
                            grid.move(to: CGPoint(x: column, y: 0)); grid.addLine(to: CGPoint(x: column, y: size.height))
                            context.stroke(grid, with: .color(.white.opacity(0.11)), lineWidth: 0.5)
                        }
                        var trace = Path()
                        for (index, db) in history.trace.enumerated() {
                            let point = CGPoint(x: size.width * (CGFloat(index) + 0.5) / CGFloat(max(1, history.trace.count)),
                                                y: traceHeight * (1 - CGFloat(min(0, max(-100, db)) + 100) / 100))
                            if index == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                        }
                        context.stroke(trace, with: .color(accent), lineWidth: 1.4)
                        var separator = Path()
                        separator.move(to: CGPoint(x: 0, y: traceHeight)); separator.addLine(to: CGPoint(x: size.width, y: traceHeight))
                        context.stroke(separator, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
                    }
                    TVLCDSurface()

                    RadioWaterfallMarkerView(
                        model: model,
                        center: axisCenter,
                        span: axisRate,
                        traceHeight: traceHeight,
                        owner: station.id,
                        shadeOwnerBand: true
                    )

                    if history.image == nil {
                        Text(L("Waiting for RF samples"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVInstrumentPalette.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }

                    RadioRXSpectrumDragSurface(
                        rx: station,
                        centerHz: axisCenter,
                        spanHz: axisRate,
                        onTune: { next in station.tuningHz = next },
                        onBandwidthDelta: onBandwidthDelta
                    )
                }
                .clipped()
                .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                .overlay(Rectangle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(1))
            }

            HStack(spacing: 0) {
                ForEach(0...4, id: \.self) { tick in
                    if tick > 0 { Spacer(minLength: 0) }
                    let frequency = center + (Double(tick) / 4 - 0.5) * rate
                    Text(RadioFrequencyFormat.compactMHz(frequency))
                }
            }
            .font(.system(size: 7, design: .monospaced)).monospacedDigit()
            .foregroundStyle(TVInstrumentPalette.muted)
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("RX spectrum / waterfall"))
        .accessibilityValue(history.image == nil ? L("Waiting for RF samples")
            : String(format: "%.2f s · RBW %.2f kHz", history.latestTime ?? 0, (history.spectrum?.resolutionHz ?? 0) / 1000))
    }
}

// MARK: - Unified Environment, Terrain & Weather Inspector

@MainActor
private struct RadioEnvironmentInspector: View {
    @ObservedObject var model: RadioSceneModel
    @Binding var tab: RadioEnvironmentTab

    var body: some View {
        TVServicePanel(title: L("Shared Radio Environment · 30–3000 MHz")) {
            VStack(alignment: .leading, spacing: 10) {
                RadioDarkTabStrip(
                    options: RadioEnvironmentTab.allCases,
                    selection: $tab,
                    label: { $0.title },
                    height: 22
                )
                .frame(width: 310)

                switch tab {
                case .channel:
                    HStack {
                        TVRotaryParameter(name: "AWGN Floor", value: setting(\.noiseDB), range: -120...(-20), initial: -80, step: 1, unit: "dB", digits: 0)
                        TVRotaryParameter(name: "Extra Echo", value: setting(\.echoGain), range: 0...0.8, initial: 0, step: 0.01, digits: 0, percent: true)
                        RadioRotaryParameter(name: "Echo Delay", value: setting(\.echoDelayMicroseconds), range: 0...1000, initial: 30, step: 1, unit: "µs", digits: 0)
                    }
                    Text(L("External AWGN is coherently shared across overlapping receivers and rolls off with absolute frequency per ITU-R."))
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.62))

                case .terrain:
                    Toggle(L("Enable Ridge Diffraction Obstacle"), isOn: propSetting(\.ridgeEnabled))
                    HStack {
                        TVRotaryParameter(name: "Ridge Height", value: propSetting(\.ridgeHeightM), range: 0...600, initial: 85, step: 5, unit: "m", digits: 0, active: model.settings.propagation.ridgeEnabled)
                        RadioRotaryParameter(name: "2D Ridge Radius", value: propSetting(\.ridgeRadiusKm), range: 0.2...8, initial: 1.5, step: 0.1, unit: "km", digits: 1)
                        TVRotaryParameter(name: "Refraction k", value: propSetting(\.refractionK), range: 0.65...4, initial: 4 / 3, step: 0.05, digits: 2)
                    }
                    HStack {
                        TVRotaryParameter(name: "Ground Reflect", value: propSetting(\.groundReflection), range: 0...0.85, initial: 0, step: 0.01, digits: 0, percent: true)
                        TVRotaryParameter(name: "Surface Rough", value: propSetting(\.surfaceRoughnessM), range: 0...1.5, initial: 0.08, step: 0.01, unit: "m", digits: 2)
                    }

                case .weather:
                    HStack(spacing: 5) {
                        weatherPreset(L("Clear")) { $0.enabled = false; $0.rainMMHour = 0; $0.snowMMHour = 0; $0.fogGramsM3 = 0; $0.lightning = 0; $0.ionization = 0 }
                        weatherPreset(L("Storm")) { $0.enabled = true; $0.rainMMHour = 85; $0.snowMMHour = 0; $0.fogGramsM3 = 0.12; $0.clutter = 0.7; $0.lightning = 0.25; $0.ionization = 0 }
                        weatherPreset(L("Dense Fog")) { $0.enabled = true; $0.rainMMHour = 0; $0.snowMMHour = 0; $0.fogGramsM3 = 0.45; $0.humidityPercent = 96; $0.clutter = 0.4; $0.lightning = 0; $0.ionization = 0 }
                        weatherPreset(L("Thunder")) { $0.enabled = true; $0.rainMMHour = 60; $0.snowMMHour = 0; $0.fogGramsM3 = 0.15; $0.lightning = 0.9; $0.lightningRatePerMinute = 75; $0.ionization = 0 }
                        weatherPreset(L("Sporadic-E")) { $0.enabled = true; $0.rainMMHour = 0; $0.snowMMHour = 0; $0.fogGramsM3 = 0; $0.lightning = 0; $0.ionization = 0.85; $0.sunlight = 0.9 }
                    }
                    Toggle(L("Enable Weather, Precipitation, Lightning & Low-VHF Sporadic-E"), isOn: weatherSetting(\.enabled))
                    HStack {
                        TVRotaryParameter(name: "Rain", value: weatherAutoEnable(\.rainMMHour), range: 0...120, initial: 0, step: 2, unit: "mm/h", digits: 0)
                        TVRotaryParameter(name: "Snow", value: weatherAutoEnable(\.snowMMHour), range: 0...20, initial: 0, step: 0.5, unit: "mm/h", digits: 1)
                        TVRotaryParameter(name: "Fog", value: weatherAutoEnable(\.fogGramsM3), range: 0...0.5, initial: 0, step: 0.02, unit: "g/m³", digits: 2)
                        TVRotaryParameter(name: "Clutter", value: weatherAutoEnable(\.clutter), range: 0...1, initial: 0.5, step: 0.02, digits: 0, percent: true)
                    }
                    HStack {
                        TVRotaryParameter(name: "Lightning", value: weatherAutoEnable(\.lightning), range: 0...1, initial: 0, step: 0.02, digits: 0, percent: true)
                        TVRotaryParameter(name: "Strike Rate", value: weatherAutoEnable(\.lightningRatePerMinute), range: 0...120, initial: 30, step: 5, unit: "/min", digits: 0)
                        TVRotaryParameter(name: "Sporadic-E", value: weatherAutoEnable(\.ionization), range: 0...1, initial: 0, step: 0.02, digits: 0, percent: true)
                    }
                }
            }
            .frame(width: 320)
        }
    }

    private func weatherPreset(_ title: String, apply: @escaping (inout TVWeatherSettings) -> Void) -> some View {
        Button(title) { model.edit { apply(&$0.propagation.weather) } }
            .buttonStyle(.bordered).font(.system(size: 8.5))
    }

    private func setting<T>(_ keyPath: WritableKeyPath<RadioSceneSettings, T>) -> Binding<T> {
        Binding(get: { model.settings[keyPath: keyPath] },
                set: { value in model.edit { $0[keyPath: keyPath] = value } })
    }
    private func propSetting<T>(_ keyPath: WritableKeyPath<RadioPropagationSettings, T>) -> Binding<T> {
        Binding(get: { model.settings.propagation[keyPath: keyPath] },
                set: { value in model.edit { $0.propagation[keyPath: keyPath] = value } })
    }
    private func weatherSetting<T>(_ keyPath: WritableKeyPath<TVWeatherSettings, T>) -> Binding<T> {
        Binding(get: { model.settings.propagation.weather[keyPath: keyPath] },
                set: { value in model.edit { $0.propagation.weather[keyPath: keyPath] = value } })
    }
    private func weatherAutoEnable<T>(_ keyPath: WritableKeyPath<TVWeatherSettings, T>) -> Binding<T> {
        Binding(get: { model.settings.propagation.weather[keyPath: keyPath] },
                set: { value in
                    model.edit {
                        $0.propagation.weather.enabled = true
                        $0.propagation.weather[keyPath: keyPath] = value
                    }
                })
    }
}

@MainActor
private struct RadioSceneModeParameters: View {
    @Binding var parameters: RadioStationParameters
    let mode: RadioSceneMode
    let receiver: Bool
    var body: some View {
        VStack(spacing: 12) {
            switch mode {
            case .am:
                HStack {
                    RadioRotaryParameter(name: "Modulation Depth", value: $parameters.am.modulationIndex, range: 0.05...1, initial: 0.8, step: 0.01, digits: 0, percent: true)
                    RadioRotaryParameter(name: "Audio Bandwidth", value: $parameters.am.audioBandwidthHz, range: 2000...15000, initial: 5000, scale: 1000, unit: "kHz")
                }
                if receiver {
                    Divider().opacity(0.2)
                    Toggle(L("AM Automatic Gain Control (AGC)"), isOn: $parameters.am.agcEnabled)
                    if parameters.am.agcEnabled {
                        HStack {
                            RadioRotaryParameter(name: "Attack", value: $parameters.am.agcAttackMS, range: 1...200, initial: 15, step: 1, unit: "ms", digits: 0)
                            RadioRotaryParameter(name: "Release", value: $parameters.am.agcReleaseMS, range: 20...2000, initial: 250, step: 10, unit: "ms", digits: 0)
                            TVRotaryParameter(name: "Max Gain", value: $parameters.am.agcMaxGainDB, range: 0...60, initial: 40, step: 1, unit: "dB", digits: 0)
                        }
                    }
                }
            case .fm:
                RadioRotaryParameter(name: "Peak Deviation / IF", value: $parameters.fm.deviationHz, range: 1000...90000, initial: 75000, scale: 1000, unit: "kHz")
                RadioDarkTabStrip(
                    options: [0.0, 50e-6, 75e-6],
                    selection: $parameters.fm.emphasisSeconds,
                    label: { $0 == 0 ? "OFF" : String(format: "%.0f µs", $0 * 1e6) },
                    height: 22
                )
            case .wfm:
                HStack(spacing: 10) {
                    Toggle(L("Stereo (19/38 kHz MPX)"), isOn: $parameters.wfm.stereoEnabled)
                    Toggle(L("RDS (57 kHz)"), isOn: $parameters.wfm.rdsEnabled)
                }
                if !receiver && parameters.wfm.rdsEnabled {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("RDS Station (PS)")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField("ANALINE", text: Binding(
                                get: { parameters.wfm.stationName },
                                set: { parameters.wfm.stationName = String($0.uppercased().prefix(8)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("RDS RadioText")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField("WFM STEREO", text: Binding(
                                get: { parameters.wfm.radioText },
                                set: { parameters.wfm.radioText = String($0.prefix(48)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                    }
                }
                HStack {
                    RadioRotaryParameter(name: "Peak Deviation", value: $parameters.wfm.deviationHz, range: 15000...90000, initial: 75000, scale: 1000, unit: "kHz")
                    RadioRotaryParameter(name: "Audio Bandwidth", value: $parameters.wfm.audioBandwidthHz, range: 2000...15000, initial: 15000, scale: 1000, unit: "kHz")
                }
                RadioDarkTabStrip(
                    options: [0.0, 50e-6, 75e-6],
                    selection: $parameters.wfm.emphasisSeconds,
                    label: { $0 == 0 ? "OFF" : String(format: "%.0f µs", $0 * 1e6) },
                    height: 22
                )
            case .usb, .lsb:
                RadioRotaryParameter(name: "Sideband BW", value: $parameters.ssb.audioBandwidthHz, range: 1500...5000, initial: 3000, scale: 1000, unit: "kHz")
            case .cw:
                if receiver {
                    RadioRotaryParameter(name: "BFO Pitch", value: $parameters.cw.pitchHz, range: 300...1200, initial: 700, step: 10, unit: "Hz", digits: 0)
                } else {
                    RadioRotaryParameter(name: "Keying Rise", value: $parameters.cw.riseMilliseconds, range: 1...20, initial: 5, unit: "ms")
                }
            case .rtty:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Baud Rate")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: RTTYSettings.standardBaudRates,
                        selection: $parameters.rtty.baudRate,
                        label: { $0 == 45.45 ? "45.45" : String(format: "%.0f", $0) },
                        height: 20
                    )
                    Text(L("Shift (Hz)")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: RTTYSettings.standardShiftsHz,
                        selection: $parameters.rtty.shiftHz,
                        label: { String(format: "%.0f", $0) },
                        height: 20
                    )
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Polarity")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            RadioDarkTabStrip(
                                options: RTTYPolarity.allCases,
                                selection: $parameters.rtty.polarity,
                                label: { $0 == .normal ? L("Normal") : L("Reverse") },
                                height: 20
                            )
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Stop Bits")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            RadioDarkTabStrip(
                                options: RTTYStopBits.allCases,
                                selection: $parameters.rtty.stopBits,
                                label: { $0.label },
                                height: 20
                            )
                        }
                    }
                    HStack {
                        RadioRotaryParameter(name: "Baud Rate", value: $parameters.rtty.baudRate, range: 20...300, initial: 45.45, step: 0.5, unit: "Bd", digits: 2)
                        RadioRotaryParameter(name: "Shift", value: $parameters.rtty.shiftHz, range: 50...1200, initial: 170, step: 5, unit: "Hz", digits: 0)
                        if receiver {
                            RadioRotaryParameter(name: "BFO Pitch", value: $parameters.rtty.pitchHz, range: 400...2400, initial: 1500, step: 25, unit: "Hz", digits: 0)
                        }
                    }
                }
            case .pm:
                RadioRotaryParameter(name: "Phase Deviation", value: $parameters.pm.phaseDeviationRadians, range: 0.1...4, initial: 1, step: 0.01, unit: "rad", digits: 2)
                RadioRotaryParameter(name: "Audio Bandwidth", value: $parameters.pm.audioBandwidthHz, range: 2000...15000, initial: 10000, scale: 1000, unit: "kHz")
            }
        }
    }
}
