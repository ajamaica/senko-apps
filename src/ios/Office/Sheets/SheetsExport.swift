import UIKit

// R5: Share › Export as PDF and Print. Both take GridCraft's PDF (`SS_SAVE_AS`), with the options
// sheet's choices as its PDF options JSON (R5 wave 2: the whole workbook, this sheet or the selection;
// fit, orientation and paper). Print hands the PDF to the system's print panel.

extension SheetsDocumentModel {
    /// The workbook as a PDF, made in the lane after every queued edit (a draft in the formula bar is
    /// committed first). Nil, with the "Can't Do That" alert, when GridCraft refuses or the bytes
    /// aren't a PDF.
    func makePDF(format: String = "pdf") async -> Data? {
        // A read: Share and PDF work while Ask Senko holds the sheet too.
        guard isOpen else { return nil }
        if editing { commitEditing(move: nil) }
        return await lane.run { [weak self] () -> Data? in
            guard let self, self.isOpen else { return nil }
            do {
                let saved = try await self.engine.save(as: format)
                guard SheetsPDF.isPDF(saved.bytes) else {
                    self.errorMessage = SheetsPDF.failed(nil)
                    return nil
                }
                return saved.bytes
            } catch let error as SheetsEngine.BridgeError {
                self.errorMessage = SheetsPDF.failed(Self.message(for: error))
            } catch {
                self.errorMessage = SheetsPDF.failed(error.localizedDescription)
            }
            return nil
        }
    }
}

enum SheetsPDF {
    /// A PDF file starts with `%PDF-`.
    static func isPDF(_ data: Data) -> Bool { data.starts(with: Array("%PDF-".utf8)) }

    static func failed(_ reason: String?) -> String {
        guard let reason, !reason.isEmpty else { return AppLocalized("Senko couldn't make a PDF of this spreadsheet.") }
        return String(format: AppLocalized("Senko couldn't make a PDF of this spreadsheet: %@"), reason)
    }

    /// The folder exported PDFs wait in until their share sheet closes.
    static var folder: URL { FileManager.default.temporaryDirectory.appendingPathComponent("SheetsPDF", isDirectory: true) }

    /// Writes `data` as "‹title›.pdf" in a folder of its own (two exports never share a file) and
    /// returns its URL.
    static func write(_ data: Data, title: String) throws -> URL {
        let directory = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? AppLocalized("Spreadsheet") : title
        let url = directory.appendingPathComponent(name.replacingOccurrences(of: "/", with: "-")).appendingPathExtension("pdf")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Removes one exported PDF and its own folder; never anything outside `folder` (M2).
    static func remove(_ url: URL) {
        let directory = url.deletingLastPathComponent().standardizedFileURL
        guard directory.deletingLastPathComponent().path == folder.standardizedFileURL.path else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Exports a killed app left behind: folders older than a day go (another window's export, made
    /// moments ago, stays).
    static func sweepStale(olderThan age: TimeInterval = 86_400, now: Date = Date()) {
        let keys: [URLResourceKey] = [.creationDateKey]
        guard let folders = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return }
        for item in folders {
            let created = (try? item.resourceValues(forKeys: Set(keys)))?.creationDate ?? now
            if now.timeIntervalSince(created) > age { try? FileManager.default.removeItem(at: item) }
        }
    }

    /// What the alert says when nothing was printed.
    @MainActor
    static func failed(_ failure: OfficePrint.Failure) -> String {
        switch failure {
        case .refused(let reason): failed(reason)
        case .failed(let error): String(format: AppLocalized("Senko couldn't print this spreadsheet: %@"), error.localizedDescription)
        }
    }
}
