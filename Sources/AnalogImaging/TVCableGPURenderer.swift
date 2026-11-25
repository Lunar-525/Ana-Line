import Foundation
import AnalogCore

/// App-facing cable backend. Keeps the full-GPU CVBS/colour prototypes behind
/// one optional interface; nil means the caller must use the fast CPU path.
public final class TVCableGPURenderer: @unchecked Sendable {
    private let cvbs: TVCableMetalFullCVBS?
    private let color: TVCableMetalFullColor?
    private let sync = TVCableSyncPLL()

    public init() {
        cvbs = TVCableMetalFullCVBS()
        color = TVCableMetalFullColor()
    }

    public func reset() { sync.reset() }

    public var available: Bool { cvbs != nil || color != nil }

    public func process(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                        settings: TVCableSettings, frameIndex: Int64,
                        standard: TVStandard) -> [SIMD3<Float>]? {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off else { reset(); return nil }
        guard rgb.count == width * height else { return nil }
        if !settings.lines[0].connected {
            return [SIMD3<Float>](repeating: .zero, count: rgb.count)
        }
        let output: [SIMD3<Float>]?
        switch settings.kind {
        case .av, .bnc:
            guard let cvbs else { return nil }
            output = try? cvbs.process(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard)
        case .sVideo, .component:
            guard let color else { return nil }
            output = try? color.process(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard)
        case .off:
            return rgb
        }
        guard let output else { return nil }
        let state = sync.update(settings: settings, height: height, standard: standard, frameIndex: frameIndex)
        return TVCableSyncRenderer.apply(output, width: width, height: height, state: state)
    }
}
