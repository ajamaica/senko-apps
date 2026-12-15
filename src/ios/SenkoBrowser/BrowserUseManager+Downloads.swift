import Foundation
import WebKit

// Native downloads (browser-automation spec §6.1–§6.3): WebKit hands a
// download to the tab, the file goes into the owning session's workspace,
// and the download center tracks it for the UI and the agent.

extension BrowserUseManager: WKDownloadDelegate {

    /// Takes a download WebKit converted from a navigation. Must run
    /// synchronously: WebKit asks for the destination right after this.
    func adopt(_ download: WKDownload) {
        download.delegate = self
        downloads[ObjectIdentifier(download)] = TrackedDownload(download: download)
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let key = ObjectIdentifier(download)
        guard downloads[key] != nil,
              let sessionId = sessionIdProvider?(), !sessionId.isEmpty,
              let folder = SenkoFsRouter.shared.hostURL(forGuest: SenkoPaths.Guest.workspace, sid: sessionId) else {
            downloads[key] = nil
            completionHandler(nil)
            return
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            downloads[key] = nil
            completionHandler(nil)
            return
        }
        let destination = BrowserDownloadCenter.shared.reserveDestination(in: folder, suggested: suggestedFilename)
        let filename = destination.lastPathComponent
        let id = BrowserDownloadCenter.shared.began(sessionId: sessionId, filename: filename, progress: download.progress) {
            [weak self, weak download] in
            guard let self, let download else { return }
            self.cancelDownload(download)
        }
        downloads[key]?.destination = destination
        downloads[key]?.centerId = id
        downloads[key]?.sessionId = sessionId
        downloads[key]?.filename = filename
        // Written outside the served folders, marked, then moved into place: a page
        // never sees it, finished or not, as anything but data.
        let partialFolder = SenkoWebResource.partialFolder(forChat: sessionId)
        try? FileManager.default.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        let partial = partialFolder.appendingPathComponent(UUID().uuidString + "-" + filename)
        downloads[key]?.partial = partial
        completionHandler(partial)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let tracked = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        guard let destination = tracked.destination else { return }
        // Data, not a page: the scheme never serves it as a document or a script.
        if let partial = tracked.partial {
            SenkoWebResource.markDownloaded(partial)
            do { try FileManager.default.moveItem(at: partial, to: destination) } catch {
                try? FileManager.default.removeItem(at: partial)
                BrowserDownloadCenter.shared.releaseDestination(destination)
                if let id = tracked.centerId { BrowserDownloadCenter.shared.failed(id: id, reason: error.localizedDescription) }
                return
            }
        }
        SenkoWebResource.markDownloaded(destination)
        BrowserDownloadCenter.shared.releaseDestination(destination)
        guard let id = tracked.centerId else { return }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? NSNumber)?.int64Value ?? 0
        let size = BrowserDownloadCenter.fileSize(bytes)
        BrowserDownloadCenter.shared.finished(id: id, sizeText: size)
        if let sid = tracked.sessionId {
            ViewModelCache.shared.get(for: sid)?.appendSystemInfo(
                AppLocalized("Downloaded \(destination.lastPathComponent.middleTruncated()) (\(size))"),
                icon: "checkmark.circle.fill")
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let tracked = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        Self.discardPartial(tracked.destination)
        if let partial = tracked.partial { try? FileManager.default.removeItem(at: partial) }
        guard let id = tracked.centerId else { return }
        let reason = error.localizedDescription
        BrowserDownloadCenter.shared.failed(id: id, reason: reason)
        if let sid = tracked.sessionId, let name = tracked.filename {
            ViewModelCache.shared.get(for: sid)?.appendSystemInfo(
                AppLocalized("Download failed: \(name.middleTruncated()) — \(reason)"), icon: "xmark.circle.fill")
        }
    }

    /// Cancel from the downloads panel: tracking goes first, so no delegate
    /// callback reports it as a failure; then the partial file is removed.
    func cancelDownload(_ download: WKDownload) {
        let tracked = downloads.removeValue(forKey: ObjectIdentifier(download))
        download.delegate = nil
        download.cancel { _ in }
        Self.discardPartial(tracked?.destination)
        if let partial = tracked?.partial { try? FileManager.default.removeItem(at: partial) }
    }

    /// Deletes a failed or cancelled download's own partial file and frees
    /// its name. Only a path this download reserved is touched, so another
    /// tab's file with a similar name is never removed.
    static func discardPartial(_ destination: URL?) {
        guard let destination, BrowserDownloadCenter.shared.isReserved(destination) else { return }
        try? FileManager.default.removeItem(at: destination)
        BrowserDownloadCenter.shared.releaseDestination(destination)
    }

    /// `folder/<name>`, or `base-1.ext`, `base-2.ext`… while that exists. The
    /// name in `taken` (reserved by an in-flight download of the session)
    /// counts as used. The suggested name is reduced to a plain file name (no separators, no
    /// leading dots), so a server cannot write outside the folder.
    static func uniqueDestination(in folder: URL, suggested: String, taken: Set<String> = []) -> URL {
        let name = BrowserFileName.sanitized(suggested, fallback: "download")
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(name, isDirectory: false)
        func used(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) || taken.contains(url.lastPathComponent) }
        guard used(candidate) else { return candidate }
        let ext = (name as NSString).pathExtension
        let base = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var n = 1
        repeat {
            let next = ext.isEmpty ? "\(base)-\(n)" : "\(base)-\(n).\(ext)"
            candidate = folder.appendingPathComponent(next, isDirectory: false)
            n += 1
        } while used(candidate) && n < 100_000
        return candidate
    }
}
