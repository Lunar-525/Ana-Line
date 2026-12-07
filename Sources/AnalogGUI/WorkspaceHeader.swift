import SwiftUI
import AnalogCore

/// The workspace header, rendered by all mode pages.
@MainActor
struct WorkspaceHeader: View {
    @ObservedObject var model: PreviewModel

    static let contentHeight: CGFloat = actionHeight
    static let statusHeight: CGFloat = 22
    static let modeRowHeight: CGFloat = 48
    static let logoWidth: CGFloat = 240
    static let actionWidth: CGFloat = 120
    static let actionHeight: CGFloat = 80

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            HStack(spacing: 16) {
                AnaLineLogo(tool: model.tool, width: Self.logoWidth)
                    .overlay(alignment: .bottomLeading) {
                        if model.tool == .radio {
                            RadioHeaderSessionLabel(radio: model.radio, sessionState: model.radio.sessionState)
                                .offset(y: 15)
                        }
                    }
                ToolModeSwitch(selection: $model.tool)
                    .disabled(model.busy)
            }
            .frame(height: Self.modeRowHeight)
            VStack(alignment: .leading, spacing: 4) {
                status
                    .frame(height: Self.statusHeight, alignment: .leading)
                EarlyBuildStamp()
            }
            .layoutPriority(1)
            WindowDragSpacer()
            if model.busy || (model.rendering && !model.tvPlaying) {
                ProgressView().controlSize(.small)
            }
            action
        }
        .frame(height: Self.contentHeight)
        .padding(20)
        .padding(.top, 10)
        .background(Color.black.ignoresSafeArea(.container, edges: .top))
        .overlay(alignment: .top) { HazardStripeBand() }
        .modifier(WindowDragRegion())
    }

    @ViewBuilder private var status: some View {
        if model.tool == .tv {
            if model.tvExporting {
                HStack(spacing: 8) {
                    ProgressView(value: model.tvExportProgress).frame(width: 120)
                    Text(String(format: L("Rendering %.0f%% · %.2f×"), model.tvExportProgress*100, model.tvExportSpeed))
                        .font(.caption).monospacedDigit()
                    Button(L("Cancel")) { model.cancelTVExport() }
                }
            } else if !model.tvExportMessage.isEmpty {
                Text(model.tvExportMessage).font(.caption)
                    .lineLimit(1).textSelection(.enabled)
            } else {
                TVStatusText(state: model.tvPreviewState)
            }
        } else if model.tool == .jpegDamage {
            JPEGDamageStatus(damage: model.jpegDamage)
        } else if model.tool == .threeGP {
            ThreeGPDamageStatus(damage: model.threeGP)
        } else if model.tool == .tape {
            Text("CHF60 · " + L("Real-time tape processing")).font(.caption)
                .foregroundStyle(EditingTool.tape.logoAccentColor).lineLimit(1)
        } else if model.tool == .radio {
            RadioHeaderStatus(radio: model.radio, clock: model.radio.clock, markerSignal: model.radio.markerSignal)
        } else {
            Text(model.status).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).textSelection(.enabled).help(model.status)
        }
    }

    @ViewBuilder private var action: some View {
        if model.tool == .radio {
            RadioHeaderRecordButton(radio: model.radio, clock: model.radio.clock)
                .frame(width: Self.actionWidth, height: Self.actionHeight)
                .disabled(model.busy)
        } else {
            Button { model.choose() } label: {
                Text(model.tool == .tape ? L("Choose Audio…")
                     : model.tool == .tv || model.tool == .threeGP ? L("Choose Video…")
                     : L("Choose Image…"))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: Self.actionWidth, height: Self.actionHeight)
            }
            .buttonStyle(HeaderImageButtonStyle())
            .disabled(model.busy)
        }
    }
}

@MainActor
private struct RadioHeaderSessionLabel: View {
    @ObservedObject var radio: RadioSceneModel
    @ObservedObject var sessionState: RadioSessionBadgeState

    private var sessionName: String? {
        radio.sessionURL?.deletingPathExtension().lastPathComponent
    }

    var body: some View {
        if let name = sessionName {
            HStack(spacing: 4) {
                Image(systemName: "doc.text")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(EditingTool.radio.logoAccentColor.opacity(0.85))
                Text(name)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.62))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if sessionState.dirty {
                    Circle()
                        .fill(EditingTool.radio.logoAccentColor)
                        .frame(width: 5, height: 5)
                }
            }
            .frame(maxWidth: WorkspaceHeader.logoWidth, alignment: .leading)
            .help(radio.sessionURL?.path ?? name)
        }
    }
}

@MainActor
private struct RadioHeaderStatus: View {
    @ObservedObject var radio: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock
    @ObservedObject var markerSignal: RadioSceneStationSignal

    var body: some View {
        let onCount = radio.settings.transmitters.filter(\.enabled).count
        if clock.recording {
            HStack(spacing: 5) {
                Circle().fill(Color.red).frame(width: 6, height: 6)
                Text(String(format: L("REC %.1f s · %@"), clock.recordingSeconds, clock.recordingName))
                    .monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(Color.red.opacity(0.9))
            .lineLimit(1)
        } else if clock.playing {
            Text(String(format: L("ON %d/%d TX · %@ · DSP %.1f ms"),
                        onCount, RadioSceneSettings.transmitterSlots, radio.monitorLabel, clock.processingMS))
                .font(.caption).monospacedDigit()
                .foregroundStyle(EditingTool.radio.logoAccentColor)
                .lineLimit(1)
        } else {
            Text(String(format: L("%d TX / %d RX · Shared RF"), RadioSceneSettings.transmitterSlots, radio.settings.receivers.count))
                .font(.caption)
                .foregroundStyle(EditingTool.radio.logoAccentColor)
                .lineLimit(1)
        }
    }
}

@MainActor
private struct RadioHeaderRecordButton: View {
    @ObservedObject var radio: RadioSceneModel
    @ObservedObject var clock: RadioSceneClock

    var body: some View {
        if clock.recording {
            Button {
                radio.toggleRecording()
            } label: {
                VStack(spacing: 4) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.white).frame(width: 7, height: 7)
                        Text(L("Stop REC"))
                            .font(.system(size: 12.5, weight: .bold))
                    }
                    Text(String(format: "%02d:%02d", Int(clock.recordingSeconds) / 60, Int(clock.recordingSeconds) % 60))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced)).monospacedDigit()
                }
                .foregroundStyle(.white)
                .frame(width: WorkspaceHeader.actionWidth, height: WorkspaceHeader.actionHeight)
                .background(Color.red.opacity(0.88))
            }
            .buttonStyle(.plain)
            .help(L("Stop WAV recording and save file"))
        } else {
            Button {
                radio.toggleRecording()
            } label: {
                Text(L("Record WAV…"))
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: WorkspaceHeader.actionWidth, height: WorkspaceHeader.actionHeight)
            }
            .buttonStyle(HeaderImageButtonStyle())
            .disabled(radio.settings.receivers.isEmpty)
            .help(L("Record monitored stereo output to a 48 kHz WAV file"))
        }
    }
}
