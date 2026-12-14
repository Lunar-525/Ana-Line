import SwiftUI
import AppKit
import AnalogCore

/// Pure viewport math for wideband panorama zoom (1×–16×), cursor-anchored
/// pinch magnification, and horizontal trackpad panning/tuning.
enum RadioPanoramaViewport {
    static let minZoom: Double = 1.0
    static let maxZoom: Double = 16.0
    static let presets: [Double] = [1, 2, 4, 8, 16]

    static func clampZoom(_ zoom: Double) -> Double {
        guard zoom.isFinite else { return minZoom }
        return min(maxZoom, max(minZoom, zoom))
    }

    static func clampedPan(_ panHz: Double, zoom: Double, fullSpanHz: Double = RadioSceneSettings.sampleRate) -> Double {
        let z = clampZoom(zoom)
        let limit = fullSpanHz / 2
        let half = min(limit, (fullSpanHz / z) / 2)
        let maxPan = max(0, limit - half)
        guard panHz.isFinite else { return 0 }
        return min(maxPan, max(-maxPan, panHz))
    }

    /// Zooms smoothly around the cursor's horizontal fraction (`0...1`) so the
    /// frequency directly under the pointer stays pinned in place.
    static func zoomAnchored(
        currentZoom: Double,
        currentPanHz: Double,
        factor: Double,
        anchorFraction: Double,
        fullSpanHz: Double = RadioSceneSettings.sampleRate
    ) -> (zoom: Double, panHz: Double) {
        guard factor.isFinite, factor > 0 else {
            let z = clampZoom(currentZoom)
            return (z, clampedPan(currentPanHz, zoom: z, fullSpanHz: fullSpanHz))
        }
        let oldZoom = clampZoom(currentZoom)
        let oldSpan = fullSpanHz / oldZoom
        let oldPan = clampedPan(currentPanHz, zoom: oldZoom, fullSpanHz: fullSpanHz)
        let frac = min(1, max(0, anchorFraction))

        let newZoom = clampZoom(oldZoom * factor)
        let newSpan = fullSpanHz / newZoom
        let cursorRelHz = oldPan + (frac - 0.5) * oldSpan
        let rawPan = cursorRelHz - (frac - 0.5) * newSpan
        return (newZoom, clampedPan(rawPan, zoom: newZoom, fullSpanHz: fullSpanHz))
    }

    /// Horizontal trackpad scroll pan when zoomed in (`deltaX > 0` moves content
    /// right, shifting the viewport toward lower frequencies).
    static func panByPixels(
        deltaX: Double,
        width: Double,
        currentZoom: Double,
        currentPanHz: Double,
        fullSpanHz: Double = RadioSceneSettings.sampleRate
    ) -> Double {
        guard width > 0 else { return clampedPan(currentPanHz, zoom: currentZoom, fullSpanHz: fullSpanHz) }
        let z = clampZoom(currentZoom)
        let span = fullSpanHz / z
        let next = currentPanHz - (deltaX / width) * span
        return clampedPan(next, zoom: z, fullSpanHz: fullSpanHz)
    }

    /// Horizontal trackpad swipe tuning at 1× overview so users can slide the
    /// entire 768 kHz observation window across the band.
    static func tuneByPixels(
        deltaX: Double,
        width: Double,
        currentTuningHz: Double,
        spanHz: Double = RadioSceneSettings.sampleRate
    ) -> Double {
        guard width > 0 else { return RadioFrequencyFormat.clamped(currentTuningHz) }
        let next = currentTuningHz - (deltaX / width) * spanHz
        return RadioFrequencyFormat.clamped(next)
    }

    /// Double-tap smart magnify: toggles between 1× overview and 4× zoom anchored
    /// at the cursor location.
    static func smartToggleZoom(
        currentZoom: Double,
        currentPanHz: Double,
        anchorFraction: Double,
        fullSpanHz: Double = RadioSceneSettings.sampleRate
    ) -> (zoom: Double, panHz: Double) {
        if clampZoom(currentZoom) > 1.05 {
            return (1.0, 0.0)
        }
        return zoomAnchored(
            currentZoom: 1.0,
            currentPanHz: currentPanHz,
            factor: 4.0,
            anchorFraction: anchorFraction,
            fullSpanHz: fullSpanHz
        )
    }
}

private enum RadioEnvironmentSource: Hashable {
    case rx(UUID)
    case free
}

private enum RadioWebSDRPanoramaMode: Hashable {
    case wideband
    case iqWindow
}

/// Wideband RF observation window:
/// - In Local RF mode: 768 kHz RX front-end or FREE probe with continuous 1×–16× zoom.
/// - In WebSDR mode: defaults to live same-slot `/W/F` (0–30 MHz) or SpyServer FFT
///   wideband panorama with band presets & peak jumping, plus one-click toggle to
///   the native IQ window (1×–16×).
@MainActor
struct RadioSceneEnvironmentPanel: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var webSDRState: RadioWebSDRSlotState
    @State private var zoom: Double = 1.0
    @State private var panOffsetHz = 0.0
    @State private var localWidebandSpanHz: Double = RadioLocalWidebandViewport.iqSpanHz
    @State private var localWidebandCenterHz: Double = RadioSceneSettings.defaultFrequencyHz
    @State private var webSDRPanoramaMode: RadioWebSDRPanoramaMode = .wideband
    static let zooms: [Double] = RadioPanoramaViewport.presets

    init(model: RadioSceneModel) {
        self.model = model
        self.webSDRState = model.webSDR.environmentState
    }

    private var showingWebSDRWideband: Bool {
        model.environmentMode == .webSDR && webSDRPanoramaMode == .wideband
    }

    private var showingLocalWideband: Bool {
        model.environmentMode.usesLocalRF && localWidebandSpanHz > RadioLocalWidebandViewport.iqSpanHz + 1
    }

    private var currentLocalAnchorHz: Double {
        if model.environmentFreeMode || model.environmentReceiverID == nil {
            return model.settings.panoramaProbe.centerHz
        }
        if let id = model.environmentReceiverID,
           let rx = model.settings.receivers.first(where: { $0.id == id }) {
            return rx.tuningHz
        }
        return RadioSceneSettings.defaultFrequencyHz
    }

    private var activeFullIQSpanHz: Double {
        if model.environmentFreeMode || model.environmentReceiverID == nil {
            if let rate = model.freePanoramaDisplay.history.spectrum?.sampleRate, rate > 0 {
                return rate
            }
        } else if let id = model.environmentReceiverID,
                  let rate = model.rxDisplay(id).environmentHistory.spectrum?.sampleRate, rate > 0 {
            return rate
        }
        if model.environmentMode == .webSDR && webSDRState.sampleRateHz >= 4_000 {
            return min(RadioSceneSettings.sampleRate, webSDRState.sampleRateHz)
        }
        return RadioSceneSettings.sampleRate
    }

    private var span: Double {
        if showingWebSDRWideband {
            return max(1_000, model.webSDR.widebandViewport.spanHz)
        }
        if showingLocalWideband {
            return localWidebandSpanHz
        }
        return activeFullIQSpanHz / RadioPanoramaViewport.clampZoom(zoom)
    }

    private var spanBadge: String {
        if span >= 1_000_000_000 {
            return String(format: "%.2fG", span / 1_000_000_000)
        }
        if span >= 1_000_000 {
            let mhz = span / 1_000_000
            return mhz >= 100 ? String(format: "%.0fM", mhz) : (mhz >= 10 ? String(format: "%.1fM", mhz) : String(format: "%.2fM", mhz))
        }
        if span < 1_000 { return String(format: "%.0f Hz", span) }
        let khz = span / 1_000
        return khz >= 100 ? String(format: "%.0fk", khz) : String(format: "%.1fk", khz)
    }

    private func applyLocalSpan(_ rawSpanHz: Double, centerHz: Double? = nil) {
        let clamped = RadioLocalWidebandViewport.clampSpan(rawSpanHz)
        if clamped > RadioLocalWidebandViewport.iqSpanHz + 1 {
            let baseCenter = centerHz ?? (showingLocalWideband ? localWidebandCenterHz : currentLocalAnchorHz)
            let nextCenter = RadioLocalWidebandViewport.clampCenter(baseCenter, spanHz: clamped)
            zoom = 1.0
            panOffsetHz = 0
            localWidebandSpanHz = clamped
            localWidebandCenterHz = nextCenter
            model.setLocalWidebandWindow(active: true, centerHz: nextCenter, spanHz: clamped)
        } else {
            localWidebandSpanHz = RadioLocalWidebandViewport.iqSpanHz
            let nextZoom = RadioPanoramaViewport.clampZoom(RadioLocalWidebandViewport.iqSpanHz / clamped)
            zoom = nextZoom
            if nextZoom <= 1.01 {
                panOffsetHz = 0
            } else {
                clampPan()
            }
            model.setLocalWidebandWindow(active: false, centerHz: currentLocalAnchorHz, spanHz: RadioLocalWidebandViewport.iqSpanHz)
        }
    }

    private var zoomBadgeText: String {
        let z = RadioPanoramaViewport.clampZoom(zoom)
        if abs(z - z.rounded()) < 0.05 { return "×\(Int(z.rounded()))" }
        return String(format: "×%.1f", z)
    }

    private var title: some View {
        Text(L("PANORAMA") + " · \(spanBadge)")
            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.78)
    }

    private var sourceOptions: [RadioEnvironmentSource] {
        model.settings.receivers.map { .rx($0.id) } + [.free]
    }

    private var sourceSelection: Binding<RadioEnvironmentSource> {
        Binding(
            get: {
                if model.environmentFreeMode { return .free }
                if let id = model.environmentReceiverID { return .rx(id) }
                return .free
            },
            set: { next in
                panOffsetHz = 0
                switch next {
                case .free:
                    model.setEnvironmentFreeMode(true)
                case .rx(let id):
                    model.environmentRX = id
                    model.setEnvironmentFreeMode(false)
                }
            }
        )
    }

    private var sourceTabs: some View {
        let count = sourceOptions.count
        let compact = model.settings.receivers.count >= 3
        return RadioDarkTabStrip(
            options: sourceOptions,
            selection: sourceSelection,
            label: { source in
                switch source {
                case .rx(let id):
                    return "RX\((model.settings.receivers.firstIndex { $0.id == id } ?? 0) + 1)"
                case .free:
                    return L("FREE")
                }
            },
            height: 19
        )
        .frame(width: compact ? nil : CGFloat(count) * 32)
        .accessibilityLabel(L("Panorama observation source"))
        .help(L("Observe an RX front-end window or switch to FREE to roam any frequency & location independently"))
    }

    private var localUnifiedZoomControls: some View {
        let accent = EditingTool.radio.logoAccentColor
        let maxSpan = RadioLocalWidebandViewport.fullBandSpanHz
        let minSpan = RadioLocalWidebandViewport.minSpanHz
        let currentSpan = RadioLocalWidebandViewport.clampSpan(span)
        // Slider moves from 0 (left = Full 1.8–3000 MHz band) to 1 (right = 48 kHz ×16 detail) logarithmically.
        let logMax = log2(maxSpan)
        let logMin = log2(minSpan)
        let sliderBinding = Binding<Double>(
            get: { (logMax - log2(currentSpan)) / max(1e-6, logMax - logMin) },
            set: { frac in
                let clampedFrac = min(1, max(0, frac))
                let nextSpan = pow(2.0, logMax - clampedFrac * (logMax - logMin))
                applyLocalSpan(nextSpan)
            }
        )
        let canZoomOut = currentSpan < maxSpan - 1_000
        let canZoomIn = currentSpan > minSpan + 50
        let badgeLabel = showingLocalWideband ? RadioLocalWidebandViewport.formatSpan(currentSpan) : zoomBadgeText

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    applyLocalSpan(currentSpan * 1.65)
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(canZoomOut ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                        .frame(width: 17, height: 17)
                        .background(Color.black.opacity(0.5))
                        .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(!canZoomOut)
                .help(L("Zoom out toward full 1.8–3000 MHz simulated RF band"))

                Slider(value: sliderBinding, in: 0...1)
                    .controlSize(.mini)
                    .tint(showingLocalWideband ? Color.cyan : accent)
                    .frame(minWidth: 56, maxWidth: 112)
                    .help(L("Continuous span zoom: 1.8–3000 MHz full band ↔ 768 kHz IQ window ↔ 48 kHz (×16)"))

                Button {
                    applyLocalSpan(currentSpan / 1.65)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(canZoomIn ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                        .frame(width: 17, height: 17)
                        .background(Color.black.opacity(0.5))
                        .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .disabled(!canZoomIn)
                .help(L("Zoom in toward 768 kHz IQ window and 48 kHz (×16) detail"))

                Menu {
                    ForEach(RadioLocalWidebandViewport.spanPresets) { preset in
                        Button(preset.label) {
                            applyLocalSpan(preset.spanHz)
                        }
                    }
                } label: {
                    let highlighted = showingLocalWideband || zoom > 1.01
                    let badgeColor = showingLocalWideband ? Color.cyan : accent
                    Text(badgeLabel)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(highlighted ? badgeColor : TVPropagationPalette.ink)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 38, minHeight: 17, maxHeight: 17)
                        .background(highlighted ? badgeColor.opacity(0.2) : Color.black.opacity(0.5))
                        .overlay(Rectangle().stroke(highlighted ? badgeColor.opacity(0.75) : .white.opacity(0.12), lineWidth: 0.6))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("Current panorama span · click for presets (Full 3G → 768k IQ → 48k)"))

                Spacer(minLength: 2)

                RadioWaterfallSpeedButton(model: model)
            }

            if showingLocalWideband {
                HStack(spacing: 4) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 3) {
                            ForEach(RadioLocalWidebandViewport.bandPresets) { preset in
                                Button {
                                    applyLocalSpan(preset.spanHz, centerHz: preset.centerHz)
                                } label: {
                                    Text(preset.label)
                                        .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(TVPropagationPalette.ink.opacity(0.9))
                                        .padding(.horizontal, 5.5)
                                        .frame(height: 16)
                                        .background(Color.white.opacity(0.06))
                                        .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .help(preset.detail)
                            }
                        }
                    }
                    .frame(height: 17)

                    HStack(spacing: 2) {
                        Button {
                            model.jumpToLocalWidebandPeak(direction: .previous)
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Color.cyan)
                                .frame(width: 17, height: 17)
                                .background(Color.cyan.opacity(0.14))
                                .overlay(Rectangle().stroke(Color.cyan.opacity(0.55), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .help(L("Jump to previous strong signal peak"))

                        Button {
                            model.jumpToLocalWidebandPeak(direction: .next)
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(Color.cyan)
                                .frame(width: 17, height: 17)
                                .background(Color.cyan.opacity(0.14))
                                .overlay(Rectangle().stroke(Color.cyan.opacity(0.55), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                        .help(L("Jump to next strong signal peak"))
                    }
                }
            }
        }
        .accessibilityLabel(L("Panorama zoom"))
    }

    private var zoomControls: some View {
        let accent = EditingTool.radio.logoAccentColor
        let logBinding = Binding<Double>(
            get: { log2(RadioPanoramaViewport.clampZoom(zoom)) },
            set: { nextLog in
                let nextZoom = RadioPanoramaViewport.clampZoom(pow(2.0, nextLog))
                zoom = nextZoom
                if nextZoom <= 1.01 {
                    panOffsetHz = 0
                } else {
                    clampPan()
                }
            }
        )
        return HStack(spacing: 4) {
            Button {
                let next = RadioPanoramaViewport.clampZoom(zoom / 1.35)
                zoom = next
                if next <= 1.01 { panOffsetHz = 0 } else { clampPan() }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(zoom > 1.01 ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(zoom <= 1.01)
            .help(L("Zoom out (minimum: full IQ window)"))

            Slider(value: logBinding, in: 0...log2(RadioPanoramaViewport.maxZoom))
                .controlSize(.mini)
                .tint(accent)
                .frame(minWidth: 56, maxWidth: 110)
                .help(L("Continuous panorama zoom (×1 full IQ window to ×16)"))

            Button {
                zoom = RadioPanoramaViewport.clampZoom(zoom * 1.35)
                clampPan()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(zoom < RadioPanoramaViewport.maxZoom - 0.05 ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(zoom >= RadioPanoramaViewport.maxZoom - 0.05)
            .help(L("Zoom in (maximum: ×16)"))

            Menu {
                ForEach(Self.zooms, id: \.self) { preset in
                    Button(preset <= 1.01 ? L("×1 (Full IQ Window)") : "×\(Int(preset))") {
                        zoom = preset
                        if preset <= 1.01 { panOffsetHz = 0 } else { clampPan() }
                    }
                }
            } label: {
                Text(zoomBadgeText)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(zoom > 1.01 ? accent : TVPropagationPalette.ink)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 34, minHeight: 17, maxHeight: 17)
                    .background(zoom > 1.01 ? accent.opacity(0.2) : Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(zoom > 1.01 ? accent.opacity(0.75) : .white.opacity(0.12), lineWidth: 0.6))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Current panorama zoom · click for presets (×1–×16)"))

            Spacer(minLength: 2)

            RadioWaterfallSpeedButton(model: model)
        }
        .accessibilityLabel(L("Panorama zoom"))
    }

    private var webSDRModeTabs: some View {
        RadioDarkTabStrip(
            options: [RadioWebSDRPanoramaMode.wideband, RadioWebSDRPanoramaMode.iqWindow],
            selection: $webSDRPanoramaMode,
            label: { mode in
                switch mode {
                case .wideband: L("W/F Wide")
                case .iqWindow: L("IQ Window")
                }
            },
            height: 19
        )
        .frame(width: 132)
        .help(L("Switch panorama between full-band server W/F (0–30 MHz) for station hunting and the narrow native IQ window"))
    }

    private var webSDRWidebandControls: some View {
        let accent = EditingTool.radio.logoAccentColor
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                RadioWebSDRZoomStrip(model: model, viewport: model.webSDR.widebandViewport)

                Spacer(minLength: 2)

                // Strong signal peak jump buttons (◀ Peak / Peak ▶)
                HStack(spacing: 2) {
                    Button {
                        model.jumpToWebSDRPeak(direction: .previous)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(accent)
                            .frame(width: 17, height: 17)
                            .background(accent.opacity(0.14))
                            .overlay(Rectangle().stroke(accent.opacity(0.55), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("Jump RX to previous strong signal peak"))

                    Text(L("Peak"))
                        .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(TVPropagationPalette.muted)
                        .padding(.horizontal, 2)

                    Button {
                        model.jumpToWebSDRPeak(direction: .next)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(accent)
                            .frame(width: 17, height: 17)
                            .background(accent.opacity(0.14))
                            .overlay(Rectangle().stroke(accent.opacity(0.55), lineWidth: 0.6))
                    }
                    .buttonStyle(.plain)
                    .help(L("Jump RX to next strong signal peak"))
                }

                RadioWaterfallSpeedButton(model: model)
            }

            // One-click HF / SW Broadcast / Time / FT8 band jump strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 3) {
                    ForEach(RadioWebSDRBandPreset.hfPresets) { preset in
                        Button {
                            model.applyWebSDRBandPreset(preset)
                        } label: {
                            Text(preset.label)
                                .font(.system(size: 8, weight: .semibold, design: .monospaced))
                                .foregroundStyle(TVPropagationPalette.ink.opacity(0.9))
                                .padding(.horizontal, 5.5)
                                .frame(height: 16)
                                .background(Color.white.opacity(0.06))
                                .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .help(preset.detail)
                    }
                }
            }
            .frame(height: 17)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                title
                Spacer(minLength: 2)
                if model.environmentMode == .webSDR {
                    webSDRModeTabs
                } else {
                    sourceTabs
                }
            }

            if showingWebSDRWideband {
                webSDRWidebandControls
                RadioWebSDRWidebandWaterfall(
                    model: model,
                    history: model.webSDR.widebandHistory,
                    webSDRState: webSDRState,
                    viewport: model.webSDR.widebandViewport
                )
                .frame(maxHeight: .infinity)
            } else if showingLocalWideband {
                localUnifiedZoomControls
                RadioLocalWidebandWaterfall(
                    model: model,
                    history: model.localWidebandHistory,
                    centerHz: $localWidebandCenterHz,
                    spanHz: $localWidebandSpanHz,
                    onSpanChange: { nextSpan, nextCenter in
                        applyLocalSpan(nextSpan, centerHz: nextCenter)
                    }
                )
                .frame(maxHeight: .infinity)
            } else {
                if model.environmentMode.usesLocalRF {
                    localUnifiedZoomControls
                } else {
                    zoomControls
                }

                if model.environmentFreeMode || model.environmentReceiverID == nil {
                    RadioFreePanoramaSubheader(
                        model: model,
                        markerSignal: model.markerSignal,
                        span: span,
                        panOffsetHz: $panOffsetHz
                    )
                    RadioFreePanoramaWaterfall(
                        model: model,
                        display: model.freePanoramaDisplay,
                        span: span,
                        zoom: $zoom,
                        panOffsetHz: $panOffsetHz,
                        onZoomOutPastIQ: model.environmentMode.usesLocalRF ? { factor, anchorFrac in
                            let currentCenter = model.settings.panoramaProbe.centerHz
                            let next = RadioLocalWidebandViewport.zoomAnchored(
                                currentCenterHz: currentCenter,
                                currentSpanHz: RadioLocalWidebandViewport.iqSpanHz,
                                factor: factor,
                                anchorFraction: anchorFrac
                            )
                            applyLocalSpan(next.spanHz, centerHz: next.centerHz)
                        } : nil
                    )
                    .frame(maxHeight: .infinity)
                } else if let id = model.environmentReceiverID {
                    RadioEnvironmentSubheader(model: model, markerSignal: model.markerSignal, rxID: id, span: span, panOffsetHz: $panOffsetHz)
                    RadioEnvironmentWaterfall(
                        model: model,
                        rxID: id,
                        display: model.rxDisplay(id),
                        span: span,
                        zoom: $zoom,
                        panOffsetHz: $panOffsetHz,
                        onZoomOutPastIQ: model.environmentMode.usesLocalRF ? { factor, anchorFrac in
                            let currentCenter = model.settings.receivers.first(where: { $0.id == id })?.tuningHz ?? RadioSceneSettings.defaultFrequencyHz
                            let next = RadioLocalWidebandViewport.zoomAnchored(
                                currentCenterHz: currentCenter,
                                currentSpanHz: RadioLocalWidebandViewport.iqSpanHz,
                                factor: factor,
                                anchorFraction: anchorFrac
                            )
                            applyLocalSpan(next.spanHz, centerHz: next.centerHz)
                        } : nil
                    )
                    .frame(maxHeight: .infinity)
                }
            }

            HStack(spacing: 6) {
                if model.environmentMode.usesLocalRF {
                    Text(model.settings.receivers.count == 4 ? "T1–T16" : L("T1–T16 Carriers"))
                        .foregroundStyle(TVInstrumentPalette.muted)
                    if !model.settings.interferers.isEmpty {
                        Text("J1–J\(model.settings.interferers.count)")
                            .foregroundStyle(interfererColor(0))
                    }
                } else if showingWebSDRWideband {
                    Text(L("Server W/F Wideband"))
                        .foregroundStyle(Color.green)
                } else {
                    Text(L("Live WebSDR IQ"))
                        .foregroundStyle(Color.green)
                }
                Text(model.settings.receivers.count == 4 ? "RX IF" : L("RX IF Passbands"))
                    .foregroundStyle(EditingTool.radio.logoAccentColor)
                Spacer(minLength: 2)
                Text(showingWebSDRWideband
                     ? L("Click carrier to tune · Pinch zoom · Drag pan")
                     : (model.environmentFreeMode
                        ? (zoom > 1.01 ? L("Pinch zoom · Swipe pan · Free roam") : L("Pinch zoom · Drag/swipe free roam"))
                        : (zoom > 1.01 ? L("Pinch zoom · Swipe pan · Click tune") : L("Pinch zoom · Swipe/drag tune"))))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .minimumScaleFactor(0.72)
            }
            .font(.system(size: 7, design: .monospaced))
            .lineLimit(1)
        }
        .padding(8)
        .frame(maxHeight: .infinity, alignment: .top)
        .modifier(RadioPanelSurface())
        .onChange(of: zoom) { _ in clampPan() }
    }

    private func clampPan() {
        panOffsetHz = RadioPanoramaViewport.clampedPan(panOffsetHz, zoom: zoom, fullSpanHz: activeFullIQSpanHz)
    }
}

/// Subheader for RX-independent `FREE` panorama mode: per-digit VFO, band & station
/// jump menu, out-of-window indicators, and probe spatial position / gain popover.
@MainActor
private struct RadioFreePanoramaSubheader: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    let span: Double
    @Binding var panOffsetHz: Double
    @State private var probePopover = false
    private let probeAccent = Color.cyan

    private var probe: RadioScenePanoramaProbe { model.settings.panoramaProbe }

    private var probeCenterBinding: Binding<Double> {
        Binding(
            get: { model.settings.panoramaProbe.centerHz },
            set: { next in
                panOffsetHz = 0
                model.editPanoramaProbe { $0.centerHz = RadioFrequencyFormat.clamped(next) }
            }
        )
    }

    private var positionLabel: String {
        if model.settings.propagation.dimension == .twoD {
            return String(format: "(%.1f,%.1f)km", probe.positionKm, probe.positionYKm)
        }
        return String(format: "%.1fkm", probe.positionKm)
    }

    var body: some View {
        let center = (model.freePanoramaDisplay.history.spectrum?.centerHz ?? probe.centerHz) + panOffsetHz
        let lower = center - span / 2
        let upper = center + span / 2

        let activeStations: [(id: UUID, label: String, freqHz: Double, color: Color)] =
            model.settings.transmitters.enumerated().compactMap { idx, tx in
                guard model.isEffectivelyOnAir(tx) else { return nil }
                return (tx.id, "T\(idx + 1)", tx.carrierHz, stationColor(idx))
            } + model.settings.interferers.enumerated().compactMap { idx, jam in
                guard jam.enabled else { return nil }
                return (jam.id, "J\(idx + 1)", jam.carrierHz, interfererColor(idx))
            }

        let lowNearest = activeStations.filter { $0.freqHz < lower }.max(by: { $0.freqHz < $1.freqHz })
        let highNearest = activeStations.filter { $0.freqHz > upper }.min(by: { $0.freqHz < $1.freqHz })

        VStack(spacing: 3) {
            HStack(spacing: 4) {
                RadioVFOControl(
                    frequencyHz: probeCenterBinding,
                    color: probeAccent,
                    enabled: true,
                    decimals: 3,
                    fontSize: 9.5,
                    showsUnit: true
                ) {
                    ForEach(RadioBandPreset.allCases) { preset in
                        Button(preset.localizedTitle) { probeCenterBinding.wrappedValue = preset.frequencyHz }
                    }
                    let activeTX = Array(model.settings.transmitters.enumerated()).filter { model.isEffectivelyOnAir($0.element) }
                    if !activeTX.isEmpty {
                        Divider()
                        ForEach(activeTX, id: \.element.id) { idx, tx in
                            Button(String(format: "CH %02d · %@ (%@)", idx + 1, tx.mode.rawValue,
                                          RadioFrequencyFormat.mhz(tx.carrierHz, digits: 3))) {
                                probeCenterBinding.wrappedValue = tx.carrierHz
                            }
                        }
                    }
                    let activeJam = Array(model.settings.interferers.enumerated()).filter { $0.element.enabled }
                    if !activeJam.isEmpty {
                        Divider()
                        ForEach(activeJam, id: \.element.id) { idx, jam in
                            Button(String(format: "J%d · %@ (%@)", idx + 1, L(jam.kind.rawValue),
                                          RadioFrequencyFormat.mhz(jam.carrierHz, digits: 3))) {
                                probeCenterBinding.wrappedValue = jam.carrierHz
                            }
                        }
                    }
                    if !model.settings.receivers.isEmpty {
                        Divider()
                        ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                            Button(String(format: L("Center on RX %d (%@)"), idx + 1,
                                          RadioFrequencyFormat.mhz(rx.tuningHz, digits: 3))) {
                                probeCenterBinding.wrappedValue = rx.tuningHz
                            }
                        }
                    }
                }
                .frame(maxWidth: 146)

                Spacer(minLength: 2)

                Button {
                    probePopover = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "scope")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(probeAccent)
                        Text(positionLabel)
                            .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                            .foregroundStyle(TVPropagationPalette.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 21)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(probeAccent.opacity(0.4), lineWidth: 0.6))
                }
                .buttonStyle(.plain)
                .help(L("Free spectrum probe location & gain (also draggable on the propagation map)"))
                .popover(isPresented: $probePopover) {
                    TVServicePanel(title: L("Free Panorama Probe"), width: 450) {
                        VStack(spacing: 10) {
                            HStack {
                                RadioRotaryParameter(
                                    name: "Position X",
                                    value: Binding(get: { model.settings.panoramaProbe.positionKm },
                                                   set: { v in model.editPanoramaProbe { $0.positionKm = v } }),
                                    range: -10...10, initial: 0, step: 0.1, unit: "km"
                                )
                                if model.settings.propagation.dimension == .twoD {
                                    RadioRotaryParameter(
                                        name: "Position Y",
                                        value: Binding(get: { model.settings.panoramaProbe.positionYKm },
                                                       set: { v in model.editPanoramaProbe { $0.positionYKm = v } }),
                                        range: -10...10, initial: 0, step: 0.1, unit: "km"
                                    )
                                }
                                RadioRotaryParameter(
                                    name: "Antenna Height",
                                    value: Binding(get: { model.settings.panoramaProbe.heightM },
                                                   set: { v in model.editPanoramaProbe { $0.heightM = v } }),
                                    range: 2...300, initial: 20, step: 2, unit: "m", digits: 0
                                )
                                TVRotaryParameter(
                                    name: "Probe Gain",
                                    value: Binding(get: { model.settings.panoramaProbe.gainDB },
                                                   set: { v in model.editPanoramaProbe { $0.gainDB = v } }),
                                    range: -24...24, initial: 0, step: 0.5, unit: "dB", digits: 1
                                )
                            }
                            Text(L("Observes the shared RF field at any frequency and location without altering any receiver."))
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                    }
                }
            }

            if lowNearest != nil || highNearest != nil {
                HStack(spacing: 4) {
                    if let low = lowNearest {
                        jumpPill(label: "◀ \(low.label) \(RadioFrequencyFormat.compactMHz(low.freqHz))M",
                                 color: low.color, id: low.id) {
                            probeCenterBinding.wrappedValue = low.freqHz
                        }
                    }
                    Spacer(minLength: 2)
                    if let high = highNearest {
                        jumpPill(label: "\(high.label) \(RadioFrequencyFormat.compactMHz(high.freqHz))M ▶",
                                 color: high.color, id: high.id) {
                            probeCenterBinding.wrappedValue = high.freqHz
                        }
                    }
                }
                .frame(height: 15)
            }
        }
    }

    private func jumpPill(label: String, color: Color, id: UUID, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 7, weight: .bold, design: .monospaced)).monospacedDigit()
                .foregroundStyle(color)
                .padding(.horizontal, 4).padding(.vertical, 1.5)
                .background(color.opacity(0.15))
                .overlay(Rectangle().stroke(color.opacity(0.6), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .onHover { hovering in model.hover.stationID = hovering ? id : nil }
        .help(L("Station outside current view — click to jump free panorama here"))
    }
}

/// Waterfall viewport for RX-independent `FREE` panorama observation.
@MainActor
private struct RadioFreePanoramaWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    @ObservedObject var display: RadioSceneFreePanoramaDisplay
    let span: Double
    @Binding var zoom: Double
    @Binding var panOffsetHz: Double
    let onZoomOutPastIQ: ((Double, Double) -> Void)?

    @State private var dragStartPan: Double?
    @State private var dragStartCenter: Double?
    @State private var didDrag = false
    private let probeAccent = Color.cyan

    init(model: RadioSceneModel, display: RadioSceneFreePanoramaDisplay,
         span: Double, zoom: Binding<Double>, panOffsetHz: Binding<Double>,
         onZoomOutPastIQ: ((Double, Double) -> Void)? = nil) {
        self.model = model
        self.markerSignal = model.markerSignal
        self.display = display
        self.span = span
        self._zoom = zoom
        self._panOffsetHz = panOffsetHz
        self.onZoomOutPastIQ = onZoomOutPastIQ
    }

    private var probeCenterHz: Double { model.settings.panoramaProbe.centerHz }

    var body: some View {
        let specCenter = display.history.spectrum?.centerHz ?? probeCenterHz
        let fullSpan = display.history.spectrum?.sampleRate ?? RadioSceneSettings.sampleRate
        let limit = fullSpan / 2
        let half = min(limit, fullSpan / (2 * RadioPanoramaViewport.clampZoom(zoom)))
        let clampedPan = RadioPanoramaViewport.clampedPan(panOffsetHz, zoom: zoom, fullSpanHz: fullSpan)
        let lowerAbs = specCenter + clampedPan - half
        let upperAbs = specCenter + clampedPan + half
        let viewCenterAbs = (lowerAbs + upperAbs) / 2
        let isZoomed = zoom > 1.01

        return GeometryReader { outer in
            let ticks: [Int] = outer.size.width < 225 ? [0, 2, 4] : [0, 1, 2, 3, 4]
            VStack(spacing: 3) {
                GeometryReader { geometry in
                    let traceHeight: CGFloat = 30
                    let width = max(1, geometry.size.width)

                    ZStack(alignment: .topLeading) {
                        TVInstrumentPalette.screen
                        if let image = display.history.croppedImage(lowerHz: lowerAbs, upperHz: upperAbs) {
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
                            let trace = display.history.trace
                            if trace.count > 1 {
                                let range = display.history.columnRange(lowerHz: lowerAbs, upperHz: upperAbs)
                                let low = Int((range.lowerBound * Double(trace.count)).rounded(.down))
                                let high = Int((range.upperBound * Double(trace.count)).rounded(.up))
                                let columns = max(2, Int(size.width))
                                var path = Path()
                                let floorDB = display.history.floorDB
                                let spanDB = max(1, display.history.ceilingDB - floorDB)
                                for column in 0..<columns {
                                    let index = min(trace.count - 1, max(0, low + (high - low) * column / (columns - 1)))
                                    let point = CGPoint(x: size.width * CGFloat(column) / CGFloat(columns - 1),
                                                        y: traceHeight * (1 - CGFloat(min(display.history.ceilingDB, max(floorDB, trace[index])) - floorDB) / CGFloat(spanDB)))
                                    if column == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                }
                                context.stroke(path, with: .color(probeAccent), lineWidth: 1.75)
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
                            owner: nil,
                            shadeOwnerBand: false,
                            rightSafeInset: 34
                        )

                        if display.history.image == nil {
                            Text(L("Waiting for RF samples"))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(TVInstrumentPalette.muted)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .allowsHitTesting(false)
                        }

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
                            hudBadge(RadioWaterfallSpeedState.formatTimeSpan(display.history.visibleSeconds))
                        }
                        .padding(3)
                        .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                        .offset(y: traceHeight)
                        .allowsHitTesting(false)

                        RadioEnvironmentTrackpadOverlay(
                            onMagnify: { factor, anchorFraction in
                                if zoom <= 1.01 && factor < 0.995, let onZoomOutPastIQ {
                                    onZoomOutPastIQ(factor, anchorFraction)
                                    return
                                }
                                let next = RadioPanoramaViewport.zoomAnchored(
                                    currentZoom: zoom,
                                    currentPanHz: panOffsetHz,
                                    factor: factor,
                                    anchorFraction: anchorFraction,
                                    fullSpanHz: fullSpan
                                )
                                zoom = next.zoom
                                panOffsetHz = next.panHz
                            },
                            onSmartMagnify: { anchorFraction in
                                let next = RadioPanoramaViewport.smartToggleZoom(
                                    currentZoom: zoom,
                                    currentPanHz: panOffsetHz,
                                    anchorFraction: anchorFraction,
                                    fullSpanHz: fullSpan
                                )
                                zoom = next.zoom
                                panOffsetHz = next.panHz
                            },
                            onHorizontalScroll: { deltaX, viewWidth, isMomentum in
                                if zoom > 1.01 {
                                    let maxPan = max(0, limit - half)
                                    let raw = panOffsetHz - (deltaX / max(1, viewWidth)) * span
                                    if abs(raw) <= maxPan {
                                        panOffsetHz = raw
                                    } else if !isMomentum {
                                        // Seamlessly roam past the local 768 kHz edge into adjacent spectrum.
                                        let overflow = raw > maxPan ? raw - maxPan : raw + maxPan
                                        panOffsetHz = raw > maxPan ? maxPan : -maxPan
                                        model.editPanoramaProbe { $0.centerHz = RadioFrequencyFormat.clamped($0.centerHz + overflow) }
                                    } else {
                                        panOffsetHz = RadioPanoramaViewport.clampedPan(raw, zoom: zoom, fullSpanHz: fullSpan)
                                    }
                                } else if !isMomentum {
                                    let next = RadioPanoramaViewport.tuneByPixels(
                                        deltaX: deltaX,
                                        width: viewWidth,
                                        currentTuningHz: probeCenterHz,
                                        spanHz: span
                                    )
                                    model.editPanoramaProbe { $0.centerHz = next }
                                }
                            }
                        )

                        if isZoomed {
                            VStack {
                                Spacer(minLength: 0)
                                HStack {
                                    Button {
                                        zoom = 1.0
                                        panOffsetHz = 0
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(String(format: "×%.1f", zoom))
                                            Image(systemName: "arrow.counterclockwise")
                                                .font(.system(size: 6.5, weight: .bold))
                                        }
                                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(probeAccent)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1.5)
                                        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 2))
                                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(probeAccent.opacity(0.5), lineWidth: 0.6))
                                    }
                                    .buttonStyle(.plain)
                                    .help(L("Click to reset panorama zoom and center"))
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(3)
                        }
                    }
                    .clipped()
                    .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                    .overlay(Rectangle().stroke(probeAccent.opacity(0.28), lineWidth: 0.6).padding(1))
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            let hitID = nearestSourceID(atX: pt.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs)
                            if model.hover.stationID != hitID {
                                model.hover.stationID = hitID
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
                                    if dragStartCenter == nil { dragStartCenter = probeCenterHz }
                                    if didDrag {
                                        let deltaHz = -Double(value.translation.width / width) * span
                                        let maxPan = max(0, limit - half)
                                        let raw = (dragStartPan ?? clampedPan) + deltaHz
                                        if abs(raw) <= maxPan {
                                            panOffsetHz = raw
                                        } else {
                                            let overflow = raw > maxPan ? raw - maxPan : raw + maxPan
                                            panOffsetHz = raw > maxPan ? maxPan : -maxPan
                                            let nextCenter = RadioFrequencyFormat.clamped((dragStartCenter ?? probeCenterHz) + overflow)
                                            model.editPanoramaProbe { $0.centerHz = nextCenter }
                                        }
                                    }
                                } else {
                                    if dragStartCenter == nil { dragStartCenter = probeCenterHz }
                                    if didDrag {
                                        let next = (dragStartCenter ?? probeCenterHz) - Double(value.translation.width / width) * span
                                        model.editPanoramaProbe { $0.centerHz = RadioFrequencyFormat.clamped(next) }
                                    }
                                }
                            }
                            .onEnded { value in
                                defer {
                                    dragStartPan = nil
                                    dragStartCenter = nil
                                    didDrag = false
                                }
                                guard !didDrag else { return }
                                // Click centers the free probe on the clicked peak or frequency without touching any RX.
                                if let freq = nearestSourceFreq(atX: value.location.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs) {
                                    panOffsetHz = 0
                                    model.editPanoramaProbe { $0.centerHz = freq }
                                } else {
                                    let clickedHz = lowerAbs + Double(min(1, max(0, value.location.x / width))) * (upperAbs - lowerAbs)
                                    panOffsetHz = 0
                                    model.editPanoramaProbe { $0.centerHz = RadioFrequencyFormat.clamped(clickedHz) }
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        if abs(panOffsetHz) > 1 {
                            panOffsetHz = 0
                        } else if zoom > 1.01 {
                            zoom = 1.0
                            panOffsetHz = 0
                        }
                    }
                    .contextMenu {
                        if !model.settings.receivers.isEmpty {
                            Menu(L("Tune RX to Probe Center")) {
                                ForEach(Array(model.settings.receivers.enumerated()), id: \.element.id) { idx, rx in
                                    Button(String(format: L("Tune RX %d to %@"), idx + 1, RadioFrequencyFormat.mhz(viewCenterAbs, digits: 3))) {
                                        model.editRX(rx.id) { $0.tuningHz = RadioFrequencyFormat.clamped(viewCenterAbs) }
                                    }
                                }
                            }
                        }
                        if model.settings.interferers.count < RadioSceneSettings.interfererSlots {
                            Menu(String(format: L("Add Interferer at %@"), RadioFrequencyFormat.mhz(viewCenterAbs, digits: 3))) {
                                ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                                    Menu(L(category.rawValue)) {
                                        ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                                            Button(L(kind.rawValue)) {
                                                model.addInterferer(kind: kind, nearHz: viewCenterAbs)
                                            }
                                        }
                                    }
                                }
                                Divider()
                                Menu(L("Real-World Presets")) {
                                    ForEach(RadioInterfererPreset.catalog) { preset in
                                        Button(L(preset.title)) {
                                            model.addInterferer(preset: preset, nearHz: viewCenterAbs, useSuggestedFrequency: false)
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button(L("Reset Zoom (×1)")) {
                            zoom = 1.0
                            panOffsetHz = 0
                        }
                    }
                }

                if isZoomed {
                    RadioPanoramaViewportBar(
                        zoom: zoom,
                        panOffsetHz: $panOffsetHz,
                        fullSpanHz: fullSpan,
                        accent: probeAccent
                    )
                    .frame(height: 8)
                }

                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element) { pos, tick in
                        if pos > 0 { Spacer(minLength: 2) }
                        let frequency = lowerAbs + Double(tick) / 4 * (upperAbs - lowerAbs)
                        Text(RadioFrequencyFormat.compactMHz(frequency, spanHz: upperAbs - lowerAbs))
                    }
                }
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVInstrumentPalette.muted)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Free wideband RF panorama waterfall"))
        .accessibilityValue(display.history.image == nil ? L("Waiting for RF samples")
            : "\(RadioFrequencyFormat.mhz(lowerAbs, digits: 3)) – \(RadioFrequencyFormat.mhz(upperAbs, digits: 3))")
    }

    private func hudBadge(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 3).padding(.vertical, 0.5)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
    }

    private func nearestSourceID(atX x: CGFloat, width: CGFloat, lowerAbs: Double, upperAbs: Double) -> UUID? {
        nearestSource(atX: x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs)?.0
    }

    private func nearestSourceFreq(atX x: CGFloat, width: CGFloat, lowerAbs: Double, upperAbs: Double) -> Double? {
        nearestSource(atX: x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs)?.1
    }

    private func nearestSource(atX x: CGFloat, width: CGFloat, lowerAbs: Double, upperAbs: Double) -> (UUID, Double)? {
        guard model.environmentMode.usesLocalRF else { return nil }
        let spanHz = max(1, upperAbs - lowerAbs)
        var best: (UUID, Double, CGFloat)?
        for tx in model.settings.transmitters where tx.carrierHz >= lowerAbs && tx.carrierHz <= upperAbs {
            let txX = CGFloat((tx.carrierHz - lowerAbs) / spanHz) * width
            let d = abs(txX - x)
            if d <= 9, best == nil || d < best!.2 { best = (tx.id, tx.carrierHz, d) }
        }
        for jam in model.settings.interferers where jam.carrierHz >= lowerAbs && jam.carrierHz <= upperAbs {
            let jX = CGFloat((jam.carrierHz - lowerAbs) / spanHz) * width
            let d = abs(jX - x)
            if d <= 9, best == nil || d < best!.2 { best = (jam.id, jam.carrierHz, d) }
        }
        return best.map { ($0.0, $0.1) }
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
            let lowerStations = model.environmentMode.usesLocalRF
                ? model.settings.transmitters.enumerated().filter { _, tx in
                    model.isEffectivelyOnAir(tx) && tx.carrierHz < lower
                }
                : []
            let higherStations = model.environmentMode.usesLocalRF
                ? model.settings.transmitters.enumerated().filter { _, tx in
                    model.isEffectivelyOnAir(tx) && tx.carrierHz > upper
                }
                : []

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
    @Binding var zoom: Double
    @Binding var panOffsetHz: Double
    let onZoomOutPastIQ: ((Double, Double) -> Void)?

    @State private var dragStartPan: Double?
    @State private var dragStartTuning: Double?
    @State private var didDrag = false
    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel, rxID: UUID, display: RadioSceneRXDisplay,
         span: Double, zoom: Binding<Double>, panOffsetHz: Binding<Double>,
         onZoomOutPastIQ: ((Double, Double) -> Void)? = nil) {
        self.model = model
        self.markerSignal = model.markerSignal
        self.rxID = rxID
        self.display = display
        self.span = span
        self._zoom = zoom
        self._panOffsetHz = panOffsetHz
        self.onZoomOutPastIQ = onZoomOutPastIQ
    }

    private var anchorCenterHz: Double {
        model.settings.receivers.first(where: { $0.id == rxID })?.tuningHz ?? RadioSceneSettings.defaultFrequencyHz
    }

    var body: some View {
        let specCenter = display.environmentHistory.spectrum?.centerHz ?? anchorCenterHz
        let fullSpan = display.environmentHistory.spectrum?.sampleRate ?? RadioSceneSettings.sampleRate
        let limit = fullSpan / 2
        let half = min(limit, fullSpan / (2 * RadioPanoramaViewport.clampZoom(zoom)))
        let clampedPan = RadioPanoramaViewport.clampedPan(panOffsetHz, zoom: zoom, fullSpanHz: fullSpan)
        let lowerAbs = specCenter + clampedPan - half
        let upperAbs = specCenter + clampedPan + half
        let viewCenterAbs = (lowerAbs + upperAbs) / 2
        let isZoomed = zoom > 1.01

        return GeometryReader { outer in
            let ticks: [Int] = outer.size.width < 225 ? [0, 2, 4] : [0, 1, 2, 3, 4]
            VStack(spacing: 3) {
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
                                let floorDB = display.environmentHistory.floorDB
                                let spanDB = max(1, display.environmentHistory.ceilingDB - floorDB)
                                for column in 0..<columns {
                                    let index = min(trace.count - 1, max(0, low + (high - low) * column / (columns - 1)))
                                    let point = CGPoint(x: size.width * CGFloat(column) / CGFloat(columns - 1),
                                                        y: traceHeight * (1 - CGFloat(min(display.environmentHistory.ceilingDB, max(floorDB, trace[index])) - floorDB) / CGFloat(spanDB)))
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
                            hudBadge(RadioWaterfallSpeedState.formatTimeSpan(display.environmentHistory.visibleSeconds))
                        }
                        .padding(3)
                        .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                        .offset(y: traceHeight)
                        .allowsHitTesting(false)

                        // Native macOS trackpad overlay (pinch zoom, smart-magnify, two-finger horizontal pan/tune)
                        RadioEnvironmentTrackpadOverlay(
                            onMagnify: { factor, anchorFraction in
                                if zoom <= 1.01 && factor < 0.995, let onZoomOutPastIQ {
                                    onZoomOutPastIQ(factor, anchorFraction)
                                    return
                                }
                                let next = RadioPanoramaViewport.zoomAnchored(
                                    currentZoom: zoom,
                                    currentPanHz: panOffsetHz,
                                    factor: factor,
                                    anchorFraction: anchorFraction,
                                    fullSpanHz: fullSpan
                                )
                                zoom = next.zoom
                                panOffsetHz = next.panHz
                            },
                            onSmartMagnify: { anchorFraction in
                                let next = RadioPanoramaViewport.smartToggleZoom(
                                    currentZoom: zoom,
                                    currentPanHz: panOffsetHz,
                                    anchorFraction: anchorFraction,
                                    fullSpanHz: fullSpan
                                )
                                zoom = next.zoom
                                panOffsetHz = next.panHz
                            },
                            onHorizontalScroll: { deltaX, viewWidth, isMomentum in
                                if zoom > 1.01 {
                                    panOffsetHz = RadioPanoramaViewport.panByPixels(
                                        deltaX: deltaX,
                                        width: viewWidth,
                                        currentZoom: zoom,
                                        currentPanHz: panOffsetHz,
                                        fullSpanHz: fullSpan
                                    )
                                } else if !isMomentum {
                                    let current = anchorCenterHz
                                    let next = RadioPanoramaViewport.tuneByPixels(
                                        deltaX: deltaX,
                                        width: viewWidth,
                                        currentTuningHz: current,
                                        spanHz: span
                                    )
                                    model.editRX(rxID) { $0.tuningHz = next }
                                }
                            }
                        )

                        // Compact zoom readout & one-click reset pill (bottom-left when zoomed)
                        if isZoomed {
                            VStack {
                                Spacer(minLength: 0)
                                HStack {
                                    Button {
                                        zoom = 1.0
                                        panOffsetHz = 0
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text(String(format: "×%.1f", zoom))
                                            Image(systemName: "arrow.counterclockwise")
                                                .font(.system(size: 6.5, weight: .bold))
                                        }
                                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(accent)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1.5)
                                        .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 2))
                                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(accent.opacity(0.5), lineWidth: 0.6))
                                    }
                                    .buttonStyle(.plain)
                                    .help(L("Click to reset panorama zoom and center"))
                                    Spacer(minLength: 0)
                                }
                            }
                            .padding(3)
                        }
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
                                        panOffsetHz = RadioPanoramaViewport.clampedPan(moved, zoom: zoom, fullSpanHz: fullSpan)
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
                    .onTapGesture(count: 2) {
                        if abs(panOffsetHz) > 1 {
                            panOffsetHz = 0
                        } else if zoom > 1.01 {
                            zoom = 1.0
                            panOffsetHz = 0
                        }
                    }
                }

                // Interactive mini viewport overview bar when zoomed in
                if isZoomed {
                    RadioPanoramaViewportBar(
                        zoom: zoom,
                        panOffsetHz: $panOffsetHz,
                        fullSpanHz: fullSpan,
                        accent: accent
                    )
                    .frame(height: 8)
                }

                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element) { pos, tick in
                        if pos > 0 { Spacer(minLength: 2) }
                        let frequency = lowerAbs + Double(tick) / 4 * (upperAbs - lowerAbs)
                        Text(RadioFrequencyFormat.compactMHz(frequency, spanHz: upperAbs - lowerAbs))
                    }
                }
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVInstrumentPalette.muted)
                .lineLimit(1)
            }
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

/// Interactive viewport position strip shown beneath the zoomed panorama waterfall.
/// Drag or click anywhere along the strip to scrub smoothly across the full IQ window.
@MainActor
private struct RadioPanoramaViewportBar: View {
    let zoom: Double
    @Binding var panOffsetHz: Double
    let fullSpanHz: Double
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = geo.size.height
            let clamped = RadioPanoramaViewport.clampedPan(panOffsetHz, zoom: zoom, fullSpanHz: fullSpanHz)
            let visibleFraction = CGFloat(min(1, max(0.05, 1.0 / max(1.0, zoom))))
            let centerFraction = CGFloat(0.5 + clamped / max(1.0, fullSpanHz))
            let thumbW = max(14, w * visibleFraction)
            let thumbX = min(w - thumbW, max(0, centerFraction * w - thumbW / 2))

            ZStack(alignment: .leading) {
                Rectangle().fill(Color.black.opacity(0.65))
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: h)
                    .offset(x: w / 2 - 0.5)
                Rectangle()
                    .fill(accent.opacity(0.85))
                    .frame(width: thumbW, height: max(2, h - 2))
                    .offset(x: thumbX)
            }
            .overlay(Rectangle().stroke(Color.white.opacity(0.14), lineWidth: 0.5))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let frac = min(1, max(0, Double(value.location.x / w)))
                        let targetPan = (frac - 0.5) * fullSpanHz
                        panOffsetHz = RadioPanoramaViewport.clampedPan(targetPan, zoom: zoom, fullSpanHz: fullSpanHz)
                    }
            )
            .help(L("Drag to pan zoomed viewport across the full IQ window"))
        }
    }
}

/// Transparent native AppKit overlay handling macOS trackpad pinch magnification,
/// two-finger smart magnify, and two-finger horizontal scroll pan/tune while
/// letting clicks, drags, hovers, and vertical page scrolling pass straight through.
private struct RadioEnvironmentTrackpadOverlay: NSViewRepresentable {
    let onMagnify: (Double, Double) -> Void
    let onSmartMagnify: (Double) -> Void
    let onHorizontalScroll: (Double, Double, Bool) -> Void

    final class Surface: NSView {
        var onMagnify: ((Double, Double) -> Void)?
        var onSmartMagnify: ((Double) -> Void)?
        var onHorizontalScroll: ((Double, Double, Bool) -> Void)?

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let type = NSApp?.currentEvent?.type else { return nil }
            switch type {
            case .scrollWheel, .magnify, .smartMagnify, .gesture, .beginGesture, .endGesture:
                return super.hitTest(point)
            default:
                return nil
            }
        }

        private func anchorFraction(for event: NSEvent) -> Double {
            guard bounds.width > 0 else { return 0.5 }
            let pt = convert(event.locationInWindow, from: nil)
            return min(1, max(0, Double(pt.x / bounds.width)))
        }

        override func magnify(with event: NSEvent) {
            let factor = max(0.2, 1.0 + Double(event.magnification))
            onMagnify?(factor, anchorFraction(for: event))
        }

        override func smartMagnify(with event: NSEvent) {
            onSmartMagnify?(anchorFraction(for: event))
        }

        override func scrollWheel(with event: NSEvent) {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

            // Option/Command + scroll wheel provides pointer-anchored zoom for mice & trackpads.
            if modifiers.contains(.option) || modifiers.contains(.command) {
                guard event.momentumPhase.isEmpty else { return }
                let rawDelta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX)
                    ? Double(event.scrollingDeltaY)
                    : Double(event.scrollingDeltaX)
                let scaled = rawDelta / (event.hasPreciseScrollingDeltas ? 120.0 : 12.0)
                let factor = exp(scaled)
                onMagnify?(factor, anchorFraction(for: event))
                return
            }

            let isHorizontal = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            let isShiftHorizontal = modifiers.contains(.shift) && abs(event.scrollingDeltaY) > 0
            guard isHorizontal || isShiftHorizontal else {
                // Pass vertical scrolling straight through to the outer RadioView ScrollView.
                nextResponder?.scrollWheel(with: event)
                return
            }

            let deltaPts: Double
            if isHorizontal {
                deltaPts = Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            } else {
                deltaPts = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 1.0 : 12.0)
            }
            guard abs(deltaPts) > 0.01, bounds.width > 0 else { return }
            onHorizontalScroll?(deltaPts, Double(bounds.width), !event.momentumPhase.isEmpty)
        }
    }

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.setAccessibilityElement(false)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.onMagnify = onMagnify
        view.onSmartMagnify = onSmartMagnify
        view.onHorizontalScroll = onHorizontalScroll
    }
}

// MARK: - Live Wideband Server Waterfall (KiwiSDR `/W/F` 0–30 MHz & SpyServer FFT)

@MainActor
private struct RadioWebSDRZoomStrip: View {
    let model: RadioSceneModel
    @ObservedObject var viewport: RadioWebSDRViewport

    var body: some View {
        let maxZ = max(1, viewport.maxZoom)
        let maxBW = max(12_000, viewport.maxBandwidthHz)
        let curLogZoom = viewport.logZoom
        let serverZ = viewport.serverZoom
        let isZoomed = viewport.isZoomed
        let zoomBinding = Binding<Double>(
            get: { curLogZoom },
            set: { next in
                let nextSpan = maxBW / pow(2.0, min(Double(maxZ), max(0, next)))
                let anchor = model.settings.receivers.first?.tuningHz ?? viewport.centerHz
                let center = next <= 0.01 ? maxBW / 2.0 : (!isZoomed ? anchor : viewport.centerHz)
                model.webSDR.setWidebandViewport(centerHz: center, spanHz: nextSpan)
            }
        )
        HStack(spacing: 4) {
            Button {
                let next = max(0, Int(ceil(curLogZoom)) - 1)
                let center = next == 0 ? maxBW / 2.0 : viewport.centerHz
                model.webSDR.setWidebandView(centerHz: center, zoom: next, force: true)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(isZoomed ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(!isZoomed)
            .help(L("Zoom out server waterfall toward full band"))

            Slider(value: zoomBinding, in: 0...Double(maxZ))
                .controlSize(.mini)
                .tint(Color.green)
                .frame(minWidth: 50, maxWidth: 110)
                .help(L("Hardware server waterfall zoom (Z0 full band to Z14 detail)"))

            Button {
                let next = min(maxZ, Int(floor(curLogZoom)) + 1)
                let center = !isZoomed
                    ? (model.settings.receivers.first?.tuningHz ?? viewport.centerHz)
                    : viewport.centerHz
                model.webSDR.setWidebandView(centerHz: center, zoom: next, force: true)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(curLogZoom < Double(maxZ) - 0.05 ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.45))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .disabled(curLogZoom >= Double(maxZ) - 0.05)
            .help(L("Zoom in server waterfall"))

            Button {
                model.webSDR.setWidebandView(centerHz: maxBW / 2.0, zoom: 0, force: true)
            } label: {
                Text("Z\(serverZ)")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(isZoomed ? Color.green : TVPropagationPalette.ink)
                    .padding(.horizontal, 5)
                    .frame(height: 17)
                    .background(isZoomed ? Color.green.opacity(0.18) : Color.black.opacity(0.5))
                    .overlay(Rectangle().stroke(isZoomed ? Color.green.opacity(0.65) : .white.opacity(0.12), lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .help(L("Click to reset to full-band Z0 overview"))
        }
    }
}

@MainActor
private struct RadioWebSDRWidebandWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var history: TVSpectrumHistory
    @ObservedObject var webSDRState: RadioWebSDRSlotState
    @ObservedObject var viewport: RadioWebSDRViewport
    @State private var dragStartCenterHz: Double?
    @State private var didDrag = false

    private let accent = Color.green

    var body: some View {
        let spec = history.spectrum
        let maxBW = max(12_000, viewport.maxBandwidthHz)
        let spanHz = max(1_000, viewport.spanHz)
        let centerHz = viewport.centerHz
        let lowerAbs = centerHz - spanHz / 2.0
        let isZoomed = viewport.isZoomed
        let maxZ = max(1, viewport.maxZoom)

        let hasServerTile = (history.image != nil && spec != nil && (spec?.sampleRate ?? 0) > 0)
        let imgSpanHz = max(1_000, spec?.sampleRate ?? spanHz)
        let imgCenterHz = spec?.centerHz ?? centerHz
        let gpuScaleX = imgSpanHz / spanHz
        let tileOverlapsView = hasServerTile
            && (imgCenterHz + imgSpanHz * 0.5 > lowerAbs)
            && (imgCenterHz - imgSpanHz * 0.5 < lowerAbs + spanHz)
            && gpuScaleX >= 0.02 && gpuScaleX <= 64.0

        let panBinding = Binding<Double>(
            get: { centerHz - maxBW / 2.0 },
            set: { nextOffset in
                let targetCenter = maxBW / 2.0 + nextOffset
                model.webSDR.setWidebandViewport(centerHz: targetCenter, spanHz: spanHz)
            }
        )

        return GeometryReader { outer in
            let ticks: [Int] = outer.size.width < 225 ? [0, 2, 4] : [0, 1, 2, 3, 4]
            VStack(spacing: 3) {
                GeometryReader { geometry in
                    let traceHeight: CGFloat = 30
                    let width = max(1, geometry.size.width)
                    let gpuOffsetX = ((imgCenterHz - centerHz) / spanHz) * Double(width)

                    ZStack(alignment: .topLeading) {
                        TVInstrumentPalette.screen
                        if tileOverlapsView, let image = history.image {
                            Image(decorative: image, scale: 1).resizable().interpolation(.none)
                                .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight))
                                .scaleEffect(x: CGFloat(gpuScaleX), y: 1.0, anchor: .center)
                                .offset(x: CGFloat(gpuOffsetX), y: traceHeight)
                        }

                        Canvas { context, size in
                            for tick in 0...4 {
                                let column = size.width * CGFloat(tick) / 4
                                var grid = Path()
                                grid.move(to: CGPoint(x: column, y: 0))
                                grid.addLine(to: CGPoint(x: column, y: size.height))
                                context.stroke(grid, with: .color(.white.opacity(0.11)), lineWidth: 0.5)
                            }
                            let trace = history.trace
                            if tileOverlapsView, trace.count > 1 {
                                let columns = max(2, Int(size.width))
                                var path = Path()
                                let floorDB = history.floorDB
                                let spanDB = max(1, history.ceilingDB - floorDB)
                                let midX = Double(size.width) * 0.5
                                var started = false
                                for column in 0..<columns {
                                    let index = min(trace.count - 1, max(0, column * (trace.count - 1) / (columns - 1)))
                                    let rawX = Double(size.width) * Double(column) / Double(columns - 1)
                                    let mappedX = midX + (rawX - midX) * gpuScaleX + gpuOffsetX
                                    if mappedX < -4 || mappedX > Double(size.width) + 4 { continue }
                                    let point = CGPoint(
                                        x: CGFloat(mappedX),
                                        y: traceHeight * (1 - CGFloat(min(history.ceilingDB, max(floorDB, trace[index])) - floorDB) / CGFloat(spanDB))
                                    )
                                    if !started { path.move(to: point); started = true } else { path.addLine(to: point) }
                                }
                                context.stroke(path, with: .color(accent), lineWidth: 1.5)
                            }
                            var separator = Path()
                            separator.move(to: CGPoint(x: 0, y: traceHeight))
                            separator.addLine(to: CGPoint(x: size.width, y: traceHeight))
                            context.stroke(separator, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
                        }

                        TVLCDSurface()

                        // Show active RX tuning lines on top of the 0–30 MHz wideband waterfall
                        RadioWaterfallMarkerView(
                            model: model,
                            center: centerHz,
                            span: spanHz,
                            traceHeight: traceHeight,
                            owner: nil,
                            shadeOwnerBand: false,
                            rightSafeInset: 34
                        )

                        if history.image == nil {
                            VStack(spacing: 4) {
                                if webSDRState.server == nil {
                                    Text(L("Select a WebSDR server above to stream 0–30 MHz wideband waterfall"))
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(TVInstrumentPalette.muted)
                                        .multilineTextAlignment(.center)
                                } else if webSDRState.server?.platform == .rtlTCP {
                                    Text(L("RTL-TCP does not provide a separate W/F stream — switch to IQ Window"))
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(Color.orange)
                                        .multilineTextAlignment(.center)
                                } else {
                                    ProgressView().controlSize(.small)
                                    Text(L("Waiting for server wideband W/F waterfall…"))
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(TVInstrumentPalette.muted)
                                }
                            }
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false)
                        }

                        // Protected HUD scale badges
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
                            hudBadge(RadioWaterfallSpeedState.formatTimeSpan(history.visibleSeconds))
                        }
                        .padding(3)
                        .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                        .offset(y: traceHeight)
                        .allowsHitTesting(false)

                        // Trackpad pinch (continuous local UI zoom; server streams matching tile asynchronously) + two-finger pan
                        RadioEnvironmentTrackpadOverlay(
                            onMagnify: { factor, anchorFraction in
                                let curSpan = max(1_000, viewport.spanHz)
                                let curCenter = viewport.centerHz
                                let anchorHz = (curCenter - curSpan * 0.5) + anchorFraction * curSpan
                                let nextSpan = min(maxBW, max(viewport.minSpanHz, curSpan / max(0.2, factor)))
                                let nextCenter = nextSpan >= maxBW * 0.999
                                    ? maxBW * 0.5
                                    : anchorHz - (anchorFraction - 0.5) * nextSpan
                                model.webSDR.setWidebandViewport(centerHz: nextCenter, spanHz: nextSpan)
                            },
                            onSmartMagnify: { anchorFraction in
                                let anchorHz = lowerAbs + anchorFraction * spanHz
                                if isZoomed {
                                    model.webSDR.setWidebandView(centerHz: maxBW / 2.0, zoom: 0, force: true)
                                } else {
                                    let targetZoom = min(maxZ, 6)
                                    model.webSDR.setWidebandView(centerHz: anchorHz, zoom: targetZoom, force: true)
                                }
                            },
                            onHorizontalScroll: { deltaX, viewWidth, _ in
                                guard viewport.isZoomed else { return }
                                let curSpan = max(1_000, viewport.spanHz)
                                let nextCenter = viewport.centerHz - (deltaX / max(1, viewWidth)) * curSpan
                                model.webSDR.setWidebandViewport(centerHz: nextCenter, spanHz: curSpan)
                            }
                        )
                    }
                    .clipped()
                    .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                    .overlay(Rectangle().stroke(accent.opacity(0.24), lineWidth: 0.6).padding(1))
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let travel = hypot(value.translation.width, value.translation.height)
                                if travel > 3 { didDrag = true }
                                if didDrag && viewport.isZoomed {
                                    if dragStartCenterHz == nil { dragStartCenterHz = viewport.centerHz }
                                    let curSpan = max(1_000, viewport.spanHz)
                                    let nextCenter = (dragStartCenterHz ?? viewport.centerHz) - Double(value.translation.width / width) * curSpan
                                    model.webSDR.setWidebandViewport(centerHz: nextCenter, spanHz: curSpan)
                                }
                            }
                            .onEnded { value in
                                let wasDrag = didDrag
                                let startCenter = dragStartCenterHz
                                dragStartCenterHz = nil
                                didDrag = false
                                if wasDrag {
                                    if viewport.isZoomed, let startCenter {
                                        let curSpan = max(1_000, viewport.spanHz)
                                        let finalCenter = startCenter - Double(value.translation.width / width) * curSpan
                                        model.webSDR.setWidebandViewport(centerHz: finalCenter, spanHz: curSpan, force: true)
                                    }
                                    return
                                }
                                // Click directly tunes primary RX1 onto the clicked carrier frequency!
                                let frac = min(1, max(0, Double(value.location.x / width)))
                                let clickedHz = RadioFrequencyFormat.clamped(lowerAbs + frac * spanHz)
                                if let first = model.settings.receivers.first {
                                    model.editRX(first.id) { $0.tuningHz = clickedHz }
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        if isZoomed {
                            model.webSDR.setWidebandView(centerHz: maxBW / 2.0, zoom: 0, force: true)
                        }
                    }
                }

                if isZoomed {
                    RadioPanoramaViewportBar(
                        zoom: max(1.0, maxBW / spanHz),
                        panOffsetHz: panBinding,
                        fullSpanHz: maxBW,
                        accent: accent
                    )
                    .frame(height: 8)
                }

                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element) { pos, tick in
                        if pos > 0 { Spacer(minLength: 2) }
                        let frequency = lowerAbs + Double(tick) / 4.0 * spanHz
                        Text(formatWidebandTick(frequency, spanHz: spanHz))
                    }
                }
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVInstrumentPalette.muted)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Wideband server waterfall"))
    }

    private func formatWidebandTick(_ hz: Double, spanHz: Double) -> String {
        let mhz = max(0, hz) / 1_000_000.0
        if spanHz >= 5_000_000 { return String(format: "%.1f", mhz) }
        if spanHz >= 250_000 { return String(format: "%.2f", mhz) }
        if spanHz >= 12_000 { return String(format: "%.3f", mhz) }
        return String(format: "%.4f", mhz)
    }

    private func hudBadge(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 3).padding(.vertical, 0.5)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
    }
}

// MARK: - Vertical Waterfall Scroll Speed Control (Time-Axis Zoom)

@MainActor
private struct RadioWaterfallSpeedButton: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var speedState: RadioWaterfallSpeedState
    @State private var presented = false
    private let accent = EditingTool.radio.logoAccentColor

    init(model: RadioSceneModel) {
        self.model = model
        self.speedState = model.waterfallSpeed
    }

    var body: some View {
        let nonDefault = abs(speedState.speedMultiplier - 1.0) > 0.05
        Button {
            presented.toggle()
        } label: {
            HStack(spacing: 2.5) {
                Image(systemName: "arrow.up.and.down")
                    .font(.system(size: 7.5, weight: .bold))
                Text(speedState.badgeText)
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .monospacedDigit()
            }
            .foregroundStyle(nonDefault ? accent : TVPropagationPalette.ink.opacity(0.9))
            .padding(.horizontal, 5)
            .frame(height: 17)
            .background(nonDefault ? accent.opacity(0.18) : Color.black.opacity(0.5))
            .overlay(Rectangle().stroke(nonDefault ? accent.opacity(0.7) : .white.opacity(0.12), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help(String(format: L("Waterfall vertical scroll speed (%@ · %@ window)"), speedState.badgeText, speedState.timeSpanBadge))
        .accessibilityLabel(L("Waterfall scroll speed"))
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(L("Waterfall Scroll Speed"), systemImage: "arrow.up.and.down")
                        .font(.system(size: 11, weight: .bold))
                    Spacer()
                    Text("\(speedState.badgeText) · \(speedState.timeSpanBadge)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(accent)
                }

                let logBinding = Binding<Double>(
                    get: { log2(speedState.speedMultiplier) },
                    set: { model.setWaterfallSpeed(pow(2.0, $0)) }
                )
                Slider(
                    value: logBinding,
                    in: log2(RadioWaterfallSpeedState.minMultiplier)...log2(RadioWaterfallSpeedState.maxMultiplier)
                )
                .controlSize(.small)
                .tint(accent)

                HStack(spacing: 3) {
                    ForEach(RadioWaterfallSpeedState.presets, id: \.self) { preset in
                        let selected = abs(speedState.speedMultiplier - preset) < max(0.06, preset * 0.05)
                        let secs = Double(RadioWaterfallSpeedState.waterfallHeight) / (RadioWaterfallSpeedState.defaultRowsPerSecond * preset)
                        let spanLabel: String = if secs >= 9.95 {
                            String(format: "%.0fs", secs)
                        } else if secs >= 1.0 {
                            String(format: "%.1fs", secs)
                        } else {
                            String(format: "%.0fms", secs * 1_000.0)
                        }
                        Button {
                            model.setWaterfallSpeed(preset)
                        } label: {
                            VStack(spacing: 1) {
                                Text(preset < 1 ? String(format: "%.2g×", preset) : String(format: "%.0f×", preset))
                                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                Text(spanLabel)
                                    .font(.system(size: 7, design: .monospaced))
                                    .foregroundStyle(selected ? Color.black.opacity(0.75) : TVPropagationPalette.muted)
                            }
                            .foregroundStyle(selected ? Color.black : TVPropagationPalette.ink)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(selected ? accent : Color.white.opacity(0.06))
                            .overlay(Rectangle().stroke(selected ? accent : .white.opacity(0.12), lineWidth: 0.6))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Text(String(format: L("%.0f rows/s · Slower compresses time for long monitoring; faster stretches CW/RTTY/pulse detail"), speedState.rowsPerSecond))
                    .font(.system(size: 9))
                    .foregroundStyle(TVPropagationPalette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(width: 310)
            .preferredColorScheme(.dark)
        }
    }
}

// MARK: - Local Simulated RF Wideband Waterfall (768 kHz ↔ 1.8–3000 MHz Full Band)

@MainActor
private struct RadioLocalWidebandWaterfall: View {
    @ObservedObject var model: RadioSceneModel
    @ObservedObject var markerSignal: RadioSceneStationSignal
    @ObservedObject var history: TVSpectrumHistory
    @Binding var centerHz: Double
    @Binding var spanHz: Double
    let onSpanChange: (Double, Double) -> Void

    @State private var dragStartCenterHz: Double?
    @State private var didDrag = false
    private let accent = Color.cyan

    init(
        model: RadioSceneModel,
        history: TVSpectrumHistory,
        centerHz: Binding<Double>,
        spanHz: Binding<Double>,
        onSpanChange: @escaping (Double, Double) -> Void
    ) {
        self.model = model
        self.markerSignal = model.markerSignal
        self.history = history
        self._centerHz = centerHz
        self._spanHz = spanHz
        self.onSpanChange = onSpanChange
    }

    var body: some View {
        let fullBand = RadioLocalWidebandViewport.fullBandSpanHz
        let bandMid = (RadioLocalWidebandViewport.minBandHz + RadioLocalWidebandViewport.maxBandHz) / 2.0
        let activeSpan = RadioLocalWidebandViewport.clampSpan(spanHz)
        let activeCenter = RadioLocalWidebandViewport.clampCenter(centerHz, spanHz: activeSpan)
        let lowerAbs = activeCenter - activeSpan / 2.0
        let upperAbs = activeCenter + activeSpan / 2.0
        let isPartialBand = activeSpan < fullBand - 1_000

        let panBinding = Binding<Double>(
            get: { activeCenter - bandMid },
            set: { nextOffset in
                let target = RadioLocalWidebandViewport.clampCenter(bandMid + nextOffset, spanHz: activeSpan)
                centerHz = target
                model.setLocalWidebandWindow(active: true, centerHz: target, spanHz: activeSpan)
            }
        )

        return GeometryReader { outer in
            let ticks: [Int] = outer.size.width < 225 ? [0, 2, 4] : [0, 1, 2, 3, 4]
            VStack(spacing: 3) {
                GeometryReader { geometry in
                    let traceHeight: CGFloat = 30
                    let width = max(1, geometry.size.width)

                    ZStack(alignment: .topLeading) {
                        TVInstrumentPalette.screen
                        if let image = history.image {
                            Image(decorative: image, scale: 1).resizable().interpolation(.none)
                                .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight))
                                .offset(y: traceHeight)
                        }

                        Canvas { context, size in
                            for tick in 0...4 {
                                let column = size.width * CGFloat(tick) / 4
                                var grid = Path()
                                grid.move(to: CGPoint(x: column, y: 0))
                                grid.addLine(to: CGPoint(x: column, y: size.height))
                                context.stroke(grid, with: .color(.white.opacity(0.11)), lineWidth: 0.5)
                            }
                            let trace = history.trace
                            if trace.count > 1 {
                                let columns = max(2, Int(size.width))
                                var path = Path()
                                let floorDB = history.floorDB
                                let spanDB = max(1, history.ceilingDB - floorDB)
                                for column in 0..<columns {
                                    let index = min(trace.count - 1, max(0, column * (trace.count - 1) / (columns - 1)))
                                    let point = CGPoint(
                                        x: size.width * CGFloat(column) / CGFloat(columns - 1),
                                        y: traceHeight * (1 - CGFloat(min(history.ceilingDB, max(floorDB, trace[index])) - floorDB) / CGFloat(spanDB))
                                    )
                                    if column == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                }
                                context.stroke(path, with: .color(accent), lineWidth: 1.5)
                            }
                            var separator = Path()
                            separator.move(to: CGPoint(x: 0, y: traceHeight))
                            separator.addLine(to: CGPoint(x: size.width, y: traceHeight))
                            context.stroke(separator, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
                        }

                        TVLCDSurface()

                        // Show all T1–T16, J1–J8 & RX1–RX4 markers across the wideband window!
                        RadioWaterfallMarkerView(
                            model: model,
                            center: activeCenter,
                            span: activeSpan,
                            traceHeight: traceHeight,
                            owner: model.environmentFreeMode ? nil : model.environmentReceiverID,
                            shadeOwnerBand: false,
                            rightSafeInset: 34
                        )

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
                            hudBadge(RadioWaterfallSpeedState.formatTimeSpan(history.visibleSeconds))
                        }
                        .padding(3)
                        .frame(width: geometry.size.width, height: max(1, geometry.size.height - traceHeight), alignment: .trailing)
                        .offset(y: traceHeight)
                        .allowsHitTesting(false)

                        RadioEnvironmentTrackpadOverlay(
                            onMagnify: { factor, anchorFraction in
                                let next = RadioLocalWidebandViewport.zoomAnchored(
                                    currentCenterHz: activeCenter,
                                    currentSpanHz: activeSpan,
                                    factor: factor,
                                    anchorFraction: anchorFraction
                                )
                                onSpanChange(next.spanHz, next.centerHz)
                            },
                            onSmartMagnify: { anchorFraction in
                                let anchorHz = lowerAbs + anchorFraction * activeSpan
                                onSpanChange(RadioLocalWidebandViewport.iqSpanHz, anchorHz)
                            },
                            onHorizontalScroll: { deltaX, viewWidth, _ in
                                guard isPartialBand else { return }
                                let nextCenter = RadioLocalWidebandViewport.clampCenter(
                                    activeCenter - (deltaX / max(1, viewWidth)) * activeSpan,
                                    spanHz: activeSpan
                                )
                                centerHz = nextCenter
                                model.setLocalWidebandWindow(active: true, centerHz: nextCenter, spanHz: activeSpan)
                            }
                        )
                    }
                    .clipped()
                    .overlay(Rectangle().stroke(.black, lineWidth: 1.5))
                    .overlay(Rectangle().stroke(accent.opacity(0.28), lineWidth: 0.6).padding(1))
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            let hit = nearestSource(atX: pt.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs)?.0
                            if model.hover.stationID != hit {
                                model.hover.stationID = hit
                            }
                        case .ended:
                            model.hover.stationID = nil
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let travel = hypot(value.translation.width, value.translation.height)
                                if travel > 3 { didDrag = true }
                                if didDrag && isPartialBand {
                                    if dragStartCenterHz == nil { dragStartCenterHz = activeCenter }
                                    let nextCenter = RadioLocalWidebandViewport.clampCenter(
                                        (dragStartCenterHz ?? activeCenter) - Double(value.translation.width / width) * activeSpan,
                                        spanHz: activeSpan
                                    )
                                    centerHz = nextCenter
                                    model.setLocalWidebandWindow(active: true, centerHz: nextCenter, spanHz: activeSpan)
                                }
                            }
                            .onEnded { value in
                                defer {
                                    dragStartCenterHz = nil
                                    didDrag = false
                                }
                                guard !didDrag else { return }
                                let targetHz: Double
                                if let hit = nearestSource(atX: value.location.x, width: width, lowerAbs: lowerAbs, upperAbs: upperAbs) {
                                    targetHz = hit.1
                                } else {
                                    let frac = min(1, max(0, Double(value.location.x / width)))
                                    targetHz = RadioFrequencyFormat.clamped(lowerAbs + frac * activeSpan)
                                }
                                if model.environmentFreeMode || model.environmentReceiverID == nil {
                                    model.editPanoramaProbe { $0.centerHz = targetHz }
                                } else if let id = model.environmentReceiverID {
                                    model.editRX(id) { $0.tuningHz = targetHz }
                                }
                            }
                    )
                    .onTapGesture(count: 2) {
                        onSpanChange(RadioLocalWidebandViewport.iqSpanHz, activeCenter)
                    }
                    .contextMenu {
                        Button(L("Zoom to 768 kHz IQ Window")) {
                            onSpanChange(RadioLocalWidebandViewport.iqSpanHz, activeCenter)
                        }
                        Button(L("Full Simulated Band (1.8–3000 MHz)")) {
                            onSpanChange(RadioLocalWidebandViewport.fullBandSpanHz, bandMid)
                        }
                        if model.settings.interferers.count < RadioSceneSettings.interfererSlots {
                            Divider()
                            Menu(String(format: L("Add Interferer at %@"), RadioFrequencyFormat.mhz(activeCenter, digits: 3))) {
                                ForEach(RadioInterfererCategory.allCases, id: \.self) { category in
                                    Menu(L(category.rawValue)) {
                                        ForEach(RadioInterfererKind.kinds(in: category), id: \.self) { kind in
                                            Button(L(kind.rawValue)) {
                                                model.addInterferer(kind: kind, nearHz: activeCenter)
                                            }
                                        }
                                    }
                                }
                                Divider()
                                Menu(L("Real-World Presets")) {
                                    ForEach(RadioInterfererPreset.catalog) { preset in
                                        Button(L(preset.title)) {
                                            model.addInterferer(preset: preset, nearHz: activeCenter, useSuggestedFrequency: false)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                if isPartialBand {
                    RadioPanoramaViewportBar(
                        zoom: fullBand / activeSpan,
                        panOffsetHz: panBinding,
                        fullSpanHz: fullBand,
                        accent: accent
                    )
                    .frame(height: 8)
                }

                HStack(spacing: 0) {
                    ForEach(Array(ticks.enumerated()), id: \.element) { pos, tick in
                        if pos > 0 { Spacer(minLength: 2) }
                        let frequency = lowerAbs + Double(tick) / 4.0 * activeSpan
                        Text(formatTick(frequency, spanHz: activeSpan))
                    }
                }
                .font(.system(size: 7.5, design: .monospaced)).monospacedDigit()
                .foregroundStyle(TVInstrumentPalette.muted)
                .lineLimit(1)
            }
        }
        .onAppear {
            model.setLocalWidebandWindow(active: true, centerHz: activeCenter, spanHz: activeSpan)
        }
        .onDisappear {
            model.setLocalWidebandWindow(active: false, centerHz: activeCenter, spanHz: RadioLocalWidebandViewport.iqSpanHz)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("Local wideband RF panorama waterfall"))
    }

    private func formatTick(_ hz: Double, spanHz: Double) -> String {
        let mhz = max(0, hz) / 1_000_000.0
        if spanHz >= 200_000_000 { return String(format: "%.0f", mhz) }
        if spanHz >= 10_000_000 { return String(format: "%.1f", mhz) }
        if spanHz >= 1_000_000 { return String(format: "%.2f", mhz) }
        return String(format: "%.3f", mhz)
    }

    private func hudBadge(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 7, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 3).padding(.vertical, 0.5)
            .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 2))
    }

    private func nearestSource(atX x: CGFloat, width: CGFloat, lowerAbs: Double, upperAbs: Double) -> (UUID, Double)? {
        let span = max(1, upperAbs - lowerAbs)
        var best: (UUID, Double, CGFloat)?
        for tx in model.settings.transmitters where model.isEffectivelyOnAir(tx) && tx.carrierHz >= lowerAbs && tx.carrierHz <= upperAbs {
            let txX = CGFloat((tx.carrierHz - lowerAbs) / span) * width
            let d = abs(txX - x)
            if d <= 9, best == nil || d < best!.2 { best = (tx.id, tx.carrierHz, d) }
        }
        for jam in model.settings.interferers where jam.enabled && jam.carrierHz >= lowerAbs && jam.carrierHz <= upperAbs {
            let jX = CGFloat((jam.carrierHz - lowerAbs) / span) * width
            let d = abs(jX - x)
            if d <= 9, best == nil || d < best!.2 { best = (jam.id, jam.carrierHz, d) }
        }
        for tv in model.settings.tvTransmitters where tv.enabled {
            for freq in [tv.carrierHz, tv.soundCarrierHz] where freq >= lowerAbs && freq <= upperAbs {
                let tvX = CGFloat((freq - lowerAbs) / span) * width
                let d = abs(tvX - x)
                if d <= 9, best == nil || d < best!.2 { best = (tv.id, freq, d) }
            }
        }
        return best.map { ($0.0, $0.1) }
    }
}
