import SwiftUI
import AppKit
import AnalogCore

/// Sixteen distinct channel colours for the 16-slot TX mixer rack and waterfall
/// markers so every station reads consistently across cards, map and spectra.
func stationColor(_ index: Int) -> Color {
    let colors: [Color] = [
        EditingTool.radio.logoAccentColor,
        .cyan,
        .orange,
        .mint,
        .pink,
        .yellow,
        Color(red: 0.48, green: 0.68, blue: 1.0),
        Color(red: 0.78, green: 0.92, blue: 0.45),
        Color(red: 1.0, green: 0.45, blue: 0.38),
        Color(red: 0.68, green: 0.52, blue: 1.0),
        Color(red: 0.25, green: 0.88, blue: 0.72),
        Color(red: 1.0, green: 0.72, blue: 0.28),
        Color(red: 0.95, green: 0.42, blue: 0.78),
        Color(red: 0.45, green: 0.85, blue: 0.98),
        Color(red: 0.85, green: 0.78, blue: 0.48),
        Color(red: 0.62, green: 0.95, blue: 0.62)
    ]
    return colors[index % colors.count]
}

func interfererColor(_ index: Int) -> Color {
    let colors: [Color] = [
        Color(red: 1.0, green: 0.28, blue: 0.34),
        Color(red: 1.0, green: 0.48, blue: 0.20),
        Color(red: 0.98, green: 0.22, blue: 0.62),
        Color(red: 1.0, green: 0.36, blue: 0.22),
        Color(red: 0.92, green: 0.24, blue: 0.44),
        Color(red: 1.0, green: 0.56, blue: 0.28),
        Color(red: 0.96, green: 0.28, blue: 0.74),
        Color(red: 1.0, green: 0.22, blue: 0.24)
    ]
    return colors[index % colors.count]
}

/// Common HF / VHF / UHF / S-band quick-jump presets within 1.8–3000 MHz.
enum RadioBandPreset: String, CaseIterable, Identifiable {
    case hf160m = "160m · 1.840 MHz"
    case hf80m = "80m · 3.573 MHz"
    case hf40m = "40m · 7.074 MHz"
    case hf20m = "20m · 14.074 MHz"
    case hf10m = "10m · 28.074 MHz"
    case vhf6m = "6m · 50.1 MHz"
    case fmBroadcast = "FM · 98.5 MHz"
    case default100 = "默认 · 100.0 MHz"
    case airband = "航空 · 121.5 MHz"
    case vhf2m = "2m · 145.0 MHz"
    case uhf70cm = "70cm · 433.92 MHz"
    case ism915 = "ISM · 915.0 MHz"
    case ism2400 = "2.4G · 2412 MHz"

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .hf160m: L("160m · 1.840 MHz")
        case .hf80m: L("80m · 3.573 MHz")
        case .hf40m: L("40m · 7.074 MHz")
        case .hf20m: L("20m · 14.074 MHz")
        case .hf10m: L("10m · 28.074 MHz")
        case .vhf6m: L("6m · 50.1 MHz")
        case .fmBroadcast: L("FM · 98.5 MHz")
        case .default100: L("Default · 100.0 MHz")
        case .airband: L("Airband · 121.5 MHz")
        case .vhf2m: L("2m · 145.0 MHz")
        case .uhf70cm: L("70cm · 433.92 MHz")
        case .ism915: L("ISM · 915.0 MHz")
        case .ism2400: L("2.4G · 2412 MHz")
        }
    }

    var frequencyHz: Double {
        switch self {
        case .hf160m: 1_840_000
        case .hf80m: 3_573_000
        case .hf40m: 7_074_000
        case .hf20m: 14_074_000
        case .hf10m: 28_074_000
        case .vhf6m: 50_100_000
        case .fmBroadcast: 98_500_000
        case .default100: 100_000_000
        case .airband: 121_500_000
        case .vhf2m: 145_000_000
        case .uhf70cm: 433_920_000
        case .ism915: 915_000_000
        case .ism2400: 2_412_000_000
        }
    }
}

enum RadioFrequencyFormat {
    static func mhz(_ hz: Double, digits: Int = 3) -> String {
        String(format: "%.\(digits)f MHz", hz / 1_000_000)
    }
    static func compactMHz(_ hz: Double) -> String {
        let mhz = hz / 1_000_000
        if mhz >= 1000 { return String(format: "%.2f", mhz) }
        return String(format: "%.3f", mhz)
    }
    static func compactMHz(_ hz: Double, spanHz: Double) -> String {
        let mhz = hz / 1_000_000
        if spanHz < 12_000 { return String(format: "%.4f", mhz) }
        if mhz >= 1000 { return String(format: "%.2f", mhz) }
        return String(format: "%.3f", mhz)
    }
    static func clamped(_ hz: Double) -> Double {
        min(RadioSceneSettings.maxFrequencyHz, max(RadioSceneSettings.minFrequencyHz, hz))
    }
}

/// Waterfall overlay drawing visible transmitter carriers, receiver tuning lines,
/// and IF / sideband passband brackets.
@MainActor
enum RadioSceneMarkerOverlay {
    struct Geometry {
        let center: Double, span: Double
        let size: CGSize, traceHeight: CGFloat
        var rightSafeInset: CGFloat = 0
        func x(_ hz: Double) -> CGFloat { CGFloat((hz - center) / span + 0.5) * size.width }
        func isVisible(_ hz: Double, margin: CGFloat = 8) -> Bool {
            span > 0 && x(hz) >= -margin && x(hz) <= size.width + margin
        }
    }

    /// IF / sideband window of a receiver, in absolute frequencies (Hz).
    static func band(_ rx: RadioSceneRX) -> ClosedRange<Double> {
        if rx.parameters.usesNativeAmateur(rx.mode) {
            return (rx.tuningHz + 200)...(rx.tuningHz + 3500)
        }
        switch rx.mode {
        case .usb:
            return (rx.tuningHz + 200)...(rx.tuningHz + max(400, rx.parameters.ssb.audioBandwidthHz))
        case .lsb:
            return (rx.tuningHz - max(400, rx.parameters.ssb.audioBandwidthHz))...(rx.tuningHz - 200)
        default:
            let half = rx.parameters.bandwidth(rx.mode) / 2
            return (rx.tuningHz - half)...(rx.tuningHz + half)
        }
    }

    static func draw(_ context: inout GraphicsContext, geometry: Geometry,
                     transmitters: [RadioSceneTX], interferers: [RadioSceneInterferer] = [],
                     tvTransmitters: [RadioSceneTVTX] = [], tvReceivers: [RadioSceneTVRX] = [],
                     receivers: [RadioSceneRX], owner: UUID?,
                     shadeOwnerBand: Bool = false, soloedTX: Set<UUID> = [], hoveredID: UUID? = nil) {
        guard geometry.span > 0, geometry.size.width > 0 else { return }
        let tvGold = Color(red: 0.96, green: 0.72, blue: 0.24)
        if shadeOwnerBand, let owner, let rx = receivers.first(where: { $0.id == owner }) {
            let band = band(rx)
            let left = max(0, geometry.x(band.lowerBound)), right = min(geometry.size.width, geometry.x(band.upperBound))
            if right > left {
                context.fill(Path(CGRect(x: left, y: 0, width: right - left, height: geometry.size.height)),
                             with: .color(TVInstrumentPalette.ink.opacity(0.06)))
            }
        }
        // Terrestrial TV channel shading (6 / 8 MHz VSB vision + sound passband).
        for tv in tvTransmitters where tv.enabled {
            let left = max(0, geometry.x(tv.channelLowerHz))
            let right = min(geometry.size.width, geometry.x(tv.channelUpperHz))
            if right > left, right > 0, left < geometry.size.width {
                let hovered = tv.id == hoveredID
                context.fill(Path(CGRect(x: left, y: geometry.traceHeight, width: right - left,
                                         height: max(0, geometry.size.height - geometry.traceHeight))),
                             with: .color(tvGold.opacity(hovered ? 0.16 : 0.08)))
            }
        }
        // Interferer occupied bandwidth shading (behind lines & flags).
        for (index, jam) in interferers.enumerated() where jam.enabled {
            let half = jam.effectiveBandwidthHz / 2
            let lo = jam.carrierHz - half, hi = jam.carrierHz + half
            let left = max(0, geometry.x(lo)), right = min(geometry.size.width, geometry.x(hi))
            if right > left, right > 0, left < geometry.size.width {
                let col = interfererColor(index)
                let hovered = jam.id == hoveredID
                context.fill(Path(CGRect(x: left, y: geometry.traceHeight, width: right - left,
                                         height: max(0, geometry.size.height - geometry.traceHeight))),
                             with: .color(col.opacity(hovered ? 0.14 : 0.06)))
            }
        }
        // Receivers: IF passband bracket plus dashed tuning line.
        for (index, rx) in receivers.enumerated() {
            let active = rx.id == owner
            let hovered = rx.id == hoveredID
            let color = hovered ? Color.white : (active ? EditingTool.radio.logoAccentColor : TVInstrumentPalette.ink.opacity(0.5))
            let band = band(rx)
            let row = 5 + CGFloat(index) * 8
            let left = geometry.x(band.lowerBound), right = geometry.x(band.upperBound)
            if right > left, right > 0, left < geometry.size.width {
                let visibleLeft = max(0, left), visibleRight = min(geometry.size.width, right)
                var bracket = Path()
                bracket.move(to: CGPoint(x: visibleLeft, y: row))
                bracket.addLine(to: CGPoint(x: visibleRight, y: row))
                for edge in [left, right] where edge >= 0 && edge <= geometry.size.width {
                    bracket.move(to: CGPoint(x: edge, y: row))
                    bracket.addLine(to: CGPoint(x: edge, y: row + 5))
                }
                context.stroke(bracket, with: .color(color), lineWidth: hovered ? 2.0 : (active ? 1.5 : 1))
            }
            if geometry.isVisible(rx.tuningHz, margin: 0) {
                var line = Path()
                line.move(to: CGPoint(x: geometry.x(rx.tuningHz), y: row + 5))
                line.addLine(to: CGPoint(x: geometry.x(rx.tuningHz), y: geometry.size.height))
                context.stroke(line, with: .color(color),
                               style: StrokeStyle(lineWidth: hovered ? 1.6 : (active ? 1 : 0.6), dash: [3, 3]))
            }
        }

        // Transmitters inside this waterfall's absolute frequency window.
        var labels: [(position: CGFloat, text: String, color: Color, highlighted: Bool)] = []
        for (index, tx) in transmitters.enumerated() {
            guard geometry.isVisible(tx.carrierHz, margin: 8) else { continue }
            let position = geometry.x(tx.carrierHz)
            let baseColor = stationColor(index)
            let onAir = soloedTX.isEmpty ? tx.enabled : soloedTX.contains(tx.id)
            let hovered = tx.id == hoveredID
            if hovered {
                var glow = Path()
                glow.move(to: CGPoint(x: position, y: 0))
                glow.addLine(to: CGPoint(x: position, y: geometry.size.height))
                context.stroke(glow, with: .color(baseColor.opacity(0.35)), lineWidth: 4)
            }
            var line = Path()
            line.move(to: CGPoint(x: position, y: geometry.traceHeight))
            line.addLine(to: CGPoint(x: position, y: geometry.size.height))
            context.stroke(line, with: .color(baseColor.opacity(hovered ? 0.95 : (onAir ? 0.52 : 0.18))),
                           style: StrokeStyle(lineWidth: hovered ? 1.5 : 1, dash: onAir ? [] : [2, 3]))
            var flag = Path()
            let flagHalf: CGFloat = hovered ? 4.2 : 3.0
            flag.move(to: CGPoint(x: position - flagHalf, y: geometry.traceHeight + 1))
            flag.addLine(to: CGPoint(x: position + flagHalf, y: geometry.traceHeight + 1))
            flag.addLine(to: CGPoint(x: position, y: geometry.traceHeight + (hovered ? 8 : 6)))
            flag.closeSubpath()
            context.fill(flag, with: .color(baseColor.opacity(onAir || hovered ? 1 : 0.35)))
            labels.append((position, "T\(index + 1)", baseColor.opacity(onAir || hovered ? 1 : 0.4), hovered))
        }

        // RF interferers (J1–J8): diamond flag + dash-dot marker line.
        for (index, jam) in interferers.enumerated() {
            guard geometry.isVisible(jam.carrierHz, margin: 8) else { continue }
            let position = geometry.x(jam.carrierHz)
            let col = interfererColor(index)
            let onAir = jam.enabled
            let hovered = jam.id == hoveredID
            if hovered {
                var glow = Path()
                glow.move(to: CGPoint(x: position, y: 0))
                glow.addLine(to: CGPoint(x: position, y: geometry.size.height))
                context.stroke(glow, with: .color(col.opacity(0.42)), lineWidth: 4)
            }
            var line = Path()
            line.move(to: CGPoint(x: position, y: geometry.traceHeight))
            line.addLine(to: CGPoint(x: position, y: geometry.size.height))
            context.stroke(line, with: .color(col.opacity(hovered ? 0.98 : (onAir ? 0.65 : 0.22))),
                           style: StrokeStyle(lineWidth: hovered ? 1.5 : 1, dash: onAir ? [4, 2] : [2, 3]))
            let r: CGFloat = hovered ? 4.2 : 3.2
            let cy = geometry.traceHeight + r + 1
            var diamond = Path()
            diamond.move(to: CGPoint(x: position, y: cy - r))
            diamond.addLine(to: CGPoint(x: position + r, y: cy))
            diamond.addLine(to: CGPoint(x: position, y: cy + r))
            diamond.addLine(to: CGPoint(x: position - r, y: cy))
            diamond.closeSubpath()
            context.fill(diamond, with: .color(col.opacity(onAir || hovered ? 1 : 0.35)))
            labels.append((position, "J\(index + 1)", col.opacity(onAir || hovered ? 1 : 0.42), hovered))
        }

        // Terrestrial TV Broadcast Transmitters (TVT1–TVT2): vision carrier + sound carrier markers.
        for (index, tv) in tvTransmitters.enumerated() {
            let hovered = tv.id == hoveredID
            let onAir = tv.enabled
            if geometry.isVisible(tv.carrierHz, margin: 8) {
                let pos = geometry.x(tv.carrierHz)
                var line = Path()
                line.move(to: CGPoint(x: pos, y: geometry.traceHeight))
                line.addLine(to: CGPoint(x: pos, y: geometry.size.height))
                context.stroke(line, with: .color(tvGold.opacity(hovered ? 0.98 : (onAir ? 0.72 : 0.22))),
                               style: StrokeStyle(lineWidth: hovered ? 1.8 : 1.2, dash: onAir ? [] : [2, 3]))
                labels.append((pos, "TVT\(index + 1)", tvGold.opacity(onAir || hovered ? 1 : 0.4), hovered))
            }
            if onAir && geometry.isVisible(tv.soundCarrierHz, margin: 8) {
                let pos = geometry.x(tv.soundCarrierHz)
                var line = Path()
                line.move(to: CGPoint(x: pos, y: geometry.traceHeight))
                line.addLine(to: CGPoint(x: pos, y: geometry.size.height))
                context.stroke(line, with: .color(tvGold.opacity(hovered ? 0.85 : 0.45)),
                               style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                labels.append((pos, "TV\(index + 1)·S", tvGold.opacity(0.85), hovered))
            }
        }

        // Terrestrial TV Receivers (TVR1–TVR2): 6/8 MHz channel passband bracket + tuning line.
        for (index, tvRX) in tvReceivers.enumerated() {
            let hovered = tvRX.id == hoveredID
            let col = hovered ? Color.white : tvGold.opacity(tvRX.enabled ? 0.88 : 0.35)
            let row = 5 + CGFloat(receivers.count + index) * 8
            let left = geometry.x(tvRX.channelLowerHz), right = geometry.x(tvRX.channelUpperHz)
            if right > left, right > 0, left < geometry.size.width {
                let visL = max(0, left), visR = min(geometry.size.width, right)
                var bracket = Path()
                bracket.move(to: CGPoint(x: visL, y: row))
                bracket.addLine(to: CGPoint(x: visR, y: row))
                for edge in [left, right] where edge >= 0 && edge <= geometry.size.width {
                    bracket.move(to: CGPoint(x: edge, y: row))
                    bracket.addLine(to: CGPoint(x: edge, y: row + 5))
                }
                context.stroke(bracket, with: .color(col), lineWidth: hovered ? 2.0 : 1.2)
            }
            if geometry.isVisible(tvRX.tuningHz, margin: 8) {
                let pos = geometry.x(tvRX.tuningHz)
                var line = Path()
                line.move(to: CGPoint(x: pos, y: row + 5))
                line.addLine(to: CGPoint(x: pos, y: geometry.size.height))
                context.stroke(line, with: .color(col), style: StrokeStyle(lineWidth: hovered ? 1.5 : 0.9, dash: [4, 3]))
                labels.append((pos, "TVR\(index + 1)", col, hovered))
            }
        }

        drawLabels(labels, into: &context, geometry: geometry)
    }

    /// Stacks colliding labels into up to four rows while respecting `rightSafeInset`
    /// on row 0 so the "Now" badge on the wideband waterfall is never overwritten.
    private static func drawLabels(_ labels: [(position: CGFloat, text: String, color: Color, highlighted: Bool)],
                                   into context: inout GraphicsContext, geometry: Geometry) {
        var rows = [[ClosedRange<CGFloat>]](repeating: [], count: 4)
        if geometry.rightSafeInset > 0 {
            let blockedStart = max(0, geometry.size.width - geometry.rightSafeInset)
            rows[0].append(blockedStart...geometry.size.width)
        }
        for label in labels {
            let width = CGFloat(label.text.count) * 5.2 + 6
            let x = min(geometry.size.width - 3 - width / 2, max(3 + width / 2, label.position))
            let range = (x - width / 2)...(x + width / 2)
            let row = (0..<rows.count).first { rows[$0].allSatisfy { !$0.overlaps(range) } } ?? rows.count - 1
            rows[row].append(range)
            let y = geometry.traceHeight + 13 + CGFloat(row) * 10
            let pill = CGRect(x: x - width / 2, y: y - 5, width: width, height: 10)
            context.fill(Path(roundedRect: pill, cornerRadius: 2),
                         with: .color(Color.black.opacity(label.highlighted ? 0.85 : 0.58)))
            if label.highlighted {
                context.stroke(Path(roundedRect: pill, cornerRadius: 2), with: .color(label.color), lineWidth: 0.8)
            }
            context.draw(Text(label.text).font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundColor(label.color),
                at: CGPoint(x: x, y: y), anchor: .center)
        }
    }
}

/// Dedicated marker canvas subscribed to `markerSignal` and `hover` so paused-state
/// edits and cross-panel hovers repaint immediately without rebuilding station cards.
@MainActor
struct RadioWaterfallMarkerView: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    @ObservedObject var hover: RadioHoverState
    let center: Double
    let span: Double
    let traceHeight: CGFloat
    let owner: UUID?
    var shadeOwnerBand: Bool = false
    var rightSafeInset: CGFloat = 0

    init(model: RadioSceneModel, center: Double, span: Double, traceHeight: CGFloat,
         owner: UUID?, shadeOwnerBand: Bool = false, rightSafeInset: CGFloat = 0) {
        self.model = model
        self.markerSignal = model.markerSignal
        self.hover = model.hover
        self.center = center
        self.span = span
        self.traceHeight = traceHeight
        self.owner = owner
        self.shadeOwnerBand = shadeOwnerBand
        self.rightSafeInset = rightSafeInset
    }

    var body: some View {
        Canvas { context, size in
            let isLocal = model.environmentMode == .local
            RadioSceneMarkerOverlay.draw(
                &context,
                geometry: .init(center: center, span: max(1, span), size: size,
                                traceHeight: traceHeight, rightSafeInset: rightSafeInset),
                transmitters: isLocal ? model.settings.transmitters : [],
                interferers: isLocal ? model.settings.interferers : [],
                tvTransmitters: isLocal ? model.settings.tvTransmitters : [],
                tvReceivers: isLocal ? model.settings.tvReceivers : [],
                receivers: model.settings.receivers,
                owner: owner,
                shadeOwnerBand: shadeOwnerBand,
                soloedTX: isLocal ? model.soloedTX : [],
                hoveredID: isLocal ? hover.stationID : nil
            )
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Interactive Narrowband RX Passband & Tuning Surface

/// Interactive overlay on RX narrowband waterfall:
/// - Drag either passband bracket edge (`resizeLeftRight` cursor) to adjust IF / audio bandwidth directly.
/// - Drag the center tuning line or bracket interior (`openHand` cursor) to scrub RX tuning.
/// - Click anywhere else on the waterfall to click-to-tune immediately.
struct RadioRXSpectrumDragSurface: NSViewRepresentable {
    let rx: RadioSceneRX
    let centerHz: Double
    let spanHz: Double
    let onTune: (Double) -> Void
    let onBandwidthDelta: (Double) -> Void

    final class Surface: NSView {
        enum DragPart { case tuning, lowerEdge, upperEdge, directScrub }
        var rx = RadioSceneRX()
        var centerHz = 100_000_000.0
        var spanHz = 96_000.0
        var onTune: ((Double) -> Void)?
        var onBandwidthDelta: ((Double) -> Void)?

        private var activePart: DragPart?
        private var previousX: CGFloat = 0
        private var scrubAnchorHz: Double = 100_000_000.0

        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private func x(_ hz: Double) -> CGFloat {
            guard spanHz > 0 else { return 0 }
            return CGFloat((hz - centerHz) / spanHz + 0.5) * bounds.width
        }

        private var edgeTargets: [(DragPart, NSRect)] {
            guard bounds.width > 0, spanHz > 0 else { return [] }
            let passband = RadioSceneMarkerOverlay.band(rx)
            var result: [(DragPart, NSRect)] = []
            let lx = x(passband.lowerBound), rxPos = x(passband.upperBound)
            if rx.mode != .usb, lx >= -4 && lx <= bounds.width + 4 {
                result.append((.lowerEdge, NSRect(x: lx - 6, y: 0, width: 12, height: 24)))
            }
            if rx.mode != .lsb, rxPos >= -4 && rxPos <= bounds.width + 4 {
                result.append((.upperEdge, NSRect(x: rxPos - 6, y: 0, width: 12, height: 24)))
            }
            let cx = x(rx.tuningHz)
            if cx >= 0 && cx <= bounds.width {
                result.append((.tuning, NSRect(x: cx - 6, y: 0, width: 12, height: bounds.height)))
            }
            return result
        }

        private func part(at pt: NSPoint) -> DragPart {
            for (part, rect) in edgeTargets where rect.contains(pt) {
                return part
            }
            return .directScrub
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .crosshair)
            for (part, rect) in edgeTargets.reversed() {
                addCursorRect(rect.intersection(bounds), cursor: part == .tuning ? .openHand : .resizeLeftRight)
            }
        }

        override func scrollWheel(with event: NSEvent) {
            super.scrollWheel(with: event)
        }

        override func mouseDown(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            let hit = part(at: pt)
            activePart = hit
            previousX = event.locationInWindow.x
            scrubAnchorHz = centerHz
            if hit == .directScrub, bounds.width > 0 {
                let target = centerHz + (Double(pt.x / bounds.width) - 0.5) * spanHz
                onTune?(RadioFrequencyFormat.clamped(target))
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let activePart, bounds.width > 0 else { return }
            let dx = Double(event.locationInWindow.x - previousX)
            previousX = event.locationInWindow.x
            let hzPerPt = spanHz / Double(bounds.width) * (event.modifierFlags.contains(.shift) ? 0.1 : 1.0)

            switch activePart {
            case .tuning:
                onTune?(RadioFrequencyFormat.clamped(rx.tuningHz + dx * hzPerPt))
            case .upperEdge:
                onBandwidthDelta?(dx * hzPerPt)
            case .lowerEdge:
                onBandwidthDelta?(-dx * hzPerPt)
            case .directScrub:
                let pt = convert(event.locationInWindow, from: nil)
                let target = scrubAnchorHz + (Double(pt.x / bounds.width) - 0.5) * spanHz
                onTune?(RadioFrequencyFormat.clamped(target))
            }
            window?.invalidateCursorRects(for: self)
        }

        override func mouseUp(with event: NSEvent) {
            activePart = nil
        }
    }

    func makeNSView(context: Context) -> Surface { Surface() }

    func updateNSView(_ view: Surface, context: Context) {
        view.rx = rx
        view.centerHz = centerHz
        view.spanHz = spanHz
        view.onTune = onTune
        view.onBandwidthDelta = onBandwidthDelta
        view.window?.invalidateCursorRects(for: view)
        view.toolTip = L("Click or drag to tune · drag passband bracket edges to resize IF bandwidth · Shift for fine control")
    }
}
