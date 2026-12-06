import SwiftUI
import AnalogCore

@MainActor
struct RadioAntennaButton: View {
    @Binding var antenna: RadioAntennaSettings
    @Binding var frequencyHz: Double
    let station: String
    let accent: Color
    var height: CGFloat = 19
    @State private var presented = false

    var body: some View {
        Button {
            presented = true
        } label: {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(antenna.type == .isotropic ? TVPropagationPalette.muted : accent)
                .frame(width: height + 3, height: height)
                .background(Color.white.opacity(0.05))
                .overlay(Rectangle().stroke(.white.opacity(0.12), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .help("\(L("Antenna")) · \(antenna.preset?.rawValue ?? L(antenna.type.rawValue))")
        .accessibilityLabel("\(station) \(L("Antenna"))")
        .popover(isPresented: $presented) {
            RadioAntennaEditor(antenna: $antenna, frequencyHz: $frequencyHz, station: station, accent: accent)
        }
    }
}

@MainActor
struct RadioAntennaEditor: View {
    @Binding var antenna: RadioAntennaSettings
    @Binding var frequencyHz: Double
    let station: String
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(station) · \(L("Antenna"))")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Menu(L("Load Antenna Preset")) {
                    ForEach(RadioAntennaPreset.allCases, id: \.self) { preset in
                        Button(preset.rawValue) { antenna = preset.settings }
                    }
                }
            }
            if let preset = antenna.preset {
                HStack {
                    Text(preset.rawValue).fontWeight(.medium)
                    Spacer()
                    Link(L("Manufacturer specifications"), destination: preset.manufacturerURL)
                }
                .font(.caption)
            }
            HStack(alignment: .top, spacing: 16) {
                tuningControls
                    .frame(maxWidth: .infinity)
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        patternPlot(vertical: false)
                        patternPlot(vertical: true)
                    }
                    let gain = antenna.gainDBi(frequencyHz: frequencyHz, azimuthDegrees: antenna.azimuthDegrees,
                                               elevationDegrees: antenna.elevationDegrees)
                    Text(String(format: L("On-axis %.1f dBi at %@"), gain, RadioFrequencyFormat.mhz(frequencyHz, digits: 3)))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(accent)
                    VStack(spacing: 5) {
                        if antenna.pattern != .uniform {
                            parameter("Off-axis Limit", unit: "dB", $antenna.offAxisLimitDB,
                                      RadioAntennaSettings.lossRange, help: "Off-axis Attenuation Limit")
                        }
                        parameter("Feed Loss", unit: "dB", $antenna.feedLossDB, RadioAntennaSettings.lossRange)
                    }
                    .font(.system(size: 10))
                    .controlSize(.small)
                }
                .frame(width: 206)
            }
            Divider()
            bandEditor
        }
        .padding(16)
        .frame(width: 534)
        .foregroundStyle(.white)
        .background(Color(white: 0.1))
        .environment(\.colorScheme, .dark)
    }

    private var tuningControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(L("Antenna Type"), selection: Binding(
                get: { antenna.type },
                set: { newType in
                    var next = RadioAntennaSettings(type: newType)
                    next.azimuthDegrees = antenna.azimuthDegrees
                    next.elevationDegrees = antenna.elevationDegrees
                    next.feedLossDB = antenna.feedLossDB
                    next.outOfBandRejectionDB = antenna.outOfBandRejectionDB
                    next.bands = antenna.bands
                    antenna = next
                }
            )) {
                ForEach(RadioAntennaType.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
            }
            Picker(L("Radiation Pattern"), selection: $antenna.pattern) {
                ForEach(RadioAntennaPattern.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
            }
            Picker(L("Polarization"), selection: $antenna.polarization) {
                ForEach(RadioAntennaPolarization.allCases, id: \.self) { Text(L($0.rawValue)).tag($0) }
            }
            if antenna.polarization == .linear {
                parameter("Polarization Angle", unit: "°", $antenna.polarizationAngleDegrees,
                          RadioAntennaSettings.polarizationAngleRange, help: "0° vertical, 90° horizontal")
            }
            if antenna.pattern == .bidirectional || antenna.pattern == .directional {
                parameter("Azimuth", unit: "°", $antenna.azimuthDegrees, RadioAntennaSettings.azimuthRange,
                          help: "0° points toward +X and 90° toward +Y")
                parameter("Horizontal Beamwidth", unit: "°", $antenna.horizontalBeamwidthDegrees, RadioAntennaSettings.beamwidthRange)
            }
            if antenna.pattern != .uniform {
                parameter("Antenna elevation", unit: "°", $antenna.elevationDegrees, RadioAntennaSettings.elevationRange)
                parameter("Vertical Beamwidth", unit: "°", $antenna.verticalBeamwidthDegrees, RadioAntennaSettings.beamwidthRange)
            }
            if antenna.bands.isEmpty {
                parameter("Peak Gain", unit: "dBi", $antenna.peakGainDBi, RadioAntennaSettings.gainRange)
            }
        }
        .font(.system(size: 10))
        .controlSize(.small)
    }

    private var bandEditor: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(L("Antenna Bands")).fontWeight(.semibold)
                Spacer()
                Button {
                    let center = frequencyHz / 1e6
                    let limits = RadioAntennaSettings.bandFrequencyRange
                    antenna.bands.append(.init(max(limits.lowerBound, center - 1), min(limits.upperBound, center + 1),
                                               gainDBi: antenna.peakGainDBi))
                } label: {
                    Label(L("Add Band"), systemImage: "plus")
                }
                .disabled(antenna.bands.count >= RadioAntennaSettings.maxBands)
            }
            if antenna.bands.isEmpty {
                Text(L("The same gain applies across the scene frequency range."))
                    .foregroundStyle(TVPropagationPalette.muted)
            } else {
                HStack(spacing: 7) {
                    Text(L("Lower MHz")).frame(width: 81, alignment: .leading)
                    Text(L("Upper MHz")).frame(width: 81, alignment: .leading)
                    Text(L("Gain (dBi)")).frame(width: 60, alignment: .leading)
                }
                .foregroundStyle(TVPropagationPalette.muted)
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(antenna.bands.indices, id: \.self) { index in
                            bandRow(index)
                        }
                    }
                }
                .frame(height: CGFloat(min(antenna.bands.count, 3)) * 27 - 4)
                parameter("Out-of-band Rejection Limit", unit: "dB", $antenna.outOfBandRejectionDB, RadioAntennaSettings.lossRange)
            }
        }
        .font(.system(size: 10))
        .controlSize(.small)
    }

    private func bandRow(_ index: Int) -> some View {
        let band = antenna.bands[index]
        let frequencyRange = RadioAntennaSettings.bandFrequencyRange
        return HStack(spacing: 7) {
            number("Lower MHz", bandValue(index, \.lowerMHz), frequencyRange.lowerBound...band.upperMHz, width: 81)
            number("Upper MHz", bandValue(index, \.upperMHz), band.lowerMHz...frequencyRange.upperBound, width: 81)
            number("Gain (dBi)", bandValue(index, \.gainDBi), RadioAntennaSettings.gainRange, width: 60)
            Button(L("Tune to Band Center")) {
                frequencyHz = (band.lowerMHz + band.upperMHz) * 500_000
            }
            Button {
                antenna.bands.remove(at: index)
            } label: {
                Image(systemName: "minus.circle")
            }
            .help(L("Remove Band"))
            .accessibilityLabel(L("Remove Band"))
        }
        .frame(height: 23)
    }

    private func bandValue(_ index: Int, _ key: WritableKeyPath<RadioAntennaBand, Double>) -> Binding<Double> {
        Binding(
            get: { antenna.bands.indices.contains(index) ? antenna.bands[index][keyPath: key] : 0 },
            set: { if antenna.bands.indices.contains(index) { antenna.bands[index][keyPath: key] = $0 } }
        )
    }

    private func parameter(_ label: String, unit: String, _ value: Binding<Double>,
                           _ range: ClosedRange<Double>, help: String? = nil) -> some View {
        HStack(spacing: 5) {
            Text(L(label))
            Spacer(minLength: 4)
            number(label, value, range, width: 55)
            Text(unit)
                .frame(width: 22, alignment: .leading)
                .foregroundStyle(TVPropagationPalette.muted)
        }
        .help(L(help ?? label))
    }

    private func number(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        width: CGFloat) -> some View {
        TextField(L(label), value: Binding(
            get: { value.wrappedValue },
            set: { if $0.isFinite { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) } }
        ), format: .number.grouping(.never).precision(.fractionLength(0...3)))
        .labelsHidden()
        .multilineTextAlignment(.trailing)
        .monospacedDigit()
        .frame(width: width)
        .accessibilityLabel(L(label))
    }

    private func patternPlot(vertical: Bool) -> some View {
        let canDrag = vertical
            ? antenna.pattern != .uniform
            : (antenna.pattern == .directional || antenna.pattern == .bidirectional)
        let angleLabel: String = {
            if !canDrag { return "" }
            if vertical { return String(format: " · %+.0f°", antenna.elevationDegrees) }
            return String(format: " · %.0f°", antenna.azimuthDegrees)
        }()
        return VStack(spacing: 4) {
            Text(L(vertical ? "Elevation Cut" : "Azimuth Cut") + angleLabel)
                .font(.system(size: 9))
                .monospacedDigit()
                .foregroundStyle(TVPropagationPalette.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(center.x, center.y) - 3
                for fraction in [0.33, 0.67, 1.0] {
                    let r = radius * fraction
                    let circle = CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)
                    context.stroke(Path(ellipseIn: circle), with: .color(.white.opacity(0.14)), lineWidth: 0.5)
                }
                var axes = Path()
                axes.move(to: CGPoint(x: center.x - radius, y: center.y))
                axes.addLine(to: CGPoint(x: center.x + radius, y: center.y))
                axes.move(to: CGPoint(x: center.x, y: center.y - radius))
                axes.addLine(to: CGPoint(x: center.x, y: center.y + radius))
                context.stroke(axes, with: .color(.white.opacity(0.14)), lineWidth: 0.5)

                var trace = Path()
                for point in 0...120 {
                    let degrees = Double(point) * 3
                    let radians = degrees * .pi / 180
                    let azimuth = vertical ? antenna.azimuthDegrees + (cos(radians) < 0 ? 180 : 0) : degrees
                    let elevation = vertical ? asin(sin(radians)) * 180 / .pi : 0
                    let gain = antenna.patternGainDB(azimuthDegrees: azimuth, elevationDegrees: elevation)
                    let r = radius * max(0.03, 1 + gain / 30)
                    let position = CGPoint(x: center.x + r * cos(radians), y: center.y - r * sin(radians))
                    if point == 0 { trace.move(to: position) } else { trace.addLine(to: position) }
                }
                trace.closeSubpath()
                context.fill(trace, with: .color(accent.opacity(0.18)))
                context.stroke(trace, with: .color(accent), lineWidth: 1)

                if canDrag {
                    let deg = vertical ? antenna.elevationDegrees : antenna.azimuthDegrees
                    let rad = deg * .pi / 180
                    let tip = CGPoint(x: center.x + radius * cos(rad), y: center.y - radius * sin(rad))
                    var pointer = Path()
                    pointer.move(to: center)
                    pointer.addLine(to: tip)
                    context.stroke(pointer, with: .color(accent.opacity(0.8)),
                                   style: StrokeStyle(lineWidth: 0.9, dash: [2.5, 2]))
                    let handle = CGRect(x: tip.x - 2.6, y: tip.y - 2.6, width: 5.2, height: 5.2)
                    context.fill(Path(ellipseIn: handle), with: .color(accent))
                    context.stroke(Path(ellipseIn: handle), with: .color(.white.opacity(0.9)), lineWidth: 0.6)
                }
            }
            .frame(width: 100, height: 100)
            .background(.black.opacity(0.3))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard canDrag else { return }
                        let dx = Double(value.location.x - 50)
                        let dy = Double(50 - value.location.y)
                        guard hypot(dx, dy) > 4 else { return }
                        if vertical {
                            let angle = atan2(dy, abs(dx)) * 180 / .pi
                            let clamped = min(RadioAntennaSettings.elevationRange.upperBound,
                                              max(RadioAntennaSettings.elevationRange.lowerBound, angle.rounded()))
                            antenna.elevationDegrees = clamped
                        } else {
                            var angle = atan2(dy, dx) * 180 / .pi
                            if angle < 0 { angle += 360 }
                            antenna.azimuthDegrees = min(360, max(0, angle.rounded()))
                        }
                    }
            )
            .help(canDrag
                  ? L("Relative pattern, 0 to −30 dB. Right is 0°, up is 90°. Drag to aim main lobe.")
                  : L("Relative pattern, 0 to −30 dB. Right is 0°, up is 90°."))
        }
    }
}
