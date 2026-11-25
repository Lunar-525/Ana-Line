import SwiftUI
import AppKit
import AnalogImaging

/// Cable controls share the lower rack's height; the column scrolls independently.
struct TVCableColumn: View {
    @ObservedObject var model: PreviewModel
    @State private var addedSourceID: UUID?
    private var settings: TVCableSettings { model.cableSettings }
    private var bypassed: Bool { settings.kind == .off }
    private var accent: Color { Color(red: 0.82, green: 0.7, blue: 0.36) }

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("CABLE / SIGNAL PATH"))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer(minLength: 4)
                    Button { model.cableGPUEnabled.toggle() } label: {
                        Text(model.cableGPUEnabled ? "GPU" : "CPU")
                            .font(.system(size: 8, weight: .semibold, design: .monospaced))
                            .foregroundStyle(model.cableGPUEnabled ? .green : .white.opacity(0.5))
                            .padding(.horizontal, 5).frame(height: 16)
                            .background(Color.white.opacity(0.05))
                            .overlay(Rectangle().stroke(model.cableGPUEnabled
                                ? Color.green.opacity(0.6) : Color.white.opacity(0.14), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .help("Metal cable path; falls back to CPU when unavailable")
                    Text(L(settings.connectionStatus.title))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(statusColor)
                        .fixedSize()
                }
                .foregroundStyle(.white.opacity(0.8))
                cabinet
                condition
                interference
            }
            .padding(.bottom, 6)
            .padding(.trailing, 3)
        }
        .frame(maxWidth: .infinity, maxHeight: 370, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    private var statusColor: Color {
        switch settings.connectionStatus {
        case .bypassed: return .white.opacity(0.55)
        case .connected: return .green
        case .partial, .disconnected: return .orange
        }
    }

    private var cabinet: some View {
        VStack(alignment: .leading, spacing: 8) {
            moduleHeader("A · CABLE CABINET")
            HStack(spacing: 3) {
                ForEach(TVCableSettings.Kind.allCases, id: \.self) { kind in
                    Button { select(kind) } label: {
                        Text(L(kind.shortTitle))
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .foregroundStyle(kind == settings.kind ? .white : .white.opacity(0.7))
                            .frame(maxWidth: .infinity).frame(height: 26)
                            .background(kind == settings.kind ? accent.opacity(0.22) : Color.white.opacity(0.035))
                            .overlay(Rectangle().stroke(kind == settings.kind ? accent : Color.white.opacity(0.15),
                                lineWidth: kind == settings.kind ? 1 : 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L(kind.title))
                    .accessibilityAddTraits(kind == settings.kind ? [.isSelected] : [])
                    .help(L(kind.title))
                }
            }
            .disabled(model.busy)
            TVCableDiagram(settings: settings)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 23).padding(.vertical, 10)
        .background(TVRackHousing(finish: .filter))
    }

    private var condition: some View {
        VStack(alignment: .leading, spacing: 8) {
            moduleHeader("B · CABLE CONDITION")
            if bypassed {
                Text(L("Cable is bypassed. Connector settings are retained."))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 6)], spacing: 6) {
                    cableCard
                    ForEach(0..<settings.kind.lineCount, id: \.self) { index in
                        lineCard(index)
                    }
                }
                .disabled(model.busy)
                Text(L("Z: impedance · H: health · T: tightness"))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 23).padding(.vertical, 10)
        .background(TVRackHousing(finish: .transmitter))
    }

    private var cableCard: some View {
        VStack(spacing: 6) {
            Text(L("Cable"))
                .font(.system(size: 11, weight: .semibold))
                .frame(height: 22)
            HStack(spacing: 4) {
                fader("Z", name: "Cable impedance", value: binding(\.cableImpedance),
                    range: 50...100, initial: 75, unit: "Ω")
                fader("H", name: "Cable health", value: binding(\.cableHealth),
                    range: 0...1, initial: 1, unit: "%", percent: true)
            }
        }
        .padding(6).frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.04))
    }

    private func lineCard(_ index: Int) -> some View {
        let name = settings.kind.lineNames[index]
        let line = settings.lines[index]
        return VStack(spacing: 6) {
            HStack(spacing: 3) {
                Circle().fill(TVCableDiagram.lineColor(name)).frame(width: 5, height: 5)
                    .accessibilityHidden(true)
                Text(name).font(.system(size: 10, weight: .semibold))
                Spacer(minLength: 0)
                Button { lineBinding(index, \.connected).wrappedValue.toggle() } label: {
                    Text(L(line.connected ? "Connected" : "Open circuit"))
                        .font(.system(size: 10))
                        .foregroundStyle(line.connected ? .white.opacity(0.8) : .orange)
                        .frame(minHeight: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(name) · \(L("Connector"))")
                .accessibilityValue(L(line.connected ? "Connected" : "Open circuit"))
                .help(L(line.connected ? "Click to unplug this line" : "Click to connect this line"))
            }
            HStack(spacing: 4) {
                fader("Z", name: "Connector impedance", context: name,
                    value: lineBinding(index, \.connectorImpedance), range: 50...100, initial: 75, unit: "Ω")
                fader("H", name: "Connector health", context: name,
                    value: lineBinding(index, \.connectorHealth), range: 0...1, initial: 1, unit: "%", percent: true)
                fader("T", name: "Connector tightness", context: name,
                    value: lineBinding(index, \.tightness), range: 0...1, initial: 1, unit: "%", percent: true)
            }
        }
        .padding(6).frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.04))
    }

    private func fader(_ symbol: String, name: String, context: String = "",
                       value: Binding<Double>, range: ClosedRange<Double>,
                       initial: Double, unit: String, percent: Bool = false) -> some View {
        TVCableFader(symbol: symbol, name: context.isEmpty ? L(name) : "\(context) · \(L(name))",
            value: value, range: range, initial: initial, unit: unit, percent: percent)
    }

    private var interference: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                moduleHeader("C · INTERFERENCE")
                Spacer(minLength: 2)
                Menu {
                    ForEach(TVCableSettings.Interference.Kind.allCases, id: \.self) { kind in
                        Button(L(kind.title)) { addInterference(kind) }
                    }
                } label: {
                    Label(L("Add"), systemImage: "plus")
                        .font(.system(size: 11, weight: .medium))
                }
                .menuStyle(.borderlessButton).fixedSize()
                .disabled(bypassed || model.busy)
                .accessibilityLabel(L("Add interference source"))
            }
            if bypassed {
                Text(L("Interference is bypassed. Select a cable to enable these sources."))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if settings.interferences.isEmpty {
                Text(L("No interference sources."))
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    .frame(minHeight: 36)
            } else {
                Text(String(format: L("%d sources · scroll horizontally"), settings.interferences.count))
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(settings.interferences) { source in
                                interferenceCard(source).id(source.id)
                            }
                        }
                        .padding(.vertical, 4).padding(.bottom, 10)
                    }
                    .frame(height: 126)
                    .onChange(of: settings.interferences.map(\.id)) { ids in
                        guard let id = addedSourceID, ids.contains(id) else { return }
                        withAnimation { proxy.scrollTo(id, anchor: .trailing) }
                        addedSourceID = nil
                    }
                    // The first source creates this scroll view after the list changes.
                    .onAppear {
                        if let id = addedSourceID {
                            proxy.scrollTo(id, anchor: .trailing)
                            addedSourceID = nil
                        }
                    }
                }
                .disabled(bypassed || model.busy)
                .opacity(bypassed ? 0.45 : 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 23).padding(.vertical, 10)
        .background(TVRackHousing(finish: .encoder))
    }

    private func interferenceCard(_ source: TVCableSettings.Interference) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                Toggle(L(source.kind.title), isOn: interferenceBinding(source, \.enabled))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Button { removeInterference(source.id) } label: {
                    Image(systemName: "minus.circle").frame(width: 22, height: 22)
                }
                .buttonStyle(.plain).foregroundStyle(.orange)
                .accessibilityLabel("\(L("Remove interference source")) · \(L(source.kind.title))")
                .help(L("Remove interference source"))
            }
            HStack(spacing: 8) {
                TVRotaryParameter(name: "Interference intensity", value: floatInterferenceBinding(source, \.intensity),
                    range: 0...1, initial: 0.5, step: 0.01, digits: 0, percent: true,
                    active: source.enabled, horizontal: true, labelFontSize: 10)
                TVRotaryParameter(name: "Distance", value: floatInterferenceBinding(source, \.distance),
                    range: 0...1, initial: 0.3, step: 0.01, digits: 0, percent: true,
                    active: source.enabled, horizontal: true, labelFontSize: 10)
                    .help(L("Relative distance: 0% is nearest; 100% is farthest."))
            }
        }
        .padding(8).frame(width: 230)
        .background(Color.white.opacity(0.045))
    }

    private func moduleHeader(_ title: String) -> some View {
        Text(L(title))
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.85))
    }

    private func select(_ kind: TVCableSettings.Kind) {
        var value = model.cableSettings
        value.kind = kind
        model.cableSettings = value
    }

    private func binding(_ path: WritableKeyPath<TVCableSettings, Double>) -> Binding<Double> {
        Binding(get: { model.cableSettings[keyPath: path] }, set: { value in
            var settings = model.cableSettings
            settings[keyPath: path] = value
            settings.normalize()
            model.cableSettings = settings
        })
    }

    private func lineBinding<T>(_ index: Int,
                                _ path: WritableKeyPath<TVCableSettings.Line, T>) -> Binding<T> {
        // A type change can leave a retiring SwiftUI control alive for one update.
        let kind = settings.kind
        return Binding(get: {
            guard model.cableSettings.kind == kind, model.cableSettings.lines.indices.contains(index) else {
                return TVCableSettings.Line()[keyPath: path]
            }
            return model.cableSettings.lines[index][keyPath: path]
        }, set: { value in
            var settings = model.cableSettings
            guard settings.kind == kind, settings.lines.indices.contains(index) else { return }
            settings.lines[index][keyPath: path] = value
            settings.normalize()
            model.cableSettings = settings
        })
    }

    private func interferenceBinding<T>(_ source: TVCableSettings.Interference,
                                        _ path: WritableKeyPath<TVCableSettings.Interference, T>) -> Binding<T> {
        Binding(get: {
            model.cableSettings.interferences.first { $0.id == source.id }?[keyPath: path]
                ?? source[keyPath: path]
        }, set: { value in
            var settings = model.cableSettings
            guard let index = settings.interferences.firstIndex(where: { $0.id == source.id }) else { return }
            settings.interferences[index][keyPath: path] = value
            settings.normalize()
            model.cableSettings = settings
        })
    }

    private func floatInterferenceBinding(_ source: TVCableSettings.Interference,
                                          _ path: WritableKeyPath<TVCableSettings.Interference, Double>) -> Binding<Float> {
        let value = interferenceBinding(source, path)
        return Binding(get: { Float(value.wrappedValue) }, set: { value.wrappedValue = Double($0) })
    }

    private func addInterference(_ kind: TVCableSettings.Interference.Kind) {
        var settings = model.cableSettings
        let source = TVCableSettings.Interference(kind: kind)
        addedSourceID = source.id
        settings.interferences.append(source)
        model.cableSettings = settings
    }

    private func removeInterference(_ id: UUID) {
        var settings = model.cableSettings
        settings.interferences.removeAll { $0.id == id }
        model.cableSettings = settings
    }
}

struct TVCableFader: View {
    let symbol: String
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let initial: Double
    let unit: String
    var percent = false
    private var floatValue: Binding<Float> {
        Binding(get: { Float(value) }, set: { value = Double($0) })
    }

    var body: some View {
        VStack(spacing: 3) {
            TVSegmentValue(value: floatValue,
                range: Float(range.lowerBound)...Float(range.upperBound), digits: 0,
                percent: percent, label: "\(name) · \(unit)")
            TVNativeCableFader(value: $value, range: range, initial: initial,
                step: percent ? 0.01 : 1, label: name, unit: unit, percent: percent)
                .frame(width: 28, height: 62)
            Text("\(symbol) · \(unit)")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .help("\(name) · \(unit)\n\(L("Scroll or drag to adjust · Shift for fine control · double-click to reset"))")
    }
}

/// Native slider supplies focus, keyboard navigation and a real accessibility slider.
struct TVNativeCableFader: NSViewRepresentable {
    @Environment(\.isEnabled) private var enabled
    @Binding var value: Double
    let range: ClosedRange<Double>
    let initial: Double
    let step: Double
    let label: String
    let unit: String
    let percent: Bool

    final class Fader: NSSlider {
        var reset = 75.0, increment = 1.0
        var wheelRemainder = 0.0
        var percent = false
        var unit = ""

        func setPosition(_ next: Double) {
            guard isEnabled, next.isFinite else { return }
            let clipped = min(maxValue, max(minValue, next))
            guard doubleValue != clipped else { return }
            doubleValue = clipped
            sendAction(action, to: target)
        }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard isEnabled else { return }
            window?.makeFirstResponder(self)
            wheelRemainder = 0
            if event.clickCount == 2 { setPosition(reset) }
            else { super.mouseDown(with: event) }
        }
        override func scrollWheel(with event: NSEvent) {
            guard isEnabled else { super.scrollWheel(with: event); return }
            guard event.momentumPhase.isEmpty else { return }
            if event.phase.contains(.began) { wheelRemainder = 0 }
            let axis = event.scrollingDeltaY != 0 ? event.scrollingDeltaY :
                (event.modifierFlags.contains(.shift) ? event.scrollingDeltaX : 0)
            let delta = Double(axis) * (event.isDirectionInvertedFromDevice ? -1 : 1)
            wheelRemainder += delta / (event.hasPreciseScrollingDeltas ? 8 : 1)
            let steps = wheelRemainder.rounded(.towardZero)
            wheelRemainder -= steps
            setPosition(doubleValue + steps * increment * (event.modifierFlags.contains(.shift) ? 0.1 : 1))
        }
        override func keyDown(with event: NSEvent) {
            let fine = event.modifierFlags.contains(.shift) ? 0.1 : 1.0
            switch event.keyCode {
            case 126, 124: setPosition(doubleValue + increment * fine)
            case 125, 123: setPosition(doubleValue - increment * fine)
            case 115: setPosition(reset)
            default: super.keyDown(with: event)
            }
        }
        override func accessibilityValueDescription() -> String? {
            String(format: "%.0f %@", doubleValue * (percent ? 100 : 1), unit)
        }
        override func accessibilityPerformIncrement() -> Bool {
            setPosition(doubleValue + increment); return isEnabled
        }
        override func accessibilityPerformDecrement() -> Bool {
            setPosition(doubleValue - increment); return isEnabled
        }
    }
    @MainActor final class Coordinator: NSObject {
        var binding: Binding<Double>
        init(_ binding: Binding<Double>) { self.binding = binding }
        @objc func change(_ slider: Fader) { binding.wrappedValue = slider.doubleValue }
    }
    func makeCoordinator() -> Coordinator { Coordinator($value) }
    func makeNSView(context: Context) -> Fader {
        let slider = Fader()
        slider.target = context.coordinator; slider.action = #selector(Coordinator.change(_:))
        slider.isContinuous = true
        slider.isVertical = true
        slider.controlSize = .small
        slider.setAccessibilityHelp(L("Scroll or drag to adjust · Shift for fine control · double-click to reset"))
        return slider
    }
    func updateNSView(_ slider: Fader, context: Context) {
        context.coordinator.binding = $value
        slider.minValue = range.lowerBound; slider.maxValue = range.upperBound
        slider.doubleValue = value; slider.reset = initial; slider.increment = step
        slider.isEnabled = enabled; slider.percent = percent; slider.unit = unit
        slider.setAccessibilityLabel(label)
    }
}

extension TVCableSettings {
    enum ConnectionStatus {
        case bypassed, connected, partial, disconnected
        var title: String {
            switch self {
            case .bypassed: return "Bypass"
            case .connected: return "Connected"
            case .partial: return "Partial connection"
            case .disconnected: return "Disconnected"
            }
        }
    }
    var connectionStatus: ConnectionStatus {
        guard kind != .off else { return .bypassed }
        guard lines.first?.connected == true else { return .disconnected }
        return lines.prefix(kind.lineCount).allSatisfy(\.connected) ? .connected : .partial
    }
}

struct TVCableDiagram: View {
    let settings: TVCableSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("Receiver output"))
                Spacer(minLength: 4)
                Text(L("CRT input"))
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
            if settings.kind == .off {
                Text(L("Bypass"))
                    .font(.system(size: 11))
                    .frame(maxWidth: .infinity, minHeight: 26)
            } else {
                ForEach(Array(settings.kind.lineNames.enumerated()), id: \.offset) { index, name in
                    let line = settings.lines[index]
                    HStack(spacing: 6) {
                        Circle().fill(Self.lineColor(name)).frame(width: 5, height: 5)
                        Text(name).frame(width: 30, alignment: .leading)
                        Rectangle().fill(Self.lineColor(name).opacity(line.connected ? 0.8 : 0.2))
                            .frame(maxWidth: .infinity).frame(height: 2)
                            .overlay {
                                if !line.connected {
                                    Image(systemName: "xmark").foregroundStyle(.orange)
                                        .padding(.horizontal, 4).background(Color(white: 0.10))
                                }
                            }
                        Text(line.connected ? String(format: "%.0f Ω", line.connectorImpedance) : L("Open circuit"))
                            .lineLimit(1).minimumScaleFactor(0.85)
                            .frame(width: 54, alignment: .trailing)
                            .foregroundStyle(line.connected ? .white.opacity(0.8) : .orange)
                    }
                    .font(.system(size: 10, weight: .medium))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(name) · \(L("Connector impedance"))")
                    .accessibilityValue(line.connected ? String(format: "%.0f Ω", line.connectorImpedance) : L("Open circuit"))
                }
                HStack {
                    Text("\(L("Cable impedance")): \(Int(settings.cableImpedance.rounded())) Ω")
                    Spacer(minLength: 0)
                    let count = settings.interferences.filter(\.enabled).count
                    if count > 0 {
                        Text(String(format: L("%d active sources"), count)).foregroundStyle(.orange)
                    }
                }
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.10)))
    }

    static func lineColor(_ name: String) -> Color {
        switch name {
        case "Y": return Color(red: 0.35, green: 0.9, blue: 0.45)
        case "Pb": return Color(red: 0.35, green: 0.55, blue: 1)
        case "Pr": return Color(red: 1, green: 0.35, blue: 0.35)
        case "C": return Color(red: 0.3, green: 0.85, blue: 0.95)
        default: return Color(red: 0.95, green: 0.82, blue: 0.35)
        }
    }
}
