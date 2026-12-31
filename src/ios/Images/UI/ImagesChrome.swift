import SwiftUI
import UIKit

/// The Photos editor's own chrome rules; its frame is the studio app shell's (ImagesShell.swift).
enum ImagesChrome {
    #if DEBUG
    /// UI tests only: `-imagesDebugEditorWidth <points>` lays the editor out at that width (centred in the window), so
    /// the bar can be checked at 375 or 440pt on one simulator.
    static var debugEditorWidth: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "imagesDebugEditorWidth")
        return value > 0 ? CGFloat(value) : nil
    }
    /// UI tests only: `-imagesDebugEditorHeight <points>` lays the editor out at most that tall (top-aligned), so a
    /// short window (a landscape phone's height) can be checked on the Duo's outer display, which doesn't rotate.
    static var debugEditorHeight: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "imagesDebugEditorHeight")
        return value > 0 ? CGFloat(value) : nil
    }
    #endif

    static func saveStateText(busy: Bool, saved: Bool, failed: Bool) -> String {
        EditorHeaderRules.saveStateText(busy: busy, saved: saved, failed: failed)
    }

    /// The trimmed title, or nil when nothing is left to name the image (Photos keeps titles uncut).
    static func validTitle(_ raw: String) -> String? { EditorHeaderRules.validTitle(raw, limit: nil) }

    /// Share sends the everyday format; Export lists every format, that one first.
    static let shareFormat = "png"
    static let exportFormats = ["png", "jpg", "webp", "tiff", "psd"]
    /// The formats that hold one flat picture by nature.
    private static let flatFormats: Set<String> = ["png", "jpg", "webp"]

    /// What an export could not keep that is worth saying once its share sheet has gone. Choosing a flat format means
    /// the layers are merged, and a lossy one that it compresses: the engine's notes for those are not news.
    static func exportNotes(_ warnings: [String], format: String) -> [String] {
        warnings.filter { note in
            if note == "lossy compression" { return false }
            return !(flatFormats.contains(format) && note.contains("layer(s) flattened"))
        }
    }
}

/// The Image Size sheet's typed values. Seeded from the document when the sheet opens and owned by
/// the sheet until Apply, so a model refresh cannot overwrite what the person is typing.
struct ImagesImageSizeDraft: Equatable {
    var width: String
    var height: String
    var locked = true
    let aspect: Double

    init(width: Int, height: Int) {
        self.width = String(width)
        self.height = String(height)
        aspect = Double(max(1, width)) / Double(max(1, height))
    }

    private static func parse(_ text: String) -> Int? {
        guard let value = Int(text.trimmingCharacters(in: .whitespaces)), ImagesTool.resizeRange.contains(value) else { return nil }
        return value
    }

    mutating func setWidth(_ text: String) {
        width = text
        if locked, let w = Self.parse(text) { height = String(Int((Double(w) / aspect).rounded())) }
    }

    mutating func setHeight(_ text: String) {
        height = text
        if locked, let h = Self.parse(text) { width = String(Int((Double(h) * aspect).rounded())) }
    }

    var size: (Int, Int)? {
        guard let w = Self.parse(width), let h = Self.parse(height) else { return nil }
        return (w, h)
    }

    var messageText: String? { size == nil ? "Width and height must be 1–16384 pixels." : nil }
    var message: LocalizedStringKey? { messageText.map { LocalizedStringKey($0) } }
}

/// The system share sheet for an exported file (EditorActivityView).
typealias ImagesActivityView = EditorActivityView

/// An exported image on disk, ready for `ImagesActivityView`.
struct ImagesExportFile: Identifiable {
    let id = UUID()
    let url: URL
    let warnings: [String]

    init(_ export: ImagesExport) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ImagesExports").appendingPathComponent(export.id.uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        url = directory.appendingPathComponent(export.title.replacingOccurrences(of: "/", with: "-") + "." + export.format)
        try export.bytes.write(to: url, options: .atomic)
        warnings = ImagesChrome.exportNotes(export.warnings, format: export.format)
    }

    /// Deletes this export's own folder (tmp/ImagesExports/<id>) once the share sheet is done with it.
    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
