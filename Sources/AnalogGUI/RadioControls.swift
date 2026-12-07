import SwiftUI
import AppKit
import CoreText
import AnalogCore

/// Continuous moving surface for primary transport selectors.
struct RadioSelectionStrip<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var height: CGFloat = 36
    var texture = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered: Option?
    private let accent = EditingTool.radio.logoAccentColor
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width / CGFloat(max(1, options.count))
            ZStack(alignment: .leading) {
                Rectangle().fill(.white).shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                Rectangle().fill(accent)
                    .frame(width: width, height: height)
                    .overlay {
                        if texture {
                            Canvas { context, size in
                                var grid = Path()
                                for x in stride(from: CGFloat(0), through: size.width, by: 8) {
                                    grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
                                }
                                for y in stride(from: CGFloat(0), through: size.height, by: 8) {
                                    grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
                                }
                                context.stroke(grid, with: .color(.white.opacity(0.25)), lineWidth: 0.5)
                            }
                            .opacity(hovered == selection && enabled ? 1 : 0.6)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: hovered)
                            .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .offset(x: CGFloat(options.firstIndex(of: selection) ?? 0) * width)
                    .animation(reduceMotion ? nil : .timingCurve(0.22, 0.75, 0.25, 1, duration: 0.32), value: selection)
                HStack(spacing: 0) {
                    ForEach(options, id: \.self) { option in
                        Button { if selection != option { selection = option } } label: {
                            Text(label(option)).font(.system(size: height >= 36 ? 12 : 10, weight: .semibold))
                                .lineLimit(1).minimumScaleFactor(0.75).frame(width: width, height: height)
                        }.buttonStyle(ToolModeButtonStyle())
                            .onHover { hovered = $0 ? option : nil }
                            .accessibilityAddTraits(selection == option ? .isSelected : [])
                    }
                }
            }
        }.frame(height: height).opacity(enabled ? 1 : 0.4)
            .accessibilityElement(children: .contain)
    }
}

/// Dark recessed instrument tab strip matching `TVReceptionView`'s `SpectrumTabStyle`
/// so sub-panel selectors (`1D/2D`, `RX1/RX2`, `×1..×8`, mixer filter) blend into
/// dark instrument housings instead of glaring white blocks.
struct RadioDarkTabStrip<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var height: CGFloat = 20
    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button {
                    if selection != option { selection = option }
                } label: {
                    Text(label(option))
                        .font(.system(size: 8.5, weight: selected ? .bold : .medium, design: .monospaced))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(selected ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                        .padding(.horizontal, 6)
                        .frame(maxWidth: .infinity)
                        .frame(height: height)
                        .background(selected ? accent.opacity(0.28) : Color.black.opacity(0.5))
                        .overlay(
                            Rectangle()
                                .stroke(selected ? accent.opacity(0.85) : Color.white.opacity(0.1), lineWidth: selected ? 0.8 : 0.5)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct RadioActionButton: View {
    let title: String
    let symbol: String
    var active = false
    var height: CGFloat = 36
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    private let accent = EditingTool.radio.logoAccentColor
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                    .scaleEffect(hovered && enabled && !reduceMotion ? 1.12 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovered)
                Text(title).font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.75)
            }.frame(maxWidth: .infinity).frame(height: height)
                .background(Rectangle().fill(active ? accent : .white).shadow(color: .black.opacity(0.35), radius: 4, y: 2))
        }.buttonStyle(ToolModeButtonStyle()).opacity(enabled ? 1 : 0.4)
            .onHover { hovered = $0 }.accessibilityLabel(title)
    }
}

/// Pure hold-to-confirm state machine shared by `RadioHoldActionButton` and unit tests.
struct RadioHoldGate {
    let duration: TimeInterval
    private(set) var holding = false
    private(set) var triggered = false
    private(set) var progress: Double = 0

    init(duration: TimeInterval = 0.75) {
        self.duration = max(0.1, duration)
    }

    mutating func begin() {
        holding = true
        triggered = false
        progress = 0
    }

    /// Advances elapsed hold time; returns `true` once when the threshold is crossed.
    mutating func update(elapsed: TimeInterval) -> Bool {
        guard holding, !triggered else { return false }
        progress = min(1, max(0, elapsed / duration))
        if progress >= 1 {
            triggered = true
            holding = false
            return true
        }
        return false
    }

    /// Ends the gesture; returns `true` if the user released early before confirmation.
    mutating func end() -> Bool {
        let wasAborted = holding && !triggered
        holding = false
        triggered = false
        progress = 0
        return wasAborted
    }
}

/// Industrial transport action button that requires press-and-hold confirmation to
/// prevent accidental triggers (e.g. Reset beside Play/Pause and Environment switch).
@MainActor
struct RadioHoldActionButton: View {
    let title: String
    let holdTitle: String
    let symbol: String
    var height: CGFloat = 36
    var holdDuration: TimeInterval = 0.75
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false
    @State private var gate = RadioHoldGate()
    @State private var hintFlash = false
    @State private var completedFlash = false
    @State private var holdTask: Task<Void, Never>?
    @State private var flashTask: Task<Void, Never>?
    @State private var buttonSize: CGSize = .zero

    private let accent = EditingTool.radio.logoAccentColor

    var body: some View {
        let displayTitle: String = {
            if completedFlash { return L("Done") }
            if gate.holding || hintFlash { return holdTitle }
            return title
        }()
        let displaySymbol = completedFlash ? "checkmark" : symbol

        ZStack(alignment: .leading) {
            Rectangle()
                .fill(completedFlash ? Color.green.opacity(0.9) : Color.white)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)

            if gate.progress > 0 {
                Rectangle()
                    .fill(accent)
                    .frame(width: max(0, buttonSize.width * gate.progress))
            }

            // Subtle bottom hold track cue
            VStack {
                Spacer(minLength: 0)
                Rectangle()
                    .fill(hintFlash ? Color.orange : Color.black.opacity(gate.holding ? 0.25 : 0.12))
                    .frame(height: 2)
            }

            HStack(spacing: 5) {
                Image(systemName: displaySymbol)
                    .font(.system(size: 10, weight: .bold))
                    .scaleEffect(hovered && enabled && !reduceMotion ? 1.1 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                Text(displayTitle)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(completedFlash ? Color.black : Color.black.opacity(0.92))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay(
            Rectangle()
                .stroke(hintFlash ? Color.orange : (gate.holding ? accent : Color.clear), lineWidth: hintFlash || gate.holding ? 1.2 : 0)
        )
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { buttonSize = geo.size }
                    .onChange(of: geo.size) { buttonSize = $0 }
            }
        )
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
        .onHover { hovered = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard enabled else { return }
                    let inside = CGRect(origin: .zero, size: buttonSize).insetBy(dx: -8, dy: -8).contains(value.location)
                    if !inside {
                        cancelHold(showHint: false)
                        return
                    }
                    if !gate.holding && !gate.triggered {
                        startHold()
                    }
                }
                .onEnded { _ in
                    let aborted = gate.end()
                    holdTask?.cancel()
                    holdTask = nil
                    if aborted {
                        triggerHintFlash()
                    }
                }
        )
        .onDisappear {
            holdTask?.cancel()
            flashTask?.cancel()
        }
        .help(L("Press and hold to reset"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(L("Press and hold to reset"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            action()
        }
    }

    private func startHold() {
        holdTask?.cancel()
        flashTask?.cancel()
        hintFlash = false
        completedFlash = false
        gate = RadioHoldGate(duration: holdDuration)
        gate.begin()
        let started = ContinuousClock.now
        let total = holdDuration
        holdTask = Task { @MainActor in
            while !Task.isCancelled {
                let elapsed = ContinuousClock.now - started
                let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
                if gate.update(elapsed: seconds) {
                    NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
                    completedFlash = true
                    action()
                    flashTask?.cancel()
                    flashTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(550))
                        completedFlash = false
                    }
                    break
                }
                if seconds >= total + 0.05 { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cancelHold(showHint: Bool) {
        holdTask?.cancel()
        holdTask = nil
        let aborted = gate.end()
        if showHint && aborted {
            triggerHintFlash()
        }
    }

    private func triggerHintFlash() {
        hintFlash = true
        flashTask?.cancel()
        flashTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(850))
            hintFlash = false
        }
    }
}

struct RadioPanelSurface: ViewModifier {
    func body(content: Content) -> some View {
        content.foregroundStyle(TVPropagationPalette.ink)
            .background(Rectangle().fill(TVPropagationPalette.panel).shadow(color: .black.opacity(0.4), radius: 5, y: 2))
            .overlay(Rectangle().stroke(TVPropagationPalette.ink.opacity(0.08), lineWidth: 1).allowsHitTesting(false))
            .environment(\.colorScheme, .dark).tint(EditingTool.radio.logoAccentColor)
    }
}

/// Uses the television's native silver dial and editable seven-segment readout
/// inside spacious service popovers.
struct RadioRotaryParameter: View {
    let name: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let initial: Double
    var scale = 1.0
    var step: Float = 0.1
    var unit = ""
    var digits = 1
    var percent = false
    var body: some View {
        TVRotaryParameter(name: name, value: Binding(
            get: { Float(value/scale) }, set: { value = Double($0)*scale }),
            range: Float(range.lowerBound/scale)...Float(range.upperBound/scale),
            initial: Float(initial/scale), step: step, unit: unit, digits: digits, percent: percent)
    }
}

// MARK: - SDR Per-Digit Scroll & Vertical-Drag VFO Tuner

/// Native per-digit SDR frequency display (1.800 – 3000.000 MHz).
/// - Scroll wheel or vertical drag over any digit steps that exact decimal place
///   seamlessly across MHz boundaries (no `.000 MHz` hard wall).
/// - Hold Shift for 0.1× fine step on the hovered digit.
/// - Double-click (or press Return while focused) to type an exact MHz value.
struct RadioVFODisplay: NSViewRepresentable {
    @Binding var frequencyHz: Double
    let decimals: Int
    let color: NSColor
    let enabled: Bool
    let fontSize: CGFloat
    let onRequestTextEdit: () -> Void

    final class Surface: NSControl {
        var frequencyHz: Double = 100_000_000 { didSet { if oldValue != frequencyHz { needsDisplay = true } } }
        var decimals: Int = 3 { didSet { if oldValue != decimals { needsDisplay = true } } }
        var accentColor: NSColor = .systemPurple { didSet { if !oldValue.isEqual(accentColor) { needsDisplay = true } } }
        var activeEnabled: Bool = true { didSet { if oldValue != activeEnabled { needsDisplay = true } } }
        var fontSize: CGFloat = 10.5 { didSet { if oldValue != fontSize { needsDisplay = true } } }
        var onChange: ((Double) -> Void)?
        var onRequestTextEdit: (() -> Void)?

        private var tracking: NSTrackingArea?
        private var hoveredSlot: Int? { didSet { if oldValue != hoveredSlot { needsDisplay = true } } }
        private var selectedSlot: Int = 6 { didSet { if oldValue != selectedSlot { needsDisplay = true } } }
        private var dragSlot: Int?
        private var dragStartY: CGFloat = 0
        private var dragStartHz: Double = 100_000_000
        private var wheelRemainder: Double = 0

        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        private struct GlyphItem {
            let char: Character
            let stepHz: Double?
            let slotIndex: Int?
            let isLeadingZero: Bool
            var rect: NSRect = .zero
        }

        private func buildItems() -> [GlyphItem] {
            // Represent frequency in integer units of the smallest displayed place.
            let unitHz: Double = decimals == 4 ? 100.0 : 1_000.0
            let clamped = RadioFrequencyFormat.clamped(frequencyHz)
            let totalUnits = Int64((clamped / unitHz).rounded())
            let mhzInt = Int(totalUnits / Int64(decimals == 4 ? 10_000 : 1_000))
            let fracInt = Int(totalUnits % Int64(decimals == 4 ? 10_000 : 1_000))

            let intPowers: [Double] = [1_000_000_000, 100_000_000, 10_000_000, 1_000_000]
            let intDivisors = [1000, 100, 10, 1]
            var items: [GlyphItem] = []
            var seenNonZero = false
            var slot = 0

            for idx in 0..<4 {
                let d = (mhzInt / intDivisors[idx]) % 10
                if d != 0 || idx == 3 { seenNonZero = true }
                let ch = Character(UnicodeScalar(48 + d)!)
                items.append(GlyphItem(char: ch, stepHz: intPowers[idx], slotIndex: slot, isLeadingZero: !seenNonZero))
                slot += 1
            }

            items.append(GlyphItem(char: ".", stepHz: nil, slotIndex: nil, isLeadingZero: false))

            if decimals == 4 {
                let fracPowers: [Double] = [100_000, 10_000, 1_000, 100]
                let fracDivisors = [1000, 100, 10, 1]
                for idx in 0..<4 {
                    if idx == 3 {
                        items.append(GlyphItem(char: ".", stepHz: nil, slotIndex: nil, isLeadingZero: false))
                    }
                    let d = (fracInt / fracDivisors[idx]) % 10
                    let ch = Character(UnicodeScalar(48 + d)!)
                    items.append(GlyphItem(char: ch, stepHz: fracPowers[idx], slotIndex: slot, isLeadingZero: false))
                    slot += 1
                }
            } else {
                let fracPowers: [Double] = [100_000, 10_000, 1_000]
                let fracDivisors = [100, 10, 1]
                for idx in 0..<3 {
                    let d = (fracInt / fracDivisors[idx]) % 10
                    let ch = Character(UnicodeScalar(48 + d)!)
                    items.append(GlyphItem(char: ch, stepHz: fracPowers[idx], slotIndex: slot, isLeadingZero: false))
                    slot += 1
                }
            }

            let digitW = max(5.6, fontSize * 0.62)
            let dotW = max(2.8, fontSize * 0.30)
            let totalW = items.reduce(CGFloat(0)) { $0 + ($1.stepHz == nil ? dotW : digitW) }
            var x = max(2, (bounds.width - totalW) / 2)
            for i in items.indices {
                let w = items[i].stepHz == nil ? dotW : digitW
                items[i].rect = NSRect(x: x, y: 1, width: w, height: max(1, bounds.height - 2))
                x += w
            }
            return items
        }

        private func slotAt(_ point: NSPoint) -> (slot: Int, stepHz: Double)? {
            let items = buildItems()
            if let hit = items.first(where: { $0.slotIndex != nil && $0.rect.insetBy(dx: -1, dy: -2).contains(point) }),
               let slot = hit.slotIndex, let step = hit.stepHz {
                return (slot, step)
            }
            // Snap to nearest digit column if slightly on a dot separator.
            let digits = items.compactMap { item -> (Int, Double, CGFloat)? in
                guard let s = item.slotIndex, let st = item.stepHz else { return nil }
                return (s, st, abs(item.rect.midX - point.x))
            }
            if let nearest = digits.min(by: { $0.2 < $1.2 }), nearest.2 < 10 {
                return (nearest.0, nearest.1)
            }
            return nil
        }

        private func step(forSlot target: Int) -> Double {
            buildItems().first(where: { $0.slotIndex == target })?.stepHz ?? 1_000
        }

        private func applyHz(_ next: Double) {
            let clamped = RadioFrequencyFormat.clamped(next)
            guard clamped != frequencyHz else { return }
            frequencyHz = clamped
            onChange?(clamped)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect],
                owner: self, userInfo: nil
            )
            addTrackingArea(area)
            tracking = area
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeUpDown)
        }

        override func mouseMoved(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            hoveredSlot = slotAt(pt)?.slot
        }

        override func mouseExited(with event: NSEvent) {
            hoveredSlot = nil
        }

        override func mouseDown(with event: NSEvent) {
            let pt = convert(event.locationInWindow, from: nil)
            if event.clickCount >= 2 {
                onRequestTextEdit?()
                return
            }
            window?.makeFirstResponder(self)
            wheelRemainder = 0
            if let hit = slotAt(pt) {
                selectedSlot = hit.slot
                dragSlot = hit.slot
            } else {
                dragSlot = selectedSlot
            }
            dragStartY = event.locationInWindow.y
            dragStartHz = frequencyHz
            needsDisplay = true
        }

        override func mouseDragged(with event: NSEvent) {
            guard let slot = dragSlot else { return }
            let dy = Double(event.locationInWindow.y - dragStartY)
            let steps = (dy / 6.0).rounded(.towardZero)
            let fine = event.modifierFlags.contains(.shift) ? 0.1 : 1.0
            applyHz(dragStartHz + steps * step(forSlot: slot) * fine)
        }

        override func mouseUp(with event: NSEvent) {
            dragSlot = nil
        }

        override func scrollWheel(with event: NSEvent) {
            // Pass horizontal/diagonal trackpad swipes & momentum tails straight through to
            // the enclosing mixer / page scroll views so scrolling never snags.
            if !event.momentumPhase.isEmpty || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 0.6 {
                super.scrollWheel(with: event)
                return
            }
            let pt = convert(event.locationInWindow, from: nil)
            guard let hit = slotAt(pt) else {
                super.scrollWheel(with: event)
                return
            }
            if event.phase.contains(.began) { wheelRemainder = 0 }
            hoveredSlot = hit.slot
            selectedSlot = hit.slot
            let delta = Double(event.scrollingDeltaY) * (event.isDirectionInvertedFromDevice ? -1 : 1)
            wheelRemainder += delta / (event.hasPreciseScrollingDeltas ? 7.0 : 1.0)
            let steps = wheelRemainder.rounded(.towardZero)
            guard steps != 0 else { return }
            wheelRemainder -= steps
            let fine = event.modifierFlags.contains(.shift) ? 0.1 : 1.0
            applyHz(frequencyHz + steps * hit.stepHz * fine)
        }

        override func keyDown(with event: NSEvent) {
            let maxSlot = decimals == 4 ? 7 : 6
            let fine = event.modifierFlags.contains(.shift) ? 0.1 : 1.0
            switch event.keyCode {
            case 123: selectedSlot = max(0, selectedSlot - 1) // Left
            case 124: selectedSlot = min(maxSlot, selectedSlot + 1) // Right
            case 126: applyHz(frequencyHz + step(forSlot: selectedSlot) * fine) // Up
            case 125: applyHz(frequencyHz - step(forSlot: selectedSlot) * fine) // Down
            case 36, 76: onRequestTextEdit?() // Return / Enter
            default: super.keyDown(with: event)
            }
        }

        override func draw(_ dirtyRect: NSRect) {
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            let items = buildItems()
            let isFirstResponder = window?.firstResponder === self
            let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold) as CTFont
            let dotFont = NSFont.monospacedSystemFont(ofSize: max(8, fontSize - 1), weight: .bold) as CTFont
            let textMatrix = context.textMatrix
            let textPosition = context.textPosition
            context.saveGState()
            context.textMatrix = .identity
            defer {
                context.restoreGState()
                context.textMatrix = textMatrix
                context.textPosition = textPosition
            }

            for item in items {
                let isHovered = item.slotIndex != nil && item.slotIndex == hoveredSlot
                let isFocusedSlot = isFirstResponder && item.slotIndex != nil && item.slotIndex == selectedSlot
                if isHovered || isFocusedSlot {
                    let highlightRect = item.rect.insetBy(dx: 0.3, dy: 0.5)
                    let bg = accentColor.withAlphaComponent(isHovered ? 0.24 : 0.16)
                    bg.setFill()
                    NSBezierPath(roundedRect: highlightRect, xRadius: 1.5, yRadius: 1.5).fill()
                    // Top & bottom step ticks indicating vertical scroll/drag
                    accentColor.withAlphaComponent(0.85).setFill()
                    NSRect(x: highlightRect.minX + 1, y: bounds.maxY - 2, width: max(1, highlightRect.width - 2), height: 1).fill()
                    NSRect(x: highlightRect.minX + 1, y: 1, width: max(1, highlightRect.width - 2), height: 1).fill()
                }

                let textColor: NSColor
                if !activeEnabled {
                    textColor = NSColor(white: 0.52, alpha: item.isLeadingZero ? 0.22 : 0.72)
                } else if item.isLeadingZero {
                    textColor = accentColor.withAlphaComponent(0.22)
                } else if item.stepHz == nil {
                    textColor = accentColor.withAlphaComponent(0.65)
                } else {
                    textColor = accentColor
                }

                // Each slot contains one ASCII glyph. Mapping it directly avoids the
                // attributed-string typesetter for both measurement and drawing.
                guard let ascii = item.char.asciiValue else { continue }
                var codeUnit = UniChar(ascii)
                var glyph: CGGlyph = 0
                let glyphFont = item.stepHz == nil ? dotFont : font
                guard CTFontGetGlyphsForCharacters(glyphFont, &codeUnit, &glyph, 1) else { continue }
                let advance = CTFontGetAdvancesForGlyphs(glyphFont, .horizontal, &glyph, nil, 1)
                let ascent = CTFontGetAscent(glyphFont)
                let descent = CTFontGetDescent(glyphFont)
                var position = CGPoint(
                    x: item.rect.midX - advance / 2,
                    y: bounds.midY - (ascent - descent) / 2
                )
                textColor.setFill()
                CTFontDrawGlyphs(glyphFont, &glyph, &position, 1, context)
            }
        }
    }

    func makeNSView(context: Context) -> Surface {
        let v = Surface()
        v.wantsLayer = true
        v.layerContentsRedrawPolicy = .onSetNeedsDisplay
        v.clipsToBounds = true
        v.setAccessibilityRole(.incrementor)
        v.setAccessibilityLabel(L("SDR frequency VFO (MHz)"))
        return v
    }

    func updateNSView(_ v: Surface, context: Context) {
        v.frequencyHz = frequencyHz
        v.decimals = decimals
        v.accentColor = color
        v.activeEnabled = enabled
        v.fontSize = fontSize
        v.onChange = { next in frequencyHz = next }
        v.onRequestTextEdit = onRequestTextEdit
        v.toolTip = L("SDR VFO: scroll or drag vertically on any digit to tune · Shift for 0.1× fine step · double-click to enter MHz")
    }
}

/// Complete SDR frequency tuner with per-digit scroll/drag, double-click direct
/// keyboard MHz input, optional unit label, and single-chevron band/sync menu.
@MainActor
struct RadioVFOControl<MenuItems: View>: View {
    @Binding var frequencyHz: Double
    let color: Color
    let enabled: Bool
    var decimals: Int = 3
    var fontSize: CGFloat = 10.5
    var showsUnit = false
    @ViewBuilder let menuItems: () -> MenuItems

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private func formatted(_ hz: Double) -> String {
        String(format: decimals == 4 ? "%.4f" : "%.3f", hz / 1_000_000)
    }

    private func beginEdit() {
        draft = formatted(frequencyHz)
        editing = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "MHz", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "M", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespaces)
        if let mhz = Double(cleaned), mhz.isFinite {
            frequencyHz = RadioFrequencyFormat.clamped(mhz * 1_000_000)
        }
        editing = false
    }

    var body: some View {
        HStack(spacing: 2) {
            if editing {
                TextField("MHz", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .focused($focused)
                    .onSubmit { commit() }
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { isFocused in
                        if !isFocused && editing { commit() }
                    }
            } else {
                RadioVFODisplay(
                    frequencyHz: $frequencyHz,
                    decimals: decimals,
                    color: NSColor(color),
                    enabled: enabled,
                    fontSize: fontSize,
                    onRequestTextEdit: beginEdit
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if showsUnit {
                Text("MHz")
                    .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
            }

            Menu {
                menuItems()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .frame(width: 12, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 3)
        .frame(height: 21)
        .background(Color.black.opacity(0.68))
        .overlay(
            Rectangle().stroke(
                editing ? color : (enabled ? color.opacity(0.42) : .white.opacity(0.1)),
                lineWidth: editing ? 1 : 0.6
            )
        )
    }
}

// MARK: - Endless Relative VFO Vernier Wheel (No `.000 MHz` Hard Wall, Zero Overflow)

/// Machined endless encoder dial for continuous fine VFO tuning across MHz
/// boundaries without any overflowing seven-segment box underneath.
struct RadioVernierDial: NSViewRepresentable {
    @Binding var frequencyHz: Double
    var stepHz: Double = 500
    var enabled: Bool = true
    var accent: NSColor = .systemPurple

    final class EncoderView: NSControl {
        var frequencyHz: Double = 100_000_000 { didSet { if oldValue != frequencyHz { needsDisplay = true } } }
        var stepHz: Double = 500
        var activeEnabled: Bool = true { didSet { if oldValue != activeEnabled { needsDisplay = true } } }
        var accentColor: NSColor = .systemPurple { didSet { if !oldValue.isEqual(accentColor) { needsDisplay = true } } }
        var onChange: ((Double) -> Void)?

        private var dragY: CGFloat = 0
        private var wheelRemainder: Double = 0

        override var acceptsFirstResponder: Bool { activeEnabled }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            let p = convert(point, from: superview)
            return hypot(p.x - bounds.midX, p.y - bounds.midY) <= min(bounds.width, bounds.height) / 2 ? self : nil
        }

        private func nudge(steps: Double, fine: Bool) {
            guard activeEnabled, steps != 0 else { return }
            let next = RadioFrequencyFormat.clamped(frequencyHz + steps * stepHz * (fine ? 0.1 : 1.0))
            guard next != frequencyHz else { return }
            frequencyHz = next
            onChange?(next)
        }

        override func mouseDown(with event: NSEvent) {
            guard activeEnabled else { return }
            window?.makeFirstResponder(self)
            wheelRemainder = 0
            if event.clickCount == 2 {
                // Snap to clean 1 kHz carrier grid on double-click
                let snapped = RadioFrequencyFormat.clamped((frequencyHz / 1_000).rounded() * 1_000)
                if snapped != frequencyHz {
                    frequencyHz = snapped
                    onChange?(snapped)
                }
                return
            }
            dragY = event.locationInWindow.y
        }

        override func mouseDragged(with event: NSEvent) {
            guard activeEnabled else { return }
            let dy = Double(event.locationInWindow.y - dragY)
            dragY = event.locationInWindow.y
            nudge(steps: dy * 0.5, fine: event.modifierFlags.contains(.shift))
        }

        override func scrollWheel(with event: NSEvent) {
            if !activeEnabled || !event.momentumPhase.isEmpty || abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) * 0.6 {
                super.scrollWheel(with: event)
                return
            }
            if event.phase.contains(.began) { wheelRemainder = 0 }
            let delta = Double(event.scrollingDeltaY) * (event.isDirectionInvertedFromDevice ? -1 : 1)
            wheelRemainder += delta / (event.hasPreciseScrollingDeltas ? 6.0 : 1.0)
            let steps = wheelRemainder.rounded(.towardZero)
            guard steps != 0 else { return }
            wheelRemainder -= steps
            nudge(steps: steps, fine: event.modifierFlags.contains(.shift))
        }

        override func draw(_ dirtyRect: NSRect) {
            NSGraphicsContext.saveGraphicsState()
            if !activeEnabled { NSGraphicsContext.current?.cgContext.setAlpha(0.4) }
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let radius = min(bounds.width, bounds.height) / 2 - 1

            // Outer bezel
            let outer = NSBezierPath(ovalIn: NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            NSColor(white: 0.12, alpha: 1).setFill()
            outer.fill()

            // Brushed metallic wheel face
            let faceR = max(2, radius - 2)
            let faceRect = NSRect(x: center.x - faceR, y: center.y - faceR, width: faceR * 2, height: faceR * 2)
            let face = NSBezierPath(ovalIn: faceRect)
            NSGradient(starting: NSColor(white: 0.90, alpha: 1), ending: NSColor(white: 0.52, alpha: 1))?.draw(in: face, angle: -90)
            NSColor.black.withAlphaComponent(0.75).setStroke()
            face.lineWidth = 0.8
            face.stroke()

            // Continuous phase angle: 1 full turn = 50 steps of `stepHz`
            let turns = (frequencyHz / max(1, stepHz * 50.0)).truncatingRemainder(dividingBy: 1.0)
            let angle = -turns * 2 * Double.pi + Double.pi / 2

            // Knurled ticks rotating around the rim
            for k in 0..<8 {
                let a = angle + Double(k) * (.pi / 4)
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: center.x + cos(a) * (faceR - 2.2), y: center.y + sin(a) * (faceR - 2.2)))
                tick.line(to: NSPoint(x: center.x + cos(a) * (faceR - 0.5), y: center.y + sin(a) * (faceR - 0.5)))
                NSColor(white: 0.22, alpha: 0.65).setStroke()
                tick.lineWidth = 0.7
                tick.stroke()
            }

            // Finger dimple indicator
            let dimpleDist = faceR * 0.52
            let dx = center.x + cos(angle) * dimpleDist
            let dy = center.y + sin(angle) * dimpleDist
            let dimple = NSBezierPath(ovalIn: NSRect(x: dx - 2.0, y: dy - 2.0, width: 4.0, height: 4.0))
            accentColor.setFill()
            dimple.fill()

            NSGraphicsContext.restoreGraphicsState()
        }
    }

    func makeNSView(context: Context) -> EncoderView {
        let v = EncoderView()
        v.wantsLayer = true
        v.layerContentsRedrawPolicy = .onSetNeedsDisplay
        v.setAccessibilityRole(.slider)
        v.setAccessibilityLabel(L("Fine VFO Vernier"))
        return v
    }

    func updateNSView(_ v: EncoderView, context: Context) {
        v.frequencyHz = frequencyHz
        v.stepHz = stepHz
        v.activeEnabled = enabled
        v.accentColor = accent
        v.onChange = { next in frequencyHz = next }
        v.toolTip = L("Endless fine VFO wheel: drag or scroll to nudge continuously across MHz boundaries · Shift for 0.1× · double-click to snap to 1 kHz")
    }
}

// MARK: - Compact Horizontal Parameter Bar (Gain / IF Bandwidth / Monitor Level)

@MainActor
struct RadioHorizontalBar: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let initial: Double
    var step: Double = 0.5
    let formatValue: (Double) -> String
    let accent: Color
    var enabled: Bool = true
    var centerZero: Bool = false

    private func normalized(_ v: Double) -> CGFloat {
        let span = max(1e-9, range.upperBound - range.lowerBound)
        return CGFloat(min(1, max(0, (v - range.lowerBound) / span)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 7.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(formatValue(value))
                    .font(.system(size: 8, weight: .semibold, design: .monospaced)).monospacedDigit()
                    .foregroundStyle(enabled ? TVPropagationPalette.ink : TVPropagationPalette.muted)
                    .lineLimit(1)
            }
            GeometryReader { geometry in
                let w = max(1, geometry.size.width)
                let h = geometry.size.height
                let norm = normalized(value)
                let zero = centerZero ? normalized(0) : 0
                let fillLeft = centerZero ? min(norm, zero) * w : 0
                let fillWidth = centerZero ? max(2, abs(norm - zero) * w) : max(2, norm * w)

                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.black.opacity(0.65))
                    Rectangle()
                        .fill(enabled ? accent.opacity(0.72) : .white.opacity(0.18))
                        .frame(width: fillWidth, height: h - 2)
                        .offset(x: fillLeft)
                    if centerZero {
                        Rectangle()
                            .fill(.white.opacity(0.55))
                            .frame(width: 1, height: h)
                            .offset(x: zero * w)
                    }
                    Rectangle()
                        .fill(enabled ? Color.white : Color.white.opacity(0.45))
                        .frame(width: 2.5, height: h)
                        .offset(x: min(w - 2.5, max(0, norm * w - 1.25)))
                }
                .overlay(Rectangle().stroke(.white.opacity(enabled ? 0.16 : 0.08), lineWidth: 0.5))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    guard enabled else { return }
                    let frac = min(1, max(0, Double(drag.location.x / w)))
                    let raw = range.lowerBound + frac * (range.upperBound - range.lowerBound)
                    if step > 0 {
                        value = min(range.upperBound, max(range.lowerBound, (raw / step).rounded() * step))
                    } else {
                        value = min(range.upperBound, max(range.lowerBound, raw))
                    }
                })
                .onTapGesture(count: 2) {
                    guard enabled else { return }
                    value = initial
                }
            }
            .frame(height: 10)
        }
    }
}
