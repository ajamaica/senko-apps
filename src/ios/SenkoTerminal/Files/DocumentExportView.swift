import SwiftUI
import UIKit

/// The system share sheet for one file. The file is first copied to `<tmp>/<name>` (replacing an
/// earlier copy), so the receiving app never holds a link into Senko's own folders.
struct DocumentExportView: UIViewControllerRepresentable {
    let fileURL: URL

    /// Copies `source` to `<tmp>/<lastPathComponent>`; falls back to the source when that fails.
    /// A link is followed: the copy is the file itself, which still opens from another app.
    static func stagedCopy(of source: URL, in folder: URL = FileManager.default.temporaryDirectory) -> URL {
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let file = source.resolvingSymlinksInPath()
        guard destination.resolvingSymlinksInPath() != file else { return file }
        let fm = FileManager.default
        try? fm.removeItem(at: destination)
        do {
            try fm.copyItem(at: file, to: destination)
            return destination
        } catch {
            return source
        }
    }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let copy = Self.stagedCopy(of: fileURL)
        let shared = SenkoShareSheet.sanitizedShareURL(copy) ?? copy
        return UIActivityViewController(activityItems: [shared], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
