import SwiftUI

/// What only the Office app shell draws; the values of its top are the shared ones (`SenkoShell/AppShell/ShellModel.swift`).

/// The Office shell's documented sizes, in points (docs/design/senko-style.md, "Office app shell").
enum OfficeShellMetrics {
    static let strip: CGFloat = 44, dock: CGFloat = 52, panelDetent: CGFloat = 320
}

/// One group of tools in the dock.
struct OfficeToolGroup: Identifiable, Equatable {
    let id: String
    let title: LocalizedStringKey
    let symbol: String
    var enabled = true
}
