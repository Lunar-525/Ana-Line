import Charts
import SwiftUI

@MainActor
struct TVPerformanceView: View {
    let model: PreviewModel
    @State private var selectedTime: ContinuousClock.Instant?

    private let historySeconds = 10.0
    private let pacedColor = Color.teal
    private let throughputColor = Color.indigo

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let snapshot = model.tvPerformanceSnapshot
            let now = ContinuousClock.now
            let end = snapshot.playing ? now : snapshot.metrics.latestProduction?.timestamp ?? now
            let samples = snapshot.metrics.productionHistory(since: end.advanced(by: .seconds(-historySeconds)))
            let selected = samples.first { $0.timestamp == selectedTime } ?? samples.last

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    playbackSummary(snapshot, now: now)
                    Divider()
                    productionChart(samples, snapshot: snapshot, end: end, selected: selected)
                    if let selected {
                        Divider()
                        stageBreakdown(selected, budget: snapshot.frameDuration)
                    }
                }
                .padding(22)
                .frame(maxWidth: 940)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 600, minHeight: 420)
    }

    private func playbackSummary(_ snapshot: TVPerformanceSnapshot, now: ContinuousClock.Instant) -> some View {
        let metrics = snapshot.metrics
        let fps = snapshot.playing ? metrics.presentationFPS(at: now) : nil
        let audioMS = Double(snapshot.audioPending) / 48
        let capacity = Double(max(1, snapshot.bufferCapacity))
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L(snapshot.playing ? "Live Playback" : "Playback Paused"))
                    .font(.headline)
                Spacer()
                Text(L("Frame Budget") + " " + String(format: "%.2f ms", snapshot.frameDuration * 1000))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 14) {
                metric("Presented FPS", fps.map { String(format: "%.1f", $0) } ?? "—")
                metric("Video Buffer", "\(snapshot.queuedFrames) / \(snapshot.bufferCapacity)",
                       fill: Double(snapshot.queuedFrames) / capacity)
                metric("Audio Buffer", String(format: "%.0f ms", audioMS),
                       fill: audioMS / (capacity * snapshot.frameDuration * 1000))
                metric("Dropped Frames", "\(metrics.skippedFrames)", warning: metrics.skippedFrames > 0)
                metric("Audio Underruns", "\(snapshot.underrunEvents)",
                       detail: String(format: L("%.1f ms of silence"), Double(snapshot.underrunSamples) / 48),
                       warning: snapshot.underrunEvents > 0)
            }
        }
    }

    private func metric(_ title: String, _ value: String, detail: String? = nil, fill: Double? = nil,
                        warning: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L(title)).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(warning ? Color.orange : Color.primary)
            if let detail {
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            if let fill {
                ProgressView(value: min(1, max(0, fill)))
                    .tint(pacedColor)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func productionChart(_ samples: [TVProductionSample], snapshot: TVPerformanceSnapshot,
                                 end: ContinuousClock.Instant, selected: TVProductionSample?) -> some View {
        let sorted = samples.map(\.seconds).sorted()
        let p95 = sorted.isEmpty ? nil : sorted[Int(ceil(Double(sorted.count) * 0.95)) - 1]
        let budgetMS = snapshot.frameDuration * 1000
        let ceiling = max(budgetMS, (sorted.last ?? 0) * 1000) * 1.15
        let metrics = snapshot.metrics
        let overBudget = sorted.filter { $0 > snapshot.frameDuration }.count

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L("Frame Production")).font(.headline)
                Spacer()
                Text(L("Last 10 Seconds")).font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .top, spacing: 14) {
                metric("P95", formattedMS(p95))
                metric("Peak", formattedMS(sorted.last))
                metric("Over Budget", "\(overBudget)", warning: overBudget > 0)
                    .help(String(format: L("%lld over budget this playback"), Int64(metrics.productionDeadlineMisses)))
                metric("Early Transmits", "\(metrics.overlappedTransmits)")
                    .help(L("Highest count within one pipeline of transmits started before the previous reception completed."))
            }
            if samples.isEmpty {
                Text(L("Play a terrestrial TV video to collect frame timings."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 170)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
            } else {
                chart(samples, end: end, budgetMS: budgetMS, ceiling: ceiling, selected: selected)
                HStack(spacing: 17) {
                    legend(L("Stable Playback"), color: pacedColor)
                    legend(L("Buffer Refill"), color: throughputColor)
                    legend(L("Frame Budget"), color: .orange)
                    Spacer()
                    Text(L("Select a frame to inspect")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func chart(_ samples: [TVProductionSample], end: ContinuousClock.Instant, budgetMS: Double,
                       ceiling: Double, selected: TVProductionSample?) -> some View {
        Chart {
            RuleMark(y: .value(L("Frame Budget"), budgetMS))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                .foregroundStyle(.orange)
            ForEach(samples, id: \.timestamp) { sample in
                let time = TVPlaybackMetrics.seconds(end.duration(to: sample.timestamp))
                LineMark(x: .value(L("Time"), time), y: .value(L("Frame Production"), sample.seconds * 1000))
                    .foregroundStyle(Color.secondary.opacity(0.45))
                PointMark(x: .value(L("Time"), time), y: .value(L("Frame Production"), sample.seconds * 1000))
                    .foregroundStyle(color(for: sample))
                    .symbolSize(sample.timestamp == selected?.timestamp ? 34 : 9)
            }
        }
        .chartXScale(domain: -historySeconds...0)
        .chartYScale(domain: 0...ceiling)
        .chartXAxis {
            AxisMarks(values: [-10.0, -5.0, 0.0]) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let seconds = value.as(Double.self) { Text("\(Int(seconds)) s") }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let ms = value.as(Double.self) { Text("\(Int(ms)) ms") }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                let plot = geometry[proxy.plotAreaFrame]
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                        guard plot.contains(drag.location),
                              let offset = proxy.value(atX: drag.location.x - plot.minX, as: Double.self) else { return }
                        let target = end.advanced(by: .seconds(offset))
                        selectedTime = samples.min {
                            abs(TVPlaybackMetrics.seconds($0.timestamp.duration(to: target))) <
                            abs(TVPlaybackMetrics.seconds($1.timestamp.duration(to: target)))
                        }?.timestamp
                    })
            }
        }
        .frame(height: 175)
    }

    private func legend(_ label: String, color: Color) -> some View {
        Label {
            Text(label)
        } icon: {
            Circle().fill(color).frame(width: 7, height: 7)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func stageBreakdown(_ selected: TVProductionSample, budget: Double) -> some View {
        let timings = selected.rf
        let stages: [(String, Double)] = [
            ("Source Read", selected.source), ("CVBS Encode", selected.encode),
            ("Transmit Modulation", timings.modulation), ("RF Propagation", timings.channel),
            ("Receiver Front End", timings.tuner), ("Carrier Recovery", timings.carrier),
            ("Sync Detection", timings.synchronization), ("Video Decode", timings.videoDecode),
            ("Companion Sound", selected.sound), ("Cable Processing", selected.cable),
            ("Image Output", selected.image)
        ]
        let scale = max(stages.map(\.1).max() ?? 0, budget)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(String(format: L("Frame %lld"), selected.index)).font(.headline)
                legend(L(selected.schedule == .throughput ? "Buffer Refill" : "Stable Playback"), color: color(for: selected))
                Spacer()
                Text(formattedMS(selected.seconds)).font(.subheadline.weight(.semibold).monospacedDigit())
            }
            Text(L("Stage times can overlap.")).font(.caption).foregroundStyle(.secondary)
            ForEach(stages, id: \.0) { label, seconds in
                HStack(spacing: 10) {
                    Text(L(label)).frame(width: 145, alignment: .leading)
                    GeometryReader { geometry in
                        Capsule().fill(.quaternary)
                            .overlay(alignment: .leading) {
                                Capsule().fill(color(for: selected))
                                    .frame(width: geometry.size.width * min(1, max(0, seconds / scale)))
                            }
                    }
                    .frame(height: 5)
                    .accessibilityHidden(true)
                    Text(formattedMS(seconds))
                        .monospacedDigit()
                        .frame(width: 65, alignment: .trailing)
                }
                .font(.caption)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func color(for sample: TVProductionSample) -> Color {
        sample.schedule == .throughput ? throughputColor : pacedColor
    }

    private func formattedMS(_ seconds: Double?) -> String {
        seconds.map { String(format: "%.2f ms", $0 * 1000) } ?? "—"
    }
}
