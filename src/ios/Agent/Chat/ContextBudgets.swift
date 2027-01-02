import CryptoKit
import Foundation
import ImageIO

/// Where an image sits in a history: which message, which part, its bytes,
/// the guest path it can be read back from (if any) and its type.
struct HistoryImage {
    let message: Int
    let part: Int
    let data: Data
    let path: String?
    let mimeType: String

    /// Every image in the history, oldest first: attachments and tool results that carry bytes.
    static func all(in history: [AgentMessage]) -> [HistoryImage] {
        history.enumerated().flatMap { m, message in
            message.parts.enumerated().compactMap { p, part -> HistoryImage? in
                switch part {
                case .imageData(let data, let mime, let path):
                    return HistoryImage(message: m, part: p, data: data, path: path, mimeType: mime)
                case .toolResult(_, _, _, _, let data?, let mime, _, let path):
                    return HistoryImage(message: m, part: p, data: data, path: path, mimeType: mime ?? "image/jpeg")
                default:
                    return nil
                }
            }
        }
    }
}

/// Keeps the images of one provider request under 25 MB. The newest images
/// win; older ones that don't fit become text pointing to where the bytes can
/// be read again. Each image counts at most 5 MB, the size the pre-send
/// compressor brings it down to.
enum RequestImageBudget {
    struct Outcome {
        let history: [AgentMessage]
        let dropped: Int
        let total: Int
        let keptBytes: Int
        let elidedBytes: Int
    }

    /// Positions (into `sizes`, oldest first) of the images that don't fit.
    static func dropped(_ sizes: [Int], limit: Int, perImage: Int) -> (positions: Set<Int>, kept: Int, elided: Int) {
        var positions = Set<Int>()
        var kept = 0
        var elided = 0
        for (position, size) in sizes.enumerated().reversed() {
            let counted = min(size, perImage)
            if kept + counted <= limit {
                kept += counted
            } else {
                positions.insert(position)
                elided += counted
            }
        }
        return (positions, kept, elided)
    }

    /// Nil when every image fits. `spill` gives a guest path for a dropped
    /// image that has none (or nil when it can't be saved).
    static func apply(to history: [AgentMessage], limit: Int, perImage: Int,
                      spill: (HistoryImage) -> String?) -> Outcome? {
        let images = HistoryImage.all(in: history)
        let plan = dropped(images.map(\.data.count), limit: limit, perImage: perImage)
        guard !plan.positions.isEmpty else { return nil }
        var budgeted = history
        for (position, image) in images.enumerated() where plan.positions.contains(position) {
            let note = placeholder(path: image.path ?? spill(image))
            switch budgeted[image.message].parts[image.part] {
            case .imageData:
                budgeted[image.message].parts[image.part] = .text(note)
            case .toolResult(let id, let name, let content, let isError, _, _, let page, let path):
                budgeted[image.message].parts[image.part] = .toolResult(
                    id: id, name: name, content: content.isEmpty ? note : content + "\n" + note, isError: isError,
                    imageData: nil, imageMimeType: nil, pageURL: page, imageLinuxPath: path)
            default:
                break
            }
        }
        return Outcome(history: budgeted, dropped: plan.positions.count, total: images.count, keptBytes: plan.kept, elidedBytes: plan.elided)
    }

    static func placeholder(path: String?) -> String {
        guard let path else {
            return "[image elided to fit 25MB request budget. Original bytes no longer addressable; ask the user to re-attach if needed.]"
        }
        return "[image elided to fit 25MB request budget. Original at \(path) — re-fetch with `read_image \(path)` if you need to see it.]"
    }

    /// The spill file's name: content-addressed, so the same bytes are saved once.
    static func spillFileName(_ data: Data, mimeType: String) -> String {
        let digest = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let ext: String
        switch mimeType.lowercased() {
        case "image/jpeg", "image/jpg": ext = "jpg"
        case "image/png": ext = "png"
        case "image/gif": ext = "gif"
        case "image/webp": ext = "webp"
        case "image/heic", "image/heif": ext = "heic"
        default: ext = "bin"
        }
        return "\(digest).\(ext)"
    }
}

/// Keeps at most `keep` images as bytes in the conversation; older ones are
/// replaced by a text description saying where to read them again. A copy is
/// saved only when the original isn't already on persistent /var/senko storage.
enum HistoryImageTrim {
    struct Outcome {
        let history: [AgentMessage]
        let evicted: Int
        let snapshots: Int
        let total: Int
    }

    /// Nil when there are no more than `keep` images. `snapshot` saves bytes
    /// and returns their guest path; `attachmentId` names an attachment's copy.
    static func apply(to history: [AgentMessage], keep: Int, attachmentId: (Int, Int) -> String,
                      snapshot: (Data, String, String) -> String) -> Outcome? {
        var calls: [String: (name: String, input: [String: Any])] = [:]
        for case .toolUse(let id, let name, let input) in history.flatMap(\.parts) { calls[id] = (name, input) }
        let total = HistoryImage.all(in: history).count
        guard total > keep else { return nil }

        var trimmed = history
        var evicted = 0
        var snapshots = 0
        for m in history.indices where evicted < total - keep {
            var parts = history[m].parts
            var changed = false
            for p in parts.indices where evicted < total - keep {
                switch parts[p] {
                case .toolResult(let id, let name, let content, let isError, let data?, let mime, let page, _):
                    // Rehydrated results lose their tool name; the matching call still has it.
                    let call = calls[id]
                    let original = originalPath(tool: name.isEmpty ? call?.name ?? "" : name, input: call?.input, content: content)
                    var copy: String?
                    if original.map(isPersistent) != true {
                        copy = snapshot(data, id, mime ?? "image/jpeg")
                        snapshots += 1
                    }
                    let note = placeholder(data: data, original: original, snapshot: copy)
                    parts[p] = .toolResult(id: id, name: name, content: content.isEmpty ? note : content + "\n\n" + note,
                                           isError: isError, imageData: nil, imageMimeType: nil, pageURL: page)
                case .imageData(let data, let mime, _):
                    // An attachment has no path of its own to point back to.
                    let copy = snapshot(data, attachmentId(m, p), mime)
                    snapshots += 1
                    parts[p] = .text(placeholder(data: data, original: nil, snapshot: copy))
                default:
                    continue
                }
                changed = true
                evicted += 1
            }
            if changed {
                // Rebuilt from its role, flags and reasoning text only.
                let old = history[m]
                trimmed[m] = AgentMessage(role: old.role, parts: parts, isInterrupted: old.isInterrupted, reasoningContent: old.reasoningContent)
            }
        }
        return Outcome(history: trimmed, evicted: evicted, snapshots: snapshots, total: total)
    }

    /// Where the tool found the image: read_image's path argument, or the
    /// senko:// link browser results (and nameless ones) carry in their text.
    static func originalPath(tool: String, input: [String: Any]?, content: String) -> String? {
        if tool == "read_image", let path = (input?["path"] as? String).map(GuestPaths.normalize), !path.isEmpty {
            return path
        }
        guard tool == "browser_use" || tool.isEmpty,
              let link = content.range(of: #"senko://\S+"#, options: .regularExpression) else { return nil }
        return String(content[link])
    }

    /// Paths that survive restarts and reloads: the chat's workspace,
    /// browser, attachments and offloads folders, as guest paths or senko:// links.
    static func isPersistent(_ raw: String) -> Bool {
        let path = GuestPaths.normalize(raw)
        return ["workspace", "browser", "attachments", "offloads"].contains {
            path.hasPrefix("/var/senko/\($0)/") || path.hasPrefix("senko://\($0)/")
        }
    }

    /// "[image omitted to save context — W×H, size — …]" with where to read it again.
    static func placeholder(data: Data, original: String?, snapshot: String?) -> String {
        let size = byteFormatter.string(fromByteCount: Int64(data.count))
        let described = pixelSize(data).map { "\($0.0)×\($0.1), \(size)" } ?? size
        switch (original, snapshot) {
        case let (original?, snapshot?):
            return "[image omitted to save context — \(described) — original: \(original); snapshot: \(snapshot), use read_image on snapshot if original is unavailable]"
        case let (original?, nil):
            return "[image omitted to save context — \(described) — original: \(original), use read_image to view again]"
        case let (nil, snapshot?):
            return "[image omitted to save context — \(described) — saved to \(snapshot), use read_image to view again]"
        case (nil, nil):
            return "[image omitted to save context — \(described)]"
        }
    }

    /// Pixel size from the image header, without decoding the pixels.
    private static func pixelSize(_ data: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB]
        return formatter
    }()
}

/// Which old tool output to move out of the conversation into files when it
/// nears the context window. The last four messages are never touched;
/// biggest parts go first.
enum ContextOffload {
    struct Candidate {
        let message: Int
        let part: Int
        let tokens: Int
        let bytes: Int
        let toolId: String
        let toolName: String
    }

    static let marker = "[CONTEXT OFFLOADED]"
    static let protectedTail = 4

    /// Tool results over 500 characters or with an image over 1 KB, large
    /// file_write/file_edit contents, and attachments over 1 KB; biggest first.
    ///
    /// Under a compact marker only what the request carries counts: `sent`
    /// names those messages and `leftOut` the tool calls and results dropped
    /// from them (`AgentHistorySanitizer.sentParts`). Everything counts when
    /// `sent` is nil.
    static func candidates(in history: [AgentMessage], sent: IndexSet? = nil, leftOut: Set<String> = [],
                           tokens: (AgentContentPart) -> Int)
        -> (list: [Candidate], alreadyOffloaded: Int, tooSmall: Int) {
        var list: [Candidate] = []
        var alreadyOffloaded = 0
        var tooSmall = 0
        for m in 0..<(history.count - min(protectedTail, history.count)) where sent?.contains(m) ?? true {
            for (p, part) in history[m].parts.enumerated() {
                switch part {
                case .toolResult(let id, _, _, _, _, _, _, _) where leftOut.contains(id),
                     .toolUse(let id, _, _) where leftOut.contains(id):
                    continue
                case .toolResult(let id, let name, let content, _, let data, _, _, _):
                    if content.hasPrefix(marker) {
                        alreadyOffloaded += 1
                    } else if content.count > 500 || (data?.count ?? 0) > 1024 {
                        list.append(Candidate(message: m, part: p, tokens: tokens(part), bytes: content.utf8.count + (data?.count ?? 0),
                                              toolId: id, toolName: name))
                    } else {
                        tooSmall += 1
                    }
                case .toolUse(let id, let name, let input):
                    if name == "file_write" || name == "file_edit", let content = input["content"] as? String, content.count > 500 {
                        list.append(Candidate(message: m, part: p, tokens: tokens(part), bytes: content.utf8.count, toolId: id, toolName: name))
                    }
                case .imageData(let data, _, _):
                    if data.count > 1024 {
                        list.append(Candidate(message: m, part: p, tokens: tokens(part), bytes: data.count, toolId: "img\(m)_\(p)", toolName: "image"))
                    } else {
                        tooSmall += 1
                    }
                case .text:
                    continue
                }
            }
        }
        list.sort { $0.tokens > $1.tokens }
        return (list, alreadyOffloaded, tooSmall)
    }

    /// What replaces an offloaded part. `kind` is "Content" or "Image".
    static func stub(_ kind: String, _ candidate: Candidate, path: String) -> String {
        "\(marker) \(kind) (~\(candidate.tokens) tokens, \(candidate.bytes) bytes) saved to: \(path)\nUse file_read tool to retrieve if needed."
    }
}

/// A quick token estimate of the history the model is sent: about 3.5
/// characters a token, plus each image's own count. Used when the provider
/// hasn't reported usage yet.
enum ContextTokenEstimate {
    struct Result {
        let tokens: Int
        let characters: Int
        let imageTokens: Int
        /// One "[i role db=… ~Ntok | kind=Nc,…]" entry per message, for diagnosis.
        let perMessage: [String]
        /// The five largest parts of 2,000 characters or more.
        let biggest: [String]
    }

    static func of(_ history: [AgentMessage], imageTokens: (Data) -> Int) -> Result {
        var characters = 0
        var images = 0
        var reasoning = 0
        var perMessage: [String] = []
        var large: [(kind: String, chars: Int, message: Int)] = []
        for (index, message) in history.enumerated() {
            var messageChars = 0
            var messageImages = 0
            var tags: [String] = []
            for part in message.parts {
                let (kind, chars): (String, Int)
                switch part {
                case .text(let text):
                    (kind, chars) = (text.contains("<context-summary>") ? "SUMMARY" : "text", text.count)
                case .toolUse(_, let name, let input):
                    (kind, chars) = ("tu:\(name)", (try? JSONSerialization.data(withJSONObject: input))?.count ?? 0)
                case .toolResult(_, _, let content, _, let data, _, _, _):
                    let counted = data.map(imageTokens) ?? 0
                    images += counted
                    messageImages += counted
                    (kind, chars) = ("tr", content.count)
                case .imageData(let data, _, _):
                    let counted = imageTokens(data)
                    images += counted
                    messageImages += counted
                    (kind, chars) = ("img", 0)
                }
                messageChars += chars
                tags.append("\(kind)=\(chars)c")
                if chars >= 2000 { large.append((kind, chars, index)) }
            }
            characters += messageChars
            let echoed = reasoningTokens(message)
            reasoning += echoed
            if echoed > 0 { tags.append("reasoning=\(message.reasoningContent?.count ?? 0)c") }
            let db = message.dbMessageId?.prefix(8) ?? "----"
            perMessage.append("[\(index) \(message.role.rawValue) db=\(db) ~\(Int(Double(messageChars) / 3.5) + messageImages + echoed)tok | \(tags.joined(separator: ","))]")
        }
        large.sort { $0.chars > $1.chars }
        return Result(tokens: Int(Double(characters) / 3.5) + images + reasoning, characters: characters, imageTokens: images,
                      perMessage: perMessage, biggest: large.prefix(5).map { "[\($0.message)\($0.kind)=\($0.chars)c]" })
    }

    /// One message's share of the estimate: `of` adds these up over a history.
    struct Size: Equatable {
        var characters = 0
        var imageTokens = 0
        var reasoningTokens = 0
    }

    /// The share of `message`, with the app's own image count. It is worked out once for a message and kept with
    /// it (`AgentMessage.measure`): the estimate runs several times for every request, and counting a long
    /// history's characters, serialising its tool calls and opening its images each time grew with the chat.
    static func size(of message: AgentMessage) -> Size {
        message.measure.size { size(of: message) { BPETokenizer.shared.countImageTokens($0) } }
    }

    static func size(of message: AgentMessage, imageTokens: (Data) -> Int) -> Size {
        var size = Size(reasoningTokens: reasoningTokens(message))
        for part in message.parts {
            switch part {
            case .text(let text):
                size.characters += text.count
            case .toolUse(_, _, let input):
                size.characters += (try? JSONSerialization.data(withJSONObject: input))?.count ?? 0
            case .toolResult(_, _, let content, _, let data, _, _, _):
                size.characters += content.count
                size.imageTokens += data.map(imageTokens) ?? 0
            case .imageData(let data, _, _):
                size.imageTokens += imageTokens(data)
            }
        }
        return size
    }

    /// `of(history).tokens` with the app's own image count, from each message's kept share.
    static func tokens(of history: [AgentMessage]) -> Int {
        var total = Size()
        for message in history {
            let share = size(of: message)
            total.characters += share.characters
            total.imageTokens += share.imageTokens
            total.reasoningTokens += share.reasoningTokens
        }
        return Int(Double(total.characters) / 3.5) + total.imageTokens + total.reasoningTokens
    }

    /// The prefix of reasoning kept for display only, which a request sends
    /// back as an empty field.
    static let unsentReasoningMarker = OpenAIAgentProvider.encryptedReasoningMarker

    /// Tokens the reasoning stored with an assistant message adds to every
    /// later request, which sends it back to the provider.
    ///
    /// It was left out of the count. The Senko model returns its reasoning
    /// as an opaque blob several times the size of the visible reply, and
    /// the gateway counts it against the window: a turn of a dozen tool
    /// rounds reached `context_too_large` while the estimate stood at a
    /// third of the window, and the rescue compaction then sent the whole
    /// turn out again, its lead priced without the reasoning too.
    static func reasoningTokens(_ message: AgentMessage) -> Int {
        guard message.role == .assistant, let reasoning = message.reasoningContent,
              !reasoning.hasPrefix(unsentReasoningMarker) else { return 0 }
        return textTokens(reasoning)
    }

    /// About 3.5 characters a token, except in runs of 64 characters or more
    /// without a word break (base64, encrypted payloads), which take about
    /// three tokens for four characters.
    static func textTokens(_ text: String) -> Int {
        var plain = 0, dense = 0, run = 0
        for unit in text.utf8 {
            // Space, tab, line feed, carriage return.
            if unit == 0x20 || (unit >= 0x09 && unit <= 0x0D) {
                if run >= 64 { dense += run } else { plain += run }
                plain += 1
                run = 0
            } else {
                run += 1
            }
        }
        if run >= 64 { dense += run } else { plain += run }
        return Int(Double(plain) / 3.5) + dense * 3 / 4
    }

    /// What a provider counted for a request, beside what this estimate made
    /// of the same request.
    struct Reading: Equatable {
        let reported: Int
        let estimated: Int
    }

    /// `estimate` corrected by the provider's last `reading`.
    ///
    /// The estimate runs low on code, JSON and scripts that take more than
    /// a token per 3.5 characters; the provider's count is exact, but only
    /// for the request it answered. So the shortfall the reading shows is
    /// added to today's estimate: in full while the request has only grown
    /// since (which makes the result the reading plus the estimate of what
    /// was added), and in proportion once it has shrunk (after a compaction
    /// or an offload). A reading no higher than its estimate changes
    /// nothing, and the shortfall counts up to three times that estimate, so
    /// a provider that reports nonsense cannot keep a chat compacting.
    static func measured(estimate: Int, reading: Reading?) -> Int {
        guard let reading, reading.estimated > 0, reading.reported > reading.estimated else { return estimate }
        let shortfall = min(reading.reported - reading.estimated, reading.estimated * 3)
        guard estimate < reading.estimated else { return estimate + shortfall }
        return estimate + Int(Double(shortfall) * Double(max(0, estimate)) / Double(reading.estimated))
    }

    /// One part's share of the estimate above: about 3.5 characters a token,
    /// plus each image's own count. What the offloader ranks candidates by —
    /// an exact count walks every large tool result on the main thread each
    /// iteration, and one long run without word breaks (base64, say) is its
    /// worst case.
    static func partTokens(_ part: AgentContentPart, imageTokens: (Data) -> Int) -> Int {
        switch part {
        case .text(let text):
            return Int(Double(text.count) / 3.5)
        case .toolUse(_, _, let input):
            return Int(Double((try? JSONSerialization.data(withJSONObject: input))?.count ?? 0) / 3.5)
        case .toolResult(_, _, let content, _, let data, _, _, _):
            return Int(Double(content.count) / 3.5) + (data.map(imageTokens) ?? 0)
        case .imageData(let data, _, _):
            return imageTokens(data)
        }
    }

    /// Tokens every request spends before any history: the system prompt and
    /// the tool schemas. The Senko gateway counts both (plus 64 per tool and
    /// 512 of framing) against the window, so leaving them out let the chat
    /// reach `context_too_large` long before the compact threshold.
    static func requestOverhead(systemPrompt: String, tools: [AgentToolDefinition]) -> Int {
        let schemaCharacters = tools.reduce(0) { total, tool in
            total + tool.name.count + tool.description.count + 60 + tool.parameters.reduce(0) { sum, entry in
                sum + entry.key.count + entry.value.description.count + 40 + (entry.value.enumValues?.joined(separator: "\",\"").count ?? 0)
            }
        }
        return Int(Double(systemPrompt.count + schemaCharacters) / 3.5) + tools.count * 64 + 512
    }
}

/// Extra guidance shown with a provider error the user can do something about.
enum ProviderErrorHint {
    static func message(for raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("image content cannot exceed") || lower.contains("image_too_large")
            || (lower.contains("413") && lower.contains("image")) {
            return AppLocalized("Image too large for the provider. The pre-send compressor already shrank it as far as it could; try removing one or more attachments and resending.") + "\n\n" + raw
        }
        // A large file_write argument dies as a plain timeout or TLS drop, which
        // reads like a network fault; point at the size without ruling the network out.
        if ["timed out", "timeout", "request timed out", "secure connection", "ssl", "tls"].contains(where: lower.contains) {
            return raw + "\n\n" + AppLocalized("If this happened while writing a large file, the request likely died mid-generation rather than the network being down: the whole file is generated as tool arguments before the write starts. Ask for the file in smaller appended chunks, or have it generated by a short script instead.")
        }
        return raw
    }
}
