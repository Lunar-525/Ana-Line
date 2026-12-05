import SwiftUI
import AnalogCore

/// Wideband 768 kHz RF observation window at one receiver's front end, centered
/// around that receiver's absolute tuning frequency (±384 kHz).
@MainActor
struct RadioSceneEnvironmentPanel: View {
    @ObservedObject var model: RadioSceneModel
    @State private var zoomIndex = 0
    @State private var panOffsetHz = 0.0
    static let zooms: [Double] = [1, 2, 4, 8]
    private var zoom: Double { Self.zooms[min(zoomIndex, Self.zooms.count - 1)] }
    private var span: Double { RadioSceneSettings.sampleRate / zoom }

    private var title: some View {
        Text(L("PANORAMA · 768k"))
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private var receiverTabs: some View {
        RadioDarkTabStrip(
            options: model.settings.receivers.map(\.id),
            selection: receiverSelection,
            label: { id in "RX\((model.settings.receivers.firstIndex { $0.id == id } ?? 0) + 1)" },
            height: 19
        )
        .frame(width: CGFloat(model.settings.receivers.count) * 26)
        .accessibilityLabel(L("Receiver feeding wideband panorama"))
    }

    private var zoomTabs: some View {
        RadioDarkTabStrip(
            options: Array(Self.zooms.indices),
            selection: $zoomIndex,
            label: { "×\(Int(Self.zooms[$0]))" },
            height: 19
        )
        .frame(width: 96)
        .accessibilityLabel(L("Panorama zoom"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if model.settings.receivers.count == 4 {
                HStack(spacing: 6) {
                    title
                    Spacer(minLength: 2)
                    zoomTabs
                }
                receiverTabs
            } else {
                HStack(spacing: 6) {
                    title
                    Spacer(minLength: 2)
                    if model.settings.receivers.count > 1 { receiverTabs }
                    zoomTabs
                }
            }

            if let id = model.environmentReceiverID {
                RadioEnvironmentSubheader(model: model, markerSignal: model.markerSignal, rxID: id, span: span, panOffsetHz: $panOffsetHz)
                RadioEnvironmentWaterfall(
                    model: model,
                    rxID: id,
                    display: model.rxDisplay(id),
                    span: span,
                    zoom: zoom,
                    panOffsetHz: $panOffsetHz
                )
                .frame(maxHeight: .infinity)
            } else {
                Text(L("Add an RX receiver to observe the shared RF panorama."))
                    .font(.system(size: 10))
                    .foregroundStyle(TVInstrumentPalette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            HStack(spacing: 6) {
                Text(L("T1–T16 Carriers")).foregroundStyle(TVInstrumentPalette.muted)
                Text(L("RX IF Passbands")).foregroundStyle(EditingTool.radio.logoAccentColor)
                Spacer(minLength: 2)
                Text(zoom > 1 ? L("Click tune · Drag pan") : L("Click peak or drag to tune"))
                    .foregroundStyle(TVPropagationPalette.muted)
            }
            .font(.system(size: 7, design: .monospaced))
            .lineLimit(1)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(RadioPanelSurface())
        .onChange(of: zoomIndex) { _ in clampPan() }
    }

    private var receiverSelection: Binding<UUID> {
        Binding(get: { model.environmentReceiverID ?? model.settings.receivers.first?.id ?? UUID() },
                set: { model.environmentRX = $0; panOffsetHz = 0 })
    }

    private func clampPan() {
        let half = span / 2
        let limit = RadioSceneSettings.sampleRate / 2
        panOffsetHz = min(limit - half, max(-limit + half, panOffsetHz))
    }
}

/// Observes `markerSignal` so receiver readout and out-of-window directional
/// station pills update immediately even while the scene is paused.
@MainActor
private struct RadioEnvironmentSubheader: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    let rxID: UUID
    let span: Double
    @Binding var panOffsetHz: Double

    var body: some View {
        if let index = model.settings.receivers.firstIndex(where: { $0.id == rxID }) {
            let rx = model.settings.receivers[index]
            let center = (model.rxDisplay(rxID).environmentHistory.spectrum?.centerHz ?? rx.tuningHz) + panOffsetHz
            let lower = center - span / 2
            let upper = center + span / 2
            let lowerStations = model.settings.transmitters.enumerated().filter { _, tx in
                model.isEffectivelyOnAir(tx) && tx.carrierHz < lower
            }
            let higherStations = model.settings.transmitters.enumerated().filter { _, tx in
                model.isEffectivelyOnAir(tx) && tx.carrierHz > upper
            }

            HStack(spacing: 4) {
                if let low = lowerStations.max(by: { $0.element.carrierHz < $1.element.carrierHz }) {
                    outOfBandPill(index: low.offset, tx: low.element, leading: true) {
                        panOffsetHz = 0
                        model.editRX(rxID) { $0.tuningHz = low.element.carrierHz }
                    }
                }

                Text(info(rx: rx, index: index + 1))
                    .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(TVInstrumentPalette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Spacer(minLength: 2)

                if let high = higherStations.min(by: { $0.element.carrierHz < $1.element.carrierHz }) {
                    outOfBandPill(index: high.offset, tx: high.element, leading: false) {
                        panOffsetHz = 0
                        model.editRX(rxID) { $0.tuningHz = high.element.carrierHz }
                    }
                }
            }
            .frame(height: 15)
        }
    }

    private func outOfBandPill(index: Int, tx: RadioSceneTX, leading: Bool, action: @escaping () -> Void) -> some View {
        let col = stationColor(index)
        let label = leading
            ? "◀ T\(index + 1) \(RadioFrequencyFormat.compactMHz(tx.carrierHz))M"
            : "T\(index + 1) \(RadioFrequencyFormat.compactMHz(tx.carrierHz))M ▶"
        return Button(action: action) {
            Text(label)
                .font(.system(size: 7, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(col)
                .padding(.horizontal, 4).padding(.vertical, 1.5)
                .background(col.opacity(0.15))
                .overlay(Rectangle().stroke(col.opacity(0.6), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .onHover { hovering in model.hover.stationID = hovering ? tx.id : nil }
        .help(L("Station outside ±384 kHz window — click to jump RX to its carrier"))
    }

    private func info(rx: RadioSceneRX, index: Int) -> String {
        let pos: String
        if model.settings.propagation.dimension == .twoD {
            pos = String(format: "(%.1f,%.1f)km", rx.positionKm, rx.positionYKm)
        } else {
            pos = String(format: "%.1fkm", rx.positionKm)
        }
        return "RX\(index) · \(rx.enabled ? L("ON") : L("OFF")) · \(pos) · \(RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3)) · \(rx.mode.rawValue)"
    }
}

@MainActor
private struct RadioEnvironmentWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    let rxID: UUID
    @ObservedObject var display: RadioSceneRXDisplay
    let span: Double
    let zoom: Double
    @Binding var panOffsetHz: Double

    @State private var dragStartPan: Double?
    @State private var dragStartTuning: Double?
    @State private var didDrag = false
    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel, rxID: UUID, display: RadioSceneRXDisplay,
         span: Double, zoom: Double, panOffsetHz: Binding<Double>) {
        self.model = model
        self.markerSignal = model.markerSignal
        self.rxID = rxID
        self.display = display
        self.span = span
        self.zoom = zoom
        self._panOffsetHz = panOffsetHz
    }

    private var anchorCenterHz: Double {
        model.settings.receivers.first(where: { $0.id == rxID })?.tuningHz ?? RadioSceneSettings.defaultFrequencyHz
    }

    var body: some View {
        let specCenter = display.environmentHistory.spectrum?.centerHz ?? anchorCenterHz
        let limit = RadioSceneSettings.sampleRate / 2
        let half = min(limit, span / 2)
        let clampedPan = min(limit - half, max(-limit + half, panOffsetHz))
        let lowerAbs = specCenter + clampedPan - half
        let upperAbs = specCenter + clampedPan + half
        let viewCenterAbs = (lowerAbs + upperAbs) / 2

        return VStack(spacing: 3) {
            GeometryReader { geometry in
                let traceHeight: CGFloat = 30
                let width = max(1, geometry.size.width)

                ZStack(alignment: .topLeading) {
                    TVInstrumentPalette.screen
                    if let image = display.environmentHistory.croppedImage(lowerHz: lowerAbs, upperHz: upperAbs) {
                        Image(decorative: image, scale: 1).resizable().interpolation(.none)
                            .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight))
                            .offset(y: traceHeight)
                    }
                    Canvas { context, size in
                        for tick in 0...4 {
                            let column = size.width * CGFloat(tick) / 4
                            var grid = Path()
                            grid.move(to: CGPoint(x: column, y: 0)); grid.addLine(to: CGPoint(x: column, y: size.height))
                            context.stroke(grid, with: .color(.white.opacity(0.11)), lineWidth: 0.5)
                        }
                        let trace = display.environmentHistory.trace
                        if trace.count > 1 {
                            let range = display.environmentHistory.columnRange(lowerHz: lowerAbs, upperHz: upperAbs)
                            let low = Int((range.lowerBound * Double(trace.count)).rounded(.down))
                            let high = Int((range.upperBound * Double(trace.count)).rounded(.up))
                            let columns = max(2, Int(size.width))
                            var path = Path()
                            for column in 0..<columns {
                                let index = min(trace.count - 1, max(0, low + (high - low) * column / (columns - 1)))
                                let point = CGPoint(x: size.width * CGFloat(column) / CGFloat(columns - 1),
                                                    y: traceHeight * (1 - CGFloat(min(0, max(-100, trace[index])) + 100) / 100))
                                if column == 0 { path.move(to: point) } else { path.addLine(to: point) }
                            }
                            context.stroke(path, with: .color(accent), lineWidth: 1.75)
                        }
                        var separator = Path()
                        separator.move(to: CGPoint(x: 0, y: traceHeight)); separator.addLine(to: CGPoint(x: size.width, y: traceHeight))
                        context.stroke(separator, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
                    }
                    TVLCDSurface()

                    RadioWaterfallMarkerView(
                        model: model,
                        center: viewCenterAbs,
                        span: max(1, upperAbs - lowerAbs),
                        traceHeight: traceHeight,
                        owner: rxID,
                        shadeOwnerBand: false,
                        rightSafeInset: 34
                    )

                    if display.environmentHistory.image == nil {
                        Text(L("Waiting for RF samples"))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(TVInstrumentPalette.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                    }

                    // Protected HUD scale badges that never clash with trace or T-flags
                    VStack(alignment: .leading, spacing: 0) {
                        hudBadge("0 dB")
                        Spacer(minLength: 0)
                        hudBadge("−100")
                    }
                    .padding(2)
                    .frame(height: traceHeight)
                    .allowsHitTesting(false)

                    VStack(alignment: .trailing, spacing: 0) {
                        hudBadge(L("Now"))
                        Spacer(minLength: 0)
                        hudBadge("−10 s")
                    }
                    .padding(3)
                    .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                    .offset(y: traceHeight)
                    .allowsHitTesting(false)
                }
                .clipped()
                .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                .overlay(Rectangle().stroke(.white.opacity(0.07), lineWidth: 0.5).padding(1))
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let pt):
                        let hit = nearestStation(atX: pt.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs)
                        if model.hover.stationID != hit?.id {
                            model.hover.stationID = hit?.id
                        }
                    case .ended:
                        model.hover.stationID = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let travel = hypot(value.translation.width, value.translation.height)
                            if travel > 2.5 { didDrag = true }
                            if zoom > 1.01 {
                                if dragStartPan == nil { dragStartPan = clampedPan }
                                if didDrag {
                                    let moved = (dragStartPan ?? clampedPan) - Double(value.translation.width / width) * span
                                    panOffsetHz = min(limit - half, max(-limit + half, moved))
                                }
                            } else {
                                if dragStartTuning == nil { dragStartTuning = anchorCenterHz }
                                if didDrag {
                                    let next = (dragStartTuning ?? anchorCenterHz) + Double(value.translation.width / width) * span
                                    model.editRX(rxID) { $0.tuningHz = RadioFrequencyFormat.clamped(next) }
                                }
                            }
                        }
                        .onEnded { value in
                            defer {
                                dragStartPan = nil
                                dragStartTuning = nil
                                didDrag = false
                            }
                            guard !didDrag else { return }
                            // Click-to-tune: snap to a transmitter peak if within 9 pt, otherwise tune to clicked frequency.
                            if let station = nearestStation(atX: value.location.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs) {
                                panOffsetHz = 0
                                model.editRX(rxID) { $0.tuningHz = station.carrierHz }
                            } else {
                                let clickedHz = lowerAbs + Double(min(1, max(0, value.location.x / width))) * (upperAbs - lowerAbs)
                                panOffsetHz = 0
                                model.editRX(rxID) { $0.tuningHz = RadioFrequencyFormat.clamped(clickedHz) }
                            }
                        }
                )
                .onTapGesture(count: 2) { panOffsetHz = 0 }
            }

            HStack(spacing: 0) {
                ForEach(0...4, id: \.self) { tick in
                    if tick > 0 { Spacer(minLength: 0) }
                    let frequency = lowerAbs + Double(tick) / 4 * (upperAbs - lowerAbs)
                    Text(RadioFrequencyFormat.compactMHz(frequency))
                }
            }
            .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
            .foregroundStyle(TVInstrumentPalette.muted)
            .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Wideband RF environment waterfall"))
        .accessibilityValue(display.environmentHistory.image == nil ? L("Waiting for RF samples")
            : "\(RadioFrequencyFormat.mhz(lowerAbs, digits: 3)) – \(RadioFrequencyFormat.mhz(upperAbs, digits: 3))")
    }

    private func hudBadge(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 3).padding(.vertical, 0.5)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
    }

    private func nearestStation(atX x: CGFloat, width: CGFloat, lowerAbs: Double, upperAbs: Double) -> RadioSceneTX? {
        let spanHz = max(1, upperAbs - lowerAbs)
        var best: (RadioSceneTX, CGFloat)?
        for tx in model.settings.transmitters where tx.carrierHz >= lowerAbs && tx.carrierHz <= upperAbs {
            let txX = CGFloat((tx.carrierHz - lowerAbs) / spanHz) * width
            let d = abs(txX - x)
            if d <= 9, best == nil || d < best!.1 {
                best = (tx, d)
            }
        }
        return best?.0
    }
}
