import Foundation

/// A native reply crosses executors as values; only the CLI turns it into JSON.
struct BrowserBridgeResult: Sendable {
    var text: String
    var success: Bool
    var pageURL: String?
    var imagePath: String?
    var senkoURL: String?
    var imageBase64: String?
    var fetchedFile: String?
    var fetchedBytes: Int?
    var fetchedPath: String?
    var fetchedSenkoURL: String?

    var jsonObject: [String: Any] {
        var object: [String: Any] = ["text": text, "success": success]
        object["page_url"] = pageURL
        object["image_path"] = imagePath
        object["senko_url"] = senkoURL
        object["image_base64"] = imageBase64
        object["fetched_file"] = fetchedFile
        object["fetched_bytes"] = fetchedBytes
        object["fetched_path"] = fetchedPath
        object["fetched_senko_url"] = fetchedSenkoURL
        return object
    }
}

enum BrowserBridgeOutput {
    static func make(_ result: BrowserActionResult, folder: URL?, allowHostPath: Bool,
                     withBase64: Bool, now: Date = Date()) -> BrowserBridgeResult {
        var reply = BrowserBridgeResult(text: result.text, success: result.success)
        reply.pageURL = nonempty(result.pageURL)
        let image = nonempty(result.base64Image)
        if let image, let data = Data(base64Encoded: image), let folder {
            let name = "screenshot_\(Int64(now.timeIntervalSince1970 * 1000)).jpg"
            if write(data, folder: folder, name: name) {
                reply.imagePath = "/var/senko/browser/" + name
                reply.senkoURL = "senko://browser/" + name
            }
        }
        if reply.imagePath == nil, allowHostPath { reply.imagePath = nonempty(result.imageFilePath) }
        if withBase64 || reply.imagePath == nil { reply.imageBase64 = image }

        // Empty names historically omit the whole fetched group, including its byte count.
        if let name = nonempty(result.fetchedFileName) {
            reply.fetchedFile = name
            if let data = result.fetchedFileData {
                reply.fetchedBytes = data.count
                if let folder, isSingleComponent(name), write(data, folder: folder, name: name) {
                    reply.fetchedPath = "/var/senko/browser/" + name
                    reply.fetchedSenkoURL = "senko://browser/" + name
                }
            }
        }
        return reply
    }

    static func isSingleComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/")
    }

    private static func nonempty(_ value: String?) -> String? { value.flatMap { $0.isEmpty ? nil : $0 } }

    private static func write(_ data: Data, folder: URL, name: String) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try data.write(to: folder.appendingPathComponent(name))
            return true
        } catch {
            AppLogger(category: "BrowserBridge").warning("Browser output could not be saved: \(error.localizedDescription)")
            return false
        }
    }
}
