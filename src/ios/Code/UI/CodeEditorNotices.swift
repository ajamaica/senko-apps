import SwiftUI

/// What the editor tells the person about the open file. Android twin: code/ui/CodeEditorNotices.kt.
enum CodeNotice: Equatable {
    /// The engine opened the file read-only; `reason` is the sentence shown.
    case readOnly(reason: String)
    /// Not text: no editor, an empty state instead.
    case binary
    /// The file changed on disk while the buffer had unsaved edits: Reload or Keep mine.
    case diskChanged
    /// The last save failed; the sentence names the tab's file as it is now (a rename since shows the new name).
    case saveFailed
    /// The file was deleted outside the app while the tab had unsaved edits: they stay here, and Save writes the file
    /// again.
    case deletedOnDisk
    /// Edits a close couldn't save were kept in a recovery copy (the app went away first): Keep mine puts them back in
    /// the buffer, Discard drops the copy.
    case recovered
    /// The save wrote nothing: a folder on the way to the file (or the file) is a link now (engine `linkInPath`). The
    /// text stays in the buffer, unsaved; Try again saves through the folders as they are then.
    case linkInPath

    var accessibilityID: String {
        switch self {
        case .readOnly: "code.editor.readOnly"
        case .binary: "code.editor.binary"
        case .diskChanged: "code.editor.diskChanged"
        case .saveFailed: "code.editor.saveFailed"
        case .deletedOnDisk: "code.editor.deletedOnDisk"
        case .recovered: "code.editor.recovered"
        case .linkInPath: "code.editor.linkInPath"
        }
    }

    /// The engine's read-only reason (`readOnlyReason`: "tooLarge", "longLine") as a sentence.
    static func readOnly(engineReason: String?) -> CodeNotice {
        switch engineReason {
        case "tooLarge": .readOnly(reason: AppLocalized("Read-only: larger than 16 MiB"))
        case "longLine": .readOnly(reason: AppLocalized("Read-only: a line is longer than 64 KiB"))
        default: .readOnly(reason: AppLocalized("Read-only"))
        }
    }
}

/// The banner over the editor for a read-only file, a file changed on disk (Reload / Keep mine), a failed save (Try
/// again) or recovered edits (Keep mine / Discard), in the shared `SenkoBanner`.
// style: exception (Style composition: one SenkoBanner per notice with system borderless actions; draws nothing of its own)
struct CodeEditorBanner: View {
    let notice: CodeNotice
    let fileName: String
    var reload: () -> Void = {}
    var keepMine: () -> Void = {}
    var retry: () -> Void = {}

    var body: some View {
        switch notice {
        case .readOnly(let reason):
            SenkoBanner(text: Text(verbatim: reason), symbol: "lock") { EmptyView() }
                .accessibilityIdentifier(notice.accessibilityID)
        case .diskChanged:
            SenkoBanner(text: Text("\(fileName) changed on disk"), symbol: "arrow.clockwise") {
                Button(action: reload) { Label("Reload", systemImage: "arrow.clockwise") }
                    .accessibilityIdentifier("code.editor.reload")
                Button(action: keepMine) { Label("Keep mine", systemImage: "checkmark") }
                    .accessibilityIdentifier("code.editor.keepMine")
            }
            .buttonStyle(.borderless).labelStyle(.titleAndIcon)
            .accessibilityIdentifier(notice.accessibilityID)
        case .saveFailed:
            SenkoBanner(text: Text("Couldn’t save \(fileName). Your edits are kept here."), symbol: "exclamationmark.triangle") {
                Button(action: retry) { Label("Try again", systemImage: "arrow.clockwise") }
                    .accessibilityIdentifier("code.editor.retrySave")
            }
            .buttonStyle(.borderless).labelStyle(.titleAndIcon)
            .accessibilityIdentifier(notice.accessibilityID)
        case .linkInPath:
            SenkoBanner(text: Text("\(fileName) wasn’t saved: a folder on the way to it is now a link. Your edits are kept here."),
                         symbol: "exclamationmark.triangle") {
                Button(action: retry) { Label("Try again", systemImage: "arrow.clockwise") }
                    .accessibilityIdentifier("code.editor.retrySave")
            }
            .buttonStyle(.borderless).labelStyle(.titleAndIcon)
            .accessibilityIdentifier(notice.accessibilityID)
        case .recovered:
            SenkoBanner(text: Text("Unsaved edits to \(fileName) were recovered from last time."), symbol: "clock.arrow.circlepath") {
                Button(action: keepMine) { Label("Keep mine", systemImage: "checkmark") }
                    .accessibilityIdentifier("code.editor.recovered.keep")
                Button(role: .destructive, action: reload) { Label("Discard", systemImage: "trash") }
                    .accessibilityIdentifier("code.editor.recovered.discard")
            }
            .buttonStyle(.borderless).labelStyle(.titleAndIcon)
            .accessibilityIdentifier(notice.accessibilityID)
        case .deletedOnDisk:
            SenkoBanner(text: Text("\(fileName) was deleted. Your edits are kept here."), symbol: "trash") {
                Button(action: keepMine) { Label("Save again", systemImage: "square.and.arrow.down") }
                    .accessibilityIdentifier("code.editor.saveAgain")
            }
            .buttonStyle(.borderless).labelStyle(.titleAndIcon)
            .accessibilityIdentifier(notice.accessibilityID)
        case .binary:
            EmptyView()
        }
    }
}

/// A binary file: no editor, the shared empty state with Close tab.
struct CodeBinaryNotice: View {
    let close: () -> Void

    var body: some View {
        SenkoEmptyState(title: "This file isn’t text", message: "Code opens text files only.", symbol: "doc.questionmark") {
            Button(action: close) { Label("Close tab", systemImage: "xmark") }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("code.editor.binary.close")
        }
        .accessibilityIdentifier(CodeNotice.binary.accessibilityID)
    }
}
