import SwiftUI
import UIKit

typealias ImagesHeaderItem = EditorHeaderItem

/// The Photos editor's header rules: the shared editor header rules (EditorHeaderRules) for Photos' five items.
enum ImagesChrome {
    // MARK: Header (P4 fix round 1, spec §4.1) — the rules and measurements live in EditorHeaderRules.

    /// Photos' trailing capsule: Undo, Redo, Ask Senko, Share and ⋯.
    static let allHeaderItems: [ImagesHeaderItem] = [.undo, .redo, .ask, .share, .more]
    static let headerMargin = EditorHeaderRules.margin
    static let headerGap = EditorHeaderRules.gap
    static let headerButton = EditorHeaderRules.button
    static let headerSlot = EditorHeaderRules.slot
    static let pillInset = EditorHeaderRules.pillInset
    static let pillCapsulePadding = EditorHeaderRules.pillCapsulePadding
    static let doneChrome = EditorHeaderRules.doneChrome
    static let doneIconGlyph = EditorHeaderRules.doneIconGlyph
    static let doneIconWidth = EditorHeaderRules.doneIconWidth
    /// Narrower than this (Slide Over), Redo moves into the `⋯` menu: Done's checkmark, the gap and five items need 364pt.
    static let redoMinWidth = EditorHeaderRules.redoMinWidth(itemCount: allHeaderItems.count)

    static func headerWidth(window: CGFloat, leading: CGFloat, trailing: CGFloat) -> CGFloat {
        EditorHeaderRules.headerWidth(window: window, leading: leading, trailing: trailing)
    }

    static func headerItems(width: CGFloat) -> [ImagesHeaderItem] {
        EditorHeaderRules.items(allHeaderItems, width: width)
    }

    /// The trailing capsule's width for these items.
    static func pillWidth(_ items: [ImagesHeaderItem]) -> CGFloat { EditorHeaderRules.pillWidth(items.count) }

    static func doneShowsLabel(width: CGFloat, labelWidth: CGFloat) -> Bool {
        EditorHeaderRules.doneShowsLabel(width: width, labelWidth: labelWidth, itemCount: allHeaderItems.count)
    }

    @MainActor static func doneLabelWidth(_ text: String = AppLocalized("Done")) -> CGFloat {
        EditorHeaderRules.doneLabelWidth(text)
    }

    #if DEBUG
    /// UI tests only: `-imagesDebugEditorWidth <points>` lays the editor out at that width (centred in the window), so
    /// the header can be checked at 375 or 440pt on one simulator.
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

    static func saveState(busy: Bool, saved: Bool, failed: Bool) -> LocalizedStringKey {
        EditorHeaderRules.saveState(busy: busy, saved: saved, failed: failed)
    }

    /// The trimmed title, or nil when nothing is left to name the image (Photos keeps titles uncut).
    static func validTitle(_ raw: String) -> String? { EditorHeaderRules.validTitle(raw, limit: nil) }

    static let shareFormats = ["png", "jpg", "webp", "tiff", "psd"]

    /// A phone tool-strip tile's width: `natural` while every tool fits, else the available width split
    /// evenly into the most whole tiles that fit, so the strip never shows a tile cut mid-label.
    static func toolSlot(available: CGFloat, natural: CGFloat, count: Int) -> CGFloat {
        guard available > 0, natural > 0, count > 0 else { return natural }
        let whole = max(1, min(count, Int((available / natural).rounded(.down))))
        return whole == count ? natural : available / CGFloat(whole)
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
        warnings = export.warnings
    }

    /// Deletes this export's own folder (tmp/ImagesExports/<id>) once the share sheet is done with it.
    func remove() {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}
