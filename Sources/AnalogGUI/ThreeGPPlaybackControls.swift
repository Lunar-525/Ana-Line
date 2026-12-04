import SwiftUI

struct ThreeGPPlaybackControls: View {
    @ObservedObject var damage: ThreeGPDamageModel
    @ObservedObject private var playback: ThreeGPPlayback
    @State private var dragging = false
    private let accent = DamageHandsetPalette.accent

    init(damage: ThreeGPDamageModel) {
        self.damage = damage
        playback = damage.playback
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 10) {
                seekBar
                Text(timeLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(DamageHandsetPalette.ink)
                    .fixedSize()
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(DamageHandsetPalette.panel)

            HStack(spacing: 5) {
                transportButton(playback.playing ? "Pause" : "Play",
                                icon: playback.playing ? "pause.fill" : "play.fill",
                                action: damage.togglePlayback)
                DamageButtonRow(options: [true, false], selection: damage.showingOriginal,
                                height: 38, title: "Preview source",
                                label: { $0 ? L("Original video") : "3GP" },
                                select: { damage.showingOriginal = $0 })
                transportButton(damage.muted ? "Unmute" : "Mute",
                                icon: damage.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") {
                    damage.muted.toggle()
                }
            }
        }
        .disabled(damage.sourceURL == nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Playback controls"))
        .onDisappear {
            if dragging {
                dragging = false
                damage.endScrubbing()
            }
        }
    }

    private var seekBar: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let track = CGRect(x: 0, y: size.height / 2 - 3, width: size.width, height: 6)
                context.fill(Path(track), with: .color(DamageHandsetPalette.frame.opacity(0.28)))
                for range in playback.buffered {
                    let left = fraction(range.lowerBound) * size.width
                    let right = fraction(range.upperBound) * size.width
                    let buffered = CGRect(x: left, y: track.minY, width: right - left, height: track.height)
                    context.fill(Path(buffered), with: .color(accent.opacity(0.6)))
                }
                let x = fraction(playback.position) * size.width
                let head = CGRect(x: min(max(0, x - 2), max(0, size.width - 4)),
                                  y: size.height / 2 - 8, width: 4, height: 16)
                context.fill(Path(head), with: .color(DamageHandsetPalette.frame))
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard geometry.size.width > 0, damage.sourceDuration > 0 else { return }
                    if !dragging {
                        dragging = true
                        damage.beginScrubbing()
                    }
                    damage.seek(to: seconds(at: value.location.x, width: geometry.size.width), prioritize: false)
                }
                .onEnded { value in
                    guard dragging else { return }
                    dragging = false
                    damage.seek(to: seconds(at: value.location.x, width: geometry.size.width))
                    damage.endScrubbing()
                })
            .focusable(damage.sourceDuration > 0)
            .onMoveCommand { direction in
                if direction == .left { damage.seek(to: playback.position - 5) }
                if direction == .right { damage.seek(to: playback.position + 5) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("Playback position"))
            .accessibilityValue("\(timeLabel) · \(bufferLabel)")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: damage.seek(to: playback.position + 5)
                case .decrement: damage.seek(to: playback.position - 5)
                @unknown default: break
                }
            }
            .help(bufferLabel)
        }
    }

    private var timeLabel: String {
        "\(timecode(playback.position)) / \(timecode(damage.sourceDuration))"
    }

    private var bufferLabel: String {
        let buffered = playback.buffered.reduce(0) { $0 + $1.upperBound - $1.lowerBound }
        return String(format: L("Buffered %.0f%%"), fraction(buffered) * 100)
    }

    private func fraction(_ seconds: Double) -> Double {
        guard damage.sourceDuration > 0 else { return 0 }
        return min(1, max(0, seconds / damage.sourceDuration))
    }

    private func seconds(at x: CGFloat, width: CGFloat) -> Double {
        min(1, max(0, x / width)) * damage.sourceDuration
    }

    private func timecode(_ time: Double) -> String {
        let seconds = max(0, Int(time))
        if damage.sourceDuration < 60 {
            let tenths = max(0, Int(time * 10))
            return String(format: "%02d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
        }
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func transportButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(L(label), systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 96, height: 38)
        }
        .buttonStyle(DamageHandsetKeyStyle())
        .help(L(label))
        .accessibilityLabel(L(label))
    }
}
