import SwiftUI

enum DamageHandsetPalette {
    static let ink = rgb(0x172d46)
    static let value = rgb(0x1d4e86)
    static let accent = rgb(0x286bb3)
    static let seam = rgb(0x7c99b3)
    static let frame = rgb(0x253f5d)
    static let panel = LinearGradient(colors: [rgb(0xf5faff), rgb(0xd2e1ee)],
                                      startPoint: .top, endPoint: .bottom)
    static let bezel = LinearGradient(colors: [rgb(0xd4e2ef), rgb(0x819ab5), rgb(0x3b5673)],
                                      startPoint: .top, endPoint: .bottom)
    static let idleScreen = LinearGradient(colors: [rgb(0x233b58), rgb(0x101a29)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
    static let title = gloss(0x4f739a, 0x375d88, 0x284c75, 0x1b385a)
    static let silverKey = gloss(0xf9fcff, 0xdfeaf5, 0xbdcfe2, 0xd4e2ef)
    static let blueKey = gloss(0x407fbe, 0x2b65a2, 0x154d89, 0x1c5d9f)

    private static func gloss(_ top: UInt32, _ shine: UInt32, _ shade: UInt32, _ bottom: UInt32) -> LinearGradient {
        LinearGradient(stops: [
            .init(color: rgb(top), location: 0),
            .init(color: rgb(shine), location: 0.48),
            .init(color: rgb(shade), location: 0.5),
            .init(color: rgb(bottom), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255)
    }
}

struct DamageHandsetTitle: View {
    let title: String
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 7) {
            if let icon {
                Image(systemName: icon)
                    .foregroundStyle(Color(red: 0.79, green: 0.9, blue: 1))
                    .accessibilityHidden(true)
            }
            Text(L(title))
                .accessibilityAddTraits(.isHeader)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 26)
        .background(DamageHandsetPalette.title)
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.36)).frame(height: 1).allowsHitTesting(false)
        }
    }
}

struct DamageHandsetPanel<Content: View>: View {
    let title: String
    var icon: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            DamageHandsetTitle(title: title, icon: icon)
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .foregroundStyle(DamageHandsetPalette.ink)
                .background(DamageHandsetPalette.panel)
                .environment(\.colorScheme, .light)
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay {
            RoundedRectangle(cornerRadius: 4).strokeBorder(DamageHandsetPalette.seam)
                .allowsHitTesting(false)
        }
    }
}

struct DamageHandsetKeyStyle: ButtonStyle {
    var selected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 3)
        configuration.label
            .foregroundStyle(selected ? .white : DamageHandsetPalette.ink)
            .background(selected ? DamageHandsetPalette.blueKey : DamageHandsetPalette.silverKey, in: shape)
            .overlay {
                shape.strokeBorder(selected ? DamageHandsetPalette.frame : DamageHandsetPalette.seam)
                    .allowsHitTesting(false)
            }
            .overlay {
                shape.strokeBorder(.white.opacity(selected ? 0.28 : 0.78))
                    .padding(1)
                    .allowsHitTesting(false)
            }
            .overlay {
                if configuration.isPressed {
                    shape.fill(.black.opacity(0.14)).allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.55)
    }
}
