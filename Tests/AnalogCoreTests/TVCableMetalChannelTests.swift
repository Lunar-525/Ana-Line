import XCTest
import AnalogImaging

final class TVCableMetalChannelTests: XCTestCase {
    private func makeInput(channels: Int, rows: Int, length: Int) -> [Float] {
        var values = [Float](repeating: 0, count: channels * rows * length)
        for id in values.indices {
            let sample = id % length
            let row = (id / length) % rows
            values[id] = Float(sin(Double(sample) * 0.07 + Double(row) * 0.13))
        }
        return values
    }

    func testCPUAndMetalAgree() throws {
        guard let metal = TVCableMetalChannel() else {
            throw XCTSkip("Metal is not available")
        }
        let channels = 3, rows = 48, length = 128
        let input = makeInput(channels: channels, rows: rows, length: length)
        let parameters = [
            TVCableChannelParameters(gain: 0.9, delay: 0, reflection: 0.12,
                gate: 0.01, noise: 0.02, w0: 0.7, w1: 0.15),
            TVCableChannelParameters(gain: 0.8, delay: 3, reflection: 0.2,
                gate: 0.04, noise: 0.04, w0: 0.55, w1: 0.225),
            TVCableChannelParameters(gain: 0.75, delay: -2, reflection: 0.08,
                gate: 0.02, noise: 0.03, w0: 0.6, w1: 0.2),
        ]
        let cpu = TVCableChannelCPU.process(input, channelCount: channels, rows: rows,
            length: length, parameters: parameters, seed: 9)
        let gpu = try metal.process(input, channelCount: channels, rows: rows,
            length: length, parameters: parameters, seed: 9)
        XCTAssertEqual(cpu.count, gpu.count)
        var maximum: Float = 0
        for (a, b) in zip(cpu, gpu) { maximum = max(maximum, abs(a - b)) }
        XCTAssertLessThan(maximum, 1e-4, "CPU/Metal channel mismatch \(maximum)")
    }

    func testFrameSizedChannelTiming() throws {
        guard let metal = TVCableMetalChannel() else {
            throw XCTSkip("Metal is not available")
        }
        let channels = 3, rows = 576, length = 922
        let input = makeInput(channels: channels, rows: rows, length: length)
        let params = (0..<channels).map { index in
            TVCableChannelParameters(gain: 0.9, delay: Int32(index * 2),
                reflection: 0.15, gate: 0.02, noise: 0.03, w0: 0.65, w1: 0.175)
        }
        _ = TVCableChannelCPU.process(input, channelCount: channels, rows: rows,
            length: length, parameters: params, seed: 1)
        _ = try metal.process(input, channelCount: channels, rows: rows,
            length: length, parameters: params, seed: 1)

        let cpuStart = ContinuousClock.now
        let cpuCount = 3
        for _ in 0..<cpuCount {
            _ = TVCableChannelCPU.process(input, channelCount: channels, rows: rows,
                length: length, parameters: params, seed: 1)
        }
        let cpu = Double(cpuStart.duration(to: .now).components.seconds)
            + Double(cpuStart.duration(to: .now).components.attoseconds) / 1e18

        let gpuStart = ContinuousClock.now
        let gpuCount = 10
        for _ in 0..<gpuCount {
            _ = try metal.process(input, channelCount: channels, rows: rows,
                length: length, parameters: params, seed: 1)
        }
        let gpu = Double(gpuStart.duration(to: .now).components.seconds)
            + Double(gpuStart.duration(to: .now).components.attoseconds) / 1e18
        print(String(format: "CABLE CHANNEL CPU %.2f ms/frame, METAL %.2f ms/frame (%@)",
            cpu / Double(cpuCount) * 1000, gpu / Double(gpuCount) * 1000, metal.deviceName))
    }
}
