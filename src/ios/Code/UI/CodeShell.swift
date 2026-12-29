import SwiftUI

// Code in the studio app shell (docs/design/senko-style.md, "Studio app shell"): the interfaces CodeShellTests is written
// against, not built yet.

/// What the Project menu asks of the workspace's screen: both leave the project.
struct CodeShellActions {
    let delete: () -> Void
    let forget: () -> Void
}

extension CodeWorkspaceModel {
    /// Senko's panel is open.
    var senkoOpen: Bool {
        get { phoneTab == .senko }
        set { if newValue { phoneTab = .senko } }
    }

    func choose(_ mode: CodePhoneTab) { phoneTab = mode }
}

extension CodeStateSaver {
    static func senkoOpen(_ state: CodeProjectState) -> Bool { false }
}

extension CodeCommands {
    var shellTools: [SenkoToolStrip.Item] { [] }

    func shellCommands(close: @escaping () -> Void) -> ShellCommands {
        ShellCommands(close: close, undo: {}, redo: {}, canUndo: true, canRedo: true, ask: {})
    }

    func shellMenu(_ actions: CodeShellActions) -> ShellMenu { ShellMenu(rename: { _ in }, delete: actions.delete) }
}

extension CodeStatusLine {
    static let leastPath: CGFloat = 0

    init(language: String, caret: CodePos?, readOnly: Bool, path: String?, problems: CodeDiagnosticsModel.Counts) {
        self.init(language: language, caret: caret, readOnly: readOnly, state: .saved, problems: problems)
    }
}

extension CodeTabStrip {
    init(model: CodeWorkspaceModel, goToFile: @escaping () -> Void) { self.init(model: model) }
}

extension CodeKeyboardBar {
    var pinnedIDs: [String] { [] }
    func show(dropped tools: [ShellRail.Tool]) {}
}

extension CodeWorkspaceView {
    init(model: CodeWorkspaceModel, sideRailOverride: Bool?, onClose: @escaping () -> Void) { self.init(model: model, onClose: onClose) }
}
