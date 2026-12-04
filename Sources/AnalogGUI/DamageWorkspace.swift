import SwiftUI
import UniformTypeIdentifiers

enum DamageAppearance {
    case forum, handset
}

private struct DamageAppearanceKey: EnvironmentKey {
    static let defaultValue = DamageAppearance.forum
}

extension EnvironmentValues {
    var damageAppearance: DamageAppearance {
        get { self[DamageAppearanceKey.self] }
        set { self[DamageAppearanceKey.self] = newValue }
    }
}

struct DamageWorkspace<Monitor: View, Console: View, Modules: View>: View {
    let accent: Color
    @ViewBuilder var monitor: Monitor
    @ViewBuilder var console: Console
    @ViewBuilder var modules: Modules
    @Environment(\.damageAppearance) private var appearance

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 16) {
                    monitor.frame(maxWidth: .infinity)
                    console.frame(width: 350)
                }
                .frame(height: 460)

                HStack(alignment: .top, spacing: 16) {
                    modules
                }
            }
            .padding(.horizontal, appearance == .forum ? 12 : 6)
            .padding(.top, appearance == .forum ? 12 : 0)
            .padding(.bottom, appearance == .forum ? 12 : 8)
        }
        .background {
            if appearance == .forum {
                Rectangle().fill(DamageForumPalette.page)
                    .overlay { Rectangle().strokeBorder(DamageForumPalette.rule).allowsHitTesting(false) }
            }
        }
        .padding(.horizontal, appearance == .forum ? 0 : -6)
        .tint(accent)
    }
}

struct DamageMonitor<Preview: View, Footer: View>: View {
    let mediaType: UTType
    let accent: Color
    let drop: ([NSItemProvider]) -> Void
    @ViewBuilder var preview: Preview
    @ViewBuilder var footer: Footer
    @Environment(\.damageAppearance) private var appearance
    @State private var dropTarget = false

    var body: some View {
        if appearance == .handset {
            VStack(spacing: 5) {
                DamageHandsetTitle(title: "Video preview", icon: "film")
                screen
                footer
            }
            .padding(8)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(DamageHandsetPalette.bezel)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(.white.opacity(0.44))
                    }
            }
        } else {
            DamageForumPanel(title: "Image comparison") {
                VStack(spacing: 0) {
                    screen.padding(8)
                    Rectangle().fill(DamageForumPalette.rule).frame(height: 1)
                    footer.background(DamageForumPalette.row)
                }
            }
        }
    }

    private var screen: some View {
        ZStack {
            Rectangle().fill(appearance == .handset ? .black : DamageForumPalette.page)
            preview
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .overlay {
            Rectangle().strokeBorder(appearance == .handset ? DamageHandsetPalette.frame : DamageForumPalette.rule)
                .allowsHitTesting(false)
        }
        .overlay {
            if dropTarget {
                Rectangle().strokeBorder(accent, lineWidth: 2).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL, mediaType], isTargeted: $dropTarget) { providers in
            drop(providers)
            return true
        }
    }
}

struct DamageDropHint: View {
    let icon: String
    let message: String
    @Environment(\.damageAppearance) private var appearance

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .accessibilityHidden(true)
            Text(L(message))
                .font(.callout)
                .multilineTextAlignment(.center)
        }
        .padding(16)
        .foregroundStyle(appearance == .handset ? .white.opacity(0.65) : DamageForumPalette.link)
    }
}

struct DamageConsole<Preset: CaseIterable & Hashable & RawRepresentable, Progress: View>: View
where Preset.RawValue == String {
    let presetTitle: String
    let preset: Preset?
    let selectPreset: (Preset) -> Void
    let generationTitle: String
    let generationLabel: String
    let generations: ClosedRange<Int>
    @Binding var generation: Int
    let inputSize: String?
    let outputSize: String?
    let outputBytes: Int?
    let exportTitle: String
    let canExport: Bool
    let export: () -> Void
    @ViewBuilder var progress: Progress
    @Environment(\.damageAppearance) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            presetSelector

            selector(generationTitle, icon: "arrow.triangle.2.circlepath") {
                DamageButtonRow(options: Array(generations), selection: generation,
                                height: appearance == .handset ? 36 : 28, title: generationTitle, monospaced: true,
                                label: { String(format: "%02d", $0) },
                                spokenLabel: { String(format: L(generationLabel), $0) },
                                select: { generation = $0 })
            }

            DamageModule(title: "Output", icon: "doc.text") {
                outputTable
                progress
            }
            .frame(maxHeight: .infinity)

            exportButton
        }
    }

    @ViewBuilder private var presetSelector: some View {
        if appearance == .handset {
            selector(presetTitle, icon: "list.bullet") {
                DamageButtonRow(options: Array(Preset.allCases), selection: preset,
                                height: 48, title: presetTitle,
                                label: { L($0.rawValue) }, select: selectPreset)
            }
        } else {
            DamageForumPanel(title: presetTitle) {
                VStack(spacing: 0) {
                    ForEach(Array(Preset.allCases.enumerated()), id: \.element) { index, option in
                        let selected = preset == option
                        let stripe = index.isMultiple(of: 2) ? Color.white : DamageForumPalette.row
                        if index > 0 { metricDivider }
                        Button { selectPreset(option) } label: {
                            HStack {
                                Text(L(option.rawValue))
                                    .font(.system(size: 13, weight: selected ? .bold : .regular))
                                    .underline()
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .foregroundStyle(DamageForumPalette.link)
                            .background(selected ? DamageForumPalette.heading : stripe)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func selector<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        if appearance == .handset {
            DamageHandsetPanel(title: title, icon: icon) {
                content().padding(4)
            }
        } else {
            DamageForumPanel(title: title) {
                content().padding(8)
            }
        }
    }

    @ViewBuilder private var exportButton: some View {
        let button = Button(action: export) {
            Group {
                if appearance == .handset {
                    Label(L(exportTitle), systemImage: "square.and.arrow.up")
                } else {
                    Text(L(exportTitle))
                }
            }
            .font(.system(size: 13, weight: .medium))
            .frame(maxWidth: .infinity)
            .frame(height: appearance == .handset ? 48 : 34)
        }
        .disabled(!canExport)

        if appearance == .handset {
            button.buttonStyle(DamageHandsetKeyStyle(selected: true))
        } else {
            button.buttonStyle(DamageForumFormButtonStyle())
        }
    }

    private var outputTable: some View {
        VStack(spacing: 0) {
            readout("Input", value: inputSize)
                .frame(maxHeight: .infinity)
            metricDivider
            readout("Output dimensions", value: outputSize, highlight: true)
                .frame(maxHeight: .infinity)
            metricDivider
            readout("File size", value: outputBytes.map {
                ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)
            })
            .frame(maxHeight: .infinity)
        }
        .padding(.horizontal, appearance == .handset ? 12 : 0)
        .padding(.vertical, appearance == .handset ? 6 : 0)
        .background(appearance == .handset ? Color.white.opacity(0.48) : .white)
        .overlay {
            Rectangle().strokeBorder(appearance == .handset ? DamageHandsetPalette.seam : DamageForumPalette.rule)
                .allowsHitTesting(false)
        }
    }

    private func readout(_ title: String, value: String?, highlight: Bool = false) -> some View {
        let ink = appearance == .handset ? DamageHandsetPalette.ink : DamageForumPalette.ink
        let emphasis = appearance == .handset ? DamageHandsetPalette.value : DamageForumPalette.link
        return HStack(spacing: 8) {
            if appearance == .handset {
                Text(L(title)).foregroundStyle(ink)
            } else {
                Text(L(title))
                    .padding(.leading, 10)
                    .frame(width: 124, alignment: .leading)
                    .frame(maxHeight: .infinity)
                    .background(DamageForumPalette.row)
                    .overlay(alignment: .trailing) {
                        Rectangle().fill(DamageForumPalette.rule).frame(width: 1)
                    }
            }
            Spacer(minLength: 0)
            Text(value ?? "—")
                .font(.system(size: highlight ? 15 : 12, weight: .medium, design: .monospaced))
                .foregroundStyle(highlight && value != nil ? emphasis : ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.trailing, appearance == .handset ? 0 : 10)
        }
        .font(.system(size: 12, weight: .medium))
        .accessibilityElement(children: .combine)
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(appearance == .handset ? DamageHandsetPalette.seam.opacity(0.45) : DamageForumPalette.rule)
            .frame(height: 1)
    }
}

struct DamageButtonRow<Option: Hashable>: View {
    let options: [Option]
    let selection: Option?
    let height: CGFloat
    let title: String
    var monospaced = false
    let label: (Option) -> String
    var spokenLabel: ((Option) -> String)? = nil
    var available: (Option) -> Bool = { _ in true }
    let select: (Option) -> Void
    @Environment(\.damageAppearance) private var appearance

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                let enabled = available(option)
                let text = label(option)
                let description = spokenLabel?(option) ?? text
                let button = Button { select(option) } label: {
                    Text(text)
                        .font(.system(size: 13, weight: appearance == .forum && selected ? .bold : .medium,
                                      design: monospaced && appearance == .handset ? .monospaced : .default))
                        .underline(appearance == .forum && !selected)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .padding(.horizontal, monospaced ? 2 : 5)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                }
                .disabled(!enabled)
                .help(description)
                .accessibilityLabel(description)
                .accessibilityAddTraits(selected ? .isSelected : [])

                if appearance == .handset {
                    button.buttonStyle(DamageHandsetKeyStyle(selected: selected))
                } else {
                    button.buttonStyle(DamageForumPageButtonStyle(selected: selected))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L(title))
    }
}

struct DamageModule<Content: View>: View {
    let title: String
    var icon: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.damageAppearance) private var appearance

    var body: some View {
        if appearance == .handset {
            DamageHandsetPanel(title: title, icon: icon) {
                moduleContent.padding(.horizontal, 14).padding(.vertical, 10)
            }
        } else {
            DamageForumPanel(title: title) {
                moduleContent.padding(10)
            }
        }
    }

    private var moduleContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            content
        }
    }
}

struct DamageSlider: View {
    let title: String
    let value: Binding<Double>
    let range: ClosedRange<Double>
    let step: Double
    var suffix = ""
    var fractionalDigits = 2
    @Environment(\.damageAppearance) private var appearance

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double) {
        self.title = title
        self.value = value
        self.range = range
        self.step = step
    }

    init(_ title: String, value: Binding<Int>, in range: ClosedRange<Int>, step: Int = 1, suffix: String) {
        self.title = title
        self.value = Binding(get: { Double(value.wrappedValue) },
                             set: { value.wrappedValue = Int($0.rounded()) })
        self.range = Double(range.lowerBound)...Double(range.upperBound)
        self.step = Double(step)
        self.suffix = suffix
        fractionalDigits = 0
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(L(title))
                Spacer()
                Text(readout)
                    .fontDesign(.monospaced)
                    .foregroundStyle(appearance == .handset ? DamageHandsetPalette.value : DamageForumPalette.link)
            }
            .font(.system(size: 12))
            .accessibilityHidden(true)

            Slider(value: value, in: range, step: step)
                .accessibilityLabel(L(title))
                .accessibilityValue(readout)
        }
    }

    private var readout: String {
        value.wrappedValue.formatted(.number.precision(.fractionLength(fractionalDigits))) + suffix
    }
}
