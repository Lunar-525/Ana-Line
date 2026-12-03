// SPDX-License-Identifier: AGPL-3.0-only
import Foundation
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
func save(_ samples: [Float], _ name: String) throws {
    let words = samples.map { $0.bitPattern.littleEndian }
    try words.withUnsafeBytes { try Data($0).write(to: output.appendingPathComponent(name)) }
}
func fixture(_ standard: TVStandard, _ frame: Int64, _ stress: Bool) throws {
    let tag = "\(standard.rawValue)-\(frame)-\(stress ? "stress" : "clean")"
    let pixels: [SIMD3<Float>] = (0..<standard.width*standard.height).map { i in
        let x = i % standard.width, y = i / standard.width
        return SIMD3(Float((5*x+3*y)%256)/255, Float((2*x+7*y)%256)/255, Float((13*x+y)%256)/255)
    }
    let source = stress ? try TVFrame(standard: standard, rgb: pixels) : TVFrame.colorBars(standard)
    var damage = TVEncoderDamageSettings()
    damage.enabled = stress
    if stress {
        damage.differentialGain = -0.13
        damage.differentialPhaseDegrees = 11
        damage.burstAmplitude = 0.82
        damage.burstPhaseDegrees = 7
        damage.burstDriftDegrees = 2
        damage.burstDriftHz = 0.25
    }
    let signal = try TVEngine.encode(source, frameIndex: frame, execution: .reference, damage: damage)
    try save(signal.samples, tag + ".cvbs.f32le")
    var channel = TVChannelSettings()
    if stress {
        channel.noise = 0.002
        channel.gain = 0.97
        channel.bandwidthMHz = 5.2
        channel.ghostGain = 0.07
        channel.ghostDelayMicroseconds = 1.25
        channel.seed = 91
    }
    let rx = stress ? try TVEngine.channel(signal, settings:channel) : signal
    if stress { try save(rx.samples, tag + ".rx.f32le") }
    var decode = TVDecoderSettings()
    if stress {
        decode.separation = .comb
        decode.combFailure = 0.17
        decode.chromaLeakage = 0.06
    }
    let result = try TVEngine.decode(rx, settings: decode, execution: .reference)
    try save(result.frame.rgb.flatMap { [$0.x, $0.y, $0.z] }, tag + ".rgb.f32le")
    print("\(tag) samples=\(signal.samples.count) recovered=\(result.recoveredLines) locked=\(result.colorLockedLines) burst=\(result.meanBurstAmplitude)")
}
for standard in TVStandard.allCases {
    for frame: Int64 in [0, 1, 29] {
        try fixture(standard, frame, false)
        try fixture(standard, frame, true)
    }
}
