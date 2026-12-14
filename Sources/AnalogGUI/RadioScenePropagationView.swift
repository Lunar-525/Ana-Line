import SwiftUI
import AnalogCore

/// Radio 1D / 2D propagation scene with dynamic Auto-Fit framing, anti-collision
/// station badges, cross-panel hover highlighting, and live atmospheric weather.
@MainActor
struct RadioScenePropagationView: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var signal: RadioSceneStationSignal
    @ObservedObject var hover: RadioHoverState
    var onOpenWeatherInspector: (() -> Void)? = nil

    @State private var autoFit = true
    @State private var dragging: DragTarget?
    @State private var selectedTarget: DragTarget?
    @State private var angleEditTarget: DragTarget?
    @State private var lastClickTime: Date?
    @State private var lastClickTarget: DragTarget?
    @State private var frozenHalfSpanKm: Double?
    @State private var frozenHeightScale: Double?
    private let accent = TVPropagationPalette.accent

    init(model: RadioSceneModel, signal: RadioSceneStationSignal, onOpenWeatherInspector: (() -> Void)? = nil) {
        self.model = model
        self.signal = signal
        self.hover = model.hover
        self.onOpenWeatherInspector = onOpenWeatherInspector
    }

    private enum DragTarget: Equatable {
        case tx(UUID)
        case rx(UUID)
        case interferer(UUID)
        case tvTX(UUID)
        case tvRX(UUID)
        case probe
        case ridge

        var stationID: UUID? {
            switch self {
            case .tx(let id), .rx(let id), .interferer(let id), .tvTX(let id), .tvRX(let id): return id
            case .probe, .ridge: return nil
            }
        }

        var supportsAntennaAngle: Bool {
            stationID != nil
        }
    }

    /// Active focused station ID: dims all other stations when a station is selected, hovered, dragged, or aiming.
    private var focusedID: UUID? {
        angleEditTarget?.stationID ?? dragging?.stationID ?? selectedTarget?.stationID ?? hover.stationID
    }

    private func stationOpacity(for id: UUID) -> Double {
        guard let focus = focusedID else { return 1.0 }
        return focus == id ? 1.0 : 0.22
    }

    private func isStationEmphasized(_ id: UUID) -> Bool {
        id == hover.stationID || id == selectedTarget?.stationID || id == angleEditTarget?.stationID || id == dragging?.stationID
    }

    private var prop: RadioPropagationSettings { model.settings.propagation }

    private var weatherBinding: Binding<TVWeatherSettings> {
        Binding(
            get: { model.settings.propagation.weather },
            set: { value in model.edit { $0.propagation.weather = value } }
        )
    }

    private var activeWeatherElements: [TVWeatherElement] {
        [.rain, .snow, .fog, .lightning, .ionization, .clutter].filter {
            prop.weather.enabled && prop.weather[keyPath: $0.keyPath] > 0
        }
    }

    private var activeRX: RadioSceneRX? {
        if let id = model.environmentReceiverID,
           let rx = model.settings.receivers.first(where: { $0.id == id }) { return rx }
        return model.settings.receivers.first
    }

    /// Hover-independent primary TX used for stable Auto-Fit vertical framing (prevents hover twitching!).
    private var stablePrimaryTX: RadioSceneTX? {
        let onAir = model.settings.transmitters.filter { model.isEffectivelyOnAir($0) }
        guard let rx = activeRX else { return onAir.first }
        return onAir.min(by: { abs($0.carrierHz - rx.tuningHz) < abs($1.carrierHz - rx.tuningHz) })
    }

    private var primaryTX: RadioSceneTX? {
        let onAir = model.settings.transmitters.filter { model.isEffectivelyOnAir($0) }
        guard let rx = activeRX else { return onAir.first }
        if let focus = focusedID, let tx = onAir.first(where: { $0.id == focus }) {
            return tx
        }
        return onAir.min(by: { abs($0.carrierHz - rx.tuningHz) < abs($1.carrierHz - rx.tuningHz) })
    }

    /// Quantized half-span (km) so Auto-Fit framing shows clean tick marks (2 / 4 / 6 / 10 km).
    private var halfSpanKm: Double {
        if let frozenHalfSpanKm { return frozenHalfSpanKm }
        guard autoFit else { return 10.0 }
        var maxCoord = 1.2
        for tx in model.settings.transmitters where model.isEffectivelyOnAir(tx) {
            maxCoord = max(maxCoord, abs(tx.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(tx.positionYKm)) }
        }
        for jam in model.settings.interferers where jam.enabled {
            maxCoord = max(maxCoord, abs(jam.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(jam.positionYKm)) }
        }
        for tv in model.settings.tvTransmitters where tv.enabled {
            maxCoord = max(maxCoord, abs(tv.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(tv.positionYKm)) }
        }
        for tvRX in model.settings.tvReceivers {
            maxCoord = max(maxCoord, abs(tvRX.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(tvRX.positionYKm)) }
        }
        for rx in model.settings.receivers {
            maxCoord = max(maxCoord, abs(rx.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(rx.positionYKm)) }
        }
        if model.settings.panoramaProbe.enabled {
            maxCoord = max(maxCoord, abs(model.settings.panoramaProbe.positionKm))
            if prop.dimension == .twoD { maxCoord = max(maxCoord, abs(model.settings.panoramaProbe.positionYKm)) }
        }
        if prop.ridgeEnabled {
            maxCoord = max(maxCoord, abs(prop.ridgePositionXKm) + prop.ridgeRadiusKm * 0.5)
            if prop.dimension == .twoD {
                maxCoord = max(maxCoord, abs(prop.ridgePositionYKm) + prop.ridgeRadiusKm * 0.5)
            }
        }
        let needed = maxCoord * 1.45
        for step in [2.0, 4.0, 6.0, 10.0] where needed <= step {
            return step
        }
        return 10.0
    }

    private var heightScale1D: Double {
        if let frozenHeightScale { return frozenHeightScale }
        guard autoFit else {
            let maxTX = model.settings.transmitters.filter { model.isEffectivelyOnAir($0) }.map(\.heightM).max() ?? 60
            let maxRidge = prop.ridgeEnabled ? Double(prop.ridgeHeightM) + 60 : 0
            return max(260, maxTX + 60, maxRidge)
        }
        let onAirHeights = model.settings.transmitters.filter { model.isEffectivelyOnAir($0) }.map(\.heightM)
            + model.settings.interferers.filter(\.enabled).map(\.heightM)
            + model.settings.tvTransmitters.filter(\.enabled).map(\.heightM)
        let rxHeights = model.settings.receivers.map(\.heightM)
            + model.settings.tvReceivers.map(\.heightM)
            + (model.settings.panoramaProbe.enabled ? [model.settings.panoramaProbe.heightM] : [])
        var peak = max(onAirHeights.max() ?? 40, rxHeights.max() ?? 15)
        if let rx = activeRX, let tx = stablePrimaryTX {
            let distM = max(50, abs(rx.positionKm - tx.positionKm) * 1000)
            let lambda = RadioPropagationModel.speedOfLight / tx.carrierHz
            let r1Mid = 0.5 * sqrt(lambda * distM)
            peak = max(peak, (tx.heightM + rx.heightM) * 0.5 + r1Mid)
        }
        if prop.ridgeEnabled {
            peak = max(peak, Double(prop.ridgeHeightM))
        }
        return min(680, max(85, peak * 1.55))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Header bar with dark instrument tabs
            let compact = model.settings.receivers.count == 4
            HStack(spacing: compact ? 3 : 5) {
                Text(compact ? L("PROP") : L("PROPAGATION"))
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                Spacer(minLength: 2)
                RadioDarkTabStrip(
                    options: [true, false],
                    selection: $autoFit,
                    label: { $0 ? L("Auto") : "±10k" },
                    height: 19
                )
                .frame(width: compact ? 62 : 72)
                .help(L("Toggle between Auto-Fit zoom and full ±10 km span"))

                RadioDarkTabStrip(
                    options: RadioPropagationDimension.allCases,
                    selection: Binding(
                        get: { model.settings.propagation.dimension },
                        set: { value in model.edit { $0.propagation.dimension = value } }
                    ),
                    label: { $0.rawValue },
                    height: 19
                )
                .frame(width: compact ? 50 : 58)

                Button {
                    onOpenWeatherInspector?()
                } label: {
                    Image(systemName: weatherSymbol)
                        .font(.system(size: 10))
                        .foregroundStyle(prop.weather.enabled ? accent : TVPropagationPalette.muted)
                        .frame(width: compact ? 18 : 20, height: 19)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Atmosphere, terrain & weather settings"))

                Button {
                    model.edit {
                        let dim = $0.propagation.dimension
                        $0.propagation = RadioPropagationSettings()
                        $0.propagation.dimension = dim
                    }
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 9.5))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .frame(width: compact ? 16 : 18, height: 19)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Reset propagation & weather"))
            }

            // Interactive diagram canvas + animated weather + draggable sky elements
            GeometryReader { geometry in
                let size = geometry.size
                ZStack(alignment: .topLeading) {
                    Canvas { context, canvasSize in
                        if prop.dimension == .twoD {
                            draw2D(&context, size: canvasSize)
                        } else {
                            draw1D(&context, size: canvasSize)
                        }
                    }
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard dragging == nil, angleEditTarget == nil else { return }
                        switch phase {
                        case .active(let pt):
                            if let target = hitTest(location: pt, size: size) {
                                switch target {
                                case .tx(let id): if hover.stationID != id { hover.stationID = id }
                                case .rx(let id): if hover.stationID != id { hover.stationID = id }
                                case .interferer(let id): if hover.stationID != id { hover.stationID = id }
                                case .tvTX(let id): if hover.stationID != id { hover.stationID = id }
                                case .tvRX(let id): if hover.stationID != id { hover.stationID = id }
                                case .probe, .ridge: if hover.stationID != nil { hover.stationID = nil }
                                }
                            } else if hover.stationID != nil {
                                hover.stationID = nil
                            }
                        case .ended:
                            hover.stationID = nil
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in handleDrag(location: value.location, translation: value.translation, size: size) }
                            .onEnded { value in
                                let wasClick = hypot(value.translation.width, value.translation.height) < 3.0
                                if wasClick {
                                    let clicked = hitTest(location: value.location, size: size)
                                    let now = Date()
                                    let isDoubleClick = clicked != nil
                                        && clicked == lastClickTarget
                                        && lastClickTime.map { now.timeIntervalSince($0) < 0.38 } == true
                                    lastClickTime = now
                                    lastClickTarget = clicked

                                    if let clicked {
                                        if isDoubleClick && clicked.supportsAntennaAngle {
                                            if angleEditTarget == clicked {
                                                angleEditTarget = nil
                                            } else {
                                                angleEditTarget = clicked
                                                selectedTarget = clicked
                                            }
                                        } else {
                                            if angleEditTarget != nil && angleEditTarget != clicked {
                                                angleEditTarget = nil
                                            }
                                            selectedTarget = clicked.stationID != nil ? clicked : nil
                                            if case .rx(let rxID) = clicked {
                                                model.environmentRX = rxID
                                                model.setEnvironmentFreeMode(false)
                                            }
                                        }
                                    } else {
                                        // Clicked empty sky/ground: exit angle edit & clear focus dimming
                                        angleEditTarget = nil
                                        selectedTarget = nil
                                    }
                                }
                                dragging = nil
                                frozenHalfSpanKm = nil
                                frozenHeightScale = nil
                            }
                    )
                    .contextMenu { sceneContextMenu }

                    TVWeatherAtmosphere(weather: prop.weather, sceneEnabled: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    skyWeatherStrip(width: size.width)

                    if let aimTarget = angleEditTarget, let info = antennaInfo(for: aimTarget) {
                        HStack(spacing: 6) {
                            Circle().fill(info.color).frame(width: 6, height: 6)
                            Text(info.name)
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(info.color)
                            Text(String(format: "AZ %03.0f° · EL %+.0f°", info.antenna.azimuthDegrees, info.antenna.elevationDegrees))
                                .font(.system(size: 8.5, design: .monospaced)).monospacedDigit()
                                .foregroundStyle(TVPropagationPalette.ink)
                            Button {
                                editAntenna(for: aimTarget) { ant in
                                    if ant.pattern == .uniform || ant.pattern == .axial {
                                        ant.pattern = .directional
                                        if ant.peakGainDBi < 1 { ant.peakGainDBi = 6 }
                                    } else {
                                        ant.pattern = .uniform
                                    }
                                }
                            } label: {
                                Text(info.antenna.pattern == .directional || info.antenna.pattern == .bidirectional ? L("Directional") : L("Omni"))
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(info.antenna.pattern == .directional ? .black : TVPropagationPalette.ink)
                                    .padding(.horizontal, 5).padding(.vertical, 1.5)
                                    .background(info.antenna.pattern == .directional ? info.color : Color.white.opacity(0.1))
                            }
                            .buttonStyle(.plain)
                            Button {
                                angleEditTarget = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(TVPropagationPalette.muted)
                                    .frame(width: 14, height: 14)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(TVPropagationPalette.panel.opacity(0.95))
                        .overlay(Rectangle().stroke(info.color.opacity(0.75), lineWidth: 0.75))
                        .position(x: size.width / 2, y: size.height - 14)
                    } else if let target = dragging, let label = dragReadout(for: target) {
                        Text(label)
                            .font(.system(size: 8.5, design: .monospaced)).monospacedDigit()
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .foregroundStyle(TVPropagationPalette.ink)
                            .background(TVPropagationPalette.panel.opacity(0.95))
                            .overlay(Rectangle().stroke(accent.opacity(0.5), lineWidth: 0.6))
                            .position(x: size.width / 2, y: size.height - 13)
                            .allowsHitTesting(false)
                    }
                }
                .background(TVPropagationPalette.panel)
                .overlay(Rectangle().stroke(TVPropagationPalette.ink.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
                .clipped()
            }
            .frame(maxHeight: .infinity)

            // Bottom quick toggles + live link budget readout
            HStack(spacing: 5) {
                compactChip(L("Ridge"), active: prop.ridgeEnabled) {
                    model.edit { $0.propagation.ridgeEnabled.toggle() }
                }
                compactChip(L("2-Ray"), active: prop.groundReflection > 0.01) {
                    model.edit { $0.propagation.groundReflection = $0.propagation.groundReflection > 0.01 ? 0 : 0.45 }
                }
                compactChip(L("Weather"), active: prop.weather.enabled) {
                    model.edit { $0.propagation.weather.enabled.toggle() }
                }
                Spacer(minLength: 2)
                if let summary = linkSummary {
                    Text(summary)
                        .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                        .foregroundStyle(TVPropagationPalette.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(RadioPanelSurface())
    }

    @ViewBuilder
    private func skyWeatherStrip(width: CGFloat) -> some View {
        let active = activeWeatherElements
        if prop.weather.enabled {
            let items: [TVWeatherElement] = active.isEmpty ? [.sunlight, .temperature, .humidity] : Array(active.prefix(4))
            HStack(spacing: 2) {
                ForEach(items) { element in
                    TVWeatherSkyElement(element: element, weather: weatherBinding, sceneEnabled: true, compact: true)
                        .frame(width: min(54, max(38, (width - 14) / CGFloat(max(1, items.count)))), height: 40)
                }
            }
            .frame(width: width, alignment: .center)
            .padding(.top, 2)
        }
    }

    private func compactChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Circle()
                    .fill(active ? accent : TVPropagationPalette.muted.opacity(0.35))
                    .frame(width: 4.5, height: 4.5)
                Text(title)
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(active ? TVPropagationPalette.ink : TVPropagationPalette.muted)
            }
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(active ? accent.opacity(0.16) : Color.white.opacity(0.03))
            .overlay(Rectangle().stroke(active ? accent.opacity(0.6) : TVPropagationPalette.ink.opacity(0.1), lineWidth: 0.5))
        }.buttonStyle(.plain)
    }

    @ViewBuilder
    private var sceneContextMenu: some View {
        Menu(L("Weather / Atmosphere")) {
            Toggle(L("Enable Weather"), isOn: Binding(
                get: { model.settings.propagation.weather.enabled },
                set: { val in model.edit { $0.propagation.weather.enabled = val } }
            ))
            Divider()
            ForEach(TVWeatherElement.allCases.filter { ![.sunlight, .temperature, .humidity].contains($0) }) { element in
                Button {
                    model.edit {
                        $0.propagation.weather.enabled = true
                        let v = $0.propagation.weather[keyPath: element.keyPath]
                        $0.propagation.weather[keyPath: element.keyPath] = v > 0 ? 0 : element.range.upperBound * 0.35
                        if element == .lightning && v <= 0 && $0.propagation.weather.lightningRatePerMinute <= 0 {
                            $0.propagation.weather.lightningRatePerMinute = 40
                        }
                    }
                } label: {
                    if prop.weather[keyPath: element.keyPath] > 0 { Label(L(element.label), systemImage: "checkmark") }
                    else { Text(L(element.label)) }
                }
            }
        }
        Button(prop.ridgeEnabled ? L("Remove Ridge Obstacle") : L("Add Ridge Obstacle")) {
            model.edit { $0.propagation.ridgeEnabled.toggle() }
        }
        Button(prop.groundReflection > 0 ? L("Remove Ground 2-Ray Reflection") : L("Add Ground 2-Ray Reflection")) {
            model.edit { $0.propagation.groundReflection = $0.propagation.groundReflection > 0 ? 0 : 0.45 }
        }
        Divider()
        Button(autoFit ? L("Use Fixed ±10 km Span") : L("Use Auto-Fit Span")) {
            autoFit.toggle()
        }
        Button(L("Toggle 1D / 2D View")) {
            model.edit { $0.propagation.dimension = $0.propagation.dimension == .oneD ? .twoD : .oneD }
        }
    }

    private var weatherSymbol: String {
        let w = prop.weather
        guard w.enabled else { return "cloud.sun" }
        if w.lightning > 0.1 { return "cloud.bolt.rain.fill" }
        if w.rainMMHour > 1 { return "cloud.rain.fill" }
        if w.snowMMHour > 0.5 { return "cloud.snow.fill" }
        if w.fogGramsM3 > 0.05 { return "cloud.fog.fill" }
        if w.ionization > 0.1 { return "sparkles" }
        return "cloud.fill"
    }

    private var linkSummary: String? {
        guard let rx = activeRX, let tx = primaryTX else { return L("Right-click to add weather/ridge") }
        let report = RadioPropagationModel.evaluate(
            txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
            rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
            frequencyHz: tx.carrierHz, settings: prop
        )
        let antennaGain = RadioPropagationModel.antennaGainDB(tx: tx, rx: rx, path: report)
        let rxPowerDBm = Double(tx.powerDBm) + report.pathGainDB + antennaGain
        let hasAntenna = tx.antenna != .init() || rx.antenna != .init()
        let antenna = hasAntenna ? String(format: " · ANT %+.1fdB", antennaGain) : ""
        let rxStr = String(format: " · RX %.1fdBm", rxPowerDBm)
        if prop.weather.enabled {
            return String(format: "%.1fkm · %.0f/%.1f/%.1fdB",
                          report.distanceM / 1000, report.spaceLossDB, report.diffractionLossDB, report.weatherLossDB) + antenna + rxStr
        }
        return String(format: "%.1fkm · FSPL %.0fdB · r₁ %.0fm",
                      report.distanceM / 1000, report.spaceLossDB, report.fresnelRadiusM) + antenna + rxStr
    }

    private func dragReadout(for target: DragTarget) -> String? {
        switch target {
        case .tx(let id):
            guard let idx = model.settings.transmitters.firstIndex(where: { $0.id == id }) else { return nil }
            let tx = model.settings.transmitters[idx]
            if prop.dimension == .twoD {
                return String(format: "T%d · (%.1f, %.1f) km · %.0f m", idx + 1, tx.positionKm, tx.positionYKm, tx.heightM)
            }
            return String(format: "T%d · %.1f km · %.0f m", idx + 1, tx.positionKm, tx.heightM)
        case .rx(let id):
            guard let idx = model.settings.receivers.firstIndex(where: { $0.id == id }) else { return nil }
            let rx = model.settings.receivers[idx]
            if prop.dimension == .twoD {
                return String(format: "R%d · (%.1f, %.1f) km · %.0f m", idx + 1, rx.positionKm, rx.positionYKm, rx.heightM)
            }
            return String(format: "R%d · %.1f km · %.0f m", idx + 1, rx.positionKm, rx.heightM)
        case .interferer(let id):
            guard let idx = model.settings.interferers.firstIndex(where: { $0.id == id }) else { return nil }
            let jam = model.settings.interferers[idx]
            if prop.dimension == .twoD {
                return String(format: "J%d · (%.1f, %.1f) km · %.0f m", idx + 1, jam.positionKm, jam.positionYKm, jam.heightM)
            }
            return String(format: "J%d · %.1f km · %.0f m", idx + 1, jam.positionKm, jam.heightM)
        case .tvTX(let id):
            guard let idx = model.settings.tvTransmitters.firstIndex(where: { $0.id == id }) else { return nil }
            let tv = model.settings.tvTransmitters[idx]
            if prop.dimension == .twoD {
                return String(format: "TVT%d · (%.1f, %.1f) km · %.0f m", idx + 1, tv.positionKm, tv.positionYKm, tv.heightM)
            }
            return String(format: "TVT%d · %.1f km · %.0f m", idx + 1, tv.positionKm, tv.heightM)
        case .tvRX(let id):
            guard let idx = model.settings.tvReceivers.firstIndex(where: { $0.id == id }) else { return nil }
            let rx = model.settings.tvReceivers[idx]
            if prop.dimension == .twoD {
                return String(format: "TVR%d · (%.1f, %.1f) km · %.0f m", idx + 1, rx.positionKm, rx.positionYKm, rx.heightM)
            }
            return String(format: "TVR%d · %.1f km · %.0f m", idx + 1, rx.positionKm, rx.heightM)
        case .probe:
            let p = model.settings.panoramaProbe
            if prop.dimension == .twoD {
                return String(format: "PROBE · (%.1f, %.1f) km · %.0f m", p.positionKm, p.positionYKm, p.heightM)
            }
            return String(format: "PROBE · %.1f km · %.0f m", p.positionKm, p.heightM)
        case .ridge:
            if prop.dimension == .twoD {
                return String(format: "%@ · (%.1f, %.1f) km · %.0f m", L("Ridge"), prop.ridgePositionXKm, prop.ridgePositionYKm, prop.ridgeHeightM)
            }
            return String(format: "%@ · %.1f km · %.0f m", L("Ridge"), prop.ridgePositionXKm, prop.ridgeHeightM)
        }
    }

    // MARK: - Coordinate Geometry

    private func skyTopOffset() -> CGFloat { prop.weather.enabled ? 44 : 14 }

    private func point2D(xKm: Double, yKm: Double, size: CGSize) -> CGPoint {
        let span = halfSpanKm * 2
        let topPad = skyTopOffset() + 8
        let bottomPad: CGFloat = 18
        let side = max(1, min(size.width - 24, size.height - topPad - bottomPad))
        let originX = (size.width - side) / 2
        let originY = topPad + (size.height - topPad - bottomPad - side) / 2
        let nx = CGFloat(min(1.04, max(-0.04, (xKm + halfSpanKm) / span)))
        let ny = CGFloat(min(1.04, max(-0.04, (halfSpanKm - yKm) / span)))
        return CGPoint(x: originX + nx * side, y: originY + ny * side)
    }

    private func km2D(from point: CGPoint, size: CGSize) -> (Double, Double) {
        let span = halfSpanKm * 2
        let topPad = skyTopOffset() + 8
        let bottomPad: CGFloat = 18
        let side = max(1, min(size.width - 24, size.height - topPad - bottomPad))
        let originX = (size.width - side) / 2
        let originY = topPad + (size.height - topPad - bottomPad - side) / 2
        let x = Double((point.x - originX) / side) * span - halfSpanKm
        let y = halfSpanKm - Double((point.y - originY) / side) * span
        return (min(10, max(-10, (x * 10).rounded() / 10)),
                min(10, max(-10, (y * 10).rounded() / 10)))
    }

    private func point1D(xKm: Double, heightM: Double, size: CGSize) -> CGPoint {
        let span = halfSpanKm * 2
        let padX: CGFloat = 22
        let topPad = skyTopOffset() + 10
        let bottomPad: CGFloat = 20
        let w = max(1, size.width - padX * 2)
        let h = max(1, size.height - topPad - bottomPad)
        let nx = min(1.02, max(-0.02, (xKm + halfSpanKm) / span))
        let px = padX + CGFloat(nx) * w
        let py = topPad + h * (1 - CGFloat(min(1.12, max(0, heightM / heightScale1D))))
        return CGPoint(x: px, y: py)
    }

    private func xAndHeight1D(from point: CGPoint, size: CGSize) -> (xKm: Double, heightM: Double) {
        let span = halfSpanKm * 2
        let padX: CGFloat = 22
        let topPad = skyTopOffset() + 10
        let bottomPad: CGFloat = 20
        let w = max(1, size.width - padX * 2)
        let h = max(1, size.height - topPad - bottomPad)
        let x = Double((point.x - padX) / w) * span - halfSpanKm
        let yFrac = 1 - Double((point.y - topPad) / h)
        let height = yFrac * heightScale1D
        return (min(10, max(-10, (x * 10).rounded() / 10)), height)
    }

    // MARK: - Anti-Collision Badge Layout

    private struct MapBadge {
        let anchor: CGPoint
        let text: String
        let color: Color
        let highlighted: Bool
        let above: Bool
        var opacity: Double = 1.0
    }

    private func drawBadges(_ badges: [MapBadge], into context: inout GraphicsContext, size: CGSize, minY: CGFloat) {
        var tiers = [[ClosedRange<CGFloat>]](repeating: [], count: 5)
        var placements: [(badge: MapBadge, x: CGFloat, y: CGFloat, rect: CGRect)] = []
        placements.reserveCapacity(badges.count)
        for badge in badges {
            let w = CGFloat(badge.text.count) * 5.2 + 6
            let x = min(size.width - 4 - w / 2, max(4 + w / 2, badge.anchor.x))
            let range = (x - w / 2 - 1)...(x + w / 2 + 1)
            let tier = (0..<tiers.count).first { tiers[$0].allSatisfy { !$0.overlaps(range) } } ?? (tiers.count - 1)
            tiers[tier].append(range)
            let baseOffset: CGFloat = badge.above ? -10 - CGFloat(tier) * 11 : 10 + CGFloat(tier) * 11
            let y = min(size.height - 8, max(minY + 6, badge.anchor.y + baseOffset))
            let rect = CGRect(x: x - w / 2, y: y - 5, width: w, height: 10)
            placements.append((badge, x, y, rect))
        }
        // Draw dimmed badges first, highlighted/focused badges last so the active label is never obscured.
        for item in placements where !item.badge.highlighted {
            let op = item.badge.opacity
            context.fill(Path(roundedRect: item.rect, cornerRadius: 2),
                         with: .color(Color.black.opacity(0.68 * op)))
            context.draw(Text(item.badge.text).font(.system(size: 7.2, weight: .bold, design: .monospaced)).foregroundColor(item.badge.color.opacity(op)),
                         at: CGPoint(x: item.x, y: item.y), anchor: .center)
        }
        for item in placements where item.badge.highlighted {
            let op = item.badge.opacity
            context.fill(Path(roundedRect: item.rect, cornerRadius: 2),
                         with: .color(Color.black.opacity(0.88 * op)))
            context.stroke(Path(roundedRect: item.rect, cornerRadius: 2), with: .color(item.badge.color.opacity(op)), lineWidth: 0.9)
            context.draw(Text(item.badge.text).font(.system(size: 7.2, weight: .bold, design: .monospaced)).foregroundColor(item.badge.color.opacity(op)),
                         at: CGPoint(x: item.x, y: item.y), anchor: .center)
        }
    }

    // MARK: - 1D Elevation Profile

    private func draw1D(_ context: inout GraphicsContext, size: CGSize) {
        let topY = skyTopOffset()
        let bottomY = point1D(xKm: 0, heightM: 0, size: size).y
        let hs = halfSpanKm
        let spanMeters = hs * 2000.0

        // Distance grid
        for frac in [-1.0, -0.5, 0.0, 0.5, 1.0] {
            let km = frac * hs
            let p = point1D(xKm: km, heightM: 0, size: size)
            var grid = Path()
            grid.move(to: CGPoint(x: p.x, y: topY))
            grid.addLine(to: CGPoint(x: p.x, y: bottomY))
            context.stroke(grid, with: .color(TVPropagationPalette.ink.opacity(0.07)), lineWidth: 0.5)
            let label = km.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(km)) km" : String(format: "%.1f km", km)
            context.draw(Text(label)
                .font(.system(size: 7, design: .monospaced))
                .foregroundColor(TVPropagationPalette.muted),
                         at: CGPoint(x: p.x, y: bottomY + 10))
        }

        // Earth curvature + terrain silhouette
        let kFactor = max(0.65, Double(prop.refractionK))
        let ridgeWidthKm = max(0.5, prop.ridgeRadiusKm * 0.9)
        let visualCurvatureBoost = 20_000.0 / max(2_000.0, spanMeters)
        var terrain = Path()
        let steps = 80
        for n in 0...steps {
            let xKm = -hs + (2.0 * hs) * Double(n) / Double(steps)
            let dFromEdge = (xKm + hs) * 1000.0
            let bulge = dFromEdge * (spanMeters - dFromEdge) / (2 * kFactor * RadioPropagationModel.earthRadiusM) * 3.0 * visualCurvatureBoost
            let hill = prop.ridgeEnabled
                ? Double(prop.ridgeHeightM) * max(0, 1 - abs(xKm - prop.ridgePositionXKm) / ridgeWidthKm)
                : 0
            let pt = point1D(xKm: xKm, heightM: bulge + hill, size: size)
            if n == 0 { terrain.move(to: pt) } else { terrain.addLine(to: pt) }
        }
        terrain.addLine(to: CGPoint(x: size.width, y: bottomY + 2))
        terrain.addLine(to: CGPoint(x: 0, y: bottomY + 2))
        terrain.closeSubpath()
        context.fill(terrain, with: .color(TVPropagationPalette.terrain))
        context.stroke(terrain, with: .color(TVPropagationPalette.muted.opacity(0.55)), lineWidth: 0.8)

        // Primary TX -> active RX: Fresnel zone ellipsoid, refraction arc, ground reflection ray
        if let rx = activeRX, let primary = primaryTX {
            let txPt = point1D(xKm: primary.positionKm, heightM: primary.heightM, size: size)
            let rxPt = point1D(xKm: rx.positionKm, heightM: rx.heightM, size: size)
            let distM = max(50, abs(rx.positionKm - primary.positionKm) * 1000)
            let lambda = RadioPropagationModel.speedOfLight / primary.carrierHz

            var upper = [CGPoint](), lower = [CGPoint]()
            for n in 0...48 {
                let f = Double(n) / 48.0
                let xKm = primary.positionKm + (rx.positionKm - primary.positionKm) * f
                let d1 = distM * f, d2 = distM - d1
                let lineH = primary.heightM + (rx.heightM - primary.heightM) * f
                let r1 = sqrt(max(0, lambda * d1 * d2 / distM))
                upper.append(point1D(xKm: xKm, heightM: lineH + r1, size: size))
                lower.append(point1D(xKm: xKm, heightM: max(0, lineH - r1), size: size))
            }
            var fresnel = Path()
            fresnel.addLines(upper + Array(lower.reversed()))
            fresnel.closeSubpath()
            context.fill(fresnel, with: .color(accent.opacity(0.14)))
            context.stroke(fresnel, with: .color(accent.opacity(0.28)), lineWidth: 0.6)

            let midX = (txPt.x + rxPt.x) / 2
            let arch = CGFloat((kFactor - 0.65) / 3.35) * 16
            var refract = Path()
            refract.move(to: txPt)
            refract.addQuadCurve(to: rxPt, control: CGPoint(x: midX, y: (txPt.y + rxPt.y) / 2 - arch))
            context.stroke(refract, with: .color(TVPropagationPalette.muted.opacity(0.45)),
                           style: StrokeStyle(lineWidth: 0.8, dash: [2, 4]))

            if prop.groundReflection > 0.01 {
                let ratio = primary.heightM / max(1, primary.heightM + rx.heightM)
                let gX = primary.positionKm + (rx.positionKm - primary.positionKm) * ratio
                let gPt = point1D(xKm: gX, heightM: 0, size: size)
                var reflect = Path()
                reflect.move(to: txPt); reflect.addLine(to: gPt); reflect.addLine(to: rxPt)
                context.stroke(reflect,
                               with: .color(TVPropagationPalette.reflection.opacity(0.35 + Double(prop.groundReflection) * 0.65)),
                               style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                context.fill(Path(ellipseIn: CGRect(x: gPt.x - 2.5, y: gPt.y - 2.5, width: 5, height: 5)),
                             with: .color(TVPropagationPalette.reflection))
            }

            if model.settings.echoGain > 0.01 {
                let echoPt = CGPoint(x: midX, y: max(topY + 10, min(txPt.y, rxPt.y) - 22))
                var echoPath = Path()
                echoPath.move(to: txPt); echoPath.addLine(to: echoPt); echoPath.addLine(to: rxPt)
                context.stroke(echoPath,
                               with: .color(TVPropagationPalette.echo.opacity(0.35 + Double(model.settings.echoGain) * 0.65)),
                               style: StrokeStyle(lineWidth: 1.1, dash: [3, 3]))
            }
        }

        // Active TX signal rays
        if let rx = activeRX {
            let rxTop = point1D(xKm: rx.positionKm, heightM: rx.heightM, size: size)
            for (index, tx) in model.settings.transmitters.enumerated() where model.isEffectivelyOnAir(tx) {
                let txTop = point1D(xKm: tx.positionKm, heightM: tx.heightM, size: size)
                let report = RadioPropagationModel.evaluate(
                    txXKm: tx.positionKm, txYKm: 0, txHeightM: tx.heightM,
                    rxXKm: rx.positionKm, rxYKm: 0, rxHeightM: rx.heightM,
                    frequencyHz: tx.carrierHz, settings: prop
                )
                let isEmph = isStationEmphasized(tx.id)
                let isPrimary = tx.id == primaryTX?.id
                let op = (focusedID == nil || focusedID == tx.id || focusedID == rx.id) ? 1.0 : 0.16
                var ray = Path()
                ray.move(to: txTop)
                if report.obstructed && prop.ridgeEnabled {
                    let peak = point1D(xKm: prop.ridgePositionXKm, heightM: Double(prop.ridgeHeightM), size: size)
                    ray.addLine(to: peak)
                }
                ray.addLine(to: rxTop)
                let col = (isEmph ? stationColor(index) : (isPrimary ? accent : stationColor(index).opacity(0.55))).opacity(op)
                context.stroke(ray, with: .color(col),
                               style: StrokeStyle(lineWidth: isEmph ? 2.2 : (isPrimary ? 1.7 : 0.9), dash: report.obstructed ? [4, 2] : []))
            }
        }

        if prop.ridgeEnabled {
            let peak = point1D(xKm: prop.ridgePositionXKm, heightM: Double(prop.ridgeHeightM), size: size)
            context.fill(Path(ellipseIn: CGRect(x: peak.x - 3.5, y: peak.y - 3.5, width: 7, height: 7)),
                         with: .color(TVPropagationPalette.ink))
        }

        var badges: [MapBadge] = []

        // Lattice TX towers
        for (index, tx) in model.settings.transmitters.enumerated() {
            let base = point1D(xKm: tx.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: tx.positionKm, heightM: tx.heightM, size: size)
            let col = stationColor(index)
            let onAir = model.isEffectivelyOnAir(tx)
            let isEmph = isStationEmphasized(tx.id)
            let op = stationOpacity(for: tx.id)
            if onAir || isEmph {
                var tower = Path()
                tower.move(to: CGPoint(x: base.x - 4, y: base.y))
                tower.addLine(to: top)
                tower.addLine(to: CGPoint(x: base.x + 4, y: base.y))
                context.stroke(tower, with: .color(col.opacity((isEmph ? 1 : 0.9) * op)), lineWidth: isEmph ? 1.8 : 1.3)
                let r: CGFloat = isEmph ? 4.2 : 3.0
                context.fill(Path(ellipseIn: CGRect(x: top.x - r, y: top.y - r, width: r * 2, height: r * 2)), with: .color(col.opacity(op)))
                badges.append(MapBadge(anchor: top, text: "T\(index + 1)", color: col, highlighted: isEmph, above: true, opacity: op))
            } else {
                var mast = Path(); mast.move(to: base); mast.addLine(to: top)
                context.stroke(mast, with: .color(col.opacity(0.14 * op)), lineWidth: 0.6)
            }
        }

        // RF Interferer towers (J1–J8)
        for (index, jam) in model.settings.interferers.enumerated() {
            let base = point1D(xKm: jam.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: jam.positionKm, heightM: jam.heightM, size: size)
            let col = interfererColor(index)
            let isEmph = isStationEmphasized(jam.id)
            let op = stationOpacity(for: jam.id)
            if jam.enabled, let rx = activeRX {
                let rxTop = point1D(xKm: rx.positionKm, heightM: rx.heightM, size: size)
                var jRay = Path()
                jRay.move(to: top); jRay.addLine(to: rxTop)
                let rayOp = (focusedID == nil || focusedID == jam.id || focusedID == rx.id) ? 1.0 : 0.16
                context.stroke(jRay, with: .color(col.opacity((isEmph ? 0.9 : 0.45) * rayOp)),
                               style: StrokeStyle(lineWidth: isEmph ? 1.8 : 1.0, dash: [3, 2]))
            }
            var mast = Path()
            mast.move(to: base); mast.addLine(to: top)
            context.stroke(mast, with: .color(col.opacity((jam.enabled || isEmph ? 0.9 : 0.25) * op)),
                           style: StrokeStyle(lineWidth: isEmph ? 1.8 : 1.2, dash: jam.enabled ? [] : [2, 2]))
            let r: CGFloat = isEmph ? 4.5 : 3.5
            var diamond = Path()
            diamond.move(to: CGPoint(x: top.x, y: top.y - r))
            diamond.addLine(to: CGPoint(x: top.x + r, y: top.y))
            diamond.addLine(to: CGPoint(x: top.x, y: top.y + r))
            diamond.addLine(to: CGPoint(x: top.x - r, y: top.y))
            diamond.closeSubpath()
            context.fill(diamond, with: .color(col.opacity((jam.enabled || isEmph ? 1 : 0.3) * op)))
            if jam.enabled || isEmph {
                badges.append(MapBadge(anchor: top, text: "J\(index + 1)", color: col, highlighted: isEmph, above: true, opacity: op))
            }
        }

        // Terrestrial TV broadcast towers (TVT1–TVT2) & TV receiver masts (TVR1–TVR2)
        let tvGold = Color(red: 0.96, green: 0.72, blue: 0.24)
        for (index, tv) in model.settings.tvTransmitters.enumerated() {
            let base = point1D(xKm: tv.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: tv.positionKm, heightM: tv.heightM, size: size)
            let isEmph = isStationEmphasized(tv.id)
            let op = stationOpacity(for: tv.id)
            if tv.enabled {
                for tvRX in model.settings.tvReceivers where tvRX.enabled && abs(tvRX.tuningHz - tv.carrierHz) <= RadioTVLinkEvaluator.captureHalfSpanHz {
                    let rxTop = point1D(xKm: tvRX.positionKm, heightM: tvRX.heightM, size: size)
                    var ray = Path()
                    ray.move(to: top); ray.addLine(to: rxTop)
                    let rayOp = (focusedID == nil || focusedID == tv.id || focusedID == tvRX.id) ? 1.0 : 0.16
                    context.stroke(ray, with: .color(tvGold.opacity((isEmph ? 0.95 : 0.6) * rayOp)),
                                   style: StrokeStyle(lineWidth: isEmph ? 2.0 : 1.3, dash: [5, 3]))
                }
            }
            var mast = Path()
            mast.move(to: base); mast.addLine(to: top)
            mast.move(to: CGPoint(x: top.x - 5, y: top.y + 4)); mast.addLine(to: CGPoint(x: top.x + 5, y: top.y + 4))
            context.stroke(mast, with: .color(tvGold.opacity((tv.enabled || isEmph ? 0.95 : 0.28) * op)),
                           style: StrokeStyle(lineWidth: isEmph ? 2.0 : 1.4))
            let r: CGFloat = isEmph ? 4.8 : 3.8
            context.fill(Path(CGRect(x: top.x - r, y: top.y - r, width: r * 2, height: r * 2)),
                         with: .color(tvGold.opacity((tv.enabled || isEmph ? 1 : 0.35) * op)))
            badges.append(MapBadge(anchor: top, text: "TVT\(index + 1)", color: tvGold, highlighted: isEmph, above: true, opacity: op))
        }
        for (index, tvRX) in model.settings.tvReceivers.enumerated() {
            let base = point1D(xKm: tvRX.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: tvRX.positionKm, heightM: tvRX.heightM, size: size)
            let isEmph = isStationEmphasized(tvRX.id)
            let op = stationOpacity(for: tvRX.id)
            var mast = Path()
            mast.move(to: base); mast.addLine(to: top)
            mast.move(to: CGPoint(x: top.x - 5, y: top.y)); mast.addLine(to: CGPoint(x: top.x + 5, y: top.y))
            mast.move(to: CGPoint(x: top.x - 3, y: top.y - 3)); mast.addLine(to: CGPoint(x: top.x - 3, y: top.y + 3))
            mast.move(to: CGPoint(x: top.x + 3, y: top.y - 3)); mast.addLine(to: CGPoint(x: top.x + 3, y: top.y + 3))
            context.stroke(mast, with: .color(tvGold.opacity((tvRX.enabled || isEmph ? 0.9 : 0.35) * op)), lineWidth: isEmph ? 1.8 : 1.2)
            badges.append(MapBadge(anchor: top, text: "TVR\(index + 1)", color: tvGold, highlighted: isEmph, above: false, opacity: op))
        }

        // RX antenna masts
        for (index, rx) in model.settings.receivers.enumerated() {
            let base = point1D(xKm: rx.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: rx.positionKm, heightM: rx.heightM, size: size)
            let isSelected = !model.environmentFreeMode && rx.id == activeRX?.id
            let isEmph = isStationEmphasized(rx.id)
            let op = stationOpacity(for: rx.id)
            let ink = (isSelected || isEmph ? TVPropagationPalette.ink : TVPropagationPalette.muted).opacity(op)
            var mast = Path()
            mast.move(to: base); mast.addLine(to: top)
            mast.move(to: CGPoint(x: base.x - 5, y: base.y)); mast.addLine(to: CGPoint(x: base.x + 5, y: base.y))
            mast.move(to: CGPoint(x: top.x - 5, y: top.y)); mast.addLine(to: CGPoint(x: top.x + 5, y: top.y))
            mast.move(to: CGPoint(x: top.x - 3, y: top.y - 3)); mast.addLine(to: CGPoint(x: top.x - 3, y: top.y + 3))
            mast.move(to: CGPoint(x: top.x + 3, y: top.y - 2)); mast.addLine(to: CGPoint(x: top.x + 3, y: top.y + 2))
            context.stroke(mast, with: .color(ink), lineWidth: isSelected || isEmph ? 1.6 : 1)
            badges.append(MapBadge(anchor: top, text: "R\(index + 1)", color: isSelected ? accent : TVPropagationPalette.ink, highlighted: isEmph || isSelected, above: true, opacity: op))
        }

        // Independent FREE panorama probe
        if model.settings.panoramaProbe.enabled {
            let p = model.settings.panoramaProbe
            let base = point1D(xKm: p.positionKm, heightM: 0, size: size)
            let top = point1D(xKm: p.positionKm, heightM: p.heightM, size: size)
            let op = focusedID == nil ? 1.0 : 0.25
            var mast = Path()
            mast.move(to: base); mast.addLine(to: top)
            context.stroke(mast, with: .color(Color.cyan.opacity(0.85 * op)), style: StrokeStyle(lineWidth: 1.3, dash: [3, 2]))
            let ring = CGRect(x: top.x - 4.5, y: top.y - 4.5, width: 9, height: 9)
            context.stroke(Path(ellipseIn: ring), with: .color(Color.cyan.opacity(op)), lineWidth: 1.3)
            var cross = Path()
            cross.move(to: CGPoint(x: top.x - 7, y: top.y)); cross.addLine(to: CGPoint(x: top.x + 7, y: top.y))
            cross.move(to: CGPoint(x: top.x, y: top.y - 7)); cross.addLine(to: CGPoint(x: top.x, y: top.y + 7))
            context.stroke(cross, with: .color(Color.cyan.opacity(0.8 * op)), lineWidth: 0.8)
            badges.append(MapBadge(anchor: top, text: "P", color: .cyan, highlighted: focusedID == nil, above: true, opacity: op))
        }

        drawBadges(badges, into: &context, size: size, minY: topY)
        drawAngleEditor(into: &context, size: size)
    }

    // MARK: - 2D Planar Terrain & Fresnel Map

    private func draw2D(_ context: inout GraphicsContext, size: CGSize) {
        let hs = halfSpanKm
        let topPad = skyTopOffset() + 8
        let bottomPad: CGFloat = 18
        let side = max(1, min(size.width - 24, size.height - topPad - bottomPad))
        let originX = (size.width - side) / 2
        let originY = topPad + (size.height - topPad - bottomPad - side) / 2
        let mapRect = CGRect(x: originX, y: originY, width: side, height: side)

        context.fill(Path(mapRect), with: .color(TVPropagationPalette.terrain.opacity(0.75)))

        var grid = Path()
        for step in 0...4 {
            let f = CGFloat(step) / 4
            let gx = originX + f * side, gy = originY + f * side
            grid.move(to: CGPoint(x: gx, y: originY)); grid.addLine(to: CGPoint(x: gx, y: originY + side))
            grid.move(to: CGPoint(x: originX, y: gy)); grid.addLine(to: CGPoint(x: originX + side, y: gy))
        }
        context.stroke(grid, with: .color(TVPropagationPalette.ink.opacity(0.07)), lineWidth: 0.5)
        context.stroke(Path(mapRect), with: .color(TVPropagationPalette.muted.opacity(0.35)), lineWidth: 0.75)

        let centerPt = point2D(xKm: 0, yKm: 0, size: size)
        for frac in [0.25, 0.5, 0.75] {
            let r = CGFloat(frac) * (side / 2)
            context.stroke(Path(ellipseIn: CGRect(x: centerPt.x - r, y: centerPt.y - r, width: r * 2, height: r * 2)),
                           with: .color(TVPropagationPalette.ink.opacity(0.06)),
                           style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
        }

        context.draw(Text("−\(Int(hs))").font(.system(size: 7, design: .monospaced)).foregroundColor(TVPropagationPalette.muted),
                     at: CGPoint(x: originX + 10, y: originY + side + 9))
        context.draw(Text("+\(Int(hs)) km").font(.system(size: 7, design: .monospaced)).foregroundColor(TVPropagationPalette.muted),
                     at: CGPoint(x: originX + side - 16, y: originY + side + 9))

        if prop.ridgeEnabled {
            let rp = point2D(xKm: prop.ridgePositionXKm, yKm: prop.ridgePositionYKm, size: size)
            let radiusPx = CGFloat(prop.ridgeRadiusKm / (hs * 2)) * side
            for ring in [1.0, 0.68, 0.36] {
                let r = radiusPx * CGFloat(ring)
                let ellipse = Path(ellipseIn: CGRect(x: rp.x - r, y: rp.y - r, width: r * 2, height: r * 2))
                context.fill(ellipse, with: .color(TVPropagationPalette.accent.opacity(0.07)))
                context.stroke(ellipse, with: .color(TVPropagationPalette.muted.opacity(ring == 1 ? 0.65 : 0.35)),
                               style: StrokeStyle(lineWidth: ring == 1 ? 1 : 0.6, dash: ring == 1 ? [4, 2] : []))
            }
            context.fill(Path(ellipseIn: CGRect(x: rp.x - 2.5, y: rp.y - 2.5, width: 5, height: 5)),
                         with: .color(TVPropagationPalette.ink))
            context.draw(Text("\(Int(prop.ridgeHeightM))m")
                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                .foregroundColor(TVPropagationPalette.ink),
                         at: CGPoint(x: rp.x, y: rp.y - 9))
        }

        if let rx = activeRX, let primary = primaryTX {
            let txPt = point2D(xKm: primary.positionKm, yKm: primary.positionYKm, size: size)
            let rxPt = point2D(xKm: rx.positionKm, yKm: rx.positionYKm, size: size)
            let dx = rxPt.x - txPt.x, dy = rxPt.y - txPt.y
            let len = max(1, hypot(dx, dy))
            let nx = -dy / len, ny = dx / len
            let report = RadioPropagationModel.evaluate(
                txXKm: primary.positionKm, txYKm: primary.positionYKm, txHeightM: primary.heightM,
                rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                frequencyHz: primary.carrierHz, settings: prop
            )
            let halfWidthPx = min(28, max(2.5, CGFloat(report.fresnelRadiusM / 12.0)))
            var upper = [CGPoint](), lower = [CGPoint]()
            for n in 0...32 {
                let f = CGFloat(n) / 32
                let cx = txPt.x + dx * f, cy = txPt.y + dy * f
                let w = halfWidthPx * sin(f * .pi)
                upper.append(CGPoint(x: cx + nx * w, y: cy + ny * w))
                lower.append(CGPoint(x: cx - nx * w, y: cy - ny * w))
            }
            var lobe = Path(); lobe.addLines(upper + Array(lower.reversed())); lobe.closeSubpath()
            context.fill(lobe, with: .color(accent.opacity(0.14)))
            context.stroke(lobe, with: .color(accent.opacity(0.28)), lineWidth: 0.5)
        }

        if let rx = activeRX {
            let rxPt = point2D(xKm: rx.positionKm, yKm: rx.positionYKm, size: size)
            for (index, tx) in model.settings.transmitters.enumerated() where model.isEffectivelyOnAir(tx) {
                let txPt = point2D(xKm: tx.positionKm, yKm: tx.positionYKm, size: size)
                let report = RadioPropagationModel.evaluate(
                    txXKm: tx.positionKm, txYKm: tx.positionYKm, txHeightM: tx.heightM,
                    rxXKm: rx.positionKm, rxYKm: rx.positionYKm, rxHeightM: rx.heightM,
                    frequencyHz: tx.carrierHz, settings: prop
                )
                let isEmph = isStationEmphasized(tx.id)
                let isPrimary = tx.id == primaryTX?.id
                let inWindow = RadioSceneEngine.isVisible(tx: tx, to: rx)
                let rayOp = (focusedID == nil || focusedID == tx.id || focusedID == rx.id) ? 1.0 : 0.16
                var link = Path(); link.move(to: txPt); link.addLine(to: rxPt)
                let baseColor = report.obstructed ? Color.orange.opacity(0.8) : (isEmph ? stationColor(index) : (isPrimary ? accent : stationColor(index).opacity(inWindow ? 0.52 : 0.22)))
                context.stroke(link, with: .color(baseColor.opacity(rayOp)),
                               style: StrokeStyle(lineWidth: isEmph ? 2.1 : (isPrimary ? 1.6 : 0.9), dash: report.obstructed ? [4, 2] : (inWindow ? [] : [2, 3])))
            }
        }

        var badges: [MapBadge] = []

        for (index, tx) in model.settings.transmitters.enumerated() {
            let pt = point2D(xKm: tx.positionKm, yKm: tx.positionYKm, size: size)
            let col = stationColor(index)
            let onAir = model.isEffectivelyOnAir(tx)
            let isEmph = isStationEmphasized(tx.id)
            let op = stationOpacity(for: tx.id)
            let r: CGFloat = isEmph ? 5.5 : (onAir ? 4.5 : 2.2)
            let dot = Path(ellipseIn: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
            context.fill(dot, with: .color((onAir || isEmph ? col : col.opacity(0.18)).opacity(op)))
            if onAir || isEmph {
                context.stroke(dot, with: .color(TVPropagationPalette.ink.opacity(0.8 * op)), lineWidth: isEmph ? 1.2 : 0.75)
                badges.append(MapBadge(anchor: pt, text: "T\(index + 1)", color: col, highlighted: isEmph, above: true, opacity: op))
            }
        }

        for (index, jam) in model.settings.interferers.enumerated() {
            let pt = point2D(xKm: jam.positionKm, yKm: jam.positionYKm, size: size)
            let col = interfererColor(index)
            let isEmph = isStationEmphasized(jam.id)
            let op = stationOpacity(for: jam.id)
            if jam.enabled, let rx = activeRX {
                let rxPt = point2D(xKm: rx.positionKm, yKm: rx.positionYKm, size: size)
                var link = Path(); link.move(to: pt); link.addLine(to: rxPt)
                let rayOp = (focusedID == nil || focusedID == jam.id || focusedID == rx.id) ? 1.0 : 0.16
                context.stroke(link, with: .color(col.opacity((isEmph ? 0.9 : 0.45) * rayOp)),
                               style: StrokeStyle(lineWidth: isEmph ? 1.8 : 1.0, dash: [3, 2]))
            }
            let r: CGFloat = isEmph ? 6 : (jam.enabled ? 5 : 3)
            var tri = Path()
            tri.move(to: CGPoint(x: pt.x, y: pt.y - r))
            tri.addLine(to: CGPoint(x: pt.x + r, y: pt.y + r * 0.85))
            tri.addLine(to: CGPoint(x: pt.x - r, y: pt.y + r * 0.85))
            tri.closeSubpath()
            context.fill(tri, with: .color((jam.enabled || isEmph ? col : col.opacity(0.25)).opacity(op)))
            if jam.enabled || isEmph {
                context.stroke(tri, with: .color(Color.black.opacity(op)), lineWidth: 0.9)
                badges.append(MapBadge(anchor: pt, text: "J\(index + 1)", color: col, highlighted: isEmph, above: true, opacity: op))
            }
        }

        let tvGold2D = Color(red: 0.96, green: 0.72, blue: 0.24)
        for (index, tv) in model.settings.tvTransmitters.enumerated() {
            let pt = point2D(xKm: tv.positionKm, yKm: tv.positionYKm, size: size)
            let isEmph = isStationEmphasized(tv.id)
            let op = stationOpacity(for: tv.id)
            if tv.enabled {
                for tvRX in model.settings.tvReceivers where tvRX.enabled && abs(tvRX.tuningHz - tv.carrierHz) <= RadioTVLinkEvaluator.captureHalfSpanHz {
                    let rxPt = point2D(xKm: tvRX.positionKm, yKm: tvRX.positionYKm, size: size)
                    var link = Path(); link.move(to: pt); link.addLine(to: rxPt)
                    let rayOp = (focusedID == nil || focusedID == tv.id || focusedID == tvRX.id) ? 1.0 : 0.16
                    context.stroke(link, with: .color(tvGold2D.opacity((isEmph ? 0.95 : 0.6) * rayOp)),
                                   style: StrokeStyle(lineWidth: isEmph ? 2.0 : 1.3, dash: [5, 3]))
                }
            }
            let r: CGFloat = isEmph ? 6 : 5
            let rect = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
            context.fill(Path(rect), with: .color((tv.enabled || isEmph ? tvGold2D : tvGold2D.opacity(0.28)).opacity(op)))
            context.stroke(Path(rect), with: .color(Color.black.opacity(op)), lineWidth: 0.9)
            badges.append(MapBadge(anchor: pt, text: "TVT\(index + 1)", color: tvGold2D, highlighted: isEmph, above: true, opacity: op))
        }
        for (index, tvRX) in model.settings.tvReceivers.enumerated() {
            let pt = point2D(xKm: tvRX.positionKm, yKm: tvRX.positionYKm, size: size)
            let isEmph = isStationEmphasized(tvRX.id)
            let op = stationOpacity(for: tvRX.id)
            let r: CGFloat = isEmph ? 6 : 5
            var diamond = Path()
            diamond.move(to: CGPoint(x: pt.x, y: pt.y - r))
            diamond.addLine(to: CGPoint(x: pt.x + r, y: pt.y))
            diamond.addLine(to: CGPoint(x: pt.x, y: pt.y + r))
            diamond.addLine(to: CGPoint(x: pt.x - r, y: pt.y))
            diamond.closeSubpath()
            context.fill(diamond, with: .color((tvRX.enabled || isEmph ? tvGold2D : tvGold2D.opacity(0.35)).opacity(op)))
            context.stroke(diamond, with: .color(Color.black.opacity(op)), lineWidth: 1)
            badges.append(MapBadge(anchor: pt, text: "TVR\(index + 1)", color: tvGold2D, highlighted: isEmph, above: false, opacity: op))
        }

        for (index, rx) in model.settings.receivers.enumerated() {
            let pt = point2D(xKm: rx.positionKm, yKm: rx.positionYKm, size: size)
            let isSelected = !model.environmentFreeMode && rx.id == activeRX?.id
            let isEmph = isStationEmphasized(rx.id)
            let op = stationOpacity(for: rx.id)
            var diamond = Path()
            let r: CGFloat = isSelected || isEmph ? 6 : 5
            diamond.move(to: CGPoint(x: pt.x, y: pt.y - r))
            diamond.addLine(to: CGPoint(x: pt.x + r, y: pt.y))
            diamond.addLine(to: CGPoint(x: pt.x, y: pt.y + r))
            diamond.addLine(to: CGPoint(x: pt.x - r, y: pt.y))
            diamond.closeSubpath()
            context.fill(diamond, with: .color((isSelected ? accent : TVPropagationPalette.ink.opacity(0.65)).opacity(op)))
            context.stroke(diamond, with: .color(Color.black.opacity(op)), lineWidth: 1)
            badges.append(MapBadge(anchor: pt, text: "R\(index + 1)", color: isSelected ? accent : TVPropagationPalette.ink, highlighted: isEmph || isSelected, above: false, opacity: op))
        }

        if model.settings.panoramaProbe.enabled {
            let p = model.settings.panoramaProbe
            let pt = point2D(xKm: p.positionKm, yKm: p.positionYKm, size: size)
            let op = focusedID == nil ? 1.0 : 0.25
            let ring = CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)
            context.stroke(Path(ellipseIn: ring), with: .color(Color.cyan.opacity(op)), lineWidth: 1.4)
            var cross = Path()
            cross.move(to: CGPoint(x: pt.x - 8, y: pt.y)); cross.addLine(to: CGPoint(x: pt.x + 8, y: pt.y))
            cross.move(to: CGPoint(x: pt.x, y: pt.y - 8)); cross.addLine(to: CGPoint(x: pt.x, y: pt.y + 8))
            context.stroke(cross, with: .color(Color.cyan.opacity(0.85 * op)), lineWidth: 0.9)
            badges.append(MapBadge(anchor: pt, text: "P", color: .cyan, highlighted: focusedID == nil, above: false, opacity: op))
        }

        drawBadges(badges, into: &context, size: size, minY: originY)
        drawAngleEditor(into: &context, size: size)
    }

    // MARK: - Interactive Antenna Angle Editor

    private func antennaInfo(for target: DragTarget) -> (name: String, color: Color, antenna: RadioAntennaSettings)? {
        let tvGold = Color(red: 0.96, green: 0.72, blue: 0.24)
        switch target {
        case .tx(let id):
            guard let idx = model.settings.transmitters.firstIndex(where: { $0.id == id }) else { return nil }
            return ("T\(idx + 1)", stationColor(idx), model.settings.transmitters[idx].antenna)
        case .rx(let id):
            guard let idx = model.settings.receivers.firstIndex(where: { $0.id == id }) else { return nil }
            return ("R\(idx + 1)", accent, model.settings.receivers[idx].antenna)
        case .interferer(let id):
            guard let idx = model.settings.interferers.firstIndex(where: { $0.id == id }) else { return nil }
            return ("J\(idx + 1)", interfererColor(idx), model.settings.interferers[idx].antenna)
        case .tvTX(let id):
            guard let idx = model.settings.tvTransmitters.firstIndex(where: { $0.id == id }) else { return nil }
            return ("TVT\(idx + 1)", tvGold, model.settings.tvTransmitters[idx].antenna)
        case .tvRX(let id):
            guard let idx = model.settings.tvReceivers.firstIndex(where: { $0.id == id }) else { return nil }
            return ("TVR\(idx + 1)", tvGold, model.settings.tvReceivers[idx].antenna)
        case .probe, .ridge:
            return nil
        }
    }

    private func stationPoint(for target: DragTarget, size: CGSize) -> CGPoint? {
        switch target {
        case .tx(let id):
            guard let s = model.settings.transmitters.first(where: { $0.id == id }) else { return nil }
            return prop.dimension == .twoD ? point2D(xKm: s.positionKm, yKm: s.positionYKm, size: size) : point1D(xKm: s.positionKm, heightM: s.heightM, size: size)
        case .rx(let id):
            guard let s = model.settings.receivers.first(where: { $0.id == id }) else { return nil }
            return prop.dimension == .twoD ? point2D(xKm: s.positionKm, yKm: s.positionYKm, size: size) : point1D(xKm: s.positionKm, heightM: s.heightM, size: size)
        case .interferer(let id):
            guard let s = model.settings.interferers.first(where: { $0.id == id }) else { return nil }
            return prop.dimension == .twoD ? point2D(xKm: s.positionKm, yKm: s.positionYKm, size: size) : point1D(xKm: s.positionKm, heightM: s.heightM, size: size)
        case .tvTX(let id):
            guard let s = model.settings.tvTransmitters.first(where: { $0.id == id }) else { return nil }
            return prop.dimension == .twoD ? point2D(xKm: s.positionKm, yKm: s.positionYKm, size: size) : point1D(xKm: s.positionKm, heightM: s.heightM, size: size)
        case .tvRX(let id):
            guard let s = model.settings.tvReceivers.first(where: { $0.id == id }) else { return nil }
            return prop.dimension == .twoD ? point2D(xKm: s.positionKm, yKm: s.positionYKm, size: size) : point1D(xKm: s.positionKm, heightM: s.heightM, size: size)
        case .probe, .ridge:
            return nil
        }
    }

    private func editAntenna(for target: DragTarget, _ update: (inout RadioAntennaSettings) -> Void) {
        switch target {
        case .tx(let id): model.editTX(id) { update(&$0.antenna) }
        case .rx(let id): model.editRX(id) { update(&$0.antenna) }
        case .interferer(let id): model.editInterferer(id) { update(&$0.antenna) }
        case .tvTX(let id): model.editTVTX(id) { update(&$0.antenna) }
        case .tvRX(let id): model.editTVRX(id) { update(&$0.antenna) }
        case .probe, .ridge: break
        }
    }

    private func drawAngleEditor(into context: inout GraphicsContext, size: CGSize) {
        guard let target = angleEditTarget,
              let info = antennaInfo(for: target),
              let center = stationPoint(for: target, size: size) else { return }
        let ringRadius: CGFloat = 36
        let beamRadius: CGFloat = 56
        let col = info.color

        // Screen angle of the antenna boresight
        let screenAngle: Double
        let halfBeamRad: Double
        if prop.dimension == .twoD {
            // 0° = +X (right), 90° = +Y (up = -screenY)
            screenAngle = -info.antenna.azimuthDegrees * .pi / 180.0
            halfBeamRad = max(8.0, min(160.0, info.antenna.horizontalBeamwidthDegrees)) * 0.5 * .pi / 180.0
        } else {
            let facingRight = cos(info.antenna.azimuthDegrees * .pi / 180.0) >= 0
            let elevRad = info.antenna.elevationDegrees * .pi / 180.0
            screenAngle = facingRight ? -elevRad : (.pi + elevRad)
            halfBeamRad = max(8.0, min(160.0, info.antenna.verticalBeamwidthDegrees)) * 0.5 * .pi / 180.0
        }

        // Translucent directional radiation cone (or full omni halo when uniform)
        if info.antenna.pattern == .uniform {
            let halo = Path(ellipseIn: CGRect(x: center.x - beamRadius * 0.72, y: center.y - beamRadius * 0.72,
                                              width: beamRadius * 1.44, height: beamRadius * 1.44))
            context.fill(halo, with: .color(col.opacity(0.10)))
            context.stroke(halo, with: .color(col.opacity(0.32)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3]))
        } else {
            var cone = Path()
            cone.move(to: center)
            cone.addArc(center: center, radius: beamRadius,
                        startAngle: .radians(screenAngle - halfBeamRad),
                        endAngle: .radians(screenAngle + halfBeamRad),
                        clockwise: false)
            cone.closeSubpath()
            context.fill(cone, with: .color(col.opacity(0.18)))
            context.stroke(cone, with: .color(col.opacity(0.55)), lineWidth: 0.9)
            if info.antenna.pattern == .bidirectional {
                var back = Path()
                back.move(to: center)
                back.addArc(center: center, radius: beamRadius * 0.85,
                            startAngle: .radians(screenAngle + .pi - halfBeamRad),
                            endAngle: .radians(screenAngle + .pi + halfBeamRad),
                            clockwise: false)
                back.closeSubpath()
                context.fill(back, with: .color(col.opacity(0.12)))
                context.stroke(back, with: .color(col.opacity(0.4)), lineWidth: 0.75)
            }
        }

        // Compass / elevation aim ring
        let ringRect = CGRect(x: center.x - ringRadius, y: center.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2)
        context.stroke(Path(ellipseIn: ringRect), with: .color(col.opacity(0.65)),
                       style: StrokeStyle(lineWidth: 1.0, dash: [3, 2]))

        // Cardinal tick marks on the ring
        for tickDeg in stride(from: 0.0, to: 360.0, by: 45.0) {
            let rad = tickDeg * .pi / 180.0
            let inner = tickDeg.truncatingRemainder(dividingBy: 90.0) == 0 ? ringRadius - 4 : ringRadius - 2
            var t = Path()
            t.move(to: CGPoint(x: center.x + CGFloat(cos(rad)) * inner, y: center.y + CGFloat(sin(rad)) * inner))
            t.addLine(to: CGPoint(x: center.x + CGFloat(cos(rad)) * ringRadius, y: center.y + CGFloat(sin(rad)) * ringRadius))
            context.stroke(t, with: .color(col.opacity(0.45)), lineWidth: 0.7)
        }

        // Boresight aim vector + draggable glowing handle
        let handle = CGPoint(x: center.x + CGFloat(cos(screenAngle)) * ringRadius,
                             y: center.y + CGFloat(sin(screenAngle)) * ringRadius)
        var arrow = Path()
        arrow.move(to: center)
        arrow.addLine(to: handle)
        context.stroke(arrow, with: .color(col), lineWidth: 1.8)

        let knob = CGRect(x: handle.x - 4.5, y: handle.y - 4.5, width: 9, height: 9)
        context.fill(Path(ellipseIn: knob), with: .color(.white))
        context.stroke(Path(ellipseIn: knob), with: .color(col), lineWidth: 1.8)
    }

    // MARK: - Hit Testing & Dragging

    private func handleDrag(location: CGPoint, translation: CGSize, size: CGSize) {
        if let aimTarget = angleEditTarget {
            guard hypot(translation.width, translation.height) >= 2.0,
                  let center = stationPoint(for: aimTarget, size: size) else { return }
            if frozenHalfSpanKm == nil {
                frozenHalfSpanKm = halfSpanKm
                frozenHeightScale = heightScale1D
            }
            let dx = Double(location.x - center.x)
            let dy = Double(-(location.y - center.y)) // +Y is up
            if prop.dimension == .twoD {
                var deg = atan2(dy, dx) * 180.0 / .pi
                if deg < 0 { deg += 360.0 }
                let snapped = deg.rounded()
                editAntenna(for: aimTarget) { $0.azimuthDegrees = snapped == 360 ? 0 : snapped }
            } else {
                let facingRight = dx >= 0
                let elev = atan2(dy, max(1.0, abs(dx))) * 180.0 / .pi
                let clampedElev = min(90.0, max(-90.0, elev.rounded()))
                editAntenna(for: aimTarget) {
                    $0.azimuthDegrees = facingRight ? 0.0 : 180.0
                    $0.elevationDegrees = clampedElev
                }
            }
            return
        }
        if dragging == nil {
            dragging = hitTest(location: location, size: size)
            if let target = dragging {
                if target.stationID != nil { selectedTarget = target }
                frozenHalfSpanKm = halfSpanKm
                frozenHeightScale = heightScale1D
            }
        }
        guard let target = dragging, hypot(translation.width, translation.height) >= 1.5 else { return }
        if prop.dimension == .twoD {
            let (x, y) = km2D(from: location, size: size)
            switch target {
            case .tx(let id): model.editTX(id) { $0.positionKm = x; $0.positionYKm = y }
            case .rx(let id): model.editRX(id) { $0.positionKm = x; $0.positionYKm = y }
            case .interferer(let id): model.editInterferer(id) { $0.positionKm = x; $0.positionYKm = y }
            case .tvTX(let id): model.editTVTX(id) { $0.positionKm = x; $0.positionYKm = y }
            case .tvRX(let id): model.editTVRX(id) { $0.positionKm = x; $0.positionYKm = y }
            case .probe: model.editPanoramaProbe { $0.positionKm = x; $0.positionYKm = y }
            case .ridge: model.edit { $0.propagation.ridgePositionXKm = x; $0.propagation.ridgePositionYKm = y }
            }
        } else {
            let (x, h) = xAndHeight1D(from: location, size: size)
            switch target {
            case .tx(let id):
                model.editTX(id) {
                    $0.positionKm = x
                    $0.heightM = min(300, max(2, h.rounded()))
                }
            case .rx(let id):
                model.editRX(id) {
                    $0.positionKm = x
                    $0.heightM = min(150, max(2, h.rounded()))
                }
            case .interferer(let id):
                model.editInterferer(id) {
                    $0.positionKm = x
                    $0.heightM = min(300, max(2, h.rounded()))
                }
            case .tvTX(let id):
                model.editTVTX(id) {
                    $0.positionKm = x
                    $0.heightM = min(300, max(2, h.rounded()))
                }
            case .tvRX(let id):
                model.editTVRX(id) {
                    $0.positionKm = x
                    $0.heightM = min(150, max(2, h.rounded()))
                }
            case .probe:
                model.editPanoramaProbe {
                    $0.positionKm = x
                    $0.heightM = min(300, max(2, h.rounded()))
                }
            case .ridge:
                model.edit {
                    $0.propagation.ridgePositionXKm = x
                    $0.propagation.ridgeHeightM = Float(min(600, max(0, h.rounded())))
                }
            }
        }
    }

    private func hitTest(location: CGPoint, size: CGSize) -> DragTarget? {
        var best: (DragTarget, CGFloat)?
        let threshold: CGFloat = 18
        func consider(_ target: DragTarget, _ pt: CGPoint) {
            let dist = hypot(location.x - pt.x, location.y - pt.y)
            if dist <= threshold, best == nil || dist < best!.1 { best = (target, dist) }
        }
        if model.settings.panoramaProbe.enabled {
            let p = model.settings.panoramaProbe
            let pt = prop.dimension == .twoD
                ? point2D(xKm: p.positionKm, yKm: p.positionYKm, size: size)
                : point1D(xKm: p.positionKm, heightM: p.heightM, size: size)
            consider(.probe, pt)
        }
        for rx in model.settings.receivers {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: rx.positionKm, yKm: rx.positionYKm, size: size)
                : point1D(xKm: rx.positionKm, heightM: rx.heightM, size: size)
            consider(.rx(rx.id), pt)
        }
        for tvRX in model.settings.tvReceivers {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: tvRX.positionKm, yKm: tvRX.positionYKm, size: size)
                : point1D(xKm: tvRX.positionKm, heightM: tvRX.heightM, size: size)
            consider(.tvRX(tvRX.id), pt)
        }
        for tv in model.settings.tvTransmitters where tv.enabled {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: tv.positionKm, yKm: tv.positionYKm, size: size)
                : point1D(xKm: tv.positionKm, heightM: tv.heightM, size: size)
            consider(.tvTX(tv.id), pt)
        }
        for jam in model.settings.interferers where jam.enabled {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: jam.positionKm, yKm: jam.positionYKm, size: size)
                : point1D(xKm: jam.positionKm, heightM: jam.heightM, size: size)
            consider(.interferer(jam.id), pt)
        }
        for tx in model.settings.transmitters where model.isEffectivelyOnAir(tx) {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: tx.positionKm, yKm: tx.positionYKm, size: size)
                : point1D(xKm: tx.positionKm, heightM: tx.heightM, size: size)
            consider(.tx(tx.id), pt)
        }
        if prop.ridgeEnabled {
            let pt = prop.dimension == .twoD
                ? point2D(xKm: prop.ridgePositionXKm, yKm: prop.ridgePositionYKm, size: size)
                : point1D(xKm: prop.ridgePositionXKm, heightM: Double(prop.ridgeHeightM), size: size)
            consider(.ridge, pt)
        }
        if best == nil {
            for jam in model.settings.interferers where !jam.enabled {
                let pt = prop.dimension == .twoD
                    ? point2D(xKm: jam.positionKm, yKm: jam.positionYKm, size: size)
                    : point1D(xKm: jam.positionKm, heightM: jam.heightM, size: size)
                consider(.interferer(jam.id), pt)
            }
            for tx in model.settings.transmitters where !model.isEffectivelyOnAir(tx) {
                let pt = prop.dimension == .twoD
                    ? point2D(xKm: tx.positionKm, yKm: tx.positionYKm, size: size)
                    : point1D(xKm: tx.positionKm, heightM: tx.heightM, size: size)
                consider(.tx(tx.id), pt)
            }
        }
        return best?.0
    }
}
