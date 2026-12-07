import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let anaLineSession = UTType(exportedAs: "local.analine.session",conformingTo: .json)
}

struct TVSessionCommands: Commands {
    @FocusedObject private var model: PreviewModel?
    @FocusedObject private var radioUndo: RadioSceneUndoState?

    private var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    private var undoMenuTitle: String {
        if model?.tool == .radio, let name = radioUndo?.undoActionName, !name.isEmpty {
            return String(format: L("Undo %@"), name)
        }
        return L("Undo")
    }

    private var redoMenuTitle: String {
        if model?.tool == .radio, let name = radioUndo?.redoActionName, !name.isEmpty {
            return String(format: L("Redo %@"), name)
        }
        return L("Redo")
    }

    private var canUndoAction: Bool {
        if isEditingText { return true }
        switch model?.tool {
        case .radio: return radioUndo?.canUndo == true
        case .film: return model?.filmLab.session.canUndo == true
        default: return false
        }
    }

    private var canRedoAction: Bool {
        if isEditingText { return true }
        switch model?.tool {
        case .radio: return radioUndo?.canRedo == true
        default: return false
        }
    }

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(undoMenuTitle) {
                if isEditingText {
                    NSApp.sendAction(Selector(("undo:")), to: nil, from: nil)
                } else if model?.tool == .radio {
                    model?.radio.undo()
                } else if model?.tool == .film {
                    model?.filmLab.undo()
                }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(!canUndoAction)

            Button(redoMenuTitle) {
                if isEditingText {
                    NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                } else if model?.tool == .radio {
                    model?.radio.redo()
                }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(!canRedoAction)
        }
        CommandGroup(replacing: .newItem) {
            Button(L("Open Session…")) { model?.chooseSession() }
                .keyboardShortcut("o").disabled(model == nil || model?.busy == true)
        }
        CommandGroup(replacing: .saveItem) {
            Button(L("Render and Export…")) { model?.exportTVVideo() }
                .disabled(model?.tool != .tv || model?.busy == true || (model?.tvDuration ?? 0) <= 0)
            Button(L("Export Still Frame…")) { model?.exportTVStill() }
                .disabled(model?.canExportTVStill != true)
            Button(L("Cancel Export")) { model?.cancelTVExport() }
                .disabled(model?.tvExporting != true)
            Divider()
            Button(L("Save Session")) { model?.saveSession() }
                .keyboardShortcut("s").disabled((model?.tool != .tv && model?.tool != .radio) || model?.busy == true)
            Button(L("Save Session As…")) { model?.saveSession(asNew: true) }
                .keyboardShortcut("s",modifiers: [.command,.shift]).disabled((model?.tool != .tv && model?.tool != .radio) || model?.busy == true)
        }
        CommandGroup(after: .windowList) {
            Button(L("Clean Feed")) {
                if let model { TVCleanFeedWindowController.shared.show(model: model) }
            }
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .disabled(model?.tool != .tv)

            Button(L("Benchmark…")) {
                if let model { RadioBenchmarkWindowController.shared.show(model: model) }
            }
            .keyboardShortcut("b", modifiers: [.command, .option])
            .disabled(model == nil)
        }
    }
}
