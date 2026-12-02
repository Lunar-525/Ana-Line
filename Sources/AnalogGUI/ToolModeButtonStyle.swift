import SwiftUI

/// A single moving surface keeps the active button's shadow continuous.
struct ToolModeSwitch: View {
    @Binding var selection: EditingTool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    /// Measured in the switch's own coordinate space. The highlight stays one
    /// stable view for every mode: a `matchedGeometryEffect` inside the tab
    /// buttons has to insert a new background and remove the old one in the
    /// same update, so the slide starts from a half-old/half-new pair and the
    /// selection visibly snaps instead of gliding.
    @State private var frames: [EditingTool: CGRect] = [:]

    private static let space = "tool-mode-switch"

    var body: some View {
        HStack(spacing: 0) {
            ForEach(EditingTool.allCases, id: \.self) { tool in
                Button {
                    if selection != tool { selection = tool }
                } label: {
                    Text(tool.rawValue)
                        .font(.system(size: 13, weight: .medium))
                        .fixedSize()
                        .padding(.horizontal, 13)
                        .frame(height: 48)
                }
                .buttonStyle(ToolModeButtonStyle())
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ToolFramePreferenceKey.self,
                            value: [tool: proxy.frame(in: .named(Self.space))]
                        )
                    }
                }
                .accessibilityAddTraits(selection == tool ? .isSelected : [])
            }
        }
        .coordinateSpace(name: Self.space)
        .background(alignment: .topLeading) {
            if let frame = frames[selection] {
                Rectangle()
                    .fill(selection.logoAccentColor)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                    .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
                    .allowsHitTesting(false)
            }
        }
        .background(Color.white)
        .onPreferenceChange(ToolFramePreferenceKey.self) { frames = $0 }
        .animation(reduceMotion ? nil : .timingCurve(0.22, 0.75, 0.25, 1, duration: 0.38), value: selection)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(L("Tool"))
    }
}

private struct ToolFramePreferenceKey: PreferenceKey {
    static let defaultValue: [EditingTool: CGRect] = [:]

    static func reduce(value: inout [EditingTool: CGRect], nextValue: () -> [EditingTool: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct ToolModeButtonStyle: ButtonStyle {

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.black)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.65 : 1)
    }
}

struct HeaderImageButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.black)
            .background {
                Rectangle().fill(
                    Color.white.shadow(.inner(color: .black.opacity(configuration.isPressed ? 0.4 : 0.25),
                                              radius: configuration.isPressed ? 6 : 4, x: 0, y: 2))
                )
            }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
    }
}
