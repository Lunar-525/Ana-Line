import SwiftUI
import UniformTypeIdentifiers
import AnalogCore

enum RadioMixerViewFilter: CaseIterable, Hashable {
    case all16, first8, activeOnly, jamOnly

    var title: String {
        switch self {
        case .all16: L("16 Ch")
        case .first8: L("8 Ch")
        case .activeOnly: L("Active")
        case .jamOnly: L("JAM")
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
    @State private var scrollToStation: UUID?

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

            if model.environmentMode == .webSDR {
                RadioWebSDREnvironmentDeck(model: model)
            } else {
                RadioSceneMixerHeader(
                    model: model,
                    markerSignal: model.markerSignal,
                    filter: $mixerFilter,
                    onJumpToTX: { id, index in
                        let hiddenByFilter: Bool = switch mixerFilter {
                        case .all16: false
                        case .first8: index >= 8
                        case .activeOnly:
                            !(model.settings.transmitters.first(where: { $0.id == id }).map { $0.enabled || model.isSoloed($0.id) } ?? false)
                        case .jamOnly: true
                        }
                        if hiddenByFilter { mixerFilter = .all16 }
                        scrollToStation = id
                    },
                    onJumpToInterferer: { id in
                        if mixerFilter == .activeOnly {
                            let enabled = model.settings.interferers.first(where: { $0.id == id })?.enabled ?? false
                            if !enabled { mixerFilter = .all16 }
                        }
                        scrollToStation = id
                    },
                    onAddInterferer: { kind in
                        if let created = model.addInterferer(kind: kind) {
                            scrollToStation = created.id
                        }
                    }
                )

                // 16-TX + up to 8-Interferer side-by-side DAW-style horizontal mixer rack
                RadioSceneMixerRack(model: model, markerSignal: model.markerSignal, filter: mixerFilter, scrollToStation: $scrollToStation)
                    .frame(height: 262)
            }

            GeometryReader { geometry in
                let receiverCount = model.settings.receivers.count
                let columns = receiverCount == 4 ? 2 : 1
                let isWebSDR = model.environmentMode == .webSDR
                let spacingTotal: CGFloat = isWebSDR ? 8 : 16
                let available = max(0, geometry.size.width - spacingTotal)
                let sideWidth = available * (isWebSDR ? (columns == 2 ? 0.30 : 0.36) : (columns == 2 ? 0.24 : 1.0 / 3.0))
                let rxWidth = isWebSDR ? max(0, available - sideWidth) : max(0, available - 2 * sideWidth)
                HStack(alignment: .top, spacing: 8) {
                    if !isWebSDR {
                        let tvRX0 = model.settings.tvReceivers.first
                        VStack(spacing: 6) {
                            RadioScenePropagationView(
                                model: model,
                                signal: model.mapSignal,
                                onOpenWeatherInspector: {
                                    environmentTab = .weather
                                    environmentPresented = true
                                }
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                            if let tvRX0 {
                                RadioSceneTVRXCard(
                                    model: model,
                                    signal: model.stationSignal(tvRX0.id),
                                    display: model.tvRuntime.display(for: tvRX0.id),
                                    rx: tvRXBinding(tvRX0.id),
                                    index: 0
                                )
                                .id(tvRX0.id)
                                .frame(maxWidth: .infinity)
                                .frame(height: max(172, geometry.size.height * 0.46))
                            }
                        }
                        .frame(width: sideWidth)
                        .frame(maxHeight: .infinity)
                    }

                    VStack(spacing: 5) {
                        HStack(spacing: 6) {
                            Text("RX \(model.settings.receivers.count) / \(RadioSceneSettings.receiverSlots)")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            if !model.settings.tvReceivers.isEmpty {
                                Text("TVR \(model.settings.tvReceivers.count) / \(RadioSceneSettings.tvReceiverSlots)")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.96, green: 0.72, blue: 0.24))
                            }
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
                                .help(L("Remove receiver"))
                            }
                            Button {
                                model.addRX()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                    Text(L("Add RX"))
                                }
                                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundStyle(model.settings.receivers.count < RadioSceneSettings.receiverSlots ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                                .padding(.horizontal, 6).padding(.vertical, 2.5)
                                .background(Color.black.opacity(0.45))
                                .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .disabled(model.settings.receivers.count >= RadioSceneSettings.receiverSlots)

                            if !isWebSDR {
                                let tvGold = Color(red: 0.96, green: 0.72, blue: 0.24)
                                let canAddTVRX = model.settings.tvReceivers.count < RadioSceneSettings.tvReceiverSlots
                                Menu {
                                    Button(L("Add TV RX (PAL-D/K 8 MHz)")) { model.addTVRX(system: .palDK) }
                                    Button(L("Add TV RX (NTSC-M 6 MHz)")) { model.addTVRX(system: .ntscM) }
                                    if model.settings.tvTransmitters.isEmpty {
                                        Divider()
                                        Button(L("Add TV TX + TV RX Pair (PAL-D/K)")) { model.addTVPair(system: .palDK) }
                                        Button(L("Add TV TX + TV RX Pair (NTSC-M)")) { model.addTVPair(system: .ntscM) }
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "tv")
                                        Text(L("+ TV RX"))
                                    }
                                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                                    .foregroundStyle(canAddTVRX ? tvGold : TVPropagationPalette.muted.opacity(0.45))
                                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                                    .background(tvGold.opacity(canAddTVRX ? 0.14 : 0.04))
                                    .overlay(Rectangle().stroke(tvGold.opacity(canAddTVRX ? 0.65 : 0.16), lineWidth: 0.5))
                                } primaryAction: {
                                    model.addTVRX()
                                }
                                .menuStyle(.borderlessButton)
                                .fixedSize()
                                .disabled(!canAddTVRX)
                                .help(L("Add a dedicated wideband terrestrial analog TV receiver (PAL-D/K or NTSC-M)"))
                            }
                        }
                        .frame(height: 19)

                        if model.settings.receivers.isEmpty {
                            Text(L("Click “+ Add RX” to create a receiver"))
                                .font(.system(size: 10))
                                .foregroundStyle(TVPropagationPalette.muted)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .modifier(RadioPanelSurface())
                        } else {
                            let receivers = model.settings.receivers
                            ForEach(Array(stride(from: 0, to: receivers.count, by: columns)), id: \.self) { row in
                                HStack(spacing: 5) {
                                    ForEach(row..<min(row + columns, receivers.count), id: \.self) { index in
                                        let receiver = receivers[index]
                                        RadioSceneRXCard(
                                            model: model,
                                            signal: model.stationSignal(receiver.id),
                                            station: rxBinding(receiver.id),
                                            index: index,
                                            compactHeader: columns == 2
                                        )
                                        .id(receiver.id)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: rxWidth)
                    .frame(maxHeight: .infinity)

                    VStack(spacing: 6) {
                        RadioSceneEnvironmentPanel(model: model)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if !isWebSDR, model.settings.tvReceivers.count >= 2 {
                            let tvRX1 = model.settings.tvReceivers[1]
                            RadioSceneTVRXCard(
                                model: model,
                                signal: model.stationSignal(tvRX1.id),
                                display: model.tvRuntime.display(for: tvRX1.id),
                                rx: tvRXBinding(tvRX1.id),
                                index: 1
                            )
                            .id(tvRX1.id)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(172, geometry.size.height * 0.46))
                        }
                    }
                    .frame(width: sideWidth)
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(height: max(bottomHeight, model.settings.receivers.count == 3 ? 542 : 368))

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

    private func tvRXBinding(_ id: UUID) -> Binding<RadioSceneTVRX> {
        Binding(get: { model.settings.tvReceivers.first { $0.id == id } ?? RadioSceneTVRX(id: id) },
                set: { value in model.editTVRX(id) { $0 = value } })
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
                .frame(width: 118)

            RadioHoldActionButton(
                title: L("Reset"),
                holdTitle: L("Hold…"),
                symbol: "arrow.counterclockwise",
                height: 36,
                holdDuration: 0.75,
                action: model.resetTime
            )
            .frame(width: 92)

            RadioEnvironmentModeButton(model: model)
                .frame(width: 148)

            if model.environmentMode == .local {
                RadioMultiplayerButton(manager: model.multiplayer)
            } else if model.environmentMode == .mcHost {
                RadioMCHostButton(manager: model.mcHost)
            }

            if model.environmentMode.usesLocalRF {
                Menu {
                    Button(L("Co-Channel Crosstalk (100 MHz)")) { model.demo(0) }
                    Button(L("Adjacent-Channel Selectivity (100 / 100.012 MHz)")) { model.demo(1) }
                    Button(L("FM Capture Effect (100 MHz)")) { model.demo(2) }
                    Divider()
                    Button(L("Cross-Band 2D Propagation (50.1 vs 2412 MHz)")) { model.demo(3) }
                    Divider()
                    Button(L("WFM Stereo + RDS (98.5 MHz)")) { model.demo(4) }
                    Button(L("RTTY 45.45 / 170 Hz (145.0 MHz)")) { model.demo(5) }
                    Button(L("APRS 1200 Packet (144.800 MHz)")) { model.demo(6) }
                    Button(L("POCSAG 1200 Pager (152.480 MHz)")) { model.demo(7) }
                    Button(L("BPSK31 Varicode (145.070 MHz)")) { model.demo(8) }
                    Button(L("LoRa SF7 / 128 kHz CSS (433.920 MHz)")) { model.demo(9) }
                    Button(L("DSB-SC Costas Loop (100.000 MHz)")) { model.demo(10) }
                    Button(L("SSTV Robot36 ISS (145.800 MHz)")) { model.demo(11) }
                    Button(L("FT8 Lab 4× (50.313 MHz)")) { model.demo(12) }
                    Button(L("4-FSK / C4FM 9600 bps (439.500 MHz)")) { model.demo(13) }
                    Divider()
                    Button(L("Analog Terrestrial TV (PAL-D/K 495.25 MHz)")) { model.demo(14) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                        Text(L("Demos"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(TVPropagationPalette.ink)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundStyle(TVPropagationPalette.muted)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .frame(height: 36)
                .background(TVPropagationPalette.panel)
                .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.75))
            }

            Menu {
                let receivers = Array(model.settings.receivers.enumerated())
                ForEach(receivers, id: \.element.id) { index, rx in
                    Button("RX \(index + 1)") { model.monitor = .single(rx.id) }
                }
                Divider()
                Button(L("Listen to All")) { model.monitor = .all }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "headphones")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(accent)
                    Text(model.monitorLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 132, height: 36)
            .background(TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.75))
            .accessibilityLabel(L("Monitor RX routing"))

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

            if model.environmentMode == .webSDR {
                RadioWebSDRProxyButton(network: .shared)
            } else {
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
            }

            RadioSceneTimer(clock: model.clock)
        }
        .frame(height: 36)
    }
}

@MainActor
private struct RadioSceneSessionButton: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var sessionState: RadioSessionBadgeState
    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel) {
        self.model = model
        self.sessionState = model.sessionState
    }

    private var title: String {
        model.sessionURL?.deletingPathExtension().lastPathComponent ?? L("Session")
    }

    var body: some View {
        Menu {
            Button(L("Open Session…")) { model.chooseSession() }
            Divider()
            Button(L("Save Session")) { model.saveSession(asNew: false) }
            Button(L("Save Session As…")) { model.saveSession(asNew: true) }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 132, alignment: .leading)
                if sessionState.dirty {
                    Circle()
                        .fill(accent)
                        .frame(width: 5, height: 5)
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(TVPropagationPalette.muted)
            }
            .foregroundStyle(TVPropagationPalette.ink)
            .padding(.horizontal, 9)
            .frame(height: 36)
            .background(TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(sessionState.dirty ? accent.opacity(0.45) : .white.opacity(0.14), lineWidth: 0.75))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(sessionState.dirty
              ? L("Unsaved changes · Save or open a Radio project session (.analine) · ⌘S / ⌘O")
              : L("Save or open a Radio project session (.analine) · ⌘S / ⌘O"))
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
        .disabled(model.settings.receivers.isEmpty && !model.environmentFreeMode)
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
        .overlay(Rectangle().stroke(clock.recording ? Color.red.opacity(0.55) : .white.opacity(0.1), lineWidth: 0.75))
        .accessibilityLabel(L("Scene time"))
        .accessibilityValue(String(format: "%.1f s", clock.seconds))
    }
}

// MARK: - TX + Interferer Mixer Header & Side-by-Side Rack (16 TX + Up to 8 Interferers)

@MainActor
private struct RadioSceneMixerHeader: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    @Binding var filter: RadioMixerViewFilter
    let onJumpToTX: (UUID, Int) -> Void
    let onJumpToInterferer: (UUID) -> Void
    let onAddInterferer: (RadioInterfererKind) -> Void

    var body: some View {
        let onCount = model.settings.transmitters.filter(\.enabled).count
        let interferers = model.settings.interferers
        let jamActive = interferers.filter(\.enabled).count
        let jamRed = interfererColor(0)
        return HStack(spacing: 8) {
            Text(String(format: L("TX %d/%d · JAM %d/%d"), onCount, RadioSceneSettings.transmitterSlots, jamActive, RadioSceneSettings.interfererSlots))
                .font(.system(size: 9.5, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVPropagationPalette.ink)

            RadioDarkTabStrip(
                options: RadioMixerViewFilter.allCases,
                selection: $filter,
                label: { $0.title },
                height: 18
            )
            .frame(width: 184)
            .help(L("Filter displayed mixer strips (16 TX + up to 8 interferers stay side by side)"))

            // Compact LED overview strip: 16 TX slots + divider + 8 interferer slots
            HStack(spacing: 2) {
                ForEach(Array(model.settings.transmitters.enumerated()), id: \.element.id) { idx, tx in
                    let soloed = model.isSoloed(tx.id)
                    let effectiveOn = model.isEffectivelyOnAir(tx)
                    let col = stationColor(idx)
                    Button {
                        onJumpToTX(tx.id, idx)
                    } label: {
                        Rectangle()
                            .fill(soloed ? Color.orange : (effectiveOn ? col : (tx.enabled ? col.opacity(0.32) : Color.white.opacity(0.12))))
                            .frame(width: 6, height: 12)
                            .overlay(
                                Rectangle().stroke(soloed ? Color.orange : (effectiveOn ? col.opacity(0.9) : Color.white.opacity(0.08)), lineWidth: 0.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { model.hover.setHover(tx.id) }
                        else if model.hover.stationID == tx.id { model.hover.setHover(nil) }
                    }
                    .help(String(format: "CH%02d · %@ · %@ · %@ — %@",
                                 idx + 1,
                                 soloed ? "SOLO" : (tx.enabled ? L("ON") : L("OFF")),
                                 tx.mode.rawValue,
                                 RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3),
                                 L("Click to jump to channel")))
                }

                Rectangle()
                    .fill(Color.white.opacity(0.2))
                    .frame(width: 1, height: 12)
                    .padding(.horizontal, 2)

                ForEach(0..<RadioSceneSettings.interfererSlots, id: \.self) { slot in
                    if slot < interferers.count {
                        let jam = interferers[slot]
                        let col = interfererColor(slot)
                        Button {
                            onJumpToInterferer(jam.id)
                        } label: {
                            Rectangle()
                                .fill(jam.enabled ? col : Color.white.opacity(0.12))
                                .frame(width: 6, height: 12)
                                .overlay(
                                    Rectangle().stroke(jam.enabled ? col.opacity(0.95) : col.opacity(0.3), lineWidth: 0.5)
                                )
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in
                            if inside { model.hover.setHover(jam.id) }
                            else if model.hover.stationID == jam.id { model.hover.setHover(nil) }
                        }
                        .help(String(format: "J%d · %@ · %@ · %@ — %@",
                                     slot + 1,
                                     jam.enabled ? L("ON") : L("OFF"),
                                     L(jam.kind.rawValue),
                                     RadioFrequencyFormat.mhz(jam.carrierHz, digits: 3),
                                     L("Click to jump to channel")))
                    } else {
                        Button {
                            onAddInterferer(.bandNoise)
                        } label: {
                            Rectangle()
                                .fill(Color.white.opacity(0.03))
                                .frame(width: 6, height: 12)
                                .overlay(Rectangle().stroke(jamRed.opacity(0.2), lineWidth: 0.4))
                        }
                        .buttonStyle(.plain)
                        .help(L("Empty interferer slot — click to add an RF interferer"))
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))

            Menu {
                ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                    Menu(L(category.rawValue)) {
                        ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                            Button(L(kind.rawValue)) {
                                onAddInterferer(kind)
                            }
                        }
                    }
                }
                Divider()
                Menu(L("Real-World Presets")) {
                    ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                        let items = RadioInterfererPreset.catalog.filter { $0.category == category }
                        if !items.isEmpty {
                            Section(L(category.rawValue)) {
                                ForEach(items) { preset in
                                    Button(L(preset.title)) {
                                        if let created = model.addInterferer(preset: preset, useSuggestedFrequency: false) {
                                            _ = created
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                if !interferers.isEmpty {
                    Divider()
                    Button(L("Clear All"), role: .destructive) {
                        model.clearInterferers()
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .font(.system(size: 7.5, weight: .bold))
                    Text(L("JAM"))
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(interferers.count < RadioSceneSettings.interfererSlots ? jamRed : TVPropagationPalette.muted.opacity(0.45))
                .padding(.horizontal, 6)
                .frame(height: 18)
            } primaryAction: {
                onAddInterferer(.bandNoise)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .frame(height: 18)
            .background(jamRed.opacity(interferers.count < RadioSceneSettings.interfererSlots ? 0.14 : 0.04))
            .overlay(Rectangle().stroke(jamRed.opacity(interferers.count < RadioSceneSettings.interfererSlots ? 0.65 : 0.18), lineWidth: 0.6))
            .disabled(interferers.count >= RadioSceneSettings.interfererSlots && interferers.isEmpty)
            .help(L("Add an independent RF interferer strip next to TX channels (up to 8)"))

            let tvGold = Color(red: 0.96, green: 0.72, blue: 0.24)
            let canAddTVTX = model.settings.tvTransmitters.count < RadioSceneSettings.tvTransmitterSlots
            Menu {
                Button(L("Add TV TX (PAL-D/K 8 MHz)")) {
                    _ = model.addTVTX(system: .palDK)
                }
                .disabled(!canAddTVTX)
                Button(L("Add TV TX (NTSC-M 6 MHz)")) {
                    _ = model.addTVTX(system: .ntscM)
                }
                .disabled(!canAddTVTX)
                Divider()
                Button(L("Add TV TX + TV RX Pair (PAL-D/K)")) {
                    _ = model.addTVPair(system: .palDK)
                }
                Button(L("Add TV TX + TV RX Pair (NTSC-M)")) {
                    _ = model.addTVPair(system: .ntscM)
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "tv")
                        .font(.system(size: 7.5, weight: .bold))
                    Text(model.settings.tvTransmitters.isEmpty ? L("TV TX") : "TV \(model.settings.tvTransmitters.count)/\(RadioSceneSettings.tvTransmitterSlots)")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                }
                .foregroundStyle(canAddTVTX ? tvGold : TVPropagationPalette.muted.opacity(0.45))
                .padding(.horizontal, 6)
                .frame(height: 18)
            } primaryAction: {
                if canAddTVTX { _ = model.addTVPair(system: .palDK) }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .frame(height: 18)
            .background(tvGold.opacity(canAddTVTX ? 0.14 : 0.04))
            .overlay(Rectangle().stroke(tvGold.opacity(canAddTVTX ? 0.65 : 0.18), lineWidth: 0.6))
            .help(L("Add a dedicated wideband terrestrial analog TV broadcast transmitter (PAL-D/K or NTSC-M)"))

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

            Text(L("1.8–3000 MHz · Scroll/drag digits to tune · Drop audio onto any CH"))
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(height: 20)
        .padding(.top, 4)
    }
}

@MainActor
private struct RadioSceneMixerRack: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    let filter: RadioMixerViewFilter
    @Binding var scrollToStation: UUID?

    private var visibleTX: [(offset: Int, element: RadioSceneTX)] {
        let all = Array(model.settings.transmitters.enumerated())
        switch filter {
        case .all16:
            return all
        case .first8:
            return Array(all.prefix(8))
        case .activeOnly:
            return all.filter { $0.element.enabled || model.isSoloed($0.element.id) }
        case .jamOnly:
            return []
        }
    }

    private var visibleInterferers: [(offset: Int, element: RadioSceneInterferer)] {
        let all = Array(model.settings.interferers.enumerated())
        switch filter {
        case .activeOnly:
            return all.filter(\.element.enabled)
        case .all16, .first8, .jamOnly:
            return all
        }
    }

    var body: some View {
        let txItems = visibleTX
        let jamItems = visibleInterferers
        let tvItems = Array(model.settings.tvTransmitters.enumerated())
        let canAddJam = model.settings.interferers.count < RadioSceneSettings.interfererSlots
        // Fixed 2-slot dock width for JAM (2 × 102pt strips + 4pt spacing + 6pt padding).
        let jamDockWidth: CGFloat = 214

        HStack(spacing: 0) {
            // 1. Pinned Left Zone: Terrestrial TV TX strips (occupies exact current size; 0 when empty)
            if !tvItems.isEmpty {
                HStack(spacing: 4) {
                    ForEach(tvItems, id: \.element.id) { index, tv in
                        RadioSceneTVTXCard(
                            model: model,
                            signal: model.stationSignal(tv.id),
                            preview: model.tvRuntime.txPreview(for: tv.id),
                            tv: tvTXBinding(tv.id),
                            index: index
                        )
                        .id(tv.id)
                        .frame(width: 118, height: 254)
                    }
                }
                .padding(.vertical, 3)
                .padding(.leading, 3)
                .padding(.trailing, 4)

                Rectangle()
                    .fill(Color(red: 0.96, green: 0.72, blue: 0.24).opacity(0.45))
                    .frame(width: 1.5, height: 244)
                    .padding(.horizontal, 2)
            }

            // 2. Scrollable Center Zone: Normal TX mixer strips (CH 01–CH 16)
            if filter != .jamOnly {
                ZStack(alignment: .trailing) {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: true) {
                            HStack(spacing: 4) {
                                if txItems.isEmpty {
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
                                    ForEach(txItems, id: \.element.id) { index, station in
                                        RadioSceneTXCard(
                                            model: model,
                                            signal: model.stationSignal(station.id),
                                            station: txBinding(station.id),
                                            index: index
                                        )
                                        .id(station.id)
                                        .frame(width: 102, height: 254)
                                    }
                                }
                            }
                            .padding(.vertical, 3)
                            .padding(.horizontal, 3)
                        }
                        .onChange(of: scrollToStation) { target in
                            guard let target,
                                  model.settings.transmitters.contains(where: { $0.id == target }) else { return }
                            DispatchQueue.main.async {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    proxy.scrollTo(target, anchor: .center)
                                }
                                scrollToStation = nil
                            }
                        }
                    }

                    if txItems.count > 6 {
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 14)
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity)

                Rectangle()
                    .fill(interfererColor(0).opacity(0.35))
                    .frame(width: 1.5, height: 244)
                    .padding(.horizontal, 2)
            }

            // 3. Pinned Right Zone: JAM dock (fixed 2-slot width; expands when JAM-only filter is active)
            ScrollViewReader { jamProxy in
                ScrollView(.horizontal, showsIndicators: jamItems.count >= 2) {
                    HStack(spacing: 4) {
                        ForEach(jamItems, id: \.element.id) { index, jam in
                            RadioSceneInterfererCard(
                                model: model,
                                signal: model.stationSignal(jam.id),
                                interferer: interfererBinding(jam.id),
                                index: index
                            )
                            .id(jam.id)
                            .frame(width: 102, height: 254)
                        }

                        if canAddJam {
                            RadioInterfererAddSlotCard(
                                count: model.settings.interferers.count,
                                onAdd: { kind in
                                    if let created = model.addInterferer(kind: kind) {
                                        scrollToStation = created.id
                                    }
                                },
                                onAddPreset: { preset in
                                    if let created = model.addInterferer(preset: preset, useSuggestedFrequency: false) {
                                        scrollToStation = created.id
                                    }
                                }
                            )
                            .frame(width: jamItems.isEmpty ? 204 : 102, height: 254)
                        }
                    }
                    .padding(.vertical, 3)
                    .padding(.horizontal, 3)
                }
                .onChange(of: scrollToStation) { target in
                    guard let target,
                          model.settings.interferers.contains(where: { $0.id == target }) else { return }
                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.2)) {
                            jamProxy.scrollTo(target, anchor: .trailing)
                        }
                        scrollToStation = nil
                    }
                }
            }
            .frame(width: filter == .jamOnly ? nil : jamDockWidth)
            .frame(maxWidth: filter == .jamOnly ? .infinity : jamDockWidth)
        }
        .background(Color.black.opacity(0.32))
        .overlay(Rectangle().stroke(.white.opacity(0.09), lineWidth: 0.5))
    }

    private func txBinding(_ id: UUID) -> Binding<RadioSceneTX> {
        Binding(get: { model.settings.transmitters.first { $0.id == id } ?? RadioSceneTX(id: id) },
                set: { value in model.editTX(id) { $0 = value } })
    }

    private func interfererBinding(_ id: UUID) -> Binding<RadioSceneInterferer> {
        Binding(get: { model.settings.interferers.first { $0.id == id } ?? RadioSceneInterferer(id: id) },
                set: { value in model.editInterferer(id) { $0 = value } })
    }

    private func tvTXBinding(_ id: UUID) -> Binding<RadioSceneTVTX> {
        Binding(get: { model.settings.tvTransmitters.first { $0.id == id } ?? RadioSceneTVTX(id: id) },
                set: { value in model.editTVTX(id) { $0 = value } })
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
                        clock.fifoMinimum == Int.max ? -1 : Int64(clock.fifoMinimum), clock.underruns)
                 + (clock.tvBudgetMS > 0 ? String(format: " · TV %.1f / %.0f ms", clock.tvDSPMS, clock.tvBudgetMS) : ""))
                .font(.system(size: 8.5, design: .monospaced)).monospacedDigit()
        }
        .foregroundStyle(TVPropagationPalette.muted)
    }
}

// MARK: - Side-by-Side RF Interferer Channel Strip (J1–J8, Aligned With TX Mixer Strips)

@MainActor
private struct RadioSceneInterfererCard: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @Binding var interferer: RadioSceneInterferer
    let index: Int
    @State private var details = false
    private var color: Color { interfererColor(index) }

    private var kindShortLabel: String { interferer.kind.shortCode }

    private var lineCountDoubleBinding: Binding<Double> {
        Binding(
            get: { Double(interferer.lineCount) },
            set: { interferer.lineCount = min(RadioSceneInterferer.lineCountRange.upperBound,
                                              max(RadioSceneInterferer.lineCountRange.lowerBound, Int($0.rounded()))) }
        )
    }

    private var customNameBinding: Binding<String> {
        Binding(
            get: { interferer.customName },
            set: { interferer.customName = String($0.prefix(40)) }
        )
    }

    private var metaLine: String {
        switch interferer.kind {
        case .cwTone:
            if interferer.fmDeviationHz > 50 {
                return String(format: "FM ±%.1fk", interferer.fmDeviationHz / 1_000)
            }
            return "CW 2k"
        case .broadbandImpulse, .ignitionSpark:
            return String(format: "%.0fHz·%.0f%%", interferer.rateHz, interferer.dutyCycle * 100)
        case .powerLineArc, .microwaveOven:
            return String(format: "%.0fk·%.0fHz", interferer.bandwidthHz / 1_000, interferer.modRateHz)
        case .sweepChirp, .pulseRadar, .othrWoodpecker, .ionosonde, .bubbleJammer:
            return String(format: "%.0fk·%.1fHz", interferer.bandwidthHz / 1_000, interferer.rateHz)
        case .freqHopper:
            return String(format: "%dch·%.0fHz", interferer.lineCount, interferer.rateHz)
        case .combSpurs, .combNoise, .multiToneJam, .smpsHum:
            return String(format: "%d×·%.0fk", interferer.lineCount, interferer.bandwidthHz / 1_000)
        case .plcBroadband:
            let notches = max(1, min(4, interferer.lineCount / 3))
            return String(format: "%.0fk·%dN", interferer.bandwidthHz / 1_000, notches)
        case .bandNoise:
            return String(format: "BW %.0fk", interferer.bandwidthHz / 1_000)
        }
    }

    private var footerLabel: String {
        if !interferer.customName.trimmingCharacters(in: .whitespaces).isEmpty {
            return interferer.customName
        }
        if model.settings.propagation.dimension == .twoD {
            return String(format: "(%.1f,%.1f)k", interferer.positionKm, interferer.positionYKm)
        }
        return String(format: "%.1fkm·%.0fm", interferer.positionKm, interferer.heightM)
    }

    private var rateLabel: String {
        switch interferer.kind {
        case .pulseRadar, .othrWoodpecker: "PRF"
        case .freqHopper: "Hop Rate"
        case .sweepChirp, .ionosonde: "Sweep Rate"
        case .ignitionSpark: "Spark Rate"
        case .broadbandImpulse: "Arc Density"
        case .plcBroadband: "MAC Burst"
        case .bubbleJammer: "Bubble Rate"
        default: "Rate"
        }
    }

    private var lineCountLabel: String {
        switch interferer.kind {
        case .freqHopper: "Channels"
        case .multiToneJam: "Tones"
        case .plcBroadband: "Notches"
        case .smpsHum: "Harmonics"
        default: "Lines"
        }
    }

    private var modRateLabel: String {
        switch interferer.kind {
        case .smpsHum, .powerLineArc, .microwaveOven: "Mains / Hum"
        case .pulseRadar: "Scan Rate"
        default: "AM Rate"
        }
    }

    private var popoverTitle: String {
        let namePart = interferer.customName.trimmingCharacters(in: .whitespaces).isEmpty
            ? L(interferer.kind.rawValue)
            : "\(interferer.customName) (\(L(interferer.kind.rawValue)))"
        return "J\(index + 1) · \(namePart) · \(RadioFrequencyFormat.mhz(interferer.carrierHz, digits: 3))"
    }

    var body: some View {
        let active = interferer.enabled
        VStack(spacing: 0) {
            Rectangle()
                .fill(active ? color : color.opacity(0.2))
                .frame(height: 3)

            VStack(spacing: 4) {
                // Row 1: J index, antenna, ON/OFF, remove
                HStack(spacing: 2.5) {
                    Text("J\(index + 1)")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(active ? color : TVPropagationPalette.muted)
                    Spacer(minLength: 1)
                    RadioAntennaButton(antenna: $interferer.antenna, frequencyHz: $interferer.carrierHz,
                                       station: "J\(index + 1)", accent: color, height: 15)
                    Button {
                        interferer.enabled.toggle()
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
                    .accessibilityLabel("J\(index + 1) Power")

                    Button {
                        model.removeInterferer(interferer.id)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(TVPropagationPalette.muted)
                            .frame(width: 14, height: 15)
                            .background(Color.white.opacity(0.05))
                            .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("Remove interferer"))
                }

                // Row 2: Categorized waveform kind hardware selector (19pt, matches TX mode picker)
                Menu {
                    ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                        Section(L(category.rawValue)) {
                            ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                                Button {
                                    var updated = interferer
                                    updated.applyKindDefaults(kind, preservePower: true)
                                    interferer = updated
                                } label: {
                                    if interferer.kind == kind {
                                        Label(L(kind.rawValue), systemImage: "checkmark")
                                    } else {
                                        Text(L(kind.rawValue))
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.horizontal.fill")
                            .font(.system(size: 6.5, weight: .bold))
                            .foregroundStyle(active ? color : TVPropagationPalette.muted)
                        Text(kindShortLabel)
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
                .help(L(interferer.kind.rawValue))

                // Row 3: Per-digit SDR VFO (21pt, aligned with TX VFO)
                RadioVFOControl(
                    frequencyHz: $interferer.carrierHz,
                    color: color,
                    enabled: active,
                    decimals: 3,
                    fontSize: 10.0
                ) {
                    ForEach(RadioBandPreset.allCases) { preset in
                        Button(preset.localizedTitle) { interferer.carrierHz = preset.frequencyHz }
                    }
                    if !model.settings.receivers.isEmpty {
                        Divider()
                        ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                            Button(String(format: L("Sync to RX %d (%@)"), idx + 1, RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))) {
                                interferer.carrierHz = rx.tuningHz
                            }
                        }
                    }
                    let activeTX = Array(model.settings.transmitters.enumerated()).filter { model.isEffectivelyOnAir($0.element) }
                    if !activeTX.isEmpty {
                        Divider()
                        ForEach(activeTX, id: \.element.id) { idx, tx in
                            Button(String(format: L("Sync to CH %02d (%@)"), idx + 1, RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                interferer.carrierHz = tx.carrierHz
                            }
                        }
                    }
                }

                // Row 4: Endless VFO Vernier + bandwidth / rate readout (23pt, aligned with TX Vernier)
                HStack(spacing: 4) {
                    RadioVernierDial(
                        frequencyHz: $interferer.carrierHz,
                        stepHz: 500,
                        enabled: true,
                        accent: NSColor(color)
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(L("JAM FINE"))
                            .font(.system(size: 6.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Text(metaLine)
                            .font(.system(size: 7.5, weight: .medium, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(active ? TVPropagationPalette.ink.opacity(0.88) : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: 23)

                // Row 5: DAW Power Fader + Vertical Interferer Profile (118pt, aligned with TX Fader + Spectrum)
                HStack(spacing: 4) {
                    RadioMixerFader(value: $interferer.powerDBm, range: RadioSceneInterferer.powerRangeDBm, defaultValue: RadioRFCalibration.defaultInterfererPowerDBm, color: color, enabled: active)
                        .frame(width: 36, height: 118)
                    RadioInterfererVerticalPreview(interferer: $interferer, color: color, active: active)
                        .frame(maxWidth: .infinity).frame(height: 118)
                        .opacity(active ? 1 : 0.28)
                }

                // Row 6: Details & Customization Button (19pt, aligned with TX source button)
                Spacer(minLength: 0)
                Button {
                    details = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 7.5))
                            .foregroundStyle(active ? color : TVPropagationPalette.muted)
                        Text(footerLabel)
                            .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 19, maxHeight: 19)
                    .background(active ? color.opacity(0.1) : .white.opacity(0.05))
                    .overlay(Rectangle().stroke(active ? color.opacity(0.45) : .white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help(L("Click to customize interferer waveform, modulation, duty cycle, drift, presets & position"))
            }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(red: active ? 0.145 : 0.095, green: active ? 0.11 : 0.085, blue: active ? 0.115 : 0.09))
        .overlay(
            Rectangle().stroke(active ? color.opacity(0.38) : .white.opacity(0.08), lineWidth: 0.75)
        )
        .overlay { RadioCardHoverBorder(hover: model.hover, id: interferer.id, color: color) }
        .onHover { hovering in
            if hovering { model.hover.setHover(interferer.id) }
            else if model.hover.stationID == interferer.id { model.hover.setHover(nil) }
        }
        .contextMenu {
            Button(active ? L("Power Off") : L("Power On")) { interferer.enabled.toggle() }
            Menu(L("Interferer Type")) {
                ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                    Menu(L(category.rawValue)) {
                        ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                            Button(L(kind.rawValue)) {
                                var updated = interferer
                                updated.applyKindDefaults(kind, preservePower: true)
                                interferer = updated
                            }
                        }
                    }
                }
            }
            Menu(L("Load Preset")) {
                ForEach(RadioInterfererPreset.catalog) { preset in
                    Button(L(preset.title)) {
                        var updated = interferer
                        updated.applyPreset(preset, applySuggestedFrequency: false)
                        updated.customName = String(L(preset.title).prefix(40))
                        interferer = updated
                    }
                }
            }
            if !model.settings.receivers.isEmpty {
                Menu(L("Sync Carrier to RX")) {
                    ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                        Button(String(format: L("Sync to RX %d (%@)"), idx + 1, RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))) {
                            interferer.carrierHz = rx.tuningHz
                        }
                    }
                }
            }
            Divider()
            Button(L("Configure Channel…")) { details = true }
            if model.settings.interferers.count < RadioSceneSettings.interfererSlots {
                Button(L("Duplicate Interferer")) {
                    model.duplicateInterferer(interferer.id)
                }
            }
            Button(L("Reset Power to 1 W")) { interferer.powerDBm = RadioRFCalibration.defaultInterfererPowerDBm }
            Divider()
            Button(L("Remove interferer"), role: .destructive) {
                model.removeInterferer(interferer.id)
            }
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: popoverTitle, width: 516) {
                VStack(alignment: .leading, spacing: 10) {
                    // Top Bar: Custom Label + Type Picker + Scenario Presets
                    HStack(spacing: 8) {
                        TextField(L("Custom Label (optional)"), text: customNameBinding)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 10, design: .monospaced))
                            .frame(width: 140)

                        Menu {
                            ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                                Section(L(category.rawValue)) {
                                    ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                                        Button {
                                            var updated = interferer
                                            updated.applyKindDefaults(kind, preservePower: true)
                                            interferer = updated
                                        } label: {
                                            if interferer.kind == kind {
                                                Label(L(kind.rawValue), systemImage: "checkmark")
                                            } else {
                                                Text(L(kind.rawValue))
                                            }
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "waveform.path")
                                    .font(.system(size: 9))
                                Text(L(interferer.kind.rawValue))
                                    .font(.system(size: 10, weight: .semibold))
                                    .lineLimit(1)
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 8))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(color.opacity(0.45), lineWidth: 0.6))
                        }
                        .menuStyle(.borderlessButton)

                        Menu {
                            ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                                let items = RadioInterfererPreset.catalog.filter { $0.category == category }
                                if !items.isEmpty {
                                    Section(L(category.rawValue)) {
                                        ForEach(items) { preset in
                                            Button(L(preset.title)) {
                                                var updated = interferer
                                                updated.applyPreset(preset, applySuggestedFrequency: false)
                                                updated.customName = String(L(preset.title).prefix(40))
                                                interferer = updated
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                            Menu(L("Apply Preset & Tune to Typical Band")) {
                                ForEach(RadioInterfererPreset.catalog.filter { $0.suggestedFrequencyHz != nil }) { preset in
                                    Button("\(L(preset.title)) (\(RadioFrequencyFormat.mhz(preset.suggestedFrequencyHz ?? 0, digits: 2)))") {
                                        var updated = interferer
                                        updated.applyPreset(preset, applySuggestedFrequency: true)
                                        updated.customName = String(L(preset.title).prefix(40))
                                        interferer = updated
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9))
                                Text(L("Presets"))
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.18), lineWidth: 0.6))
                        }
                        .menuStyle(.borderlessButton)

                        Spacer(minLength: 0)
                    }

                    Divider().opacity(0.2)

                    // Section 1: RF Carrier, Power, Bandwidth, Spectral Tilt
                    HStack(alignment: .bottom, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("Carrier Frequency")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            RadioVFOControl(
                                frequencyHz: $interferer.carrierHz,
                                color: color,
                                enabled: true,
                                decimals: 4,
                                fontSize: 11,
                                showsUnit: true
                            ) {
                                ForEach(RadioBandPreset.allCases) { preset in
                                    Button(preset.localizedTitle) { interferer.carrierHz = preset.frequencyHz }
                                }
                            }
                            .frame(width: 148)
                        }
                        RadioPowerRotaryControl(name: "Power", powerDBm: $interferer.powerDBm, range: RadioSceneInterferer.powerRangeDBm, initial: RadioRFCalibration.defaultInterfererPowerDBm)
                        RadioRotaryParameter(name: "WIDTH", value: $interferer.bandwidthHz, range: RadioSceneInterferer.bandwidthRange, initial: 36_000, scale: 1000, step: 1, unit: "kHz", digits: 1)
                        TVRotaryParameter(name: "Tilt", value: $interferer.spectralTiltDB, range: RadioSceneInterferer.spectralTiltRange, initial: 0, step: 0.5, unit: "dB", digits: 1)
                    }

                    Divider().opacity(0.2)

                    // Section 2: Waveform Timing, Lines/Channels & Pattern
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            RadioRotaryParameter(name: rateLabel, value: $interferer.rateHz, range: RadioSceneInterferer.rateRange, initial: 2.5, step: 0.2, unit: "Hz", digits: 2)
                            RadioRotaryParameter(name: "Duty", value: $interferer.dutyCycle, range: RadioSceneInterferer.dutyCycleRange, initial: 0.25, step: 0.02, digits: 0, percent: true)
                            if interferer.kind.usesLineCount {
                                RadioRotaryParameter(name: lineCountLabel, value: lineCountDoubleBinding, range: 2...32, initial: 7, step: 1, unit: "", digits: 0)
                            }
                            RadioRotaryParameter(name: "Jitter", value: $interferer.jitter, range: RadioSceneInterferer.jitterRange, initial: 0.15, step: 0.02, digits: 0, percent: true)
                        }

                        if interferer.kind.usesSweepMode || interferer.kind == .cwTone {
                            HStack(spacing: 6) {
                                Text(L("Pattern"))
                                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                ForEach(RadioInterfererSweepMode.allCases, id: \.self) { mode in
                                    let selected = interferer.sweepMode == mode
                                    Button {
                                        interferer.sweepMode = mode
                                    } label: {
                                        Text(L(mode.rawValue))
                                            .font(.system(size: 9, weight: selected ? .bold : .medium, design: .monospaced))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(selected ? color.opacity(0.28) : Color.white.opacity(0.06),
                                                        in: RoundedRectangle(cornerRadius: 3))
                                            .overlay(RoundedRectangle(cornerRadius: 3)
                                                .stroke(selected ? color.opacity(0.8) : .white.opacity(0.14), lineWidth: 0.6))
                                            .foregroundStyle(selected ? color : TVPropagationPalette.ink.opacity(0.85))
                                    }
                                    .buttonStyle(.plain)
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }

                    Divider().opacity(0.2)

                    // Section 3: Modulation, Drift & Mains Hum Shaping
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            RadioRotaryParameter(name: "FM Dev", value: $interferer.fmDeviationHz, range: RadioSceneInterferer.fmDeviationRange, initial: 0, scale: 1000, step: 0.5, unit: "kHz", digits: 1)
                            RadioRotaryParameter(name: "Drift", value: $interferer.driftHz, range: RadioSceneInterferer.driftRange, initial: 0, scale: 1000, step: 0.2, unit: "kHz", digits: 1)
                            RadioRotaryParameter(name: "AM Depth", value: $interferer.amDepth, range: RadioSceneInterferer.amDepthRange, initial: 0, step: 0.02, digits: 0, percent: true)
                            RadioRotaryParameter(name: modRateLabel, value: $interferer.modRateHz, range: RadioSceneInterferer.modRateRange, initial: 50, step: 1, unit: "Hz", digits: 1)
                        }

                        // Quick AC mains & rectifier hum frequency buttons (50/60/100/120 Hz)
                        HStack(spacing: 5) {
                            Text(L("Quick Hum / Mains:"))
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                            ForEach([50.0, 60.0, 100.0, 120.0], id: \.self) { hz in
                                let activeHz = abs(interferer.modRateHz - hz) < 0.5
                                Button {
                                    interferer.modRateHz = hz
                                    if interferer.amDepth < 0.05 { interferer.amDepth = 0.55 }
                                } label: {
                                    Text(String(format: "%.0f Hz", hz))
                                        .font(.system(size: 8.5, weight: activeHz ? .bold : .medium, design: .monospaced))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(activeHz ? color.opacity(0.22) : Color.white.opacity(0.05),
                                                    in: RoundedRectangle(cornerRadius: 3))
                                        .overlay(RoundedRectangle(cornerRadius: 3)
                                            .stroke(activeHz ? color.opacity(0.75) : .white.opacity(0.12), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    Divider().opacity(0.2)

                    // Section 4: Spatial Position & Antenna
                    HStack(spacing: 10) {
                        RadioRotaryParameter(name: "Position X", value: $interferer.positionKm, range: -10...10, initial: 0.8, step: 0.1, unit: "km")
                        if model.settings.propagation.dimension == .twoD {
                            RadioRotaryParameter(name: "Position Y", value: $interferer.positionYKm, range: -10...10, initial: -0.6, step: 0.1, unit: "km")
                        }
                        RadioRotaryParameter(name: "Antenna Height", value: $interferer.heightM, range: 2...300, initial: 25, step: 2, unit: "m", digits: 0)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(L("Antenna")).font(.system(size: 9)).foregroundStyle(TVPropagationPalette.muted)
                            RadioAntennaButton(antenna: $interferer.antenna, frequencyHz: $interferer.carrierHz,
                                               station: "J\(index + 1)", accent: color, height: 22)
                        }
                    }

                    Divider().opacity(0.2)

                    // Footer Actions
                    HStack(spacing: 8) {
                        Button {
                            var updated = interferer
                            updated.applyKindDefaults(interferer.kind, preservePower: true)
                            interferer = updated
                        } label: {
                            Label(L("Reset Defaults"), systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 10))

                        if model.settings.interferers.count < RadioSceneSettings.interfererSlots {
                            Button {
                                model.duplicateInterferer(interferer.id)
                            } label: {
                                Label(L("Duplicate"), systemImage: "plus.square.on.square")
                            }
                            .buttonStyle(.bordered)
                            .font(.system(size: 10))
                        }

                        Spacer()
                        Button(role: .destructive) {
                            details = false
                            model.removeInterferer(interferer.id)
                        } label: {
                            Label(L("Remove interferer"), systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .font(.system(size: 10))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Vertical zero-IF spectral profile preview for an interferer strip (±384 kHz).
/// Drag vertically to nudge center frequency continuously, matching TX strips.
@MainActor
private struct RadioInterfererVerticalPreview: View {
    @Binding var interferer: RadioSceneInterferer
    let color: Color
    let active: Bool
    @State private var dragStartCarrier: Double?
    private let span: Double = RadioSceneSettings.sampleRate

    var body: some View {
        GeometryReader { _ in
            Canvas { context, size in
                let plot = max(1, size.height - 9), width = max(1, size.width)
                func y(_ offsetHz: Double) -> CGFloat { CGFloat(0.5 - offsetHz / span) * plot }
                let spanDB = max(1.0, Double(RadioSceneInterferer.powerRangeDBm.upperBound - RadioSceneInterferer.powerRangeDBm.lowerBound))
                let levelFrac = CGFloat(min(1, max(0.08, Double(interferer.powerDBm - RadioSceneInterferer.powerRangeDBm.lowerBound) / spanDB)))
                let peakX = width * levelFrac

                let halfBW = interferer.effectiveBandwidthHz / 2
                let top = max(0, y(halfBW)), bottom = min(plot, y(-halfBW))
                if bottom > top {
                    context.fill(Path(CGRect(x: 0, y: top, width: width, height: max(1, bottom - top))),
                                 with: .color(color.opacity(0.14)))
                }

                var centerLine = Path()
                centerLine.move(to: CGPoint(x: 0, y: plot / 2))
                centerLine.addLine(to: CGPoint(x: width, y: plot / 2))
                context.stroke(centerLine, with: .color(active ? color.opacity(0.45) : .white.opacity(0.15)),
                               style: StrokeStyle(lineWidth: 0.6, dash: [2, 2]))

                let tiltFactor = CGFloat(max(-0.4, min(0.4, Double(interferer.spectralTiltDB) / 36.0)))
                let topPeakX = max(2, peakX * (1.0 + tiltFactor))
                let botPeakX = max(2, peakX * (1.0 - tiltFactor))

                switch interferer.kind {
                case .cwTone:
                    if interferer.fmDeviationHz > 500 {
                        var wave = Path()
                        let spanY = max(4, bottom - top)
                        for s in 0...16 {
                            let frac = CGFloat(s) / 16
                            let py = top + frac * spanY
                            let px = peakX * (0.45 + 0.55 * abs(sin(frac * .pi)))
                            if s == 0 { wave.move(to: CGPoint(x: 0, y: py)) }
                            wave.addLine(to: CGPoint(x: px, y: py))
                        }
                        context.stroke(wave, with: .color(color), lineWidth: 1.3)
                    } else {
                        var spike = Path()
                        spike.move(to: CGPoint(x: 0, y: plot / 2))
                        spike.addLine(to: CGPoint(x: peakX, y: plot / 2))
                        context.stroke(spike, with: .color(color), lineWidth: 1.8)
                    }

                case .bandNoise, .pulseRadar:
                    var poly = Path()
                    poly.move(to: CGPoint(x: 0, y: top))
                    poly.addLine(to: CGPoint(x: topPeakX, y: top))
                    poly.addLine(to: CGPoint(x: botPeakX, y: bottom))
                    poly.addLine(to: CGPoint(x: 0, y: bottom))
                    poly.closeSubpath()
                    context.fill(poly, with: .linearGradient(Gradient(colors: [color.opacity(0.14), color.opacity(0.55)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: peakX, y: 0)))
                    context.stroke(poly, with: .color(color),
                                   style: StrokeStyle(lineWidth: 1, dash: interferer.kind == .pulseRadar ? [3, 2] : []))

                case .sweepChirp, .ionosonde:
                    var diag = Path()
                    switch interferer.sweepMode {
                    case .down:
                        diag.move(to: CGPoint(x: 2, y: top))
                        diag.addLine(to: CGPoint(x: peakX, y: bottom))
                    case .triangle:
                        diag.move(to: CGPoint(x: 2, y: bottom))
                        diag.addLine(to: CGPoint(x: peakX, y: (top + bottom) * 0.5))
                        diag.addLine(to: CGPoint(x: 2, y: top))
                    default:
                        diag.move(to: CGPoint(x: 2, y: bottom))
                        diag.addLine(to: CGPoint(x: peakX, y: top))
                    }
                    context.stroke(diag, with: .color(color), lineWidth: interferer.kind == .ionosonde ? 1.6 : 1.3)
                    var echo = Path()
                    echo.move(to: CGPoint(x: 2, y: (top + bottom) * 0.5))
                    echo.addLine(to: CGPoint(x: peakX * 0.65, y: interferer.sweepMode == .down ? bottom : top))
                    context.stroke(echo, with: .color(color.opacity(0.45)), lineWidth: 0.9)

                case .freqHopper:
                    let hops = max(3, min(12, interferer.lineCount))
                    let stepY = max(2, (bottom - top) / CGFloat(hops))
                    for k in 0..<hops {
                        let py = top + (CGFloat(k) + 0.5) * stepY
                        let x0 = CGFloat((k * 37) % 5) / 5.0 * (peakX * 0.45)
                        let w = max(4, peakX * 0.45)
                        context.fill(Path(CGRect(x: x0, y: py - max(1, stepY * 0.3), width: min(peakX - x0, w), height: max(1.6, stepY * 0.55))),
                                     with: .color(color.opacity(0.85)))
                    }

                case .multiToneJam:
                    let lines = max(2, min(14, interferer.lineCount))
                    let spacing = max(200.0, interferer.bandwidthHz / Double(lines - 1))
                    let startOffset = -Double(lines - 1) * 0.5 * spacing
                    for k in 0..<lines {
                        let py = y(startOffset + Double(k) * spacing)
                        guard py >= 0 && py <= plot else { continue }
                        let len = peakX * CGFloat(0.55 + 0.4 * abs(sin(Double(k) * 1.618)))
                        var spur = Path()
                        spur.move(to: CGPoint(x: 0, y: py))
                        spur.addLine(to: CGPoint(x: len, y: py))
                        context.stroke(spur, with: .color(color), lineWidth: 1.2)
                    }

                case .bubbleJammer:
                    var wave = Path()
                    let spanY = max(6, bottom - top)
                    for s in 0...20 {
                        let frac = CGFloat(s) / 20
                        let py = top + frac * spanY
                        let px = peakX * (0.3 + 0.65 * abs(sin(frac * .pi * 3.5)))
                        if s == 0 { wave.move(to: CGPoint(x: px, y: py)) }
                        else { wave.addLine(to: CGPoint(x: px, y: py)) }
                    }
                    context.stroke(wave, with: .color(color), lineWidth: 1.5)

                case .combNoise:
                    let teeth = max(2, min(10, interferer.lineCount))
                    let spacing = max(500.0, interferer.bandwidthHz / Double(teeth - 1))
                    let startOffset = -Double(teeth - 1) * 0.5 * spacing
                    let h = max(2, (bottom - top) / CGFloat(teeth * 2))
                    for k in 0..<teeth {
                        let py = y(startOffset + Double(k) * spacing)
                        guard py >= 0 && py <= plot else { continue }
                        context.fill(Path(CGRect(x: 0, y: py - h * 0.5, width: peakX * 0.85, height: h)),
                                     with: .color(color.opacity(0.65)))
                    }

                case .othrWoodpecker:
                    let bars = 5
                    let stepY = max(3, (bottom - top) / CGFloat(bars))
                    for k in 0..<bars {
                        let py = top + CGFloat(k) * stepY
                        var bar = Path()
                        bar.move(to: CGPoint(x: 0, y: py + stepY * 0.6))
                        bar.addLine(to: CGPoint(x: peakX, y: py))
                        context.stroke(bar, with: .color(color), lineWidth: 1.4)
                    }

                case .combSpurs, .smpsHum:
                    let lines = max(2, min(16, interferer.lineCount))
                    let spacing = max(200.0, interferer.bandwidthHz / Double(lines - 1))
                    let startOffset = -Double(lines - 1) * 0.5 * spacing
                    for k in 0..<lines {
                        let py = y(startOffset + Double(k) * spacing)
                        guard py >= 0 && py <= plot else { continue }
                        var spur = Path()
                        spur.move(to: CGPoint(x: 0, y: py))
                        if interferer.kind == .smpsHum {
                            spur.addCurve(to: CGPoint(x: peakX * 0.85, y: py + 1.2),
                                          control1: CGPoint(x: peakX * 0.3, y: py - 1.5),
                                          control2: CGPoint(x: peakX * 0.6, y: py + 1.8))
                        } else {
                            spur.addLine(to: CGPoint(x: peakX * 0.85, y: py))
                        }
                        context.stroke(spur, with: .color(color), lineWidth: 1.1)
                    }

                case .plcBroadband:
                    let rect = CGRect(x: 0, y: top, width: peakX, height: max(2, bottom - top))
                    context.fill(Path(rect), with: .color(color.opacity(0.45)))
                    let notchCount = max(1, min(4, interferer.lineCount / 3))
                    let notchFracs: [CGFloat] = notchCount == 1 ? [0.5] : (notchCount == 2 ? [0.22, 0.74] : (notchCount == 3 ? [0.22, 0.47, 0.74] : [0.22, 0.47, 0.74, 0.88]))
                    for nf in notchFracs {
                        let ny = top + nf * (bottom - top)
                        context.fill(Path(CGRect(x: 0, y: ny - 2, width: peakX + 1, height: 4)),
                                     with: .color(.black.opacity(0.85)))
                    }

                case .microwaveOven:
                    var arch = Path()
                    let spanY = max(6, bottom - top)
                    for s in 0...16 {
                        let frac = CGFloat(s) / 16
                        let py = top + frac * spanY
                        let px = peakX * sin(frac * .pi)
                        if s == 0 { arch.move(to: CGPoint(x: 0, y: py)) }
                        arch.addLine(to: CGPoint(x: px, y: py))
                    }
                    arch.closeSubpath()
                    context.fill(arch, with: .color(color.opacity(0.42)))
                    context.stroke(arch, with: .color(color), lineWidth: 1.2)

                case .powerLineArc, .ignitionSpark, .broadbandImpulse:
                    let strideY: CGFloat = interferer.kind == .ignitionSpark ? 6 : 8
                    for row in stride(from: max(2, top), to: min(plot - 2, bottom), by: strideY) {
                        let len = peakX * (0.35 + 0.65 * abs(sin(row * 1.7)))
                        var arc = Path()
                        arc.move(to: CGPoint(x: 0, y: row))
                        arc.addLine(to: CGPoint(x: len, y: row))
                        context.stroke(arc, with: .color(color.opacity(0.8)), lineWidth: interferer.kind == .powerLineArc ? 1.2 : 0.9)
                    }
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
                        if dragStartCarrier == nil { dragStartCarrier = interferer.carrierHz }
                        let deltaHz = -Double(value.translation.height) * 250.0
                        interferer.carrierHz = RadioFrequencyFormat.clamped((dragStartCarrier ?? interferer.carrierHz) + deltaHz)
                    }
                    .onEnded { _ in dragStartCarrier = nil }
            )
        }
        .overlay(Rectangle().stroke(.white.opacity(0.08), lineWidth: 0.5))
        .help(L("Interferer RF profile (±384 kHz) · drag vertically to nudge center frequency"))
    }
}

/// Compact side-by-side "+ JAM" slot at the trailing end of the mixer rack.
@MainActor
private struct RadioInterfererAddSlotCard: View {
    let count: Int
    let onAdd: (RadioInterfererKind) -> Void
    let onAddPreset: (RadioInterfererPreset) -> Void
    private let jamRed = interfererColor(0)

    var body: some View {
        VStack(spacing: 4) {
            Text(String(format: "JAM %d/%d", count, RadioSceneSettings.interfererSlots))
                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(jamRed.opacity(0.85))
                .padding(.top, 5)

            Menu {
                ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                    Menu(L(category.rawValue)) {
                        ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                            Button(L(kind.rawValue)) { onAdd(kind) }
                        }
                    }
                }
                Divider()
                Menu(L("Real-World Presets")) {
                    ForEach(RadioInterfererPreset.catalog) { preset in
                        Button(L(preset.title)) { onAddPreset(preset) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(jamRed)
                    Text(L("Add JAM"))
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.ink)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 24)
            } primaryAction: {
                onAdd(.bandNoise)
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: 24)
            .background(jamRed.opacity(0.08))
            .overlay(Rectangle().stroke(jamRed.opacity(0.4), lineWidth: 0.6))
            .padding(.horizontal, 5)
            .help(L("Add an independent RF interferer strip next to TX channels (up to 8)"))

            VStack(spacing: 2) {
                quickKind("Noise", .bandNoise)
                quickKind("SMPS", .smpsHum)
                quickKind("PL Arc", .powerLineArc)
                quickKind("PLC", .plcBroadband)
                quickKind("OTHR", .othrWoodpecker)
                quickKind("FHSS", .freqHopper)
                quickKind("Bubble", .bubbleJammer)
                quickKind("MWave", .microwaveOven)
            }
            .padding(.horizontal, 5)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(white: 0.085))
        .overlay(
            Rectangle().stroke(jamRed.opacity(0.28), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))
        )
    }

    private func quickKind(_ label: String, _ kind: RadioInterfererKind) -> some View {
        Button {
            onAdd(kind)
        } label: {
            Text("+ \(label)")
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
                .frame(maxWidth: .infinity)
                .frame(height: 15.5)
                .background(Color.white.opacity(0.04))
                .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(L(kind.rawValue))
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

private enum RadioModeCategory: String, CaseIterable {
    case analog = "基础模拟调制 · Analog Modulation"
    case narrowband = "窄带电报 / 弱信号 · CW & Weak-Signal"
    case digital = "数字分组 / 扩频 / 图像 · Digital, Spread & Image"

    var modes: [RadioSceneMode] {
        switch self {
        case .analog: [.am, .dsbsc, .vsb, .usb, .lsb, .fm, .nbfm, .wfm, .pm, .pwm, .ppm]
        case .narrowband: [.cw, .rtty, .psk31, .psk63, .psk125, .ft8, .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex]
        case .digital: [.aprs, .pocsag, .c4fm, .lora, .sstv]
        }
    }
}

private extension RadioSceneMode {
    var chineseName: String {
        switch self {
        case .am: "调幅"
        case .dsbsc: "抑制载波双边带"
        case .vsb: "残留边带"
        case .usb: "上边带"
        case .lsb: "下边带"
        case .fm: "调频"
        case .nbfm: "窄带调频"
        case .wfm: "宽带调频立体声"
        case .pm: "调相"
        case .pwm: "脉宽调制"
        case .ppm: "脉位调制"
        case .cw: "等幅电报"
        case .rtty: "无线电传"
        case .psk31, .psk63, .psk125: "差分相移键控"
        case .ft4: "快速弱信号短报文"
        case .wspr: "弱信号传播信标"
        case .jt65: "低速弱信号通联"
        case .jt9: "超窄带弱信号通联"
        case .js8: "弱信号文字通信"
        case .olivia: "多音抗噪文字"
        case .contestia: "快速多音文字"
        case .mfsk16: "16 音移频文字"
        case .mt63: "64 载波并行文字"
        case .hellschreiber: "点阵电传"
        case .thor: "差分多音纠错文字"
        case .dominoex: "差分多音文字"
        case .ft8: "8-FSK 弱信号通联"
        case .aprs: "自动位置报告"
        case .pocsag: "无线寻呼"
        case .c4fm: "四电平移频键控"
        case .lora: "线性调频扩频"
        case .sstv: "慢扫描电视"
        }
    }

    var englishName: String {
        switch self {
        case .am: "Amplitude Modulation"
        case .dsbsc: "Double-Sideband Suppressed Carrier"
        case .vsb: "Vestigial Sideband"
        case .usb: "Upper Sideband (SSB)"
        case .lsb: "Lower Sideband (SSB)"
        case .fm: "Frequency Modulation"
        case .nbfm: "Narrowband FM"
        case .wfm: "Wideband FM Stereo + RDS"
        case .pm: "Phase Modulation"
        case .pwm: "Pulse Width Modulation"
        case .ppm: "Pulse Position Modulation"
        case .cw: "Continuous Wave (Morse)"
        case .rtty: "Radioteletype (FSK / Baudot)"
        case .psk31, .psk63, .psk125: "Differential BPSK / Varicode"
        case .ft4: "4-GFSK Short Messages"
        case .wspr: "Weak-Signal Propagation Beacon"
        case .jt65: "JT65A Weak-Signal Contacts"
        case .jt9: "JT9A Narrowband Contacts"
        case .js8: "JS8 Normal Text Messaging"
        case .olivia: "Olivia MFSK"
        case .contestia: "Contestia MFSK"
        case .mfsk16: "16-Tone FSK Text"
        case .mt63: "64-Carrier Text"
        case .hellschreiber: "Feld Hell Facsimile"
        case .thor: "THOR 16 Text"
        case .dominoex: "DominoEX 11 Text"
        case .ft8: "Franke-Taylor 8-FSK"
        case .aprs: "AFSK 1200 / AX.25 Packet"
        case .pocsag: "POCSAG Pager (FSK / BCH)"
        case .c4fm: "4-FSK / C4FM Digital"
        case .lora: "LoRa Chirp Spread Spectrum"
        case .sstv: "Slow-Scan Television"
        }
    }

    var bilingualTitle: String {
        "\(chineseName) · \(englishName)"
    }

    var modeDescription: String {
        if AppLanguage.current == .english {
            switch self {
            case .am: "Full-carrier DSB amplitude modulation with envelope detection; classic MW/SW broadcast and airband voice."
            case .dsbsc: "Carrier-suppressed DSB for higher power efficiency; uses a Costas Loop for coherent carrier recovery."
            case .vsb: "Transmits one full sideband plus a narrow vestige of the other, balancing bandwidth and low-frequency response."
            case .usb: "Single-sideband retaining only the upper sideband; half the bandwidth of AM, standard for HF voice above 10 MHz."
            case .lsb: "Single-sideband retaining only the lower sideband; amateur convention for HF bands below 10 MHz."
            case .fm: "Instantaneous carrier frequency varies with baseband amplitude; strong noise immunity with pre/de-emphasis."
            case .nbfm: "±2.5/±5 kHz voice FM with 3 kHz passband, RSSI, and carrier squelch; standard for handhelds and VHF/UHF repeaters."
            case .wfm: "±75 kHz broadcast FM with 19 kHz stereo pilot, 38 kHz L−R subcarrier, and 57 kHz RDS metadata."
            case .pm: "Instantaneous carrier phase is directly proportional to the baseband signal; foundation of indirect FM and PSK."
            case .pwm: "Encodes baseband amplitude as pulse duty cycle at a fixed rate; recovered via envelope detection and LPF."
            case .ppm: "Constant-width pulses shift in time within each frame to carry audio; higher amplitude-noise immunity than PWM."
            case .cw: "On-off keyed Morse code with ultra-narrow bandwidth and long range; includes adaptive-WPM live decoder."
            case .rtty: "Classic 170 Hz shift, 45.45 Bd FSK using 5-bit Baudot code with live scrolling teletype tape decoder."
            case .psk31: "31.25 baud differential BPSK with Varicode for narrowband keyboard contacts."
            case .psk63: "62.5 baud differential BPSK with Varicode for faster keyboard contacts."
            case .psk125: "125 baud differential BPSK with Varicode, using more bandwidth for faster text."
            case .ft4: "4-GFSK for brief weak-signal contacts. Uses 7.5 s slots and supports short messages such as CQ, callsign and grid."
            case .wspr: "4-FSK propagation beacon in 120 s slots. Enter a callsign, four-character grid and power in dBm."
            case .jt65: "JT65A uses 65-tone FSK and Reed–Solomon correction for short messages in 60 s slots."
            case .jt9: "JT9A uses 9-tone FSK and convolutional coding in 60 s slots, occupying about 16 Hz."
            case .js8: "JS8 Normal uses 15 s frames. Text goes to @ALLCALL from a sample callsign and long messages span several frames."
            case .olivia: "32 tones in 1000 Hz with interleaved error correction for text over noisy or fading channels. Decodes in blocks."
            case .contestia: "32 tones in 1000 Hz. Uses shorter interleaving blocks and displays text in uppercase."
            case .mfsk16: "16 tones at 15.625 baud with forward error correction. Radio sends and receives text."
            case .mt63: "MT63-1000 uses 64 differential BPSK carriers with short interleaving. Synchronization and deinterleaving delay the first text."
            case .hellschreiber: "Feld Hell sends 14-row glyphs by on-off keying. The receiver displays the raster."
            case .thor: "THOR 16 encodes text using changes between successive tones, with interleaving and error correction."
            case .dominoex: "DominoEX 11 sends keyboard text through changes between successive tones at about 10.8 baud."
            case .ft8: "15 s slots with 8-GFSK, Costas sync and LDPC in the standard profile. Lab profiles demonstrate faster in-scene decoding."
            case .aprs: "Bell 202 (1200/2200 Hz) AFSK over FM carrying AX.25 UI frames with CRC-16 for GPS position and telemetry."
            case .pocsag: "512/1200/2400 bps ±4.5 kHz FSK paging protocol with BCH(31,21) error correction and RIC address batches."
            case .c4fm: "4-level continuous-phase FSK (2 bits/symbol, 4800/9600 bps) with live eye-level scatter plot and CRC-16 framing."
            case .lora: "Chirp Spread Spectrum (SF7–SF10) with FFT de-chirp demodulation for long-range, interference-resilient IoT links."
            case .sstv: "Transmits color still images line-by-line via 1500–2300 Hz FM tones with VIS auto-detection and live scanline display."
            }
        } else {
            switch self {
            case .am: "保留全载波的双边带幅度调制，包络检波简单，常用于中波/短波广播与航空语音。"
            case .dsbsc: "抑制载波以节省发射功率，接收端需科斯塔斯环（Costas Loop）同步恢复载波相干解调。"
            case .vsb: "完整保留一个边带并保留另一边带的窄残留过渡带，兼顾频谱效率与低频特性。"
            case .usb: "仅发射载波以上的单边带，带宽减半、功放效率高，常用于 10 MHz 以上短波语音与数字通信。"
            case .lsb: "仅发射载波以下的单边带，窄带高效，业余无线电惯用于 10 MHz 以下短波波段。"
            case .fm: "载波瞬时频率随音频幅度变化，抗幅度干扰与衰落能力强，支持预加重/去加重。"
            case .nbfm: "±2.5/±5 kHz 窄频偏与 3 kHz 语音信道，内置载波静噪（Squelch）与 RSSI，用于对讲机与中继台。"
            case .wfm: "±75 kHz 宽带广播调频，含 19 kHz 立体声导频、38 kHz 副载波与 57 kHz RDS 电台数据。"
            case .pm: "载波瞬时相位直接正比于基带信号，高频分量天然增强，是间接调频与相移键控的基础。"
            case .pwm: "固定脉冲频率下用脉冲占空比表征基带幅度，接收端经包络检波与低通滤波还原音频。"
            case .ppm: "等宽脉冲在帧周期内的时间偏移携带基带信息，抗幅噪优于 PWM，常用于遥控与脉冲通信。"
            case .cw: "通过通断键控（OOK）发射莫尔斯电码，极窄带且穿透力强，支持自适应速率实时译码。"
            case .rtty: "经典 170 Hz 频移 45.45 Bd 双音移频键控与 5 位博多码，实时滚动纸带译码。"
            case .psk31: "31.25 Bd 的差分 BPSK，使用 Varicode 传送实时键盘文字。"
            case .psk63: "62.5 Bd 的差分 BPSK，使用 Varicode 传送键盘文字。"
            case .psk125: "125 Bd 的差分 BPSK，使用 Varicode，带宽和文字传输速率更高。"
            case .ft4: "4-GFSK 弱信号通联。7.5 秒时隙，填写 CQ、呼号和网格等短报文。"
            case .wspr: "4-FSK 传播信标。120 秒时隙，报文填呼号、四位网格和 dBm 功率。"
            case .jt65: "JT65A，65 音 FSK 与 Reed–Solomon 纠错。60 秒时隙，适合短报文。"
            case .jt9: "JT9A，9 音 FSK 与卷积纠错。60 秒时隙，占用带宽约 16 Hz。"
            case .js8: "JS8 Normal，每帧占 15 秒。文字以示例呼号发往 @ALLCALL，长报文分多帧显示。"
            case .olivia: "32 音／1000 Hz，使用交织纠错，适合衰落或噪声下的文字通联。译码按块输出。"
            case .contestia: "32 音／1000 Hz，采用较短的交织块，文字以大写显示。"
            case .mfsk16: "16 音、15.625 Bd，多频移键控并带纠错。Radio 提供文字收发。"
            case .mt63: "MT63-1000，64 载波差分 BPSK，采用短交织。同步和解交织会延迟出字。"
            case .hellschreiber: "Feld Hell 以通断键控传送 14 行字迹。收到后直接显示点阵。"
            case .thor: "THOR 16，以相邻音调之间的变化编码，并使用交织和纠错传送文字。"
            case .dominoex: "DominoEX 11 以相邻音调的变化传送键盘文字，约 10.8 Bd。"
            case .ft8: "标准档采用 15 秒时隙、8-GFSK、Costas 同步和 LDPC 纠错。实验档可用于场景演示。"
            case .aprs: "Bell 202（1200/2200 Hz）音频移频键控经 FM 承载 AX.25 帧与 CRC-16，用于位置与遥测播报。"
            case .pocsag: "512/1200/2400 bps ±4.5 kHz FSK 寻呼协议，带 BCH(31,21) 纠错与 RIC 地址批处理帧。"
            case .c4fm: "每符号携带 2 比特的四电平连续相位 FSK（4800/9600 bps），含眼图散点与 CRC-16 帧解码。"
            case .lora: "扩频因子 SF7–SF10 线性扫频 Chirp 调制，通过 FFT 解扫频实现远距离强抗干扰物联网传输。"
            case .sstv: "将彩色静止图像按行编码为 1500–2300 Hz 音频调频发射，支持 VIS 自动识别与逐行实时显像。"
            }
        }
    }
}

@MainActor
private struct RadioModeMenuPicker: View {
    @Binding var mode: RadioSceneMode
    let accent: Color
    let fillWidth: Bool
    @State private var showingPicker = false

    var body: some View {
        Button {
            showingPicker.toggle()
        } label: {
            HStack(spacing: 3) {
                Text(mode.rawValue)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if fillWidth {
                    Spacer(minLength: 2)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundStyle(accent.opacity(0.85))
            }
            .padding(.horizontal, 6)
            .frame(minWidth: fillWidth ? nil : 62, maxWidth: fillWidth ? .infinity : nil, minHeight: 19, maxHeight: 19)
            .background(Color.black.opacity(0.55))
            .overlay(Rectangle().stroke(showingPicker ? accent.opacity(0.8) : .white.opacity(0.16), lineWidth: showingPicker ? 0.9 : 0.6))
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fillWidth, vertical: true)
        .help("\(mode.rawValue) — \(mode.bilingualTitle)\n\(mode.modeDescription)")
        .popover(isPresented: $showingPicker, arrowEdge: .bottom) {
            RadioModePickerPopover(mode: $mode, accent: accent, isPresented: $showingPicker)
        }
    }
}

@MainActor
private struct RadioModePickerPopover: View {
    @Binding var mode: RadioSceneMode
    let accent: Color
    @Binding var isPresented: Bool
    @State private var hovered: RadioSceneMode?
    @State private var highlighted: RadioSceneMode?
    @State private var query = ""
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func matches(_ option: RadioSceneMode, query: String) -> Bool {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return true }
        let compactRaw = option.rawValue.replacingOccurrences(of: "-", with: "")
        let haystack = "\(option.rawValue) \(compactRaw) \(option.chineseName) \(option.englishName) \(option.modeDescription)".lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    private var filteredCategories: [(category: RadioModeCategory, modes: [RadioSceneMode])] {
        let q = trimmedQuery
        return RadioModeCategory.allCases.compactMap { category in
            let list = q.isEmpty ? category.modes : category.modes.filter { matches($0, query: q) }
            return list.isEmpty ? nil : (category, list)
        }
    }

    private var flatMatches: [RadioSceneMode] {
        filteredCategories.flatMap(\.modes)
    }

    private var activeMatch: RadioSceneMode? {
        let flat = flatMatches
        if let highlighted, flat.contains(highlighted) { return highlighted }
        if !trimmedQuery.isEmpty { return flat.first }
        return flat.contains(mode) ? mode : flat.first
    }

    private func moveHighlight(delta: Int, scrollProxy: ScrollViewProxy) {
        let flat = flatMatches
        guard !flat.isEmpty else { return }
        let current = activeMatch.flatMap { flat.firstIndex(of: $0) } ?? (delta > 0 ? -1 : 0)
        let nextIndex = (current + delta + flat.count) % flat.count
        let next = flat[nextIndex]
        highlighted = next
        withAnimation(.easeOut(duration: 0.12)) {
            scrollProxy.scrollTo(next, anchor: .center)
        }
    }

    private func confirmSelection() {
        if let target = activeMatch {
            mode = target
            isPresented = false
        }
    }

    var body: some View {
        let sections = filteredCategories
        let currentHighlight = activeMatch

        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                // Auto-focused search header: typing immediately filters modes (supports English, Chinese & IME)
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(searchFocused ? accent : TVPropagationPalette.muted)
                    TextField(
                        AppLanguage.current == .english
                            ? "Type to filter modes (↑↓ select, ↵ confirm)…"
                            : "直接输入搜索模式（↑↓ 选择，↵ 确认）…",
                        text: $query
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(TVPropagationPalette.ink)
                    .focused($searchFocused)
                    .onSubmit { confirmSelection() }
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(TVPropagationPalette.muted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.45))
                .overlay(Rectangle().frame(height: 0.6).foregroundStyle(.white.opacity(0.12)), alignment: .bottom)

                ScrollView {
                    if sections.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "waveform.slash")
                                .font(.system(size: 18))
                                .foregroundStyle(TVPropagationPalette.muted.opacity(0.6))
                            Text(AppLanguage.current == .english ? "No matching modulation modes" : "未找到匹配的调制模式")
                                .font(.system(size: 11))
                                .foregroundStyle(TVPropagationPalette.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(sections.enumerated()), id: \.element.category) { idx, section in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(section.category.rawValue)
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(accent.opacity(0.9))
                                        .padding(.horizontal, 6)
                                        .padding(.top, 2)

                                    ForEach(section.modes, id: \.self) { option in
                                        let selected = option == mode
                                        let isHighlighted = option == currentHighlight
                                        let isHovered = hovered == option
                                        Button {
                                            mode = option
                                            isPresented = false
                                        } label: {
                                            HStack(alignment: .top, spacing: 8) {
                                                Text(option.rawValue)
                                                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                                    .foregroundStyle((selected || isHighlighted) ? Color.black : accent)
                                                    .frame(width: 52, alignment: .center)
                                                    .padding(.vertical, 2)
                                                    .background((selected || isHighlighted) ? accent : accent.opacity(0.12))
                                                    .overlay(Rectangle().stroke(accent.opacity((selected || isHighlighted) ? 1.0 : 0.35), lineWidth: 0.6))

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 4) {
                                                        Text(option.bilingualTitle)
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundStyle(TVPropagationPalette.ink)
                                                            .lineLimit(1)
                                                        Spacer(minLength: 4)
                                                        if isHighlighted && (!trimmedQuery.isEmpty || highlighted != nil) {
                                                            Text("↵")
                                                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                                                .foregroundStyle(accent)
                                                        } else if selected {
                                                            Image(systemName: "checkmark")
                                                                .font(.system(size: 9, weight: .bold))
                                                                .foregroundStyle(accent)
                                                        }
                                                    }
                                                    Text(option.modeDescription)
                                                        .font(.system(size: 9.5))
                                                        .foregroundStyle(TVPropagationPalette.muted)
                                                        .fixedSize(horizontal: false, vertical: true)
                                                        .multilineTextAlignment(.leading)
                                                }
                                            }
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 5)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .background(
                                                (selected || isHighlighted) ? accent.opacity(0.14) :
                                                (isHovered ? Color.white.opacity(0.07) : Color.clear)
                                            )
                                            .overlay(
                                                Rectangle().stroke((selected || isHighlighted) ? accent.opacity(0.45) : Color.clear, lineWidth: 0.6)
                                            )
                                        }
                                        .id(option)
                                        .buttonStyle(.plain)
                                        .onHover { inside in
                                            if inside { hovered = option } else if hovered == option { hovered = nil }
                                        }
                                    }
                                }
                                if idx < sections.count - 1 {
                                    Divider().opacity(0.22)
                                }
                            }
                        }
                        .padding(10)
                    }
                }
            }
            .frame(width: 410, height: 480)
            .background(Color(red: 0.08, green: 0.09, blue: 0.11))
            .onChange(of: query) { _ in
                highlighted = trimmedQuery.isEmpty ? mode : flatMatches.first
                if let target = highlighted {
                    scrollProxy.scrollTo(target, anchor: .center)
                }
            }
            .onAppear {
                highlighted = nil
                searchFocused = true
                DispatchQueue.main.async {
                    searchFocused = true
                    scrollProxy.scrollTo(mode, anchor: .center)
                }
                if keyMonitor == nil {
                    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.hasMarkedText() {
                            return event
                        }
                        switch event.keyCode {
                        case 125: // Down arrow
                            moveHighlight(delta: 1, scrollProxy: scrollProxy)
                            return nil
                        case 126: // Up arrow
                            moveHighlight(delta: -1, scrollProxy: scrollProxy)
                            return nil
                        case 53: // Escape
                            isPresented = false
                            return nil
                        case 36, 76: // Return / Enter
                            confirmSelection()
                            return nil
                        default:
                            return event
                        }
                    }
                }
            }
            .onDisappear {
                if let monitor = keyMonitor {
                    NSEvent.removeMonitor(monitor)
                    keyMonitor = nil
                }
            }
        }
    }
}

/// Isolated hover border overlay so pointer movement never rebuilds `RadioSceneTXCard`.
@MainActor
struct RadioCardHoverBorder: View {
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
                    if model.daw.isTXConnected(slotIndex: index) {
                        Text("DAW")
                            .font(.system(size: 6.5, weight: .black, design: .monospaced))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(Color.green)
                    }
                    Spacer(minLength: 1)
                    RadioAntennaButton(antenna: $station.antenna, frequencyHz: $station.carrierHz,
                                       station: String(format: "CH%02d", index + 1), accent: color, height: 15)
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

                // Mode selector (compact hardware menu — never truncates POCSAG / DSB-SC / PSK31)
                RadioModeMenuPicker(mode: $station.mode, accent: color, fillWidth: true)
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
                    RadioMixerFader(value: $station.powerDBm, range: RadioSceneTX.powerRangeDBm, defaultValue: RadioRFCalibration.defaultTXPowerDBm, color: color, enabled: effectiveOn)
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
                                  : station.mode.isDifferentialPSK ? "waveform.path.ecg"
                                  : station.mode == .ft8 ? "chart.bar.fill"
                                  : station.mode == .aprs ? "location.circle"
                                  : station.mode == .pocsag ? "bell.badge"
                                  : station.mode == .c4fm ? "dot.scope"
                                  : station.mode == .lora ? "antenna.radiowaves.left.and.right"
                                  : station.mode == .sstv ? "photo.tv"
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
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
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
                model.hover.setHover(station.id)
            } else if model.hover.stationID == station.id {
                model.hover.setHover(nil)
            }
        }
        .onDrop(of: [UTType.fileURL, UTType.audio], isTargeted: $dropTargeted) { providers in
            model.dropSource(station.id, providers: providers)
        }
        .contextMenu {
            Button(station.enabled ? L("Power Off") : L("Power On")) {
                station.enabled.toggle()
            }
            Button(soloed ? L("Clear Solo") : L("Solo")) {
                model.toggleSolo(station.id)
            }
            if !model.settings.receivers.isEmpty {
                Divider()
                Menu(L("Tune RX to This Channel")) {
                    ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                        Button(String(format: L("Sync RX %d (Mode & Freq)"), idx + 1)) {
                            model.syncReceiver(rx.id, to: station.id, matchMode: true)
                        }
                    }
                }
                Menu(L("Sync Carrier to RX")) {
                    ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                        Button(String(format: L("Sync to RX %d (%@)"), idx + 1, RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))) {
                            station.carrierHz = rx.tuningHz
                        }
                    }
                }
            }
            Divider()
            Button(L("Configure Channel…")) {
                details = true
            }
            if model.sourceNames[station.id] != nil {
                Button(L("Clear Audio Source")) {
                    model.clearSource(station.id)
                }
            }
            Button(L("Reset Power to 10 W")) {
                station.powerDBm = RadioRFCalibration.defaultTXPowerDBm
            }
            Divider()
            Button(L("Reset Channel"), role: .destructive) {
                model.resetTX(station.id)
            }
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: "CH \(index + 1) · \(station.mode.rawValue) · \(RadioFrequencyFormat.mhz(station.carrierHz, digits: 3))", width: 410) {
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
                        RadioPowerRotaryControl(name: "TX Power", powerDBm: $station.powerDBm, range: RadioSceneTX.powerRangeDBm, initial: RadioRFCalibration.defaultTXPowerDBm)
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
                    } else if station.mode == .aprs {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("Source Call")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                    TextField("BG1ANA-9", text: Binding(
                                        get: { station.parameters.aprs.sourceCallsign },
                                        set: { station.parameters.aprs.sourceCallsign = String($0.uppercased().prefix(12)) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("Dest")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                    TextField("APRS", text: Binding(
                                        get: { station.parameters.aprs.destinationCallsign },
                                        set: { station.parameters.aprs.destinationCallsign = String($0.uppercased().prefix(12)) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 72)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("Path")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                    TextField("WIDE1-1", text: Binding(
                                        get: { station.parameters.aprs.digipeaterPath },
                                        set: { station.parameters.aprs.digipeaterPath = String($0.uppercased().prefix(32)) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }
                            }
                            Text(L("APRS Payload")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField(L("APRS Payload"), text: Binding(
                                get: { station.parameters.aprs.payload },
                                set: { station.parameters.aprs.payload = String($0.prefix(160)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                    } else if station.mode == .pocsag {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Pager Message")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField(L("Pager Message"), text: Binding(
                                get: { station.parameters.pocsag.message },
                                set: { station.parameters.pocsag.message = String($0.prefix(160)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                    } else if station.mode.isDifferentialPSK {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("Message")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField(L("Message"), text: Binding(
                                get: { station.parameters.psk31.text },
                                set: { station.parameters.psk31.text = String($0.prefix(200)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            Text(L("Varicode differential BPSK: full ASCII letters, digits & punctuation."))
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                        }
                    } else if station.parameters.usesNativeAmateur(station.mode) {
                        RadioSceneAmateurMessageField(
                            mode: station.mode,
                            message: Binding(
                                get: { station.parameters.amateur[station.mode] },
                                set: { station.parameters.amateur[station.mode] = $0 }
                            )
                        )
                        .id(station.mode)
                    } else if station.mode == .ft8 {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("FT8 Message (max 13 chars)")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField("CQ BG1ANA OM89", text: Binding(
                                get: { station.parameters.ft8.message },
                                set: { station.parameters.ft8.message = String($0.uppercased().prefix(14)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            Text(L("8-FSK with 3×7 Costas sync arrays & Hamming(7,4) + CRC-12."))
                                .font(.system(size: 9)).foregroundStyle(.white.opacity(0.55))
                        }
                    } else if station.mode == .c4fm {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("Callsign")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                    TextField("BG1ANA", text: Binding(
                                        get: { station.parameters.c4fm.callsign },
                                        set: { station.parameters.c4fm.callsign = String($0.uppercased().prefix(10)) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("C4FM Message")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                    TextField("C4FM 9600 BPS", text: Binding(
                                        get: { station.parameters.c4fm.message },
                                        set: { station.parameters.c4fm.message = String($0.prefix(120)) }
                                    ))
                                    .textFieldStyle(.roundedBorder)
                                }
                            }
                        }
                    } else if station.mode == .lora {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("LoRa Payload")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            TextField(L("LoRa Payload"), text: Binding(
                                get: { station.parameters.lora.payload },
                                set: { station.parameters.lora.payload = String($0.prefix(64)) }
                            ))
                            .textFieldStyle(.roundedBorder)
                        }
                    } else if station.mode == .sstv {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Button(model.loading == station.id ? L("Encoding…") : L("Choose Image…")) {
                                    model.chooseSSTVImage(station.id)
                                }
                                .disabled(model.loading != nil)
                                Button(L("Use Test Pattern")) { model.clearSource(station.id) }
                            }
                            if let name = model.sourceNames[station.id] {
                                Text(name).font(.system(size: 10)).lineLimit(1)
                                RadioClipScrubber(model: model, txID: station.id, accent: color)
                            }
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
        if station.mode == .aprs {
            let src = station.parameters.aprs.sourceCallsign
            return src.isEmpty ? "APRS" : src
        }
        if station.mode == .pocsag {
            return String(format: "%07d", station.parameters.pocsag.ric)
        }
        if station.mode.isDifferentialPSK {
            let t = station.parameters.psk31.text
            return t.isEmpty ? station.mode.rawValue : t
        }
        if station.parameters.usesNativeAmateur(station.mode) {
            let message = station.parameters.amateur[station.mode]
            return message.isEmpty ? station.mode.defaultAmateurMessage : message
        }
        if station.mode == .ft8 {
            let m = station.parameters.ft8.message
            return m.isEmpty ? "FT8" : m
        }
        if station.mode == .c4fm {
            let c = station.parameters.c4fm.callsign
            return c.isEmpty ? "C4FM" : c
        }
        if station.mode == .lora {
            return "\(station.parameters.lora.spreadingFactor.label)·\(station.parameters.lora.bandwidth.rawValue / 1000)k"
        }
        if station.mode == .sstv {
            if let name = model.sourceNames[station.id] { return name }
            return station.parameters.sstv.sstvMode.rawValue
        }
        if let name = model.sourceNames[station.id] { return name }
        return "\(Int(station.toneHz)) Hz"
    }
}

/// DAW-style vertical power fader (-60 to +12 dB) with 0 dB unity detent mark.
@MainActor
struct RadioMixerFader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    var defaultValue: Float = RadioRFCalibration.defaultTXPowerDBm
    let color: Color
    let enabled: Bool

    private func normalized(_ v: Float) -> CGFloat {
        CGFloat(min(1, max(0, (v - range.lowerBound) / max(1, range.upperBound - range.lowerBound))))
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
                let refY = travel * (1 - normalized(defaultValue)) + capH / 2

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
                    .offset(y: refY)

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
                .onTapGesture(count: 2) { value = defaultValue }
            }
            Text(RadioRFCalibration.formatWattsCompact(dBm: value))
                .font(.system(size: 7.2, design: .monospaced)).monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)
        }
        .help(String(format: L("TX output power (%@ · %@) · double-click for %@"),
                     RadioRFCalibration.formatWatts(dBm: value),
                     RadioRFCalibration.formatDBm(value),
                     RadioRFCalibration.formatWatts(dBm: defaultValue)))
    }
}

/// Hardware-style rotary power dial operating logarithmically in dBm while displaying
/// auto-scaled physical Watts (mW / W / kW) as primary readout and exact dBm below.
/// Clicking the Watt readout lets the user type an exact power (e.g. "25W", "500mW", "1.5kW", or "40dBm").
struct RadioPowerRotaryControl: View {
    let name: String
    @Binding var powerDBm: Float
    let range: ClosedRange<Float>
    let initial: Float
    var active = true
    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        VStack(spacing: 2) {
            TVNativeKnob(value: $powerDBm, range: range, initial: initial, step: 0.5, label: L(name), enabled: active)
                .frame(width: 36, height: 36)
            Text(L(name))
                .font(.system(size: 8, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if editing {
                TextField("", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 9, design: .monospaced)).monospacedDigit()
                    .multilineTextAlignment(.center)
                    .frame(width: 60)
                    .padding(.horizontal, 2)
                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
                    .onSubmit { commitEdit() }
                    .onExitCommand { editing = false }
            } else {
                Text(RadioRFCalibration.formatWatts(dBm: powerDBm))
                    .font(.system(size: 9, weight: .semibold, design: .monospaced)).monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .onTapGesture {
                        draft = RadioRFCalibration.formatWatts(dBm: powerDBm)
                        editing = true
                    }
            }
            Text(RadioRFCalibration.formatDBm(powerDBm))
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.white.opacity(active ? 0.9 : 0.35))
        .frame(maxWidth: .infinity)
        .disabled(!active)
        .help(L("Scroll or drag to adjust · click value to enter W / mW / kW / dBm · double-click knob to reset"))
    }

    private func commitEdit() {
        defer { editing = false }
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleaned.isEmpty else { return }
        let parsedDBm: Double?
        if cleaned.hasSuffix("dbm") {
            parsedDBm = Double(cleaned.dropLast(3).trimmingCharacters(in: .whitespaces))
        } else if cleaned.hasSuffix("kw") {
            parsedDBm = Double(cleaned.dropLast(2).trimmingCharacters(in: .whitespaces)).map { RadioRFCalibration.wattsToDBm($0 * 1_000.0) }
        } else if cleaned.hasSuffix("mw") {
            parsedDBm = Double(cleaned.dropLast(2).trimmingCharacters(in: .whitespaces)).map { RadioRFCalibration.wattsToDBm($0 * 1e-3) }
        } else if cleaned.hasSuffix("uw") || cleaned.hasSuffix("µw") {
            parsedDBm = Double(cleaned.dropLast(2).trimmingCharacters(in: .whitespaces)).map { RadioRFCalibration.wattsToDBm($0 * 1e-6) }
        } else if cleaned.hasSuffix("w") {
            parsedDBm = Double(cleaned.dropLast(1).trimmingCharacters(in: .whitespaces)).map { RadioRFCalibration.wattsToDBm($0) }
        } else {
            parsedDBm = Double(cleaned).map { RadioRFCalibration.wattsToDBm($0) }
        }
        if let dbm = parsedDBm, dbm.isFinite {
            let clamped = min(Double(range.upperBound), max(Double(range.lowerBound), dbm))
            powerDBm = Float((clamped * 2.0).rounded() / 2.0)
        }
    }
}

@MainActor
private struct RadioTXVerticalSpectrum: View {
    @ObservedObject var display: RadioSceneTXDisplay
    @Binding var station: RadioSceneTX
    let color: Color
    let active: Bool
    @State private var dragStartCarrier: Double?
    private let floor: Float = -60, ceiling: Float = 75, footer: CGFloat = 9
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
                    let driveX = x(station.powerDBm)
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
    var compactHeader: Bool = false
    @State private var details = false
    @State private var splitRatio: CGFloat = 0.5
    private let accent = EditingTool.radio.logoAccentColor

    private var isTextMessageMode: Bool {
        switch station.mode {
        case .cw, .rtty, .psk31, .psk63, .psk125, .ft8, .aprs, .pocsag, .c4fm, .lora: true
        default: false
        }
    }

    private var isSoloMonitored: Bool {
        if case .single = model.monitor {
            return model.monitor.selectedReceiver(in: model.settings.receivers) == station.id
        }
        return false
    }

    private var isAllMonitored: Bool {
        model.monitor == .all && station.enabled
    }

    private var monitorButtonText: String {
        if model.settings.receivers.count <= 1 {
            return station.enabled ? L("● MON") : L("MON")
        }
        if isSoloMonitored { return L("● MON") }
        if isAllMonitored { return L("ALL") }
        return L("MON")
    }

    private var monitorButtonHelp: String {
        if model.settings.receivers.count <= 1 {
            return L("Monitoring this receiver")
        }
        if isSoloMonitored {
            return L("Solo-monitoring this receiver · click again to listen to all RX")
        }
        if isAllMonitored {
            return L("Listening to all receivers · click to solo-monitor this RX")
        }
        return L("Click to solo-monitor this receiver")
    }

    var body: some View {
        let iconW: CGFloat = compactHeader ? 19 : 22
        VStack(spacing: 4) {
            // Header: RX index, mode, 100 Hz SDR VFO + single chevron, overload LED, stateful Monitor pill, settings, power
            HStack(spacing: compactHeader ? 3 : 4) {
                Text("RX\(index + 1)")
                    .font(.system(size: compactHeader ? 9 : 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(station.enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)

                if model.daw.isRXConnected(slotIndex: index) {
                    Text("DAW")
                        .font(.system(size: 7, weight: .black, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 3.5)
                        .padding(.vertical, 1.5)
                        .background(Color.green)
                }

                RadioModeMenuPicker(mode: $station.mode, accent: accent, fillWidth: false)
                    .accessibilityLabel(String(format: L("RX %d Demodulation"), index + 1))

                RadioVFOControl(
                    frequencyHz: $station.tuningHz,
                    color: accent,
                    enabled: station.enabled,
                    decimals: 4,
                    fontSize: compactHeader ? 9.5 : 10.0,
                    showsUnit: false
                ) {
                    ForEach(RadioBandPreset.allCases) { preset in
                        Button(preset.localizedTitle) { station.tuningHz = preset.frequencyHz }
                    }
                    let activeTX = Array(model.settings.transmitters.enumerated()).filter { model.isEffectivelyOnAir($0.element) }
                    if !activeTX.isEmpty {
                        Divider()
                        ForEach(activeTX, id: \.element.id) { idx, tx in
                            Button(String(format: L("Sync CH %02d · %@ (%@)"), idx + 1, tx.mode.rawValue,
                                          RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                model.syncReceiver(station.id, to: tx.id, matchMode: true)
                            }
                        }
                        Menu(L("Tune Frequency Only")) {
                            ForEach(activeTX, id: \.element.id) { idx, tx in
                                Button(String(format: L("Tune to CH %02d (%@)"), idx + 1,
                                              RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                    model.syncReceiver(station.id, to: tx.id, matchMode: false)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: compactHeader ? 104 : 118)

                Spacer(minLength: 2)

                RadioSceneRFIndicator(display: model.rxDisplay(station.id), enabled: station.enabled)

                Button {
                    if model.settings.receivers.count > 1 && isSoloMonitored {
                        model.monitor = .all
                    } else {
                        model.monitor = .single(station.id)
                    }
                } label: {
                    let solidActive = (isSoloMonitored || (model.settings.receivers.count <= 1 && isAllMonitored)) && station.enabled
                    let outlineActive = !solidActive && isAllMonitored
                    Text(monitorButtonText)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(solidActive ? Color.black : (outlineActive ? accent : TVPropagationPalette.muted))
                        .padding(.horizontal, compactHeader ? 4 : 5)
                        .frame(height: 19)
                        .background(solidActive ? accent : (outlineActive ? accent.opacity(0.16) : Color.white.opacity(0.06)))
                        .overlay(Rectangle().stroke((solidActive || outlineActive || isSoloMonitored) ? accent : .white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(monitorButtonHelp)

                RadioAntennaButton(antenna: $station.antenna, frequencyHz: $station.tuningHz,
                                   station: "RX\(index + 1)", accent: accent)

                Button {
                    details = true
                } label: {
                    Image(systemName: "slider.horizontal.below.rectangle")
                        .font(.system(size: 9.5))
                        .foregroundStyle(TVPropagationPalette.ink.opacity(0.8))
                        .frame(width: iconW, height: 19)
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
                        .frame(width: iconW, height: 19)
                        .background(station.enabled ? accent.opacity(0.16) : Color.white.opacity(0.04))
                        .overlay(Rectangle().stroke(station.enabled ? accent.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Receiver power"))
            }

            // Resizable 50/50 Split Pane: Left (Audio Waveform / Message History / SSTV Image) | Divider | Right (Waterfall)
            GeometryReader { geo in
                let dividerW: CGFloat = 7
                let availW = max(120, geo.size.width - dividerW)
                let leftW = max(72, min(availW - 72, availW * splitRatio))
                HStack(spacing: 0) {
                    Group {
                        if station.mode == .sstv {
                            RadioSceneSSTVInlineViewport(
                                display: model.rxDisplay(station.id),
                                settings: station.parameters.sstv,
                                enabled: station.enabled
                            )
                        } else if station.parameters.usesNativeAmateur(station.mode) {
                            RadioSceneAmateurDecodePane(display: model.rxDisplay(station.id), mode: station.mode,
                                                        enabled: station.enabled)
                        } else if isTextMessageMode {
                            RadioSceneMessageHistoryPane(
                                display: model.rxDisplay(station.id),
                                mode: station.mode,
                                enabled: station.enabled
                            )
                        } else {
                            RadioSceneAudioWaveformPane(
                                display: model.rxDisplay(station.id),
                                mode: station.mode,
                                enabled: station.enabled
                            )
                        }
                    }
                    .frame(width: leftW, height: geo.size.height)

                    RadioRXSplitDivider(
                        ratio: $splitRatio,
                        totalWidth: availW,
                        accent: accent
                    )
                    .frame(width: dividerW, height: geo.size.height)

                    RadioSceneWaterfall(
                        model: model,
                        fullHistory: model.rxDisplay(station.id).history,
                        zoomHistory: model.rxDisplay(station.id).zoomHistory,
                        station: $station,
                        onBandwidthDelta: { deltaHz in
                            adjustBandwidth(by: deltaHz)
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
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
            } else if station.mode == .aprs {
                RadioSceneAPRSDecoderStrip(
                    display: model.rxDisplay(station.id),
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .pocsag {
                RadioScenePOCSAGDecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: $station.parameters.pocsag,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode.isDifferentialPSK {
                RadioScenePSK31DecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: station.parameters.pskSettings(station.mode),
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .lora {
                RadioSceneLoRaDecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: station.parameters.lora,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .dsbsc {
                RadioSceneDSBSCStrip(
                    display: model.rxDisplay(station.id),
                    settings: $station.parameters.dsbsc,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .sstv {
                RadioSceneSSTVStrip(
                    display: model.rxDisplay(station.id),
                    settings: station.parameters.sstv,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .ft8 && !station.parameters.usesNativeAmateur(station.mode) {
                RadioSceneFT8DecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: station.parameters.ft8,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .c4fm {
                RadioSceneC4FMDecoderStrip(
                    display: model.rxDisplay(station.id),
                    settings: station.parameters.c4fm,
                    enabled: station.enabled
                )
                .frame(height: 20)
            } else if station.mode == .nbfm {
                RadioSceneNBFMStrip(
                    display: model.rxDisplay(station.id),
                    settings: $station.parameters.nbfm,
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

                if !station.parameters.usesNativeAmateur(station.mode) {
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
                }

                RadioHorizontalBar(
                    title: "RF GAIN",
                    value: Binding(get: { Double(station.gainDB) }, set: { station.gainDB = Float($0) }),
                    range: Double(RadioRFCalibration.rxGainRangeDB.lowerBound)...Double(RadioRFCalibration.rxGainRangeDB.upperBound),
                    initial: Double(RadioRFCalibration.defaultRXGainDB),
                    step: 0.5,
                    formatValue: { String(format: "%+.1fdB", $0) },
                    accent: accent,
                    enabled: station.enabled,
                    centerZero: false
                )
                .frame(maxWidth: .infinity)
                .help(L("Receiver RF/IF gain (−20 to +80 dB) · double-click for +30 dB"))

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
                model.hover.setHover(station.id)
            } else if model.hover.stationID == station.id {
                model.hover.setHover(nil)
            }
        }
        .popover(isPresented: $details) {
            TVServicePanel(title: "RX \(index + 1) · \(RadioFrequencyFormat.mhz(station.tuningHz, digits: 4))", width: 450) {
                VStack(spacing: 10) {
                    HStack {
                        if !station.parameters.usesNativeAmateur(station.mode) {
                            RadioRotaryParameter(name: bandwidthLabel, value: bandwidth, range: bandwidthRange,
                                                 initial: initialBandwidth, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                        }
                        RadioRotaryParameter(name: "Position X", value: $station.positionKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                        if model.settings.propagation.dimension == .twoD {
                            RadioRotaryParameter(name: "Position Y", value: $station.positionYKm, range: -10...10, initial: 0, step: 0.1, unit: "km")
                        }
                        RadioRotaryParameter(name: "Antenna Height", value: $station.heightM, range: 2...150, initial: 15, step: 1, unit: "m", digits: 0)
                        TVRotaryParameter(name: "Noise Fig", value: $station.noiseFigureDB, range: RadioRFCalibration.rxNoiseFigureRangeDB, initial: RadioRFCalibration.defaultRXNoiseFigureDB, step: 0.5, unit: "dB", digits: 1)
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
        guard !station.parameters.usesNativeAmateur(station.mode) else { return }
        let scale: Double = (station.mode == .usb || station.mode == .lsb) ? 1.0 : 2.0
        let next = bandwidth.wrappedValue + deltaHz * scale
        bandwidth.wrappedValue = min(bandwidthRange.upperBound, max(bandwidthRange.lowerBound, next))
    }

    private var bandwidthShortLabel: String {
        switch station.mode {
        case .cw: "CW BW"
        case .rtty: "SHIFT"
        case .psk31, .psk63, .psk125: "BFO"
        case .ft8: "BFO"
        case .aprs: "DEV"
        case .pocsag: "DEV"
        case .c4fm: "DEV"
        case .lora: "CSS BW"
        case .sstv: "DEV"
        case .dsbsc: "DSB BW"
        case .vsb: "VSB BW"
        case .nbfm: "DEV"
        case .pwm: "PULSE"
        case .ppm: "PULSE"
        case .usb, .lsb: "SSB BW"
        case .wfm: "WFM BW"
        default: "IF BW"
        }
    }

    private var bandwidthLabel: String {
        switch station.mode {
        case .cw: "CW Bandwidth"
        case .rtty: "RTTY Shift"
        case .psk31, .psk63, .psk125: "BFO Pitch"
        case .ft8: "BFO Pitch"
        case .aprs: "FM Deviation"
        case .pocsag: "FSK Deviation"
        case .c4fm: "Peak Deviation"
        case .lora: "CSS Bandwidth"
        case .sstv: "FM Deviation"
        case .dsbsc: "Audio Bandwidth"
        case .vsb: "Audio Bandwidth"
        case .nbfm: "Peak Deviation"
        case .pwm: "Pulse Rate"
        case .ppm: "Pulse Rate"
        case .usb, .lsb: "Sideband BW"
        case .fm, .wfm: "Audio / IF BW"
        default: "Audio Bandwidth"
        }
    }

    private var bandwidthRange: ClosedRange<Double> {
        switch station.mode {
        case .cw: 100...2000
        case .rtty: 50...1200
        case .psk31, .psk63, .psk125: 300...2400
        case .ft8: 400...2600
        case .aprs: 1500...6000
        case .pocsag: 2000...6500
        case .c4fm: 1500...5000
        case .lora: 64000...128000
        case .sstv: 1500...7500
        case .dsbsc: 1000...15000
        case .vsb: 1500...12000
        case .nbfm: 1000...8000
        case .pwm: 4000...16000
        case .ppm: 3000...12000
        case .usb, .lsb: 1500...5000
        default: 2000...15000
        }
    }

    private var initialBandwidth: Double {
        switch station.mode {
        case .am, .dsbsc, .vsb: 5000
        case .fm, .wfm: 15000
        case .nbfm: 5000
        case .usb, .lsb: 3000
        case .cw: 800
        case .rtty: 170
        case .psk31, .psk63, .psk125: 1000
        case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: 3500
        case .ft8: 1500
        case .aprs: 3000
        case .pocsag: 4500
        case .c4fm: 2700
        case .lora: 128000
        case .sstv: 3500
        case .pm: 10000
        case .pwm: 8000
        case .ppm: 6000
        }
    }

    private var bandwidth: Binding<Double> {
        Binding(get: {
            switch station.mode {
            case .am: station.parameters.am.audioBandwidthHz
            case .dsbsc: station.parameters.dsbsc.audioBandwidthHz
            case .vsb: station.parameters.vsb.audioBandwidthHz
            case .fm: station.parameters.fm.audioBandwidthHz
            case .nbfm: station.parameters.nbfm.deviationHz
            case .wfm: station.parameters.wfm.audioBandwidthHz
            case .usb, .lsb: station.parameters.ssb.audioBandwidthHz
            case .cw: station.parameters.cw.receiveBandwidthHz
            case .rtty: station.parameters.rtty.shiftHz
            case .psk31, .psk63, .psk125: station.parameters.psk31.pitchHz
            case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: 3500
            case .ft8: station.parameters.ft8.pitchHz
            case .aprs: station.parameters.aprs.deviationHz
            case .pocsag: station.parameters.pocsag.deviationHz
            case .c4fm: station.parameters.c4fm.peakDeviationHz
            case .lora: station.parameters.lora.bandwidth.hz
            case .sstv: station.parameters.sstv.deviationHz
            case .pm: station.parameters.pm.audioBandwidthHz
            case .pwm: station.parameters.pwm.pulseRateHz
            case .ppm: station.parameters.ppm.pulseRateHz
            }
        }, set: { value in
            switch station.mode {
            case .am: station.parameters.am.audioBandwidthHz = value
            case .dsbsc: station.parameters.dsbsc.audioBandwidthHz = value
            case .vsb:
                station.parameters.vsb.audioBandwidthHz = value
                if station.parameters.vsb.vestigeBandwidthHz >= value {
                    station.parameters.vsb.vestigeBandwidthHz = max(250, value * 0.4)
                }
            case .fm: station.parameters.fm.audioBandwidthHz = value
            case .nbfm: station.parameters.nbfm.deviationHz = value
            case .wfm: station.parameters.wfm.audioBandwidthHz = value
            case .usb, .lsb: station.parameters.ssb.audioBandwidthHz = value
            case .cw: station.parameters.cw.receiveBandwidthHz = value
            case .rtty: station.parameters.rtty.shiftHz = value
            case .psk31, .psk63, .psk125: station.parameters.psk31.pitchHz = value
            case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex: break
            case .ft8: station.parameters.ft8.pitchHz = value
            case .aprs: station.parameters.aprs.deviationHz = value
            case .pocsag: station.parameters.pocsag.deviationHz = value
            case .c4fm: station.parameters.c4fm.peakDeviationHz = value
            case .lora: station.parameters.lora.bandwidth = value < 96000 ? .bw64k : .bw128k
            case .sstv: station.parameters.sstv.deviationHz = value
            case .pm: station.parameters.pm.audioBandwidthHz = value
            case .pwm:
                station.parameters.pwm.pulseRateHz = value
                station.parameters.pwm.audioBandwidthHz = min(station.parameters.pwm.audioBandwidthHz, max(800, value * 0.42))
            case .ppm:
                station.parameters.ppm.pulseRateHz = value
                station.parameters.ppm.audioBandwidthHz = min(station.parameters.ppm.audioBandwidthHz, max(800, value * 0.42))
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
private struct RadioSceneAPRSDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let enabled: Bool
    @State private var inspectorPresented = false
    private let dcdColor = Color(red: 0.34, green: 0.92, blue: 0.72)

    var body: some View {
        let snap = display.aprsDecode
        let dcd = enabled && (snap?.dcdActive ?? false)
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let packets = display.visibleAPRSPackets
        let latest = packets.last?.summary ?? ""
        let liveText: String = {
            if phase == .frame, let bytes = snap?.currentFrameBytes, bytes > 0 {
                return "AX.25 RX · \(bytes) B"
            }
            if phase == .flags, let flags = snap?.flagCount, flags > 0 {
                return "0x7E FLAG ×\(flags)"
            }
            return latest
        }()
        let phaseColor: Color = switch phase {
        case .frame: dcdColor
        case .flags: Color.orange
        case .idle: dcd ? dcdColor : TVPropagationPalette.muted
        }

        return HStack(spacing: 4) {
            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(dcd ? phaseColor : Color.white.opacity(0.15))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: dcd ? phaseColor.opacity(0.7) : .clear, radius: 2.5)
                    Text(phase == .idle ? "PKT \(packets.count)" : phase.rawValue)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(dcd || !packets.isEmpty ? phaseColor : TVPropagationPalette.muted)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(dcd ? phaseColor.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(dcd ? phaseColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Inspect live APRS / AX.25 HDLC decoding process"))

            Button {
                inspectorPresented.toggle()
            } label: {
                ZStack(alignment: .leading) {
                    if liveText.isEmpty {
                        Text(L("Listening for APRS 1200…"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(liveText)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(enabled ? (phase == .flags ? Color.orange : dcdColor) : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(!liveText.isEmpty ? dcdColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open APRS live protocol decoder inspector"))

            Button {
                inspectorPresented.toggle()
            } label: {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 8.5))
                    .foregroundStyle(inspectorPresented ? dcdColor : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 18, height: 18)
                    .background(inspectorPresented ? dcdColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(inspectorPresented ? dcdColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Open APRS / AX.25 live decoding inspector"))
            .popover(isPresented: $inspectorPresented, arrowEdge: .top) {
                RadioAPRSInspectorPopover(display: display, enabled: enabled)
            }

            Button {
                let all = packets.map(\.summary).joined(separator: "\n")
                guard !all.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(packets.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(packets.isEmpty)
            .help(L("Copy decoded APRS packets"))

            Button {
                display.clearAPRSPackets()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(packets.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(packets.isEmpty)
            .help(L("Clear decoded APRS packets"))
        }
        .help(L("Real-time Bell 202 AFSK 1200 / AX.25 UI APRS packet decoder (CRC-16 FCS verified)"))
    }
}

@MainActor
private struct RadioAPRSInspectorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let enabled: Bool
    private let dcdColor = Color(red: 0.34, green: 0.92, blue: 0.72)

    var body: some View {
        let snap = display.aprsDecode ?? APRSDecodeSnapshot()
        let packets = display.visibleAPRSPackets
        let phase = enabled ? snap.phase : .idle

        return TVServicePanel(title: L("APRS 1200 · Bell 202 / AX.25 Decoder"), width: 476) {
            VStack(alignment: .leading, spacing: 8) {
                // 1. Pipeline Stage Bar
                HStack(spacing: 4) {
                    stageBadge("IDLE", active: phase == .idle, color: TVPropagationPalette.muted)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("0x7E ×\(snap.flagCount)", active: phase == .flags, color: .orange)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("HDLC \(snap.currentFrameBytes)B", active: phase == .frame, color: dcdColor)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("FCS OK \(snap.validPacketCount)", active: snap.validPacketCount > 0, color: dcdColor)
                    Spacer()
                    if snap.crcErrorCount > 0 {
                        Text("CRC ERR \(snap.crcErrorCount)")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(.red)
                    }
                }

                // 2. Live Bell 202 1200 Hz Mark / 2200 Hz Space Tone Meters
                HStack(spacing: 10) {
                    toneBar(label: "MARK 1200 Hz", level: enabled ? snap.markLevel : 0, color: .orange)
                    toneBar(label: "SPACE 2200 Hz", level: enabled ? snap.spaceLevel : 0, color: .cyan)
                    Text(String(format: L("Destuff: %d"), snap.stuffedBitsRemoved))
                        .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                .padding(.horizontal, 6).padding(.vertical, 5)
                .background(Color.black.opacity(0.55))
                .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))

                // 3. Recent AX.25 / HDLC Frame Trace
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(L("HDLC / AX.25 Frame Trace"))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Spacer()
                        Text("\(snap.recentFrames.count) " + L("frames"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            if snap.recentFrames.isEmpty {
                                Text(L("Waiting for Bell 202 AFSK 0x7E flags & AX.25 frames…"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            } else {
                                ForEach(snap.recentFrames.reversed()) { trace in
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(trace.fcsValid ? "FCS OK" : "FCS BAD")
                                                .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                                .foregroundStyle(trace.fcsValid ? Color.black : Color.white)
                                                .padding(.horizontal, 4).padding(.vertical, 1)
                                                .background(trace.fcsValid ? dcdColor : Color.red)
                                            Text("\(trace.byteCount) B · -\(trace.stuffedBitsRemoved)b")
                                                .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                                                .foregroundStyle(TVPropagationPalette.muted)
                                            Text(String(format: "CRC 0x%04X", trace.receivedFCS))
                                                .font(.system(size: 8, design: .monospaced))
                                                .foregroundStyle(trace.fcsValid ? dcdColor.opacity(0.85) : .red)
                                            Spacer()
                                        }
                                        Text(trace.summary)
                                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(trace.fcsValid ? TVPropagationPalette.ink : .red)
                                            .lineLimit(2)
                                        Text(trace.hexPreview)
                                            .font(.system(size: 7.5, design: .monospaced))
                                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                                            .lineLimit(1)
                                    }
                                    .padding(5)
                                    .background(Color.black.opacity(0.5))
                                    .overlay(Rectangle().stroke(trace.fcsValid ? dcdColor.opacity(0.25) : Color.red.opacity(0.35), lineWidth: 0.5))
                                }
                            }
                        }
                    }
                    .frame(height: 190)
                }

                HStack {
                    Spacer()
                    Button(L("Copy All")) {
                        let all = packets.map(\.summary).joined(separator: "\n")
                        guard !all.isEmpty else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(all, forType: .string)
                    }
                    .buttonStyle(.bordered).font(.system(size: 9.5))
                    .disabled(packets.isEmpty)

                    Button(L("Clear")) {
                        display.clearAPRSPackets()
                    }
                    .buttonStyle(.bordered).font(.system(size: 9.5))
                    .disabled(packets.isEmpty)
                }
            }
            .frame(width: 440)
        }
    }

    private func stageBadge(_ text: String, active: Bool, color: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(active ? Color.black : TVPropagationPalette.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? color : Color.white.opacity(0.06))
            .overlay(Rectangle().stroke(active ? color : .white.opacity(0.12), lineWidth: 0.5))
    }

    private func toneBar(label: String, level: Float, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundStyle(color.opacity(0.9))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.08))
                    Rectangle()
                        .fill(color)
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, level))))
                }
            }
            .frame(height: 5)
        }
        .frame(maxWidth: .infinity)
    }
}

@MainActor
private struct RadioScenePOCSAGDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    @Binding var settings: POCSAGSettings
    let enabled: Bool
    @State private var inspectorPresented = false
    private let syncColor = Color(red: 0.52, green: 0.82, blue: 1.0)

    var body: some View {
        let snap = display.pocsagDecode
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let synced = enabled && (snap?.synced ?? false)
        let active = enabled && (snap?.signalActive ?? false)
        let messages = display.visiblePOCSAGMessages
        let livePartial = enabled ? (snap?.livePartialText ?? "") : ""
        let displayText: String = {
            if !livePartial.isEmpty { return livePartial }
            if phase == .preamble, let bits = snap?.preambleBits, bits > 0 {
                return String(format: "PREAMBLE 1010… %d/576b", bits)
            }
            if phase == .synced, let slot = snap?.currentSlot {
                return String(format: "FSC 0x7CD215D8 · F%d.%d", slot >> 1, slot & 1)
            }
            return messages.last?.summary ?? ""
        }()
        let badgeLabel: String = switch phase {
        case .preamble: "PRE"
        case .synced: "F\((snap?.currentSlot ?? 0) >> 1)"
        case .receiving: "F\((snap?.currentSlot ?? 0) >> 1)"
        case .idle: settings.baudRate.label
        }
        let badgeColor: Color = switch phase {
        case .preamble: .orange
        case .synced, .receiving: syncColor
        case .idle: active ? .orange : (messages.isEmpty ? TVPropagationPalette.muted : syncColor)
        }

        return HStack(spacing: 4) {
            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(synced ? syncColor : (active ? Color.orange : Color.white.opacity(0.15)))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: synced ? syncColor.opacity(0.7) : .clear, radius: 2.5)
                    Text(badgeLabel)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(badgeColor)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(synced ? syncColor.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(synced ? syncColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Inspect live POCSAG Batch / BCH(31,21) decoding process"))

            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 4) {
                    if displayText.isEmpty {
                        Text(L("Listening for POCSAG…"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(displayText)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(enabled ? (phase == .preamble ? Color.orange : syncColor) : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let ecc = snap?.totalCorrectedErrors, ecc > 0 {
                        Text("ECC+\(ecc)")
                            .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(!displayText.isEmpty ? syncColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open POCSAG live protocol decoder inspector"))

            Button {
                inspectorPresented.toggle()
            } label: {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 8.5))
                    .foregroundStyle(inspectorPresented ? syncColor : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 18, height: 18)
                    .background(inspectorPresented ? syncColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(inspectorPresented ? syncColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Open POCSAG live decoding inspector"))
            .popover(isPresented: $inspectorPresented, arrowEdge: .top) {
                RadioPOCSAGInspectorPopover(display: display, settings: settings, enabled: enabled)
            }

            Button {
                settings.polarity = settings.polarity == .normal ? .inverted : .normal
            } label: {
                Text(settings.polarity == .normal ? "NOR" : "INV")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(settings.polarity == .inverted ? Color.black : TVPropagationPalette.ink)
                    .padding(.horizontal, 4)
                    .frame(height: 18)
                    .background(settings.polarity == .inverted ? Color.orange : Color.white.opacity(0.06))
                    .overlay(Rectangle().stroke(settings.polarity == .inverted ? Color.orange : .white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Toggle POCSAG FSK polarity (Normal / Inverted)"))

            Button {
                let all = messages.map(\.summary).joined(separator: "\n")
                guard !all.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(messages.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(messages.isEmpty)
            .help(L("Copy decoded POCSAG pages"))

            Button {
                display.clearPOCSAGMessages()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(messages.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(messages.isEmpty)
            .help(L("Clear decoded POCSAG pages"))
        }
        .help(L("Real-time POCSAG 512/1200/2400 bps pager decoder with BCH(31,21) error correction"))
    }
}

@MainActor
private struct RadioPOCSAGInspectorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: POCSAGSettings
    let enabled: Bool
    private let syncColor = Color(red: 0.52, green: 0.82, blue: 1.0)

    var body: some View {
        let snap = display.pocsagDecode ?? POCSAGDecodeSnapshot()
        let messages = display.visiblePOCSAGMessages
        let phase = enabled ? snap.phase : .idle

        return TVServicePanel(title: String(format: L("POCSAG %@ bps · Live Batch & BCH(31,21) Decoder"), settings.baudRate.label), width: 506) {
            VStack(alignment: .leading, spacing: 8) {
                // 1. State Machine Pipeline Bar
                HStack(spacing: 4) {
                    stageBadge("IDLE", active: phase == .idle, color: TVPropagationPalette.muted)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("PRE \(snap.preambleBits)/576", active: phase == .preamble, color: .orange)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("FSC 0x7CD215D8", active: phase == .synced, color: syncColor)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("MSG", active: phase == .receiving, color: Color(red: 0.34, green: 0.92, blue: 0.72))
                    Spacer()
                    Text("ECC +\(snap.totalCorrectedErrors)")
                        .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(snap.totalCorrectedErrors > 0 ? .orange : TVPropagationPalette.muted)
                    if snap.uncorrectableWords > 0 {
                        Text("ERR \(snap.uncorrectableWords)")
                            .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(.red)
                    }
                }

                // 2. 8-Frame / 16-Slot Batch Grid
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(String(format: L("Batch #%d · 8 Frames × 2 Codewords"), snap.currentBatch))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Spacer()
                        if !snap.livePartialText.isEmpty {
                            Text(snap.livePartialText)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(syncColor)
                                .lineLimit(1)
                        }
                    }
                    HStack(spacing: 2) {
                        ForEach(0..<16, id: \.self) { slot in
                            let kind = slot < snap.batchSlots.count ? snap.batchSlots[slot] : nil
                            let isCurrent = snap.synced && snap.currentSlot == slot
                            VStack(spacing: 1) {
                                Text(kind?.rawValue ?? "·")
                                    .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(slotForeground(kind))
                                Text("F\(slot >> 1).\(slot & 1)")
                                    .font(.system(size: 6, design: .monospaced)).monospacedDigit()
                                    .foregroundStyle(TVPropagationPalette.muted.opacity(0.8))
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background(slotBackground(kind))
                            .overlay(Rectangle().stroke(isCurrent ? Color.white : .white.opacity(0.1), lineWidth: isCurrent ? 1.2 : 0.5))
                        }
                    }
                }

                // 3. 32-bit Codeword Stream (Hex + BCH(31,21) status + decoded field)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("32-bit Codeword & BCH(31,21) Trace"))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if snap.recentCodewords.isEmpty {
                                Text(L("Waiting for 576-bit preamble & 0x7CD215D8 frame sync…"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            } else {
                                ForEach(snap.recentCodewords.reversed()) { cw in
                                    HStack(spacing: 6) {
                                        Text(cw.slotLabel)
                                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                                            .foregroundStyle(TVPropagationPalette.muted)
                                            .frame(width: 28, alignment: .leading)
                                        Text(String(format: "0x%08X", cw.rawHex))
                                            .font(.system(size: 8, design: .monospaced))
                                            .foregroundStyle(TVPropagationPalette.ink.opacity(0.85))
                                            .frame(width: 72, alignment: .leading)
                                        Text(cw.kind.rawValue)
                                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(slotForeground(cw.kind))
                                            .frame(width: 32, alignment: .center)
                                            .background(slotBackground(cw.kind))
                                        Text(cw.valid ? (cw.correctedBits > 0 ? "FIX \(cw.correctedBits)b" : "BCH OK") : "UNCORR")
                                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(!cw.valid ? .red : (cw.correctedBits > 0 ? .orange : Color(red: 0.34, green: 0.92, blue: 0.72)))
                                            .frame(width: 44, alignment: .leading)
                                        Text(cw.detail)
                                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(cw.kind == .address ? Color.orange : (cw.kind == .message ? syncColor : TVPropagationPalette.muted))
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 5).padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                    }
                    .frame(height: 155)
                    .background(Color.black.opacity(0.55))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }

                // 4. Decoded Pager Message History
                if !messages.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Decoded Pager Log"))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        ForEach(messages.suffix(4).reversed()) { msg in
                            HStack(spacing: 6) {
                                Text(msg.summary)
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(syncColor)
                                    .lineLimit(1)
                                Spacer()
                                if msg.correctedBitErrors > 0 {
                                    Text("ECC+\(msg.correctedBitErrors)")
                                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                }
                            }
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Color.black.opacity(0.45))
                        }
                    }
                }

                HStack {
                    Spacer()
                    Button(L("Copy All")) {
                        let all = messages.map(\.summary).joined(separator: "\n")
                        guard !all.isEmpty else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(all, forType: .string)
                    }
                    .buttonStyle(.bordered).font(.system(size: 9.5))
                    .disabled(messages.isEmpty)

                    Button(L("Clear")) {
                        display.clearPOCSAGMessages()
                    }
                    .buttonStyle(.bordered).font(.system(size: 9.5))
                    .disabled(messages.isEmpty)
                }
            }
            .frame(width: 470)
        }
    }

    private func stageBadge(_ text: String, active: Bool, color: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(active ? Color.black : TVPropagationPalette.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? color : Color.white.opacity(0.06))
            .overlay(Rectangle().stroke(active ? color : .white.opacity(0.12), lineWidth: 0.5))
    }

    private func slotBackground(_ kind: POCSAGCodewordKind?) -> Color {
        switch kind {
        case .address: Color.orange.opacity(0.24)
        case .message: syncColor.opacity(0.24)
        case .sync: Color(red: 0.34, green: 0.92, blue: 0.72).opacity(0.24)
        case .error: Color.red.opacity(0.32)
        case .idle: Color.white.opacity(0.05)
        case nil: Color.black.opacity(0.45)
        }
    }

    private func slotForeground(_ kind: POCSAGCodewordKind?) -> Color {
        switch kind {
        case .address: .orange
        case .message: syncColor
        case .sync: Color(red: 0.34, green: 0.92, blue: 0.72)
        case .error: .red
        case .idle: TVPropagationPalette.muted.opacity(0.7)
        case nil: TVPropagationPalette.muted.opacity(0.35)
        }
    }
}

@MainActor
private struct RadioSceneAmateurMessageField: View {
    let mode: RadioSceneMode
    @Binding var message: String
    @State private var draft = ""
    @State private var invalid = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L("Message")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
            HStack {
                TextField(mode.defaultAmateurMessage, text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(apply)
                Button(L("Apply")) { apply() }
                    .disabled(draft == message)
            }
            if invalid {
                Text(L("This message does not fit the selected mode."))
                    .font(.system(size: 9))
                    .foregroundStyle(.orange)
            }
        }
        .onAppear { draft = message }
    }

    private func apply() {
        let candidate = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        invalid = !RadioAmateurSettings.accepts(candidate, for: mode)
        if !invalid {
            message = candidate
            draft = candidate
        }
    }
}

@MainActor
private struct RadioSceneAmateurDecodePane: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let mode: RadioSceneMode
    let enabled: Bool

    private func status(_ snapshot: RadioAmateurSnapshot?) -> String {
        guard enabled else { return L("Receiver off") }
        if snapshot?.isDecoding == true { return L("Decoding slot…") }
        if let seconds = snapshot?.secondsToNextSlot {
            let format = (snapshot?.completedSlots ?? 0) > 0 && snapshot?.text.isEmpty == true
                ? L("No message decoded · next slot in %d s")
                : L("Next slot in %d s")
            return String(format: format, seconds)
        }
        return L("Listening for signal…")
    }

    var body: some View {
        let snapshot = enabled ? display.amateurDecode : nil
        let accent = EditingTool.radio.logoAccentColor
        return VStack(alignment: .leading, spacing: 4) {
            Text(status(snapshot))
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
            if let raster = snapshot?.raster, !raster.isEmpty {
                Canvas { context, size in
                    let rows = 14
                    let width = size.width / CGFloat(max(raster.count / rows, 80))
                    let height = min(48, size.height) / CGFloat(rows)
                    for (index, intensity) in raster.enumerated() where intensity > 0 {
                        let pixel = CGRect(x: CGFloat(index / rows) * width,
                                           y: CGFloat(index % rows) * height,
                                           width: width, height: height)
                        context.fill(Path(pixel), with: .color(accent.opacity(Double(intensity) / 255)))
                    }
                }
                .accessibilityLabel(L("Feld Hell Raster"))
            } else if let text = snapshot?.text, !text.isEmpty {
                ScrollView {
                    Text(mode.amateurSlotSeconds == nil ? String(text.suffix(500)) : text)
                        .font(.system(size: 9, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Text(L("Match the TX mode and dial frequency in the RX frequency menu."))
                    .font(.system(size: 8.5))
                    .foregroundStyle(TVPropagationPalette.muted)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.black.opacity(0.45))
    }
}

@MainActor
private struct RadioScenePSK31DecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: PSK31Settings
    let enabled: Bool
    private let pskColor = Color(red: 0.78, green: 0.62, blue: 1.0)

    var body: some View {
        let snap = display.psk31Decode
        let locked = enabled && (snap?.signalLocked ?? false)
        let qual = Int(((snap?.phaseQuality ?? 0) * 100).rounded())
        let decoded = display.visiblePSK31Text

        return HStack(spacing: 4) {
            HStack(spacing: 3) {
                Circle()
                    .fill(locked ? pskColor : Color.white.opacity(0.15))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: locked ? pskColor.opacity(0.7) : .clear, radius: 2.5)
                Text(locked ? "\(qual)%" : settings.baudRate.label)
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(locked ? pskColor : TVPropagationPalette.muted)
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
            .background(locked ? pskColor.opacity(0.14) : Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(locked ? pskColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))

            ZStack(alignment: .trailing) {
                if decoded.isEmpty {
                    Text(L("Listening for signal…"))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(decoded)
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(enabled ? pskColor : TVPropagationPalette.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(locked ? pskColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))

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
            .help(L("Copy decoded PSK31 text"))

            Button {
                display.clearPSK31Text()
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
            .help(L("Clear decoded PSK31 tape"))
        }
        .help(L("Real-time differential BPSK31 / BPSK63 Varicode decoder"))
    }
}

@MainActor
private struct RadioSceneLoRaDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: LoRaSettings
    let enabled: Bool
    @State private var inspectorPresented = false
    private let loraColor = Color(red: 0.98, green: 0.52, blue: 0.34)

    var body: some View {
        let snap = display.loraDecode
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let packets = display.visibleLoRaPackets
        let latest = packets.last?.summary ?? ""
        let active = phase != .idle
        let liveText: String = {
            if phase == .preamble { return "PREAMBLE UP-CHIRP ×\(snap?.preambleCount ?? 0)" }
            if phase == .sfd { return "SFD DOWN-CHIRP LOCK" }
            if phase == .payload { return String(format: "DE-CHIRPING · %+.1f dB", snap?.snrDB ?? 0) }
            return latest
        }()

        return HStack(spacing: 4) {
            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(active ? loraColor : Color.white.opacity(0.15))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: active ? loraColor.opacity(0.7) : .clear, radius: 2.5)
                    Text(active ? phase.rawValue : settings.spreadingFactor.label)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(active || !packets.isEmpty ? loraColor : TVPropagationPalette.muted)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(active ? loraColor.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(active ? loraColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button {
                inspectorPresented.toggle()
            } label: {
                ZStack(alignment: .leading) {
                    if liveText.isEmpty {
                        Text(L("Listening for LoRa CSS…"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(liveText)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(enabled ? loraColor : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(!liveText.isEmpty ? loraColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open LoRa CSS FFT de-chirp inspector"))

            Button {
                inspectorPresented.toggle()
            } label: {
                Image(systemName: "waveform.path.ecg.rectangle")
                    .font(.system(size: 8.5))
                    .foregroundStyle(inspectorPresented ? loraColor : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 18, height: 18)
                    .background(inspectorPresented ? loraColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(inspectorPresented ? loraColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $inspectorPresented, arrowEdge: .top) {
                RadioLoRaInspectorPopover(display: display, settings: settings, enabled: enabled)
            }

            Button {
                let all = packets.map(\.summary).joined(separator: "\n")
                guard !all.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(packets.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(packets.isEmpty)

            Button {
                display.clearLoRaPackets()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(packets.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(packets.isEmpty)
        }
        .help(L("Real-time LoRa Chirp Spread Spectrum (CSS) FFT de-chirp decoder"))
    }
}

@MainActor
private struct RadioLoRaInspectorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: LoRaSettings
    let enabled: Bool
    private let loraColor = Color(red: 0.98, green: 0.52, blue: 0.34)

    var body: some View {
        let snap = display.loraDecode ?? LoRaDecodeSnapshot()
        let packets = display.visibleLoRaPackets
        let phase = enabled ? snap.phase : .idle

        return TVServicePanel(title: "LoRa \(settings.spreadingFactor.label) · \(settings.bandwidth.label) · CSS FFT De-Chirp", width: 466) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    stageBadge("IDLE", active: phase == .idle, color: TVPropagationPalette.muted)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("PRE ×\(snap.preambleCount)", active: phase == .preamble, color: .orange)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("SFD", active: phase == .sfd, color: .cyan)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("PAYLOAD", active: phase == .payload, color: loraColor)
                    Spacer()
                    Text(String(format: "SNR %+.1f dB", snap.snrDB))
                        .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(snap.snrDB > -12 ? loraColor : TVPropagationPalette.muted)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(L("FFT De-Chirp Symbol Peaks"))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if snap.recentSymbols.isEmpty {
                                Text(L("Waiting for CSS up-chirp preamble & down-chirp SFD…"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(6)
                            } else {
                                ForEach(snap.recentSymbols.reversed()) { sym in
                                    HStack(spacing: 6) {
                                        Text(sym.kind)
                                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                            .foregroundStyle(sym.kind == "SFD" ? Color.cyan : (sym.kind == "PRE" ? Color.orange : loraColor))
                                            .frame(width: 28, alignment: .leading)
                                        Text(String(format: "#%02d", sym.index))
                                            .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(TVPropagationPalette.muted)
                                            .frame(width: 28, alignment: .leading)
                                        Text(String(format: "BIN %04d / %d", sym.symbol, settings.spreadingFactor.symbolCount))
                                            .font(.system(size: 8, weight: .semibold, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(TVPropagationPalette.ink)
                                        Spacer()
                                        Text(String(format: "%+.1f dB", sym.snrDB))
                                            .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(loraColor)
                                    }
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                    }
                    .frame(height: 145)
                    .background(Color.black.opacity(0.55))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }

                if !packets.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("Decoded LoRa Packets"))
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        ForEach(packets.suffix(4).reversed()) { pkt in
                            Text(pkt.summary)
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(loraColor)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Color.black.opacity(0.45))
                        }
                    }
                }
            }
            .frame(width: 430)
        }
    }

    private func stageBadge(_ text: String, active: Bool, color: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(active ? Color.black : TVPropagationPalette.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? color : Color.white.opacity(0.06))
            .overlay(Rectangle().stroke(active ? color : .white.opacity(0.12), lineWidth: 0.5))
    }
}

@MainActor
private struct RadioSceneDSBSCStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    @Binding var settings: DSBSCSettings
    let enabled: Bool
    private let lockColor = Color(red: 0.42, green: 0.94, blue: 0.62)

    var body: some View {
        let snap = display.dsbscDecode
        let locked = enabled && (snap?.costasLocked ?? false)
        let offset = snap?.carrierOffsetHz ?? 0
        let phaseDeg = snap?.phaseErrorDeg ?? 0

        return HStack(spacing: 5) {
            HStack(spacing: 3) {
                Circle()
                    .fill(locked ? lockColor : Color.white.opacity(0.15))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: locked ? lockColor.opacity(0.7) : .clear, radius: 2.5)
                Text(locked ? "COSTAS LOCK" : (settings.costasEnabled ? "SEARCH" : "MANUAL"))
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(locked ? lockColor : TVPropagationPalette.muted)
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
            .background(locked ? lockColor.opacity(0.14) : Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(locked ? lockColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))

            HStack(spacing: 8) {
                Text(String(format: "Δf %+.1f Hz", offset))
                    .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(locked ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                Text(String(format: "Δφ %+.1f°", settings.costasEnabled ? phaseDeg : settings.manualPhaseDeg))
                    .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(TVPropagationPalette.muted)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(locked ? lockColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))

            Button {
                settings.costasEnabled.toggle()
            } label: {
                Text("COSTAS")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(settings.costasEnabled ? Color.black : TVPropagationPalette.muted)
                    .padding(.horizontal, 5)
                    .frame(height: 18)
                    .background(settings.costasEnabled ? lockColor : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(settings.costasEnabled ? lockColor : .white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Enable/disable DSB-SC Costas Loop carrier recovery"))
        }
        .help(L("DSB-SC suppressed-carrier synchronous detector with 2nd-order Costas Loop"))
    }
}

@MainActor
private struct RadioSceneNBFMStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    @Binding var settings: NBFMSettings
    let enabled: Bool
    private let openColor = Color(red: 0.36, green: 0.90, blue: 0.60)
    private let muteColor = Color(red: 0.95, green: 0.45, blue: 0.36)

    var body: some View {
        let snap = display.nbfmDecode
        let sqlActive = settings.squelchDB > -129.5
        let isOpen = enabled && (snap?.squelchOpen ?? true)
        let rssi = snap?.rssiDB ?? -140

        return HStack(spacing: 5) {
            HStack(spacing: 3) {
                Circle()
                    .fill(isOpen ? openColor : (enabled ? muteColor : Color.white.opacity(0.15)))
                    .frame(width: 5.5, height: 5.5)
                    .shadow(color: isOpen ? openColor.opacity(0.7) : .clear, radius: 2.5)
                Text(isOpen ? "SQL OPEN" : "SQL MUTE")
                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isOpen ? openColor : (enabled ? muteColor : TVPropagationPalette.muted))
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
            .background(isOpen ? openColor.opacity(0.14) : Color.black.opacity(0.45))
            .overlay(Rectangle().stroke(isOpen ? openColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))

            HStack(spacing: 8) {
                Text(String(format: "RSSI %.0f dBm", rssi))
                    .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(isOpen ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                Text(String(format: "±%.1f kHz", settings.deviationHz / 1000))
                    .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(TVPropagationPalette.muted)
                if sqlActive {
                    Text(String(format: "THR %.0f dBm", settings.squelchDB))
                        .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.72))
            .overlay(Rectangle().stroke(isOpen ? openColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))

            Button {
                settings.squelchDB = sqlActive ? -130 : -85
            } label: {
                Text("SQL")
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                    .foregroundStyle(sqlActive ? Color.black : TVPropagationPalette.muted)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(sqlActive ? openColor : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(sqlActive ? openColor : .white.opacity(0.14), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Toggle NBFM carrier squelch (-85 dBm / Open)"))
        }
        .help(L("Narrowband FM carrier squelch & RSSI monitor"))
    }
}

private func makeSSTVCGImage(from snap: RadioSSTVImageSnapshot) -> CGImage? {
    guard snap.width > 0, snap.height > 0, snap.rgba.count == snap.width * snap.height * 4,
          let provider = CGDataProvider(data: Data(snap.rgba) as CFData) else { return nil }
    return CGImage(
        width: snap.width,
        height: snap.height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: snap.width * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )
}

@MainActor
private struct RadioSceneSSTVInlineViewport: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: RadioSSTVSettings
    let enabled: Bool
    @State private var monitorPresented = false
    private let sstvColor = Color(red: 0.96, green: 0.78, blue: 0.30)

    var body: some View {
        let snap = display.sstvDecode
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let cgImage = snap?.image.flatMap(makeSSTVCGImage(from:))
        let row = snap?.currentRow ?? 0
        let total = snap?.totalRows ?? settings.sstvMode.height

        return Button {
            monitorPresented.toggle()
        } label: {
            ZStack {
                Color.black
                if let cgImage {
                    Image(decorative: cgImage, scale: 1.0)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: "photo.tv")
                            .font(.system(size: 14))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.6))
                        Text(phase == .idle ? settings.sstvMode.rawValue : phase.rawValue)
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(phase == .idle ? TVPropagationPalette.muted : sstvColor)
                    }
                }
                if phase == .receiving, total > 0 {
                    GeometryReader { geo in
                        let y = geo.size.height * CGFloat(snap?.progress ?? 0)
                        Rectangle()
                            .fill(sstvColor.opacity(0.85))
                            .frame(height: 1.5)
                            .offset(y: min(geo.size.height - 2, max(0, y)))
                    }
                }
                VStack {
                    HStack {
                        Text(cgImage != nil ? "\(row)/\(total)" : "SSTV")
                            .font(.system(size: 7, weight: .bold, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(sstvColor)
                            .padding(.horizontal, 3.5).padding(.vertical, 1)
                            .background(Color.black.opacity(0.72))
                        Spacer()
                    }
                    Spacer()
                }
                .padding(2)
            }
            .overlay(Rectangle().stroke(phase == .receiving ? sstvColor.opacity(0.65) : .white.opacity(0.14), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .help(L("Live SSTV received image · click to enlarge or save PNG"))
        .popover(isPresented: $monitorPresented, arrowEdge: .trailing) {
            RadioSSTVMonitorPopover(display: display, settings: settings, enabled: enabled)
        }
    }
}

@MainActor
private struct RadioSceneSSTVStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: RadioSSTVSettings
    let enabled: Bool
    @State private var monitorPresented = false
    private let sstvColor = Color(red: 0.96, green: 0.78, blue: 0.30)

    var body: some View {
        let snap = display.sstvDecode
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let row = snap?.currentRow ?? 0
        let total = snap?.totalRows ?? settings.sstvMode.height
        let progress = snap?.progress ?? 0
        let freq = snap?.instantFreqHz ?? 1900
        let active = phase == .receiving || phase == .vis || phase == .leader
        let modeName = snap?.detectedMode.rawValue ?? settings.sstvMode.rawValue

        return HStack(spacing: 4) {
            Button {
                monitorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(active ? sstvColor : (phase == .complete ? Color(red: 0.34, green: 0.92, blue: 0.72) : Color.white.opacity(0.15)))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: active ? sstvColor.opacity(0.75) : .clear, radius: 2.5)
                    Text(phase == .idle ? modeName : phase.rawValue)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(active || phase == .complete ? sstvColor : TVPropagationPalette.muted)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(active ? sstvColor.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(active ? sstvColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button {
                monitorPresented.toggle()
            } label: {
                ZStack(alignment: .leading) {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(sstvColor.opacity(0.22))
                            .frame(width: geo.size.width * CGFloat(progress))
                    }
                    HStack(spacing: 5) {
                        if phase == .idle && snap?.image == nil {
                            Text(L("Listening for SSTV VIS / Sync…"))
                                .font(.system(size: 8, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                        } else {
                            Text("\(modeName) · \(row)/\(total)")
                                .font(.system(size: 8, weight: .semibold, design: .monospaced)).monospacedDigit()
                                .foregroundStyle(enabled ? sstvColor : TVPropagationPalette.muted)
                        }
                        Spacer(minLength: 0)
                        Text(String(format: "%.0f Hz", freq))
                            .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(TVPropagationPalette.muted)
                    }
                    .padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(active || snap?.image != nil ? sstvColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open live SSTV scanline image monitor"))

            Button {
                monitorPresented.toggle()
            } label: {
                Image(systemName: "photo.tv")
                    .font(.system(size: 8.5))
                    .foregroundStyle(monitorPresented ? sstvColor : TVPropagationPalette.ink.opacity(0.85))
                    .frame(width: 20, height: 18)
                    .background(monitorPresented ? sstvColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(monitorPresented ? sstvColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Open live SSTV image monitor"))
            .popover(isPresented: $monitorPresented, arrowEdge: .top) {
                RadioSSTVMonitorPopover(display: display, settings: settings, enabled: enabled)
            }
        }
        .help(L("Real-time SSTV VIS auto-detect & line-by-line RF image decoder"))
    }
}

@MainActor
private struct RadioSSTVMonitorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: RadioSSTVSettings
    let enabled: Bool
    private let sstvColor = Color(red: 0.96, green: 0.78, blue: 0.30)

    private func savePNG(_ cgImage: CGImage, modeName: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "AnaLine-SSTV-\(modeName).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: url)
        }
    }

    var body: some View {
        let snap = display.sstvDecode ?? RadioSSTVDecodeSnapshot(detectedMode: settings.sstvMode, totalRows: settings.sstvMode.height)
        let phase = enabled ? snap.phase : .idle
        let cgImage = snap.image.flatMap(makeSSTVCGImage(from:))

        return TVServicePanel(title: "SSTV · \(snap.detectedMode.rawValue) (\(snap.detectedMode.dimensions))", width: 396) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    stageBadge("IDLE", active: phase == .idle, color: TVPropagationPalette.muted)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("1900Hz", active: phase == .leader, color: .orange)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge(snap.visCode.map { "VIS \($0)" } ?? "VIS", active: phase == .vis, color: .cyan)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("SCAN \(snap.currentRow)/\(snap.totalRows)", active: phase == .receiving, color: sstvColor)
                    Spacer()
                    Text(String(format: "%.0f Hz", snap.instantFreqHz))
                        .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(sstvColor)
                }

                ZStack {
                    Color.black
                    if let cgImage {
                        Image(decorative: cgImage, scale: 1.0)
                            .interpolation(.none)
                            .resizable()
                            .aspectRatio(CGFloat(snap.detectedMode.width) / CGFloat(snap.detectedMode.height), contentMode: .fit)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: "photo.tv")
                                .font(.system(size: 24))
                                .foregroundStyle(TVPropagationPalette.muted.opacity(0.6))
                            Text(L("Waiting for SSTV 1900 Hz leader & VIS header…"))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                        }
                    }
                    if phase == .receiving, snap.totalRows > 0 {
                        GeometryReader { geo in
                            let y = geo.size.height * CGFloat(snap.progress)
                            Rectangle()
                                .fill(sstvColor.opacity(0.85))
                                .frame(height: 1.5)
                                .offset(y: min(geo.size.height - 2, max(0, y)))
                        }
                    }
                }
                .frame(width: 360, height: 270)
                .overlay(Rectangle().stroke(sstvColor.opacity(0.35), lineWidth: 1))

                HStack {
                    Text(String(format: L("Frames decoded: %d · 1200 Hz Sync / 1500–2300 Hz Luma"), snap.completedFrames))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    Spacer()
                    Button(L("Save PNG…")) {
                        if let cgImage { savePNG(cgImage, modeName: snap.detectedMode.rawValue) }
                    }
                    .buttonStyle(.bordered).font(.system(size: 9.5))
                    .disabled(cgImage == nil)
                }
            }
            .frame(width: 360)
        }
    }

    private func stageBadge(_ text: String, active: Bool, color: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(active ? Color.black : TVPropagationPalette.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? color : Color.white.opacity(0.06))
            .overlay(Rectangle().stroke(active ? color : .white.opacity(0.12), lineWidth: 0.5))
    }
}

@MainActor
private struct RadioSceneFT8DecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: FT8Settings
    let enabled: Bool
    @State private var inspectorPresented = false
    private let ft8Color = Color(red: 0.98, green: 0.84, blue: 0.30)

    var body: some View {
        let snap = display.ft8Decode
        let phase = enabled ? (snap?.phase ?? .idle) : .idle
        let messages = display.visibleFT8Messages
        let latest = messages.last?.summary ?? ""
        let active = phase != .idle

        return HStack(spacing: 4) {
            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(active ? ft8Color : Color.white.opacity(0.15))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: active ? ft8Color.opacity(0.7) : .clear, radius: 2.5)
                    Text(phase == .idle ? settings.speedMode.shortLabel : phase.rawValue)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(active || !messages.isEmpty ? ft8Color : TVPropagationPalette.muted)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(active ? ft8Color.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(active ? ft8Color.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button {
                inspectorPresented.toggle()
            } label: {
                ZStack(alignment: .leading) {
                    if latest.isEmpty {
                        Text(L("Listening for FT8 Costas sync…"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(latest)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(enabled ? ft8Color : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(!latest.isEmpty ? ft8Color.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open FT8 8-FSK Costas & tone inspector"))

            Button {
                inspectorPresented.toggle()
            } label: {
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(inspectorPresented ? ft8Color : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 18, height: 18)
                    .background(inspectorPresented ? ft8Color.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(inspectorPresented ? ft8Color.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $inspectorPresented, arrowEdge: .top) {
                RadioFT8InspectorPopover(display: display, settings: settings, enabled: enabled)
            }

            Button {
                let all = messages.map(\.summary).joined(separator: "\n")
                guard !all.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(messages.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(messages.isEmpty)

            Button {
                display.clearFT8Messages()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(messages.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(messages.isEmpty)
        }
        .help(L("Real-time FT8 8-FSK Costas sync & Hamming(7,4) weak-signal decoder"))
    }
}

@MainActor
private struct RadioFT8InspectorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: FT8Settings
    let enabled: Bool
    private let ft8Color = Color(red: 0.98, green: 0.84, blue: 0.30)

    var body: some View {
        let snap = display.ft8Decode ?? FT8DecodeSnapshot()
        let messages = display.visibleFT8Messages
        let phase = enabled ? snap.phase : .idle

        return TVServicePanel(title: "FT8 · \(settings.speedMode.shortLabel) · 8-FSK", width: 426) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    stageBadge("IDLE", active: phase == .idle, color: TVPropagationPalette.muted)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("3×7 COSTAS", active: phase == .synced, color: .orange)
                    Text("→").font(.system(size: 8)).foregroundStyle(TVPropagationPalette.muted)
                    stageBadge("CRC-12 OK (\(snap.validCount))", active: phase == .decoded, color: ft8Color)
                    Spacer()
                    Text(String(format: "SNR %+.0f dB", snap.snrDB))
                        .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(ft8Color)
                }

                // Live 8-FSK Tone Spectrum Bars (T0..T7)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("8-FSK Tone Energy (T0 – T7)"))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    HStack(alignment: .bottom, spacing: 4) {
                        ForEach(0..<8, id: \.self) { t in
                            let val = t < snap.toneLevels.count ? CGFloat(snap.toneLevels[t]) : 0
                            VStack(spacing: 2) {
                                GeometryReader { geo in
                                    VStack {
                                        Spacer(minLength: 0)
                                        Rectangle()
                                            .fill(ft8Color.opacity(0.35 + 0.65 * val))
                                            .frame(height: max(2, geo.size.height * val))
                                    }
                                }
                                Text("T\(t)")
                                    .font(.system(size: 7, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 64)
                    .padding(6)
                    .background(Color.black.opacity(0.6))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Decoded FT8 QSO Log"))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            if messages.isEmpty {
                                Text(L("Waiting for 79-symbol Costas sync frame…"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .padding(6)
                            } else {
                                ForEach(messages.reversed()) { msg in
                                    HStack(spacing: 6) {
                                        Text(String(format: "%+.0f dB", msg.snrDB))
                                            .font(.system(size: 8, weight: .bold, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(.orange)
                                            .frame(width: 44, alignment: .trailing)
                                        Text(String(format: "%+.0f Hz", msg.freqOffsetHz))
                                            .font(.system(size: 8, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(TVPropagationPalette.muted)
                                            .frame(width: 44, alignment: .trailing)
                                        Text(msg.text)
                                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(ft8Color)
                                        Spacer()
                                    }
                                    .padding(.horizontal, 5).padding(.vertical, 3)
                                    .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                    }
                    .frame(height: 110)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }
            }
            .frame(width: 390)
        }
    }

    private func stageBadge(_ text: String, active: Bool, color: Color) -> some View {
        Text(text)
            .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
            .foregroundStyle(active ? Color.black : TVPropagationPalette.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? color : Color.white.opacity(0.06))
            .overlay(Rectangle().stroke(active ? color : .white.opacity(0.12), lineWidth: 0.5))
    }
}

@MainActor
private struct RadioSceneC4FMDecoderStrip: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: C4FMSettings
    let enabled: Bool
    @State private var inspectorPresented = false
    private let c4fmColor = Color(red: 0.36, green: 0.86, blue: 1.0)

    var body: some View {
        let snap = display.c4fmDecode
        let synced = enabled && (snap?.synced ?? false)
        let evm = snap?.evmPercent ?? 0
        let frames = display.visibleC4FMFrames
        let latest = frames.last?.summary ?? ""

        return HStack(spacing: 4) {
            Button {
                inspectorPresented.toggle()
            } label: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(synced ? c4fmColor : (!frames.isEmpty ? Color(red: 0.34, green: 0.92, blue: 0.72) : Color.white.opacity(0.15)))
                        .frame(width: 5.5, height: 5.5)
                        .shadow(color: synced ? c4fmColor.opacity(0.7) : .clear, radius: 2.5)
                    Text(String(format: "EVM %.0f%%", evm))
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(synced || !frames.isEmpty ? c4fmColor : TVPropagationPalette.muted)
                }
                .padding(.horizontal, 4)
                .frame(height: 18)
                .background(synced ? c4fmColor.opacity(0.14) : Color.black.opacity(0.45))
                .overlay(Rectangle().stroke(synced ? c4fmColor.opacity(0.55) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)

            Button {
                inspectorPresented.toggle()
            } label: {
                ZStack(alignment: .leading) {
                    if latest.isEmpty {
                        Text(L("Listening for 4-FSK / C4FM…"))
                            .font(.system(size: 8, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(latest)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(enabled ? c4fmColor : TVPropagationPalette.muted)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black.opacity(0.72))
                .overlay(Rectangle().stroke(!latest.isEmpty ? c4fmColor.opacity(0.42) : .white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .help(L("Click to open 4-FSK / C4FM live 4-level symbol eye scatter plot"))

            Button {
                inspectorPresented.toggle()
            } label: {
                Image(systemName: "dot.scope")
                    .font(.system(size: 8.5))
                    .foregroundStyle(inspectorPresented ? c4fmColor : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 18, height: 18)
                    .background(inspectorPresented ? c4fmColor.opacity(0.16) : Color.white.opacity(0.05))
                    .overlay(Rectangle().stroke(inspectorPresented ? c4fmColor.opacity(0.6) : .white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $inspectorPresented, arrowEdge: .top) {
                RadioC4FMInspectorPopover(display: display, settings: settings, enabled: enabled)
            }

            Button {
                let all = frames.map(\.summary).joined(separator: "\n")
                guard !all.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(all, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 8))
                    .foregroundStyle(frames.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.ink.opacity(0.8))
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(frames.isEmpty)

            Button {
                display.clearC4FMFrames()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(frames.isEmpty ? TVPropagationPalette.muted.opacity(0.4) : TVPropagationPalette.muted)
                    .frame(width: 17, height: 18)
                    .background(Color.white.opacity(0.04))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(frames.isEmpty)
        }
        .help(L("Real-time 4-FSK / C4FM 4-level symbol decoder with live eye scatter & CRC-16"))
    }
}

@MainActor
private struct RadioC4FMInspectorPopover: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let settings: C4FMSettings
    let enabled: Bool
    private let c4fmColor = Color(red: 0.36, green: 0.86, blue: 1.0)

    var body: some View {
        let snap = display.c4fmDecode ?? C4FMDecodeSnapshot()
        let frames = display.visibleC4FMFrames

        return TVServicePanel(title: "4-FSK / C4FM · \(settings.symbolRate.label) · 4-Level Eye", width: 456) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(String(format: "EVM %.1f%%", snap.evmPercent))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(snap.evmPercent < 20 ? Color(red: 0.34, green: 0.92, blue: 0.72) : .orange)
                    Text("OK \(snap.validFrameCount)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(c4fmColor)
                    if snap.crcErrorCount > 0 {
                        Text("CRC ERR \(snap.crcErrorCount)")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Text("+3 [01]  +1 [00]  −1 [10]  −3 [11]")
                        .font(.system(size: 7.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                }

                // Live 4-Level Symbol Soft-Decision Scatter Plot
                Canvas { ctx, size in
                    let padX: CGFloat = 26
                    let padY: CGFloat = 10
                    let plotW = max(1, size.width - padX - 8)
                    let plotH = max(1, size.height - padY * 2)

                    func yFor(_ level: CGFloat) -> CGFloat {
                        // level in [-1.35, +1.35] -> [padY + plotH, padY]
                        let norm = (1.35 - level) / 2.7
                        return padY + max(0, min(1, norm)) * plotH
                    }

                    // Decision thresholds (+2/3, 0, -2/3)
                    let thresholds: [CGFloat] = [2.0 / 3.0, 0.0, -2.0 / 3.0]
                    for thresh in thresholds {
                        let y = yFor(thresh)
                        var p = Path()
                        p.move(to: CGPoint(x: padX, y: y))
                        p.addLine(to: CGPoint(x: padX + plotW, y: y))
                        ctx.stroke(p, with: .color(.white.opacity(0.12)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                    }

                    // 4 Ideal symbol rails (+1.0, +1/3, -1/3, -1.0)
                    let rails: [(CGFloat, String)] = [(1.0, "+3"), (1.0 / 3.0, "+1"), (-1.0 / 3.0, "−1"), (-1.0, "−3")]
                    for (val, label) in rails {
                        let y = yFor(val)
                        var p = Path()
                        p.move(to: CGPoint(x: padX, y: y))
                        p.addLine(to: CGPoint(x: padX + plotW, y: y))
                        ctx.stroke(p, with: .color(c4fmColor.opacity(0.32)), lineWidth: 0.8)
                        ctx.draw(
                            Text(label).font(.system(size: 7.5, weight: .bold, design: .monospaced)).foregroundColor(c4fmColor.opacity(0.8)),
                            at: CGPoint(x: 12, y: y)
                        )
                    }

                    // Plot recent 64 sliced soft symbol samples
                    let samples = snap.recentSoftLevels
                    let count = max(1, samples.count)
                    for (idx, level) in samples.enumerated() {
                        let x = padX + (CGFloat(idx) + 0.5) / CGFloat(count) * plotW
                        let y = yFor(CGFloat(level))
                        let rect = CGRect(x: x - 2.2, y: y - 2.2, width: 4.4, height: 4.4)
                        ctx.fill(Path(ellipseIn: rect), with: .color(c4fmColor.opacity(0.9)))
                    }
                }
                .frame(height: 120)
                .background(Color.black.opacity(0.75))
                .overlay(Rectangle().stroke(c4fmColor.opacity(0.3), lineWidth: 0.75))

                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Decoded C4FM Frames"))
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            if frames.isEmpty {
                                Text(L("Waiting for 20-symbol 4-FSK frame sync…"))
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .padding(6)
                            } else {
                                ForEach(frames.reversed()) { frame in
                                    HStack(spacing: 6) {
                                        Text(frame.summary)
                                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                            .foregroundStyle(c4fmColor)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(String(format: "EVM %.0f%%", frame.evmPercent))
                                            .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                                            .foregroundStyle(TVPropagationPalette.muted)
                                    }
                                    .padding(.horizontal, 5).padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.45))
                                }
                            }
                        }
                    }
                    .frame(height: 95)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.1), lineWidth: 0.5))
                }
            }
            .frame(width: 420)
        }
    }
}

@MainActor
private struct RadioRXSplitDivider: View {
    @Binding var ratio: CGFloat
    let totalWidth: CGFloat
    let accent: Color
    @State private var hovering = false
    @State private var dragStartRatio: CGFloat?

    var body: some View {
        ZStack {
            Color.clear
            RoundedRectangle(cornerRadius: 1)
                .fill(hovering || dragStartRatio != nil ? accent : Color.white.opacity(0.22))
                .frame(width: 2, height: 26)
        }
        .contentShape(Rectangle())
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.resizeLeftRight.push()
            } else {
                NSCursor.pop()
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    if dragStartRatio == nil { dragStartRatio = ratio }
                    let base = dragStartRatio ?? ratio
                    let delta = value.translation.width / max(1, totalWidth)
                    ratio = min(0.75, max(0.20, base + delta))
                }
                .onEnded { _ in
                    dragStartRatio = nil
                }
        )
        .onTapGesture(count: 2) {
            ratio = 0.5
        }
        .help(L("Drag to resize left panel & waterfall · double-click for 50/50"))
    }
}

/// Real-time triggered oscilloscope audio waveform for audio-centric RX modes (AM, DSB-SC, FM, WFM, USB, LSB, PM).
@MainActor
private struct RadioSceneAudioWaveformPane: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let mode: RadioSceneMode
    let enabled: Bool
    private let accent = EditingTool.radio.logoAccentColor
    private let leftColor = Color(red: 1.0, green: 0.72, blue: 0.28)
    private let rightColor = Color(red: 0.36, green: 0.86, blue: 1.0)

    var body: some View {
        let waveL = display.waveform
        let waveR = display.waveformRight
        let isStereo = waveR != nil && mode == .wfm

        return VStack(spacing: 2) {
            ZStack(alignment: .topLeading) {
                TVInstrumentPalette.screen
                Canvas { ctx, size in
                    let w = size.width, h = size.height
                    let midY = h * 0.5

                    // Subtle oscilloscope graticule
                    for col in 1..<4 {
                        let x = w * CGFloat(col) / 4
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: h))
                        ctx.stroke(p, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
                    }
                    for row in [0.25, 0.5, 0.75] as [CGFloat] {
                        let y = h * row
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: w, y: y))
                        ctx.stroke(p, with: .color(.white.opacity(row == 0.5 ? 0.18 : 0.08)), lineWidth: 0.5)
                    }

                    func strokeWave(_ samples: [Float], color: Color) {
                        guard samples.count > 1 else { return }
                        let padY: CGFloat = 6
                        let ampH = max(1, (h - padY * 2) * 0.5)
                        var path = Path()
                        let denom = CGFloat(samples.count - 1)
                        for idx in samples.indices {
                            let x = w * CGFloat(idx) / denom
                            let clamped = max(-1.0, min(1.0, CGFloat(samples[idx])))
                            let y = midY - clamped * ampH
                            if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        ctx.stroke(path, with: .color(color.opacity(0.28)), lineWidth: 3.0)
                        ctx.stroke(path, with: .color(color), lineWidth: 1.25)
                    }

                    if enabled {
                        if isStereo, let waveR {
                            strokeWave(waveR, color: rightColor)
                            strokeWave(waveL, color: leftColor)
                        } else {
                            strokeWave(waveL, color: accent)
                        }
                    }
                }
                TVLCDSurface()

                if waveL.isEmpty {
                    Text(L("Waiting for audio"))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVInstrumentPalette.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }

                HStack(spacing: 4) {
                    Text(isStereo ? "SCOPE · L/R" : "SCOPE · 8ms")
                        .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(isStereo ? leftColor : accent)
                        .padding(.horizontal, 3.5).padding(.vertical, 1)
                        .background(Color.black.opacity(0.72))
                    if isStereo {
                        Text("R")
                            .font(.system(size: 6.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(rightColor)
                            .padding(.horizontal, 3).padding(.vertical, 1)
                            .background(Color.black.opacity(0.72))
                    }
                    Spacer()
                    Text(String(format: "%.0f dB", display.levelDB))
                        .font(.system(size: 6.5, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVInstrumentPalette.muted)
                        .padding(.horizontal, 3.5).padding(.vertical, 1)
                        .background(Color.black.opacity(0.72))
                }
                .padding(3)
                .allowsHitTesting(false)
            }
            .clipped()
            .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
            .overlay(Rectangle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(1))

            HStack(spacing: 0) {
                Text("0 ms")
                Spacer(minLength: 0)
                Text("4 ms")
                Spacer(minLength: 0)
                Text("8 ms")
            }
            .font(.system(size: 7, design: .monospaced)).monospacedDigit()
            .foregroundStyle(TVInstrumentPalette.muted)
            .lineLimit(1)
        }
        .help(L("Real-time triggered demodulated audio waveform oscilloscope"))
    }
}

/// Scrollable decoded text / packet history panel for message-centric RX modes
/// (CW, RTTY, PSK31, FT8, APRS, POCSAG, C4FM, LoRa).
@MainActor
private struct RadioSceneMessageHistoryPane: View {
    @ObservedObject var display: RadioSceneRXDisplay
    let mode: RadioSceneMode
    let enabled: Bool
    @State private var copied = false
    @State private var hoverClear = false
    @State private var resetCopyTask: Task<Void, Never>?

    private var accentColor: Color {
        switch mode {
        case .cw: Color(red: 0.42, green: 0.94, blue: 0.62)
        case .rtty: Color(red: 1.0, green: 0.78, blue: 0.30)
        case .psk31, .psk63, .psk125: Color(red: 0.78, green: 0.62, blue: 1.0)
        case .ft8: Color(red: 0.98, green: 0.84, blue: 0.30)
        case .aprs: Color(red: 0.34, green: 0.92, blue: 0.72)
        case .pocsag: Color(red: 0.52, green: 0.82, blue: 1.0)
        case .c4fm: Color(red: 0.36, green: 0.86, blue: 1.0)
        case .lora: Color(red: 0.98, green: 0.52, blue: 0.34)
        default: EditingTool.radio.logoAccentColor
        }
    }

    private var continuousText: String? {
        switch mode {
        case .cw: display.visibleCWText
        case .rtty: display.visibleRTTYText
        case .psk31, .psk63, .psk125: display.visiblePSK31Text
        default: nil
        }
    }

    private var historyItems: [(id: Int, text: String)] {
        switch mode {
        case .ft8: display.visibleFT8Messages.map { ($0.id, $0.summary) }
        case .aprs: display.visibleAPRSPackets.map { ($0.id, $0.summary) }
        case .pocsag: display.visiblePOCSAGMessages.map { ($0.id, $0.summary) }
        case .c4fm: display.visibleC4FMFrames.map { ($0.id, $0.summary) }
        case .lora: display.visibleLoRaPackets.map { ($0.id, $0.summary) }
        default: []
        }
    }

    private var livePendingLine: String? {
        if mode == .pocsag, let partial = display.pocsagDecode?.livePartialText, !partial.isEmpty {
            return partial
        }
        return nil
    }

    private var hasContent: Bool {
        if let t = continuousText { return !t.isEmpty }
        return !historyItems.isEmpty
    }

    private func copyAll() {
        let content: String
        if let t = continuousText {
            content = t.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            content = historyItems.map(\.text).joined(separator: "\n")
        }
        guard !content.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(content, forType: .string)
        copied = true
        resetCopyTask?.cancel()
        resetCopyTask = Task {
            try? await Task.sleep(for: .milliseconds(1200))
            if !Task.isCancelled { copied = false }
        }
    }

    private func clearHistory() {
        switch mode {
        case .cw: display.clearCWText()
        case .rtty: display.clearRTTYText()
        case .psk31, .psk63, .psk125: display.clearPSK31Text()
        case .ft8: display.clearFT8Messages()
        case .aprs: display.clearAPRSPackets()
        case .pocsag: display.clearPOCSAGMessages()
        case .c4fm: display.clearC4FMFrames()
        case .lora: display.clearLoRaPackets()
        default: break
        }
    }

    var body: some View {
        VStack(spacing: 2) {
            VStack(spacing: 0) {
                // Compact terminal header
                HStack(spacing: 4) {
                    Text(continuousText != nil ? "\(mode.rawValue) " + L("TAPE") : "\(mode.rawValue) " + L("LOG") + " · \(historyItems.count)")
                        .font(.system(size: 7, weight: .bold, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(accentColor)
                    Spacer(minLength: 2)
                    Button(action: copyAll) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 7.5, weight: copied ? .bold : .regular))
                            .foregroundStyle(copied ? Color.green : (hasContent ? TVPropagationPalette.ink.opacity(0.85) : TVPropagationPalette.muted.opacity(0.35)))
                            .frame(width: 18, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasContent)
                    .help(copied ? L("Copied to clipboard") : L("Copy history"))

                    Rectangle()
                        .fill(Color.white.opacity(0.12))
                        .frame(width: 0.5, height: 9)

                    Button(action: clearHistory) {
                        Image(systemName: "trash")
                            .font(.system(size: 7.5, weight: .medium))
                            .foregroundStyle(hasContent ? (hoverClear ? Color.orange : TVPropagationPalette.muted) : TVPropagationPalette.muted.opacity(0.35))
                            .frame(width: 18, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!hasContent)
                    .onHover { hoverClear = $0 }
                    .help(L("Clear history"))
                }
                .padding(.horizontal, 5)
                .frame(height: 17)
                .background(Color.white.opacity(0.04))
                .overlay(Rectangle().frame(height: 0.5).foregroundStyle(.white.opacity(0.1)), alignment: .bottom)

                // Scrollable live transcript / packet log
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            if let text = continuousText {
                                if text.isEmpty {
                                    Text(L("Waiting for decoded text…"))
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.7))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    Text(text)
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(enabled ? accentColor : TVPropagationPalette.muted)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                    Color.clear
                                        .frame(height: 1)
                                        .id("tape-bottom")
                                }
                            } else {
                                if let pending = livePendingLine {
                                    Text("▸ " + pending)
                                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                if historyItems.isEmpty && livePendingLine == nil {
                                    Text(L("Waiting for decoded messages…"))
                                        .font(.system(size: 8.5, design: .monospaced))
                                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.7))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    ForEach(historyItems.reversed(), id: \.id) { item in
                                        HStack(alignment: .top, spacing: 4) {
                                            Text(String(format: "#%02d", item.id))
                                                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                                                .foregroundStyle(TVPropagationPalette.muted.opacity(0.7))
                                            Text(item.text)
                                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                                .foregroundStyle(enabled ? accentColor : TVPropagationPalette.muted)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .textSelection(.enabled)
                                        }
                                        .padding(.vertical, 1.5)
                                        .overlay(Rectangle().frame(height: 0.5).foregroundStyle(.white.opacity(0.06)), alignment: .bottom)
                                    }
                                }
                            }
                        }
                        .padding(5)
                    }
                    .onChange(of: continuousText?.count ?? 0) { count in
                        if count > 0 {
                            scrollProxy.scrollTo("tape-bottom", anchor: .bottom)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TVInstrumentPalette.screen)
            .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
            .overlay(Rectangle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(1))

            HStack {
                Text(L("Decoded History"))
                Spacer()
                Text(mode.rawValue)
            }
            .font(.system(size: 7, design: .monospaced))
            .foregroundStyle(TVInstrumentPalette.muted)
            .lineLimit(1)
        }
        .onDisappear { resetCopyTask?.cancel() }
    }
}

@MainActor
private struct RadioSceneWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var fullHistory: TVSpectrumHistory
    @ObservedObject var zoomHistory: TVSpectrumHistory
    @Binding var station: RadioSceneRX
    let onBandwidthDelta: (Double) -> Void
    @State private var fullSpanOverride = false
    private var activeHistory: TVSpectrumHistory { fullSpanOverride ? fullHistory : zoomHistory }
    private var rate: Double { activeHistory.spectrum?.sampleRate ?? station.parameters.sampleRate(station.mode) }
    private var center: Double { activeHistory.spectrum?.centerHz ?? station.tuningHz }
    private let accent = EditingTool.radio.logoAccentColor

    /// Adaptive display span anchored to the current RX receive bandwidth (~3.2× BW),
    /// using the decimated high-resolution zoom tap (2.93 Hz RBW @ 6 kHz / 15.6 Hz RBW @ 32 kHz).
    private var viewSpanHz: Double {
        let sourceRate = max(1, rate)
        if fullSpanOverride { return sourceRate }
        let bw = max(100, station.parameters.bandwidth(station.mode))
        let minSpan = sourceRate <= 8_000 ? 800.0 : max(2_000, sourceRate / 16.0)
        let target = (station.mode == .usb || station.mode == .lsb) ? bw * 3.6 : bw * 3.2
        return min(sourceRate, max(minSpan, target))
    }

    private func formatTick(_ index: Int, span: Double, centerHz: Double) -> String {
        let offset = (Double(index) / 4.0 - 0.5) * span
        if span < 20_000 {
            if index == 2 {
                return String(format: "%.4f", centerHz / 1_000_000)
            }
            if span < 2_000 {
                return String(format: "%+.0fHz", offset)
            }
            return String(format: "%+.1fk", offset / 1_000)
        }
        return RadioFrequencyFormat.compactMHz(centerHz + offset)
    }

    private func formatSpanBadge(_ span: Double) -> String {
        if span >= 1_000 {
            return span >= 10_000 ? String(format: "%.0fk", span / 1_000) : String(format: "%.1fk", span / 1_000)
        }
        return String(format: "%.0fHz", span)
    }

    var body: some View {
        let history = activeHistory
        let axisCenter = center
        let axisSpan = viewSpanHz
        let lowerAbs = axisCenter - axisSpan / 2
        let upperAbs = axisCenter + axisSpan / 2

        return GeometryReader { outer in
            let ticks: [Int] = outer.size.width < 185 ? [0, 2, 4] : [0, 1, 2, 3, 4]
            VStack(spacing: 2) {
                GeometryReader { geometry in
                    let traceHeight: CGFloat = 22
                    ZStack(alignment: .topLeading) {
                        TVInstrumentPalette.screen
                        if let image = history.croppedImage(lowerHz: lowerAbs, upperHz: upperAbs) {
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
                            let traceData = history.trace
                            if traceData.count > 1 {
                                let range = history.columnRange(lowerHz: lowerAbs, upperHz: upperAbs)
                                let lo = range.lowerBound * Double(traceData.count - 1)
                                let hi = range.upperBound * Double(traceData.count - 1)
                                let steps = max(2, min(Int(size.width), max(2, Int((hi - lo).rounded(.up)) * 4)))
                                var trace = Path()
                                for step in 0..<steps {
                                    let frac = Double(step) / Double(steps - 1)
                                    let pos = lo + (hi - lo) * frac
                                    let i0 = min(traceData.count - 1, max(0, Int(floor(pos))))
                                    let i1 = min(traceData.count - 1, i0 + 1)
                                    let t = Float(pos - Double(i0))
                                    let db = traceData[i0] + (traceData[i1] - traceData[i0]) * t
                                    let floorDB = history.floorDB
                                    let spanDB = max(1, history.ceilingDB - floorDB)
                                    let point = CGPoint(
                                        x: size.width * CGFloat(frac),
                                        y: traceHeight * (1 - CGFloat(min(history.ceilingDB, max(floorDB, db)) - floorDB) / CGFloat(spanDB))
                                    )
                                    if step == 0 { trace.move(to: point) } else { trace.addLine(to: point) }
                                }
                                context.stroke(trace, with: .color(accent), lineWidth: 1.4)
                            }
                            var separator = Path()
                            separator.move(to: CGPoint(x: 0, y: traceHeight)); separator.addLine(to: CGPoint(x: size.width, y: traceHeight))
                            context.stroke(separator, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
                        }
                        TVLCDSurface()

                        RadioWaterfallMarkerView(
                            model: model,
                            center: axisCenter,
                            span: axisSpan,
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
                            spanHz: axisSpan,
                            onTune: { next in station.tuningHz = next },
                            onBandwidthDelta: onBandwidthDelta
                        )

                        // Compact Auto-Zoom / Full-Span toggle pill in top-right corner & dynamic time scale at bottom-right
                        VStack(alignment: .trailing, spacing: 0) {
                            Button {
                                fullSpanOverride.toggle()
                            } label: {
                                Text((fullSpanOverride ? "FULL " : "BW ") + formatSpanBadge(axisSpan))
                                    .font(.system(size: 6.5, weight: .bold, design: .monospaced)).monospacedDigit()
                                    .foregroundStyle(fullSpanOverride ? TVInstrumentPalette.muted : accent)
                                    .padding(.horizontal, 4).padding(.vertical, 1.5)
                                    .background(Color.black.opacity(0.72))
                                    .overlay(Rectangle().stroke(fullSpanOverride ? .white.opacity(0.18) : accent.opacity(0.45), lineWidth: 0.5))
                            }
                            .buttonStyle(.plain)
                            .help(L("Toggle bandwidth-adaptive waterfall zoom vs full RX span"))
                            Spacer(minLength: 0)
                            Text(RadioWaterfallSpeedState.formatTimeSpan(history.visibleSeconds))
                                .font(.system(size: 6.5, weight: .medium, design: .monospaced)).monospacedDigit()
                                .foregroundStyle(.white.opacity(0.65))
                                .padding(.horizontal, 3).padding(.vertical, 0.5)
                                .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 2))
                                .allowsHitTesting(false)
                        }
                        .padding(.top, 3)
                        .padding(.bottom, 3)
                        .padding(.trailing, 4)
                        .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                        .offset(y: traceHeight)
                    }
                    .clipped()
                    .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(1))
                }

                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element) { pos, tick in
                        if pos > 0 { Spacer(minLength: 2) }
                        Text(formatTick(tick, span: axisSpan, centerHz: axisCenter))
                    }
                }
                .font(.system(size: 7, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVInstrumentPalette.muted)
                .lineLimit(1)
            }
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
        TVServicePanel(title: L("Shared Radio Environment · 1.8–3000 MHz"), width: 460) {
            VStack(alignment: .leading, spacing: 10) {
                RadioDarkTabStrip(
                    options: RadioEnvironmentTab.allCases,
                    selection: $tab,
                    label: { $0.title },
                    height: 22
                )
                .frame(maxWidth: .infinity)

                switch tab {
                case .channel:
                    HStack {
                        TVRotaryParameter(name: "Ambient Noise", value: setting(\.ambientNoiseDBmPerHz), range: RadioRFCalibration.ambientNoiseRangeDBmPerHz, initial: RadioRFCalibration.defaultAmbientNoiseDBmPerHz, step: 1, unit: "dBm/Hz", digits: 0)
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
            .frame(maxWidth: .infinity, alignment: .leading)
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
            VStack(alignment: .leading, spacing: 2) {
                Text("\(mode.rawValue) · \(mode.bilingualTitle)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(TVPropagationPalette.ink)
                Text(mode.modeDescription)
                    .font(.system(size: 9.5))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.04))
            .overlay(Rectangle().stroke(.white.opacity(0.08), lineWidth: 0.5))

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
            case .dsbsc:
                if receiver {
                    Toggle(L("Costas Loop Carrier Recovery"), isOn: $parameters.dsbsc.costasEnabled)
                }
                HStack {
                    RadioRotaryParameter(name: "Audio Bandwidth", value: $parameters.dsbsc.audioBandwidthHz, range: 1000...15000, initial: 5000, scale: 1000, unit: "kHz")
                    if receiver {
                        if parameters.dsbsc.costasEnabled {
                            RadioRotaryParameter(name: "Loop BW", value: $parameters.dsbsc.loopBandwidthHz, range: 2...150, initial: 25, step: 1, unit: "Hz", digits: 0)
                        } else {
                            RadioRotaryParameter(name: "Manual Phase", value: $parameters.dsbsc.manualPhaseDeg, range: -180...180, initial: 0, step: 5, unit: "°", digits: 0)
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
            case .aprs:
                HStack {
                    RadioRotaryParameter(name: "FM Deviation", value: $parameters.aprs.deviationHz, range: 1500...6000, initial: 3000, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                    if !receiver {
                        RadioRotaryParameter(name: "TX Delay", value: $parameters.aprs.txDelayMs, range: 40...800, initial: 220, step: 10, unit: "ms", digits: 0)
                        RadioRotaryParameter(name: "Repeat", value: $parameters.aprs.repeatIntervalSeconds, range: 1...30, initial: 3.5, step: 0.5, unit: "s", digits: 1)
                    }
                }
            case .pocsag:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Baud Rate")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: POCSAGBaudRate.allCases,
                        selection: $parameters.pocsag.baudRate,
                        label: { "\($0.label) bps" },
                        height: 20
                    )
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Polarity")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            RadioDarkTabStrip(
                                options: POCSAGPolarity.allCases,
                                selection: $parameters.pocsag.polarity,
                                label: { $0 == .normal ? L("Normal") : L("Inverted") },
                                height: 20
                            )
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Encoding")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                            RadioDarkTabStrip(
                                options: POCSAGEncoding.allCases,
                                selection: $parameters.pocsag.encoding,
                                label: { $0 == .alphanumeric ? L("Alpha") : L("Numeric") },
                                height: 20
                            )
                        }
                    }
                    if !receiver {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("RIC / Capcode")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                TextField("1234560", text: Binding(
                                    get: { String(parameters.pocsag.ric) },
                                    set: {
                                        let digits = $0.filter(\.isNumber)
                                        if let v = Int(digits) {
                                            parameters.pocsag.ric = min(2_097_151, max(0, v))
                                        }
                                    }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 96)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Function")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                                RadioDarkTabStrip(
                                    options: [0, 1, 2, 3],
                                    selection: $parameters.pocsag.functionBits,
                                    label: { "F\($0)" },
                                    height: 20
                                )
                            }
                        }
                    }
                    HStack {
                        RadioRotaryParameter(name: "FSK Deviation", value: $parameters.pocsag.deviationHz, range: 2000...6500, initial: 4500, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                        if !receiver {
                            RadioRotaryParameter(name: "Repeat", value: $parameters.pocsag.repeatIntervalSeconds, range: 1...30, initial: 3.5, step: 0.5, unit: "s", digits: 1)
                        }
                    }
                }
            case .psk31, .psk63, .psk125:
                VStack(alignment: .leading, spacing: 6) {
                    if mode == .psk31 {
                        Text(L("Speed")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                        RadioDarkTabStrip(
                            options: PSK31BaudRate.allCases,
                            selection: $parameters.psk31.baudRate,
                            label: { $0.label },
                            height: 20
                        )
                    }
                    if receiver {
                        RadioRotaryParameter(name: "BFO Pitch", value: $parameters.psk31.pitchHz, range: 300...2400, initial: 1000, step: 25, unit: "Hz", digits: 0)
                    }
                }
            case .lora:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Spreading Factor")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: LoRaSpreadingFactor.allCases,
                        selection: $parameters.lora.spreadingFactor,
                        label: { $0.label },
                        height: 20
                    )
                    Text(L("CSS Bandwidth")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: LoRaBandwidth.allCases,
                        selection: $parameters.lora.bandwidth,
                        label: { $0.label },
                        height: 20
                    )
                    if !receiver {
                        RadioRotaryParameter(name: "Repeat", value: $parameters.lora.repeatIntervalSeconds, range: 0.8...30, initial: 2.5, step: 0.5, unit: "s", digits: 1)
                    }
                }
            case .sstv:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("SSTV Mode")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: SSTVMode.allCases,
                        selection: $parameters.sstv.sstvMode,
                        label: { $0.rawValue },
                        height: 20
                    )
                    if !receiver {
                        Text(L("Test Pattern")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                        RadioDarkTabStrip(
                            options: RadioSSTVPattern.allCases,
                            selection: $parameters.sstv.pattern,
                            label: { L($0.rawValue) },
                            height: 20
                        )
                    }
                    RadioRotaryParameter(name: "FM Deviation", value: $parameters.sstv.deviationHz, range: 1500...7500, initial: 3500, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                }
            case .ft4, .wspr, .jt65, .jt9, .js8, .olivia, .contestia, .mfsk16, .mt63, .hellschreiber, .thor, .dominoex:
                EmptyView()
            case .ft8:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("FT8 Speed")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: FT8SpeedMode.allCases,
                        selection: $parameters.ft8.speedMode,
                        label: { $0.shortLabel },
                        height: 20
                    )
                    if parameters.ft8.speedMode != .wsjt {
                        HStack {
                            if receiver {
                                RadioRotaryParameter(name: "BFO Pitch", value: $parameters.ft8.pitchHz, range: 400...2600, initial: 1500, step: 25, unit: "Hz", digits: 0)
                            } else {
                                RadioRotaryParameter(name: "Repeat", value: $parameters.ft8.repeatIntervalSeconds, range: 3.5...30, initial: 4.5, step: 0.5, unit: "s", digits: 1)
                            }
                        }
                    }
                }
            case .c4fm:
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("Bit Rate")).font(.system(size: 8.5)).foregroundStyle(TVPropagationPalette.muted)
                    RadioDarkTabStrip(
                        options: C4FMSymbolRate.allCases,
                        selection: $parameters.c4fm.symbolRate,
                        label: { $0.label },
                        height: 20
                    )
                    HStack {
                        RadioRotaryParameter(name: "Peak Deviation", value: $parameters.c4fm.peakDeviationHz, range: 1500...5000, initial: 2700, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                        if !receiver {
                            RadioRotaryParameter(name: "Repeat", value: $parameters.c4fm.repeatIntervalSeconds, range: 0.8...30, initial: 2.0, step: 0.2, unit: "s", digits: 1)
                        }
                    }
                }
            case .pm:
                RadioRotaryParameter(name: "Phase Deviation", value: $parameters.pm.phaseDeviationRadians, range: 0.1...4, initial: 1, step: 0.01, unit: "rad", digits: 2)
                RadioRotaryParameter(name: "Audio Bandwidth", value: $parameters.pm.audioBandwidthHz, range: 2000...15000, initial: 10000, scale: 1000, unit: "kHz")
            case .vsb:
                HStack {
                    RadioRotaryParameter(name: "Audio Bandwidth", value: Binding(
                        get: { parameters.vsb.audioBandwidthHz },
                        set: { val in
                            parameters.vsb.audioBandwidthHz = val
                            if parameters.vsb.vestigeBandwidthHz >= val {
                                parameters.vsb.vestigeBandwidthHz = max(250, val * 0.4)
                            }
                        }
                    ), range: 1500...12000, initial: 5000, scale: 1000, unit: "kHz")
                    RadioRotaryParameter(name: "Vestige BW", value: Binding(
                        get: { parameters.vsb.vestigeBandwidthHz },
                        set: { parameters.vsb.vestigeBandwidthHz = min($0, parameters.vsb.audioBandwidthHz - 250) }
                    ), range: 250...3000, initial: 1250, scale: 1000, step: 0.05, unit: "kHz", digits: 2)
                    RadioRotaryParameter(name: "Pilot Carrier", value: $parameters.vsb.carrierLevel, range: 0...1.0, initial: 0.25, step: 0.05, unit: "", digits: 2)
                }
            case .nbfm:
                RadioDarkTabStrip(
                    options: [2500.0, 5000.0],
                    selection: $parameters.nbfm.deviationHz,
                    label: { String(format: "±%.1f kHz", $0 / 1000) },
                    height: 20
                )
                HStack {
                    RadioRotaryParameter(name: "Peak Deviation", value: $parameters.nbfm.deviationHz, range: 1000...8000, initial: 5000, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                    RadioRotaryParameter(name: "Voice BW", value: $parameters.nbfm.audioBandwidthHz, range: 1500...4500, initial: 3000, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                    if receiver {
                        TVRotaryParameter(name: "Squelch", value: $parameters.nbfm.squelchDB, range: -130...(-10), initial: -130, step: 1, unit: "dBm", digits: 0)
                    }
                }
                RadioDarkTabStrip(
                    options: [0.0, 50e-6, 75e-6],
                    selection: $parameters.nbfm.emphasisSeconds,
                    label: { $0 == 0 ? "OFF" : String(format: "%.0f µs", $0 * 1e6) },
                    height: 20
                )
            case .pwm:
                HStack {
                    RadioRotaryParameter(name: "Pulse Rate", value: Binding(
                        get: { parameters.pwm.pulseRateHz },
                        set: { val in
                            parameters.pwm.pulseRateHz = val
                            parameters.pwm.audioBandwidthHz = min(parameters.pwm.audioBandwidthHz, max(800, val * 0.42))
                        }
                    ), range: 4000...16000, initial: 8000, scale: 1000, step: 0.5, unit: "kHz", digits: 1)
                    RadioRotaryParameter(name: "Mod Depth", value: $parameters.pwm.modulationDepth, range: 0.1...0.85, initial: 0.70, scale: 0.01, step: 1, unit: "%", digits: 0)
                    RadioRotaryParameter(name: "Audio Bandwidth", value: Binding(
                        get: { parameters.pwm.audioBandwidthHz },
                        set: { parameters.pwm.audioBandwidthHz = min($0, max(800, parameters.pwm.pulseRateHz * 0.42)) }
                    ), range: 800...6000, initial: 3000, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                }
            case .ppm:
                HStack {
                    RadioRotaryParameter(name: "Pulse Rate", value: Binding(
                        get: { parameters.ppm.pulseRateHz },
                        set: { val in
                            parameters.ppm.pulseRateHz = val
                            parameters.ppm.audioBandwidthHz = min(parameters.ppm.audioBandwidthHz, max(800, val * 0.42))
                        }
                    ), range: 3000...12000, initial: 6000, scale: 1000, step: 0.5, unit: "kHz", digits: 1)
                    RadioRotaryParameter(name: "Pos Depth", value: $parameters.ppm.positionDepth, range: 0.1...0.85, initial: 0.70, scale: 0.01, step: 1, unit: "%", digits: 0)
                    RadioRotaryParameter(name: "Pulse Width", value: $parameters.ppm.pulseWidthFraction, range: 0.08...0.30, initial: 0.16, scale: 0.01, step: 1, unit: "%", digits: 0)
                    RadioRotaryParameter(name: "Audio Bandwidth", value: Binding(
                        get: { parameters.ppm.audioBandwidthHz },
                        set: { parameters.ppm.audioBandwidthHz = min($0, max(800, parameters.ppm.pulseRateHz * 0.42)) }
                    ), range: 800...5000, initial: 2400, scale: 1000, step: 0.1, unit: "kHz", digits: 1)
                }
            }
        }
    }
}
