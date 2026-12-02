import SwiftUI
import UniformTypeIdentifiers
import AnalogImaging

struct JPEGDamageView: View {
    @ObservedObject var damage: JPEGDamageModel
    let busy: Bool
    let paste: () -> Void
    let drop: ([NSItemProvider]) -> Void
    @State private var dropTarget = false
    private let accent = EditingTool.jpegDamage.logoAccentColor

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("JPEG Damage").font(.title.bold())
                    Spacer()
                    if let original = damage.original {
                        Text("\(Int(original.size.width)) × \(Int(original.size.height))")
                            .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                ZStack {
                    Color.black.opacity(0.65)
                    if let original = damage.original, let copy = damage.copy {
                        let image = NSImage(cgImage: copy.image, size: .init(width: copy.image.width, height: copy.image.height))
                        ComparisonView(before: original, after: image, pasteImage: paste, pasteEnabled: !busy)
                            .padding(10)
                    } else if let original = damage.original {
                        Image(nsImage: original).resizable().scaledToFit().padding(10)
                    } else {
                        Label(L("Drop an image here, or press ⌘V to paste"), systemImage: "photo.badge.plus")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay { if dropTarget { RoundedRectangle(cornerRadius: 8).stroke(accent, lineWidth: 2) } }
                .onDrop(of: [.fileURL, .image], isTargeted: $dropTarget) { providers in
                    drop(providers)
                    return true
                }
                generationSelector
            }
            VStack(alignment: .leading, spacing: 18) {
                Text(L("Repost presets")).font(.headline)
                VStack(spacing: 5) {
                    ForEach(JPEGDamagePreset.allCases, id: \.self) { preset in
                        let selected = damage.isSelected(preset)
                        Button { damage.select(preset) } label: {
                            HStack {
                                Text(L(preset.rawValue))
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? accent : .secondary)
                            }.padding(.horizontal, 12).frame(height: 34)
                                .background(.white.opacity(selected ? 0.12 : 0.045), in: RoundedRectangle(cornerRadius: 5))
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                Divider()
                Text(L("Per generation")).font(.headline)
                percentage("JPEG quality", \.quality, 1...100)
                percentage("Retained dimensions", \.scalePercent, 50...100)
                Toggle(L("Legacy Android green drift"), isOn: $damage.settings.greenDrift)
                TextField(L("Watermark (optional)"), text: $damage.settings.watermark)
                    .textFieldStyle(.roundedBorder)
                Spacer(minLength: 8)
                if let copy = damage.copy {
                    let bytes = ByteCountFormatter.string(fromByteCount: Int64(copy.jpeg.count), countStyle: .file)
                    Text(String(format: L("Generation %d"), copy.generation))
                        .font(.headline)
                    Text("\(copy.image.width) × \(copy.image.height) px  ·  \(bytes)")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Button { damage.export() } label: {
                    Label(L("Export JPEG…"), systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                }.controlSize(.large).buttonStyle(.borderedProminent).disabled(!damage.canExport)
            }
            .padding(18).frame(width: 272)
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
        }.disabled(busy).tint(accent)
    }

    private var generationSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Repost generation")).font(.headline)
            HStack(spacing: 4) {
                ForEach(JPEGDamageRenderer.generations, id: \.self) { pass in
                    let selected = pass == damage.generation
                    Button { damage.generation = pass } label: {
                        Text(String(format: "%02d", pass))
                            .font(.system(.body, design: .monospaced).weight(.medium))
                            .foregroundStyle(selected ? Color.black : Color.primary)
                            .frame(maxWidth: .infinity).frame(height: 32)
                            .background(selected ? accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(String(format: L("Generation %d"), pass))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func percentage(_ label: String, _ key: WritableKeyPath<JPEGDamageSettings, Int>, _ range: ClosedRange<Double>) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(L(label))
                Spacer()
                Text("\(damage.settings[keyPath: key])%").monospacedDigit().foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { Double(damage.settings[keyPath: key]) },
                                  set: { damage.settings[keyPath: key] = Int($0.rounded()) }),
                   in: range, step: 1)
                .accessibilityLabel(L(label))
        }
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
