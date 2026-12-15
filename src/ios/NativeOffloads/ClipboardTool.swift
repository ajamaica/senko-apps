import UIKit

/// `apple-clipboard`: read and write the system clipboard.
enum ClipboardTool {
    static let name = "apple-clipboard"

    static let help = """
        apple-clipboard - Read and write the iOS clipboard

        USAGE:
          apple-clipboard [command] [options]

        COMMANDS:
          get       Read clipboard contents (default when no command given)
          set       Write text to clipboard
          clear     Clear the clipboard
          status    Show clipboard content types

        OPTIONS:
          --text <text>     Text to write (for 'set' command)
          --image <path>    get: save clipboard image to <path>
                            set: copy the image file at <path> to the clipboard
          --help, -h        Print this help and exit with status 0; runs nothing else
          --compact         Print the JSON on one line, not indented with sorted keys
          -q, --quiet       Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          apple-clipboard                 (same as: apple-clipboard get)
          apple-clipboard get --image /var/senko/attachments/clipboard_image.png
          apple-clipboard set --text "Hello World"
          apple-clipboard set --image /var/senko/attachments/chart.png
          echo "piped text" | apple-clipboard set
          apple-clipboard clear
          apple-clipboard status

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        if let refused = call.refuseInBackgroundCheck() { return refused }
        // Bare `apple-clipboard` (or flags only) means "what's on the clipboard".
        switch call.subcommand ?? "get" {
        case "get": return get(call)
        case "set": return set(call)
        case "clear":
            NativeTool.onMain { UIPasteboard.general.items = [] }
            return call.ok("clear", ["cleared": true])
        case "status": return status(call)
        case let other:
            _ = call.help(help)
            return call.usage(other, "Unknown command '\(other)'. Valid commands: get, set, clear, status. Use --help for details.")
        }
    }

    private static func get(_ call: NativeToolCall) -> Int32 {
        let imageDestination = call.value("--image")
        let destinationHost = imageDestination.map { call.hostPathForWriting($0) }
        let data: [String: Any] = NativeTool.onMain {
            let board = UIPasteboard.general
            var data: [String: Any] = [
                "has_strings": board.hasStrings,
                "has_urls": board.hasURLs,
                "has_images": board.hasImages,
            ]
            if board.hasStrings, let text = board.string { data["text"] = text }
            if board.hasURLs, let url = board.url { data["url"] = url.absoluteString }
            var types: [String] = []
            if board.hasStrings { types.append("public.utf8-plain-text") }
            if board.hasURLs { types.append("public.url") }
            if board.hasImages { types.append("public.image") }
            data["types"] = types

            guard let imageDestination else { return data }
            guard board.hasImages, let image = board.image else {
                data["image_error"] = "no image in clipboard"
                return data
            }
            guard let png = image.pngData() else {
                data["image_error"] = "failed to encode image as PNG"
                return data
            }
            guard let hostPath = destinationHost ?? nil else {
                data["image_error"] = "could not resolve host path"
                return data
            }
            let url = URL(fileURLWithPath: hostPath)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try png.write(to: url, options: .atomic)
                data["image_saved"] = imageDestination
                data["image_size"] = png.count
                data["image_width"] = Int(image.size.width)
                data["image_height"] = Int(image.size.height)
            } catch {
                data["image_error"] = error.localizedDescription
            }
            return data
        } ?? [:]
        return call.ok("get", data)
    }

    private static func set(_ call: NativeToolCall) -> Int32 {
        let text = call.value("--text")
        // With --image, --text rides in the same pasteboard item and stdin is not read.
        if let imagePath = call.value("--image") { return setImage(call, path: imagePath, text: text) }
        guard let text = text ?? call.readStdin(), !text.isEmpty else {
            _ = call.help(help)
            return call.usage("set", "No text provided. Use --text <text> or pipe via stdin.")
        }
        NativeTool.onMain { UIPasteboard.general.string = text }
        return call.ok("set", ["text": text, "length": text.utf16.count])
    }

    private static func setImage(_ call: NativeToolCall, path: String, text: String?) -> Int32 {
        let raw: Data
        do {
            guard let hostPath = call.hostPath(path) else { throw CocoaError(.fileNoSuchFile) }
            raw = try Data(contentsOf: URL(fileURLWithPath: hostPath))
        } catch {
            let reason = call.hostPath(path) == nil ? "unresolvable path" : error.localizedDescription
            return call.fail("set", .noData, "Cannot read image file \(path) (\(reason))", exit: NativeTool.Exit.invalidArgs)
        }
        guard !raw.isEmpty else {
            return call.fail("set", .noData, "Image file is empty: \(path)", exit: NativeTool.Exit.invalidArgs)
        }

        let decoded = UIImage(data: raw)
        var payload = raw
        var type = imageType(raw)
        if type == nil {
            // HEIC, WebP, BMP…: many paste targets only accept PNG or JPEG items,
            // so re-encode. If UIImage can't decode it, it isn't an image we can copy.
            guard let decoded else {
                return call.usage("set", "Not a decodable image (PNG/JPEG/GIF/HEIC/...): \(path)")
            }
            guard let png = decoded.pngData(), !png.isEmpty else {
                return call.fail("set", .internalError, "Failed to re-encode image as PNG")
            }
            payload = png
            type = "public.png"
        }

        // One item with the bytes under their own type (GIF keeps its animation),
        // plus the text as a second representation when given.
        var item: [String: Any] = [type!: payload]
        if let text, !text.isEmpty { item["public.utf8-plain-text"] = text }
        NativeTool.onMain { UIPasteboard.general.items = [item] }

        var data: [String: Any] = ["image": path, "uti": type!, "bytes": payload.count]
        if let decoded {
            data["width"] = Int(decoded.size.width)
            data["height"] = Int(decoded.size.height)
        }
        if let text, !text.isEmpty { data["text"] = text }
        return call.ok("set", data)
    }

    private static func status(_ call: NativeToolCall) -> Int32 {
        let data: [String: Any] = NativeTool.onMain {
            let board = UIPasteboard.general
            var types: [String] = []
            if board.hasStrings { types.append("strings") }
            if board.hasURLs { types.append("urls") }
            if board.hasImages { types.append("images") }
            if board.hasColors { types.append("colors") }
            return [
                "has_content": board.hasStrings || board.hasURLs || board.hasImages ? 1 : 0, // printed as a number
                "types": types,
                "item_count": board.numberOfItems,
                "change_count": board.changeCount,
            ]
        } ?? [:]
        return call.ok("status", data)
    }

    /// Pasteboard type for PNG, JPEG or GIF bytes, by magic number; nil otherwise.
    private static func imageType(_ data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        let b = [UInt8](data.prefix(4))
        if b == [0x89, 0x50, 0x4E, 0x47] { return "public.png" }
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return "public.jpeg" }
        if b == Array("GIF8".utf8) { return "com.compuserve.gif" }
        return nil
    }
}
