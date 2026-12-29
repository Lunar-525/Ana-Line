import SwiftUI
import AppKit

@MainActor
struct RadioMCHostButton: View {
    @ObservedObject var manager: RadioMCHostManager
    @State private var presented = false
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 7, height: 7)
                Text(buttonLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(manager.running ? accent.opacity(0.18) : TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(manager.running ? accent.opacity(0.65) : .white.opacity(0.14), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            RadioMCHostPopover(manager: manager)
                .frame(width: 360)
        }
    }

    private var statusColor: Color {
        if manager.running {
            return manager.sessions > 0
                ? Color(red: 0.25, green: 0.88, blue: 0.45)
                : Color(red: 0.45, green: 0.82, blue: 0.96)
        }
        if manager.starting {
            return Color(red: 0.96, green: 0.72, blue: 0.24)
        }
        return TVPropagationPalette.muted.opacity(0.6)
    }

    private var buttonLabel: String {
        if manager.running {
            if manager.sessions > 0 {
                return "MC · \(manager.sessions) · \(manager.devices.count)D"
            }
            return "MC Host · 0"
        }
        if manager.starting {
            return "MC…"
        }
        return L("MC Host")
    }
}

@MainActor
private struct RadioMCHostPopover: View {
    @ObservedObject var manager: RadioMCHostManager
    @State private var portText = "\(RadioMCHostManager.defaultPort)"
    @State private var allowLAN = false
    @State private var authToken = ""
    @State private var copiedEndpoint: String?
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "cube.transparent")
                    .foregroundStyle(accent)
                Text(L("Minecraft Host"))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                Spacer()
                if manager.running {
                    Text(manager.sessions > 0 ? "LINKED" : "LISTENING")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.25))
                        .cornerRadius(3)
                }
            }

            if let err = manager.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.42))
                    .fixedSize(horizontal: false, vertical: true)
            }

            if manager.running {
                runningSection
            } else {
                stoppedSection
            }
        }
        .padding(14)
        .background(Color(red: 0.09, green: 0.10, blue: 0.12))
        .foregroundStyle(TVPropagationPalette.ink)
    }

    private var stoppedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Start the built-in ANA-LINE Bridge Server so local Minecraft worlds with the ANA-LINE mod connect automatically."))
                .font(.system(size: 10.5))
                .foregroundStyle(TVPropagationPalette.muted)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 3) {
                Text(L("TCP Port"))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                TextField("19841", text: $portText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            Toggle(L("Allow LAN Minecraft servers (0.0.0.0)"), isOn: $allowLAN)
                .toggleStyle(.checkbox)
                .font(.system(size: 10.5))

            VStack(alignment: .leading, spacing: 3) {
                Text(L("Auth Token (optional)"))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                SecureField("", text: $authToken)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
            }

            HStack {
                Spacer()
                Button {
                    let port = UInt16(portText.trimmingCharacters(in: .whitespaces)) ?? RadioMCHostManager.defaultPort
                    manager.startHost(port: port, allowLAN: allowLAN, authToken: authToken)
                } label: {
                    Text(manager.starting ? L("Starting…") : L("Start MC Host"))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(accent.opacity(0.85))
                        .foregroundStyle(Color.black)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(manager.starting)
            }
        }
    }

    private var runningSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(manager.endpointDisplay)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Color(red: 0.45, green: 0.92, blue: 0.62))
                    Spacer()
                    Button(copiedEndpoint == manager.endpointDisplay ? L("Copied") : L("Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(manager.endpointDisplay, forType: .string)
                        copiedEndpoint = manager.endpointDisplay
                    }
                    .font(.system(size: 9.5, design: .monospaced))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                if !manager.lanAddresses.isEmpty {
                    ForEach(manager.lanAddresses, id: \.self) { addr in
                        HStack(spacing: 6) {
                            Text(addr)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                            Spacer()
                            Button(copiedEndpoint == addr ? L("Copied") : L("Copy")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(addr, forType: .string)
                                copiedEndpoint = addr
                            }
                            .font(.system(size: 9, design: .monospaced))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.black.opacity(0.35))
            .cornerRadius(4)

            HStack(spacing: 12) {
                statPill(title: "SESSIONS", value: "\(manager.sessions)")
                statPill(title: "WORLD", value: manager.activeWorld == nil ? "0" : "1")
                statPill(title: "DEVICES", value: "\(manager.devices.count)")
            }

            Divider().opacity(0.25)

            VStack(alignment: .leading, spacing: 5) {
                Text("ACTIVE WORLD")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                if let world = manager.activeWorld {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Color(red: 0.25, green: 0.88, blue: 0.45))
                                .frame(width: 6, height: 6)
                            Text(world.worldName)
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("(\(world.dimension))")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.muted)
                            Spacer()
                        }
                        if let seed = world.seed {
                            let seedText = String(seed)
                            HStack(spacing: 6) {
                                Text("SEED")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                Text(seedText)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(accent)
                                    .textSelection(.enabled)
                                Spacer()
                                Button(copiedEndpoint == seedText ? L("Copied") : L("Copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(seedText, forType: .string)
                                    copiedEndpoint = seedText
                                }
                                .font(.system(size: 9, design: .monospaced))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(7)
                    .background(Color.black.opacity(0.3))
                    .cornerRadius(4)
                } else {
                    Text(L("Waiting for Minecraft… Open a world with the ANA-LINE mod and place a Signal Test block."))
                        .font(.system(size: 10))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !manager.devices.isEmpty {
                Divider().opacity(0.25)
                VStack(alignment: .leading, spacing: 4) {
                    Text("DEVICES (\(manager.devices.count))")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(manager.devices) { dev in
                                HStack(spacing: 6) {
                                    Text(dev.kind)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    Text("(\(dev.pos.x), \(dev.pos.y), \(dev.pos.z))")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(TVPropagationPalette.muted)
                                    Spacer()
                                    Text("r\(dev.revision)")
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(accent)
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 130)
                }
            }

            Divider().opacity(0.25)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    manager.stopHost()
                } label: {
                    Text(L("Stop MC Host"))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func statPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.3))
        .cornerRadius(4)
    }
}
