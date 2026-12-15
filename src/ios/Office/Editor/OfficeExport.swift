import Foundation

/// Share and export files (design spec §6 top bar: `.docx`, PDF; ⋯: Markdown). WordCraft makes the PDF
/// and the Markdown (`WD_SAVE_AS pdf`, `WD_MARKDOWN`); this only places the bytes. Each export gets its
/// own folder under tmp/office-export, because the share sheet stages files into tmp by name and would
/// otherwise delete them.
enum OfficeExport {
    /// `data` as `title.ext` in its own export folder.
    static func file(_ data: Data, title: String, extension ext: String) throws -> URL {
        let url = try folder().appendingPathComponent(title + "." + ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// A copy of `url` in its own export folder, safe to hand to the share sheet.
    static func copy(_ url: URL) throws -> URL {
        let copy = try folder().appendingPathComponent(url.lastPathComponent)
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("office-export").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
