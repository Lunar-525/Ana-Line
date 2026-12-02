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
        guard width > 0, height > 0, rgb.count == width * height else { return nil }
        if !settings.lines[0].connected {
            return [SIMD3<Float>](repeating: .zero, count: rgb.count)
        }
        let state = sync.update(settings: settings, height: height, standard: standard, frameIndex: frameIndex)
        switch settings.kind {
        case .av, .bnc:
            return try? cvbs?.process(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard, sync: state)
        case .sVideo, .component:
            return try? color?.process(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard, sync: state)
        case .off:
            return rgb
        }
    }

    func processTexture(_ rgb: [SIMD3<Float>], width: Int, height: Int, settings: TVCableSettings,
                        frameIndex: Int64, standard: TVStandard) throws -> TVCableGPUFrame? {
        var settings = settings
        settings.normalize()
        guard width > 0, height > 0, rgb.count == width * height, settings.lines.first?.connected == true
        else { return nil }
        let state = sync.update(settings: settings, height: height, standard: standard, frameIndex: frameIndex)
        switch settings.kind {
        case .av, .bnc:
            return try cvbs?.processTexture(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard, sync: state)
                .map(TVCableGPUFrame.init(texture:))
        case .sVideo, .component:
            return try color?.processTexture(rgb, width: width, height: height,
                settings: settings, frameIndex: frameIndex, standard: standard, sync: state)
                .map(TVCableGPUFrame.init(texture:))
        case .off:
            return nil
        }
    }
}
