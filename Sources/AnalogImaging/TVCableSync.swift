import Foundation
import AnalogCore

/// Per-frame line state produced by the cable sync/PLL model. The image path
/// only needs offsets and a lock flag; the PLL state stays on the CPU.
public struct TVCableSyncState: Sendable, Equatable {
    public var rowOffsets: [Int]
    public var verticalOffset: Int
    public var locked: Bool
    public var lock: Double

    public init(rowOffsets: [Int] = [], verticalOffset: Int = 0,
                locked: Bool = true, lock: Double = 1) {
        self.rowOffsets = rowOffsets
        self.verticalOffset = verticalOffset
        self.locked = locked
        self.lock = lock
    }
}

/// Stateful, frame-to-frame sync/PLL reference. It intentionally lives on the
/// CPU: horizontal phase, vertical roll and lock recovery are feedback loops,
/// not data-parallel image work.
public final class TVCableSyncPLL: @unchecked Sendable {
    private struct History {
        var horizontalPhase: Double = 0
        var verticalPhase: Double = 0
        var lock: Double = 1
    }
    private var history = History()
    private var beforeFrame = History()
    private var lastFrame: Int64?
    private var lastSettings: TVCableSettings?
    private var lastHeight = 0
    private var lastStandard: TVStandard?
    private var lastSteps: Double = 1
    private var cachedState = TVCableSyncState()

    public init() {}

    public func reset(locked: Bool = true) {
        history = History(lock: locked ? 1 : 0)
        beforeFrame = history
        lastFrame = nil; lastSettings = nil; lastStandard = nil
        lastHeight = 0; lastSteps = 1; cachedState = TVCableSyncState()
    }

    /// Explicit media indices make repeated renders idempotent. A seek starts
    /// from a reproducible history for the current settings; consecutive frames
    /// retain recovery inertia. Omitted indices are useful for sequential probes.
    public func update(settings: TVCableSettings, height: Int,
                       standard: TVStandard = .pal, frameIndex: Int64? = nil) -> TVCableSyncState {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off, let line = settings.lines.first else {
            reset(); return TVCableSyncState(rowOffsets: Array(repeating: 0, count: max(0, height)))
        }
        let index = max(0, frameIndex ?? ((lastFrame ?? -1) + 1))
        let samePath = lastStandard == standard && lastHeight == height
            && lastSettings?.kind == settings.kind
        if samePath, lastFrame == index, lastSettings == settings { return cachedState }

        let steps: Double
        if samePath, lastFrame == index {
            // Editing a paused frame replaces its update instead of accumulating it.
            history = beforeFrame
            steps = lastSteps
        } else if samePath, let lastFrame, index == lastFrame + 1 {
            steps = 1
        } else {
            if lastFrame != nil { history = History() }
            steps = Double(index) + 1
        }
        beforeFrame = history
        let health = settings.cableHealth * line.connectorHealth
            * (0.35 + 0.65 * line.tightness)
        let impedance = (abs(settings.cableImpedance - 75) + abs(line.connectorImpedance - 75)) / 100
        let quality = max(0, min(1, health * (1 - impedance * 0.45)))
        let targetLock = max(0, min(1, (quality - 0.18) / 0.55))
        // Closed form of N updates: no unbounded preroll loop on a distant seek.
        let decay = pow(0.72, steps)
        let accumulatedSeverity = steps * (1 - targetLock)
            - (history.lock - targetLock) * 0.72 * (1 - decay) / 0.28
        history.lock = targetLock + (history.lock - targetLock) * decay
        history.horizontalPhase = (history.horizontalPhase + steps * 0.06 + accumulatedSeverity * 0.10)
            .truncatingRemainder(dividingBy: 2 * .pi)
        history.verticalPhase = (history.verticalPhase + steps * 0.012 + accumulatedSeverity * 0.055)
            .truncatingRemainder(dividingBy: 2 * .pi)
        let severity = 1 - history.lock
        var offsets = [Int](repeating: 0, count: max(0, height))
        for row in offsets.indices {
            offsets[row] = Int((sin(history.horizontalPhase + Double(row) * 0.035) * severity * 8).rounded())
        }
        let vertical = Int((sin(history.verticalPhase) * severity * Double(height) * 0.10).rounded())
        cachedState = TVCableSyncState(rowOffsets: offsets, verticalOffset: vertical,
            locked: history.lock > 0.72, lock: history.lock)
        lastFrame = index; lastSettings = settings; lastStandard = standard
        lastHeight = height; lastSteps = steps
        return cachedState
    }
}

public enum TVCableSyncRenderer {
    public static func apply(_ rgb: [SIMD3<Float>], width: Int, height: Int,
                             state: TVCableSyncState) -> [SIMD3<Float>] {
        guard width > 0, height > 0, rgb.count == width * height,
              !state.rowOffsets.isEmpty else { return rgb }
        var output = [SIMD3<Float>](repeating: .zero, count: rgb.count)
        for y in 0..<height {
            let sourceY = ((y + state.verticalOffset) % height + height) % height
            let offset = state.rowOffsets[min(y, state.rowOffsets.count - 1)]
            for x in 0..<width {
                let sourceX = ((x + offset) % width + width) % width
                output[y * width + x] = rgb[sourceY * width + sourceX]
            }
        }
        return output
    }

    /// Deterministic state for the stateless CPU reference. It follows the same
    /// quality curve, but starts a fresh PLL for each test/reference frame.
    public static func state(settings: TVCableSettings, height: Int,
                             frameIndex: Int64) -> TVCableSyncState {
        var settings = settings
        settings.normalize()
        guard settings.kind != .off, let line = settings.lines.first else {
            return TVCableSyncState(rowOffsets: Array(repeating: 0, count: max(0, height)))
        }
        let health = settings.cableHealth * line.connectorHealth
            * (0.35 + 0.65 * line.tightness)
        let impedance = (abs(settings.cableImpedance - 75) + abs(line.connectorImpedance - 75)) / 100
        let quality = max(0, min(1, health * (1 - impedance * 0.45)))
        let lock = max(0, min(1, (quality - 0.18) / 0.55))
        let severity = 1 - lock
        var offsets = [Int](repeating: 0, count: max(0, height))
        for row in offsets.indices {
            offsets[row] = Int((sin(Double(frameIndex) * 0.06 + Double(row) * 0.035)
                * severity * 8).rounded())
        }
        let vertical = Int((sin(Double(frameIndex) * 0.012) * severity * Double(height) * 0.10).rounded())
        return TVCableSyncState(rowOffsets: offsets, verticalOffset: vertical,
            locked: lock > 0.72, lock: lock)
    }
}
