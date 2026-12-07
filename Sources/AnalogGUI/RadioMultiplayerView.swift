import SwiftUI
import AppKit
import UniformTypeIdentifiers
import AnalogCore

@MainActor
struct RadioMultiplayerButton: View {
    @ObservedObject var manager: RadioMultiplayerManager
    @State private var presented = false
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(manager.connected ? Color(red: 0.25, green: 0.88, blue: 0.45) :
                          (manager.connecting ? Color(red: 0.96, green: 0.72, blue: 0.24) : TVPropagationPalette.muted.opacity(0.6)))
                    .frame(width: 7, height: 7)
                Text(buttonLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(manager.connected ? accent.opacity(0.18) : TVPropagationPalette.panel)
            .overlay(Rectangle().stroke(manager.connected ? accent.opacity(0.65) : .white.opacity(0.14), lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            RadioMultiplayerPopover(manager: manager)
                .frame(width: 370)
        }
    }

    private var buttonLabel: String {
        if manager.connected {
            return "MP · \(manager.clients.count) · \(Int(manager.rttMs.rounded()))ms"
        }
        if manager.connecting {
            return "MP…"
        }
        return L("Multiplayer")
    }
}

@MainActor
private struct RadioMultiplayerPopover: View {
    @ObservedObject var manager: RadioMultiplayerManager
    @State private var tab = 0 // 0 = Join, 1 = Host
    @State private var joinAddress = "127.0.0.1:19840"
    @State private var hostRoomName = "Ana-LIne Room"
    @State private var hostPort = "19840"
    @State private var operatorName = Host.current().localizedName ?? "Mac"
    @State private var password = ""
    @State private var copiedIP: String?
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(accent)
                Text(L("Radio Multiplayer"))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                Spacer()
                if manager.connected {
                    Text(manager.role == .host ? "HOST" : "CLIENT")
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

            if manager.connected {
                connectedSection
            } else {
                offlineSection
            }
        }
        .padding(14)
        .background(Color(red: 0.09, green: 0.10, blue: 0.12))
        .foregroundStyle(TVPropagationPalette.ink)
    }

    private var offlineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $tab) {
                Text(L("Join Room")).tag(0)
                Text(L("Host Room")).tag(1)
            }
            .pickerStyle(.segmented)

            if tab == 0 {
                labeledField(L("Server Address (ip:port)"), text: $joinAddress, placeholder: "192.168.1.10:19840")
            } else {
                labeledField(L("Room Name"), text: $hostRoomName, placeholder: "Ana-LIne Room")
                labeledField(L("TCP Port"), text: $hostPort, placeholder: "19840")
            }

            labeledField(L("Operator Name"), text: $operatorName, placeholder: "Mac")
            labeledSecureField(L("Password (optional)"), text: $password)

            HStack {
                Spacer()
                Button {
                    if tab == 0 {
                        manager.joinRoom(address: joinAddress, operatorName: operatorName, password: password)
                    } else {
                        let p = UInt16(hostPort.trimmingCharacters(in: .whitespaces)) ?? RadioMultiplayerProtocol.defaultPort
                        manager.hostRoom(name: hostRoomName, port: p, password: password, operatorName: operatorName)
                    }
                } label: {
                    Text(manager.connecting ? L("Connecting…") : (tab == 0 ? L("Join") : L("Start Server & Host")))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(accent.opacity(0.85))
                        .foregroundStyle(Color.black)
                        .cornerRadius(4)
                }
                .buttonStyle(.plain)
                .disabled(manager.connecting)
            }
        }
    }

    private var connectedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(manager.roomName)
                        .font(.system(size: 11.5, weight: .bold))
                    Spacer()
                    Text("RTT \(Int(manager.rttMs.rounded())) ms")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                }
                Text(manager.endpointDisplay)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)

                if manager.hosting, !manager.lanAddresses.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("Share with Windows / LAN peers:"))
                            .font(.system(size: 9.5))
                            .foregroundStyle(TVPropagationPalette.muted)
                        ForEach(manager.lanAddresses, id: \.self) { addr in
                            HStack(spacing: 6) {
                                Text(addr)
                                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(red: 0.45, green: 0.92, blue: 0.62))
                                Spacer()
                                Button(copiedIP == addr ? L("Copied") : L("Copy")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(addr, forType: .string)
                                    copiedIP = addr
                                }
                                .font(.system(size: 9.5, design: .monospaced))
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                        }
                    }
                    .padding(6)
                    .background(Color.black.opacity(0.35))
                    .cornerRadius(4)
                }
            }

            Divider().opacity(0.25)

            // Operators
            VStack(alignment: .leading, spacing: 3) {
                Text("OPERATORS (\(manager.clients.count))")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                ForEach(manager.clients) { c in
                    HStack(spacing: 6) {
                        Circle()
                            .fill(c.clientId == manager.clientId ? accent : Color.green.opacity(0.75))
                            .frame(width: 6, height: 6)
                        Text(c.clientName)
                            .font(.system(size: 10.5, weight: c.clientId == manager.clientId ? .bold : .regular))
                        Text("(\(c.platform.rawValue))")
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(TVPropagationPalette.muted)
                        Spacer()
                        if c.role == .host {
                            Text("HOST")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(accent)
                        }
                    }
                }
            }

            Divider().opacity(0.25)

            // Room Transmitters
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("ROOM TX (\(manager.roomTransmitters.count)/\(manager.limits.maxTransmittersTotal))")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                    Spacer()
                    Button {
                        manager.publishNewTX(mode: .fm)
                    } label: {
                        Label(L("Add My TX"), systemImage: "plus")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                let sortedTx = Array(manager.roomTransmitters.values).sorted { $0.id.uuidString < $1.id.uuidString }
                if sortedTx.isEmpty {
                    Text(L("No transmitters in room yet. Click 'Add My TX' to broadcast."))
                        .font(.system(size: 10))
                        .foregroundStyle(TVPropagationPalette.muted)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(sortedTx) { desc in
                                txRow(desc)
                            }
                        }
                    }
                    .frame(maxHeight: 170)
                }
            }

            Divider().opacity(0.25)

            HStack {
                Spacer()
                Button(role: .destructive) {
                    manager.disconnect()
                } label: {
                    Text(manager.hosting ? L("Stop Server & Leave") : L("Disconnect"))
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    @ViewBuilder
    private func txRow(_ desc: RadioMultiplayerTransmitterDescriptor) -> some View {
        let isMine = desc.ownerClientId == manager.clientId
        let isStreamingThis = manager.liveStreamingTxID == desc.id
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(isMine ? "[ME]" : "[\(manager.ownerLabel(for: desc.id) ?? "REMOTE")]")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(isMine ? accent : Color(red: 0.55, green: 0.80, blue: 1.0))
                Text(desc.tx.mode.rawValue)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                Text(RadioFrequencyFormat.mhz(desc.tx.carrierHz, digits: 3))
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                Spacer()
                Text(desc.source.kind.rawValue)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
            }
            if isMine {
                HStack(spacing: 6) {
                    if isStreamingThis {
                        Button(L("Stop \(manager.liveStreamingKind?.rawValue ?? "Stream")")) {
                            manager.stopLiveStream()
                        }
                        .font(.system(size: 9, design: .monospaced))
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .controlSize(.mini)
                    } else {
                        Button(L("Live Mic")) {
                            manager.startLiveMicStream(txID: desc.id)
                        }
                        .font(.system(size: 9, design: .monospaced))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)

                        Button(L("Stream MP3…")) {
                            let panel = NSOpenPanel()
                            panel.allowsMultipleSelection = false
                            panel.allowedContentTypes = [.mp3]
                            if panel.runModal() == .OK, let url = panel.url {
                                manager.startLiveMP3Stream(txID: desc.id, url: url)
                            }
                        }
                        .font(.system(size: 9, design: .monospaced))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Spacer()
                    Button(L("Remove")) {
                        manager.unpublishTX(desc.id)
                    }
                    .font(.system(size: 9, design: .monospaced))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .padding(6)
        .background(Color.black.opacity(0.30))
        .overlay(Rectangle().stroke(isMine ? accent.opacity(0.35) : .white.opacity(0.08), lineWidth: 0.5))
    }

    private func labeledField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }
    }

    private func labeledSecureField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(TVPropagationPalette.muted)
            SecureField("", text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
        }
    }
}
