import SwiftUI

enum DamageForumPalette {
    static let page = Color(red: 0.97, green: 0.98, blue: 1)
    static let heading = Color(red: 0.85, green: 0.89, blue: 0.96)
    static let row = Color(red: 0.94, green: 0.96, blue: 1)
    static let rule = Color(red: 0.68, green: 0.75, blue: 0.86)
    static let ink = Color(red: 0.13, green: 0.18, blue: 0.27)
    static let link = Color(red: 0.06, green: 0.25, blue: 0.62)
    static let selected = Color(red: 0.17, green: 0.36, blue: 0.66)
}

struct DamageForumPanel<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Text(L(title))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DamageForumPalette.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 28)
                .background(DamageForumPalette.heading)
            Rectangle().fill(DamageForumPalette.rule).frame(height: 1)
            content
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .foregroundStyle(DamageForumPalette.ink)
        }
        .background(.white)
        .overlay { Rectangle().strokeBorder(DamageForumPalette.rule).allowsHitTesting(false) }
        .environment(\.colorScheme, .light)
    }
}

struct DamageForumPageButtonStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? .white : DamageForumPalette.link)
            .background(selected ? DamageForumPalette.selected : .white)
            .overlay { Rectangle().strokeBorder(DamageForumPalette.rule).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .opacity(isEnabled && !configuration.isPressed ? 1 : 0.5)
    }
}

struct DamageForumFormButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(DamageForumPalette.ink)
            .background {
                LinearGradient(colors: configuration.isPressed ? [.white.opacity(0.65), .white] :
                    [.white, Color(white: 0.87)], startPoint: .top, endPoint: .bottom)
            }
            .overlay { Rectangle().strokeBorder(Color(white: 0.58)).allowsHitTesting(false) }
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.5)
    }
}
