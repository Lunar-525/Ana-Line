import SwiftUI
import AppKit
import AnalogCore

// MARK: - Immutable Scene Snapshot & Coalescing Undo/Redo Stack

struct RadioSceneSnapshot: Equatable, Sendable {
    let settings: RadioSceneSettings
    let soloedTX: Set<UUID>
    let monitor: RadioSceneMonitor
    let environmentRX: UUID?
    let environmentFreeMode: Bool
}

struct RadioSceneUndoEntry: Equatable, Sendable {
    let snapshot: RadioSceneSnapshot
    let actionName: String
    let coalesceKey: String?
}

/// Pure, bounded undo/redo stack with continuous-drag coalescing so sweeping a
/// fader, knob, VFO digit, or propagation pin collapses into one crisp undo step.
struct RadioSceneUndoStack: Sendable {
    let maxDepth: Int
    let coalesceWindow: TimeInterval
    private(set) var undoStack: [RadioSceneUndoEntry] = []
    private(set) var redoStack: [RadioSceneUndoEntry] = []
    private var lastRecordTime: TimeInterval?

    init(maxDepth: Int = 100, coalesceWindow: TimeInterval = 0.65) {
        self.maxDepth = max(1, maxDepth)
        self.coalesceWindow = max(0, coalesceWindow)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoActionName: String { undoStack.last?.actionName ?? "" }
    var redoActionName: String { redoStack.last?.actionName ?? "" }

    mutating func record(
        before: RadioSceneSnapshot,
        after: RadioSceneSnapshot,
        actionName: String,
        coalesceKey: String? = nil,
        timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
    ) {
        guard before != after else { return }
        redoStack.removeAll(keepingCapacity: true)

        if let key = coalesceKey,
           let last = undoStack.last,
           last.coalesceKey == key,
           let lastTime = lastRecordTime,
           timestamp - lastTime <= coalesceWindow {
            // Keep the original `before` snapshot at the start of the continuous drag.
            lastRecordTime = timestamp
            return
        }

        undoStack.append(RadioSceneUndoEntry(snapshot: before, actionName: actionName, coalesceKey: coalesceKey))
        if undoStack.count > maxDepth {
            undoStack.removeFirst(undoStack.count - maxDepth)
        }
        lastRecordTime = timestamp
    }

    mutating func undo(current: RadioSceneSnapshot) -> RadioSceneUndoEntry? {
        guard let entry = undoStack.popLast() else { return nil }
        redoStack.append(RadioSceneUndoEntry(snapshot: current, actionName: entry.actionName, coalesceKey: nil))
        lastRecordTime = nil
        return entry
    }

    mutating func redo(current: RadioSceneSnapshot) -> RadioSceneUndoEntry? {
        guard let entry = redoStack.popLast() else { return nil }
        undoStack.append(RadioSceneUndoEntry(snapshot: current, actionName: entry.actionName, coalesceKey: nil))
        lastRecordTime = nil
        return entry
    }

    mutating func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        lastRecordTime = nil
    }
}

// MARK: - Isolated Observable Undo State (Zero Scene-Body Invalidation)

@MainActor
final class RadioSceneUndoState: ObservableObject {
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var undoActionName = ""
    @Published var redoActionName = ""

    func sync(from stack: RadioSceneUndoStack) {
        if canUndo != stack.canUndo { canUndo = stack.canUndo }
        if canRedo != stack.canRedo { canRedo = stack.canRedo }
        if undoActionName != stack.undoActionName { undoActionName = stack.undoActionName }
        if redoActionName != stack.redoActionName { redoActionName = stack.redoActionName }
    }
}

// MARK: - Compact Transport Undo / Redo Buttons

@MainActor
struct RadioSceneUndoButtons: View {
    @ObservedObject var undoState: RadioSceneUndoState
    let onUndo: () -> Void
    let onRedo: () -> Void

    private var undoHelp: String {
        if undoState.canUndo && !undoState.undoActionName.isEmpty {
            return String(format: L("Undo %@ (⌘Z)"), undoState.undoActionName)
        }
        return L("Undo (⌘Z)")
    }

    private var redoHelp: String {
        if undoState.canRedo && !undoState.redoActionName.isEmpty {
            return String(format: L("Redo %@ (⇧⌘Z)"), undoState.redoActionName)
        }
        return L("Redo (⇧⌘Z)")
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onUndo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(undoState.canUndo ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.35))
                    .frame(width: 28, height: 36)
                    .background(TVPropagationPalette.panel)
            }
            .buttonStyle(.plain)
            .disabled(!undoState.canUndo)
            .help(undoHelp)
            .accessibilityLabel(undoHelp)

            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 0.75, height: 22)

            Button(action: onRedo) {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(undoState.canRedo ? TVPropagationPalette.ink : TVPropagationPalette.muted.opacity(0.35))
                    .frame(width: 28, height: 36)
                    .background(TVPropagationPalette.panel)
            }
            .buttonStyle(.plain)
            .disabled(!undoState.canRedo)
            .help(redoHelp)
            .accessibilityLabel(redoHelp)
        }
        .background(TVPropagationPalette.panel)
        .overlay(Rectangle().stroke(.white.opacity(0.14), lineWidth: 0.75))
    }
}
