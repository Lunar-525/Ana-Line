import SwiftUI
import AppKit
import AnalogCore

@MainActor
private func openAnaLineSettingsWindow() {
    if NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil) { return }
    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
}

// MARK: - Transport-Bar Whole-Environment Switch Button (Next to Play/Pause & Hold-Reset)

@MainActor
struct RadioEnvironmentModeButton: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var webSDRState: RadioWebSDRSlotState
    @ObservedObject var dawManager: RadioDAWManager
    @ObservedObject var mcHostManager: RadioMCHostManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel) {
        self.model = model
        self.webSDRState = model.webSDR.environmentState
        self.dawManager = model.daw
        self.mcHostManager = model.mcHost
    }

    private var mode: RadioEnvironmentMode { model.environmentMode }

    private var statusColor: Color {
        switch mode {
        case .local:
            return accent
        case .webSDR:
            switch webSDRState.status {
            case .local: return Color.cyan
            case .connecting: return Color.orange
            case .streaming: return Color.green
            case .error: return Color.red
            }
        case .daw:
            return dawManager.totalConnectedCount > 0 ? Color.green : Color(red: 0.96, green: 0.68, blue: 0.22)
        case .mcHost:
            if mcHostManager.errorMessage != nil { return Color.red }
            return mcHostManager.sessions > 0 ? Color.green : Color(red: 0.96, green: 0.68, blue: 0.22)
        }
    }

    private var iconName: String {
        switch mode {
        case .local: return "dot.radiowaves.left.and.right"
        case .webSDR: return "globe"
        case .daw: return "waveform.path.ecg.rectangle"
        case .mcHost: return "cube.transparent"
        }
    }

    private var titleText: String {
        switch mode {
        case .local: return L("Local RF")
        case .webSDR: return L("WebSDR")
        case .daw: return L("DAW Mode")
        case .mcHost: return L("MC Host")
        }
    }

    private var subtitleText: String {
        switch mode {
        case .local:
            return L("Simulated")
        case .webSDR:
            switch webSDRState.status {
            case .local:
                return L("Select SDR")
            case .connecting:
                return L("Connecting…")
            case .streaming:
                let khz = webSDRState.sampleRateHz / 1_000.0
                return String(format: "%.1f kS/s", khz)
            case .error:
                return L("Error")
            }
        case .daw:
            if dawManager.offlineBouncing {
                return L("BOUNCING…")
            }
            let txCount = dawManager.connectedTXSlots.count
            let rxCount = dawManager.connectedRXSlots.count
            if txCount == 0 && rxCount == 0 {
                return L("Waiting VST…")
            }
            return "\(txCount) TX · \(rxCount) RX"
        case .mcHost:
            if mcHostManager.starting {
                return L("Starting…")
            }
            if mcHostManager.errorMessage != nil {
                return L("Error")
            }
            if mcHostManager.sessions == 0 {
                return L("Waiting MC…")
            }
            return "\(mcHostManager.sessions) MC · \(mcHostManager.devices.count)D"
        }
    }

    private var helpText: String {
        switch mode {
        case .local:
            return L("Local RF simulation active · Click to switch between Local RF, WebSDR, DAW Mode, and MC Host")
        case .webSDR:
            if let server = webSDRState.server {
                return String(format: L("Active WebSDR environment: %@ · Click to switch environment mode"), server.name)
            }
            return L("WebSDR electromagnetic environment active · Click to switch environment mode")
        case .daw:
            return L("DAW Mode active · Bridges 16 TX & 4 RX slots with AnaLine Radio TX/RX VST3/AU plugins via lock-free shared memory")
        case .mcHost:
            return L("MC Host active · Hosts local ANA-LINE Bridge Server (ws://127.0.0.1:19841/ws) for Minecraft worlds")
        }
    }

    var body: some View {
        Menu {
            Button {
                model.setEnvironmentMode(.local)
            } label: {
                Label(L("Local RF (Simulated)"), systemImage: mode == .local ? "checkmark.circle.fill" : "dot.radiowaves.left.and.right")
            }
            Button {
                model.setEnvironmentMode(.webSDR)
            } label: {
                Label(L("WebSDR (Online IQ)"), systemImage: mode == .webSDR ? "checkmark.circle.fill" : "globe")
            }
            Button {
                model.setEnvironmentMode(.daw)
            } label: {
                Label(L("DAW Mode (VST3 / AU Bridge)"), systemImage: mode == .daw ? "checkmark.circle.fill" : "waveform.path.ecg.rectangle")
            }
            Button {
                model.setEnvironmentMode(.mcHost)
            } label: {
                Label(L("MC Host (Minecraft Bridge)"), systemImage: mode == .mcHost ? "checkmark.circle.fill" : "cube.transparent")
            }
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    Image(systemName: iconName)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundStyle(mode == .local ? accent : statusColor)
                        .scaleEffect(hovered && !reduceMotion ? 1.1 : 1)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                }
                .frame(width: 14)

                VStack(alignment: .leading, spacing: 0.5) {
                    HStack(spacing: 4) {
                        if mode != .local {
                            Circle()
                                .fill(statusColor)
                                .frame(width: 5.5, height: 5.5)
                        }
                        Text(titleText)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(TVPropagationPalette.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    Text(subtitleText)
                        .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(mode != .local ? statusColor.opacity(0.95) : TVPropagationPalette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(mode != .local ? statusColor.opacity(0.85) : TVPropagationPalette.muted)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity)
            .frame(height: 36)
            .background(mode != .local ? statusColor.opacity(0.16) : TVPropagationPalette.panel)
            .overlay(
                Rectangle()
                    .stroke(mode != .local ? statusColor.opacity(0.75) : (hovered ? accent.opacity(0.6) : .white.opacity(0.16)),
                            lineWidth: mode != .local ? 1.0 : 0.75)
            )
            .shadow(color: .black.opacity(0.28), radius: 3, y: 1.5)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .onHover { hovered = $0 }
        .help(helpText)
        .accessibilityLabel(L("Switch Electromagnetic Environment"))
        .accessibilityValue(titleText)
    }
}

// MARK: - Transport Proxy Shortcut Button (Shown in WebSDR Environment)

@MainActor
struct RadioWebSDRProxyButton: View {
    @ObservedObject var network: RadioNetworkPreferences
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        Button {
            openAnaLineSettingsWindow()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "network")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 0.5) {
                    Text(L("Proxy Settings"))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.ink)
                        .lineLimit(1)
                    Text(network.snapshot.activeProxyDescription)
                        .font(.system(size: 7.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .help(L("Open Settings (⌘,) to configure proxy address for WebSDR IQ streaming"))
    }
}

// MARK: - Full-Width WebSDR Electromagnetic Environment Deck (Replaces Local TX/JAM Rack)

@MainActor
struct RadioWebSDREnvironmentDeck: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var slot: RadioWebSDRSlotState
    @ObservedObject var directory: RadioWebSDRDirectoryStore
    @ObservedObject var network: RadioNetworkPreferences

    @State private var searchText = ""
    @State private var freeSlotOnly = true
    @State private var selectedPlatform: RadioWebSDRPlatform = .kiwiSDR
    @State private var manualHost = ""
    @State private var manualPassword = ""
    @State private var manualError: String?

    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel) {
        self.model = model
        self.slot = model.webSDR.environmentState
        self.directory = .shared
        self.network = .shared
    }

    private var filteredKiwiStations: [RadioWebSDRServer] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return directory.servers.filter { s in
            guard s.allowsThirdPartyAPI else { return false }
            if freeSlotOnly && !s.hasFreeSlot { return false }
            if query.isEmpty { return true }
            return s.name.lowercased().contains(query)
                || s.location.lowercased().contains(query)
                || s.host.lowercased().contains(query)
                || s.bands.lowercased().contains(query)
                || s.antenna.lowercased().contains(query)
        }
    }

    private var blockedPolicyCount: Int {
        directory.servers.filter { !$0.allowsThirdPartyAPI }.count
    }

    private var statusColor: Color {
        switch slot.status {
        case .local: return Color.cyan
        case .connecting: return Color.orange
        case .streaming: return Color.green
        case .error: return Color.red
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Top environment status header (matches RadioSceneMixerHeader height ~22pt)
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(L("WEBSDR ELECTROMAGNETIC ENVIRONMENT"))
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.ink)
                }

                if let server = slot.server {
                    HStack(spacing: 5) {
                        Text(server.platform.shortBadge)
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(statusColor)
                        Text(server.name)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(TVPropagationPalette.ink)
                            .lineLimit(1)
                        Text("(\(server.endpointSummary))")
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                            .lineLimit(1)
                        if slot.status == .streaming {
                            Text(String(format: "%.1f kS/s", slot.sampleRateHz / 1_000.0))
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(Color.green)
                            if let sMeter = slot.sMeterDBm {
                                Text(String(format: "%.1f dBm", sMeter))
                                    .font(.system(size: 8.5, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.ink.opacity(0.85))
                            }
                        } else if slot.status == .connecting {
                            Text(L("Connecting…"))
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(Color.orange)
                        } else if case .error(let msg) = slot.status {
                            Text(msg)
                                .font(.system(size: 8.5, weight: .medium))
                                .foregroundStyle(Color.red)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(statusColor.opacity(0.12))
                    .overlay(Rectangle().stroke(statusColor.opacity(0.55), lineWidth: 0.6))
                } else {
                    Text(L("All local TX & interferers bypassed · Select a public KiwiSDR or connect manually to stream live IQ into all receivers"))
                        .font(.system(size: 9))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if slot.server != nil {
                    Button {
                        model.disconnectWebSDREnvironment()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.slash.fill")
                                .font(.system(size: 8.5))
                            Text(L("Disconnect"))
                                .font(.system(size: 8.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.orange)
                        .padding(.horizontal, 7).padding(.vertical, 2.5)
                        .background(Color.orange.opacity(0.14))
                        .overlay(Rectangle().stroke(Color.orange.opacity(0.55), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    model.setEnvironmentMode(.local)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.system(size: 8.5))
                        Text(L("Switch to Local RF"))
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundStyle(TVPropagationPalette.ink)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.06))
                    .overlay(Rectangle().stroke(.white.opacity(0.16), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
            }
            .frame(height: 22)

            // 2-column WebSDR deck matching the 262pt mixer rack height
            HStack(alignment: .top, spacing: 8) {
                directoryPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                manualAndRecentPane
                    .frame(width: 390)
                    .frame(maxHeight: .infinity)
            }
            .frame(height: 262)
        }
        .onAppear {
            directory.refreshIfStale()
        }
    }

    // MARK: Left Column — KiwiSDR Public Directory

    private var directoryPane: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5))
                        .foregroundStyle(TVPropagationPalette.muted)
                    TextField(L("Filter by name, location, band or host…"), text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5))
                }
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Color.black.opacity(0.38))
                .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.6))

                Toggle(L("Free slots"), isOn: $freeSlotOnly)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 9.5))

                Button {
                    directory.refresh()
                } label: {
                    HStack(spacing: 3) {
                        if directory.loading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        Text(L("Refresh"))
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundStyle(TVPropagationPalette.ink)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.white.opacity(0.06))
                    .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .disabled(directory.loading)
                .help(L("Refresh KiwiSDR public JSON directory"))
            }

            if directory.loading && directory.servers.isEmpty {
                VStack(spacing: 8) {
                    ProgressView()
                    Text(L("Loading public KiwiSDR directory…"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let err = directory.errorMessage, directory.servers.isEmpty {
                VStack(spacing: 7) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.orange)
                    Text(L("Could not fetch KiwiSDR directory"))
                        .font(.system(size: 11, weight: .semibold))
                    Text(err)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    HStack(spacing: 8) {
                        Button(L("Retry")) { directory.refresh() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        Button(L("Proxy Settings…")) { openAnaLineSettingsWindow() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 6) {
                    Text(String(format: L("Showing %d API-accessible stations (%d filtered by policy)"),
                                filteredKiwiStations.count, blockedPolicyCount))
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    Spacer()
                    Text("cdn.aethersdr.com/kiwi.json")
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted.opacity(0.75))
                }

                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(filteredKiwiStations.prefix(150)) { station in
                            stationRow(station)
                        }
                    }
                }
            }
        }
        .padding(8)
        .modifier(RadioPanelSurface())
    }

    private func stationRow(_ station: RadioWebSDRServer) -> some View {
        let isCurrent = slot.server?.id == station.id
        return HStack(spacing: 7) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(station.platform.shortBadge)
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(station.platform == .web888 ? Color.cyan : accent)
                    Text(station.name)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.ink)
                        .lineLimit(1)
                    if !station.location.isEmpty {
                        Text("· \(station.location)")
                            .font(.system(size: 9))
                            .foregroundStyle(TVPropagationPalette.muted)
                            .lineLimit(1)
                    }
                }
                HStack(spacing: 7) {
                    Text(station.endpointSummary)
                        .font(.system(size: 8.5, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .lineLimit(1)
                    if !station.bands.isEmpty {
                        Text(station.bands)
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                    }
                    if let snr = station.snr {
                        Text(String(format: "SNR %.0f dB", snr))
                            .font(.system(size: 8.5, design: .monospaced))
                            .foregroundStyle(snr >= 20 ? Color.green : TVPropagationPalette.muted)
                    }
                }
            }

            Spacer(minLength: 4)

            Text("\(station.users)/\(station.usersMax)")
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(station.hasFreeSlot ? Color.green : Color.orange)
                .frame(width: 34, alignment: .trailing)

            Button {
                model.connectWebSDREnvironment(to: station)
            } label: {
                Text(isCurrent ? L("Reconnect") : L("Connect IQ"))
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(isCurrent ? Color.black : TVPropagationPalette.ink)
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(isCurrent ? Color.green : accent.opacity(0.24))
                    .overlay(Rectangle().stroke(isCurrent ? Color.green : accent.opacity(0.75), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 7).padding(.vertical, 4.5)
        .background(isCurrent ? Color.green.opacity(0.12) : Color.white.opacity(0.03))
        .overlay(Rectangle().stroke(isCurrent ? Color.green.opacity(0.55) : .white.opacity(0.07), lineWidth: 0.6))
    }

    // MARK: Right Column — All Platforms Manual Connect & Recent Servers

    private var manualAndRecentPane: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Text(L("Platform & IQ Protocol"))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                Spacer()
                if let url = selectedPlatform.directoryURL {
                    Link(destination: url) {
                        Text(L("Open Public Directory ↗"))
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                }
            }

            HStack(spacing: 3) {
                ForEach(RadioWebSDRPlatform.allCases) { platform in
                    let active = selectedPlatform == platform
                    Button {
                        selectedPlatform = platform
                        manualError = nil
                    } label: {
                        Text(platform.shortBadge)
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundStyle(active ? Color.black : TVPropagationPalette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(active ? accent : Color.white.opacity(0.05))
                            .overlay(Rectangle().stroke(active ? accent : .white.opacity(0.12), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                }
            }

            Text("\(selectedPlatform.rawValue) · \(selectedPlatform.transportLabel) · \(selectedPlatform.bandwidthHint)")
                .font(.system(size: 8.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
                .lineLimit(1)

            HStack(spacing: 6) {
                TextField(selectedPlatform.placeholderHost, text: $manualHost)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5, design: .monospaced))
                    .onSubmit { connectManual() }

                if selectedPlatform.supportsWebSocket {
                    SecureField(L("Password (optional)"), text: $manualPassword)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10.5))
                        .frame(width: 108)
                        .onSubmit { connectManual() }
                }
            }

            if let manualError {
                Text(manualError)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.red)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                Button {
                    connectManual()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(L("Connect IQ"))
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .background(accent)
                }
                .buttonStyle(.plain)

                Button {
                    openAnaLineSettingsWindow()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "network")
                            .font(.system(size: 9))
                        Text(network.snapshot.activeProxyDescription)
                            .font(.system(size: 8.5, design: .monospaced))
                            .lineLimit(1)
                    }
                    .foregroundStyle(TVPropagationPalette.ink.opacity(0.9))
                    .padding(.horizontal, 7).padding(.vertical, 5)
                    .background(Color.white.opacity(0.06))
                    .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Open Settings (⌘,) to configure proxy address for WebSDR IQ streaming"))
            }

            Divider().opacity(0.2)

            Text(L("Recent Servers"))
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)

            if directory.recentServers.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Public directories:"))
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(TVPropagationPalette.muted)
                    HStack(spacing: 8) {
                        Link("kiwisdr.com", destination: URL(string: "https://kiwisdr.com/public/")!)
                        Link("rx.linkfanel.net", destination: URL(string: "http://rx.linkfanel.net/")!)
                        Link("PhantomSDR+", destination: URL(string: "https://phantomsdr.github.io/servers")!)
                        Link("SpyServer", destination: URL(string: "https://airspy.com/directory/")!)
                    }
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(accent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(directory.recentServers.prefix(6)) { recent in
                            HStack(spacing: 6) {
                                Text(recent.platform.shortBadge)
                                    .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color.black)
                                    .padding(.horizontal, 4).padding(.vertical, 1)
                                    .background(accent)
                                Text(recent.name)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(recent.endpointSummary)
                                    .font(.system(size: 8, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .lineLimit(1)
                                Button(L("Connect")) {
                                    model.connectWebSDREnvironment(to: recent)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.white.opacity(0.03))
                        }
                    }
                }
            }
        }
        .padding(8)
        .modifier(RadioPanelSurface())
    }

    private func connectManual() {
        guard let parsed = RadioWebSDRDirectoryParser.parseManualEndpoint(
            manualHost,
            defaultPort: selectedPlatform.defaultPort
        ) else {
            manualError = L("Enter a valid host:port or URL (e.g. sdr.example.com:8073).")
            return
        }
        manualError = nil
        let server = RadioWebSDRServer(
            platform: selectedPlatform,
            name: "\(selectedPlatform.rawValue) · \(parsed.host)",
            host: parsed.host,
            port: parsed.port,
            useTLS: parsed.useTLS,
            path: parsed.path,
            password: manualPassword
        )
        model.connectWebSDREnvironment(to: server)
    }
}
