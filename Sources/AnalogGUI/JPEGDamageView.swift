import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

struct JPEGDamageView: View {
    @ObservedObject var damage: JPEGDamageModel
    let busy: Bool
    let paste: () -> Void
    let drop: ([NSItemProvider]) -> Void
    @FocusState private var watermarkFocused: Bool
    private let accent = DamageForumPalette.link

    var body: some View {
        DamageWorkspace(accent: accent) {
            DamageMonitor(mediaType: .image, accent: accent, drop: drop) {
                preview
            } footer: {
                Text(L("Drag the divider to compare before and after"))
                    .font(.caption)
                    .foregroundStyle(DamageForumPalette.ink)
                    .opacity(damage.copy == nil ? 0 : 1)
                    .accessibilityHidden(damage.copy == nil)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 28)
            }
        } console: {
            DamageConsole(presetTitle: "Repost presets",
                          preset: JPEGDamagePreset.allCases.first(where: damage.isSelected),
                          selectPreset: damage.select,
                          generationTitle: "Repost generation", generationLabel: "Generation %d",
                          generations: JPEGDamageRenderer.generations,
                          generation: $damage.generation, inputSize: inputSize,
                          outputSize: outputSize, outputBytes: damage.rendering ? nil : damage.copy?.jpeg.count,
                          exportTitle: "Export JPEG…", canExport: damage.canExport, export: damage.export) {
                if damage.rendering {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(L("Recompressing JPEG…")).font(.caption)
                    }
                }
            }
        } modules: {
            DamageModule(title: "Compression") {
                HStack(alignment: .top, spacing: 20) {
                    DamageSlider("JPEG quality", value: $damage.settings.quality, in: 1...100, suffix: "%")
                    DamageSlider("Retained dimensions", value: $damage.settings.scalePercent, in: 50...100, suffix: "%")
                }
            }
            DamageModule(title: "Picture") {
                Toggle(L("Legacy Android green drift"), isOn: $damage.settings.greenDrift)
                TextField(L("Watermark (optional)"), text: $damage.settings.watermark)
                    .textFieldStyle(.plain)
                    .focused($watermarkFocused)
                    .padding(.horizontal, 7)
                    .frame(height: 26)
                    .background(.white)
                    .overlay {
                        Rectangle().strokeBorder(watermarkFocused ? accent : DamageForumPalette.rule)
                            .allowsHitTesting(false)
                    }
            }
        }
        .disabled(busy)
    }

    @ViewBuilder private var preview: some View {
        if let original = damage.original, let copy = damage.copy {
            let size = NSSize(width: copy.image.width, height: copy.image.height)
            let image = NSImage(cgImage: copy.image, size: size)
            VStack(spacing: 0) {
                HStack {
                    Text(L("Original"))
                    Spacer()
                    Text(L("Processed"))
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(DamageForumPalette.row)
                Rectangle().fill(DamageForumPalette.rule).frame(height: 1)
                ComparisonView(before: original, after: image, pasteImage: paste,
                               pasteEnabled: !busy, showsLabels: false)
                    .foregroundStyle(.white)
                    .padding(8)
            }
        } else if let original = damage.original {
            Image(nsImage: original).resizable().scaledToFit().padding(8)
        } else {
            DamageDropHint(icon: "photo.badge.plus", message: "Drop an image here, or press ⌘V to paste")
        }
    }

    private var inputSize: String? {
        damage.original.map { "\(Int($0.size.width)) × \(Int($0.size.height)) px" }
    }

    private var outputSize: String? {
        guard !damage.rendering, let copy = damage.copy else { return nil }
        return "\(copy.image.width) × \(copy.image.height) px"
    }
}

struct JPEGDamageStatus: View {
    @ObservedObject var damage: JPEGDamageModel

    var body: some View {
        HStack(spacing: 6) {
            if damage.rendering { ProgressView().controlSize(.small) }
            Text(damage.status).lineLimit(1).help(damage.status)
        }.font(.caption).foregroundStyle(.secondary)
    }
}
