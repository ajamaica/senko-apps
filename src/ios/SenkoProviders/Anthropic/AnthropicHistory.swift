import CoreFoundation
import Foundation
import SwiftAnthropic
import UIKit

/// A value-only projection of stored history. Repair uses raw ids; only the
/// final wire representation sanitizes them, so persisted conversations survive.
enum AnthropicHistory {
    typealias Block = MessageParameter.Message.Content.ContentObject
    static let interrupted = "Tool execution was interrupted before a result was returned (the session or stream ended mid-tool). Treat this tool call as unfinished and retry or proceed without its result."

    static func encode(_ input: [AgentMessage]) -> (messages: [MessageParameter.Message], images: [String: (data: Data, mimeType: String)]) {
        var repaired: [AgentMessage] = []
        var pending: [AgentContentPart] = []
        for (index, original) in input.enumerated() {
            var message = original
            if !pending.isEmpty { message.parts.insert(contentsOf: pending, at: 0); pending = [] }
            repaired.append(message)
            guard original.role == .assistant else { continue }
            let next = index + 1 < input.count ? input[index + 1] : nil
            let answered = Set((next?.role == .user ? next?.parts : nil)?.compactMap { part -> String? in
                if case .toolResult(let id, _, _, _, _, _, _, _) = part { return id }; return nil
            } ?? [])
            let missing: [AgentContentPart] = original.parts.compactMap { part in
                guard case .toolUse(let id, let name, _) = part, !answered.contains(id) else { return nil }
                return .toolResult(id: id, name: name, content: interrupted, isError: true)
            }
            if next?.role == .user { pending = missing }
            else if !missing.isEmpty { repaired.append(.init(role: .user, parts: missing)) }
        }
        var live = Set<String>()
        var turns: [(role: AgentMessage.Role, blocks: [Block])] = []
        var images: [String: (data: Data, mimeType: String)] = [:]
        for message in repaired {
            if message.role == .assistant {
                live = Set(message.parts.compactMap { if case .toolUse(let id, _, _) = $0 { return id }; return nil })
            }
            let parts = message.parts.filter { part in
                guard message.role == .user, case .toolResult(let id, _, _, _, _, _, _, _) = part else { return true }
                return live.remove(id) != nil
            }
            guard !parts.isEmpty else { continue }
            let blocks: [Block] = parts.map { part in
                switch part {
                case .text(let text): return .text(text)
                case .toolUse(let id, let name, let input):
                    var fields: MessageResponse.Content.Input = [:]
                    for (key, value) in input {
                        if let string = value as? String { fields[key] = .string(string) }
                        else if let number = value as? NSNumber {
                            fields[key] = CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .integer(number.intValue)
                        }
                    }
                    return .toolUse(sanitizeToolId(id), name, fields)
                case .toolResult(let id, _, let content, let error, let image, let mime, _, _):
                    if let image {
                        let resized = shrink(image)
                        images[sanitizeToolId(id)] = (resized.data, resized.changed ? "image/jpeg" : (mime ?? "image/jpeg"))
                    }
                    return .toolResult(sanitizeToolId(id), content, error, nil)
                case .imageData(let data, let mime, _):
                    let type: MessageParameter.Message.Content.ImageSource.MediaType
                    switch mime {
                    case "image/png": type = .png
                    case "image/gif": type = .gif
                    case "image/webp": type = .webp
                    default: type = .jpeg
                    }
                    return .image(.init(type: .base64, mediaType: type, data: shrink(data).data.base64EncodedString()))
                }
            }
            if turns.last?.role == message.role { turns[turns.count - 1].blocks += blocks }
            else { turns.append((message.role, blocks)) }
        }
        for index in turns.indices {
            let user = turns[index].role == .user
            func first(_ block: Block) -> Bool {
                if user { if case .toolResult = block { return true }; return false }
                if case .toolUse = block { return false }; return true
            }
            turns[index].blocks = turns[index].blocks.filter(first) + turns[index].blocks.filter { !first($0) }
        }
        if turns.count >= 3 {
            var remaining = 2
            for index in turns.indices.reversed() where turns[index].role == .user {
                guard remaining > 0 else { break }
                let last = turns[index].blocks.indices.last
                for block in turns[index].blocks.indices.reversed() {
                    let replacement: Block
                    switch turns[index].blocks[block] {
                    // The editor's per-request note changes every request, so a
                    // cache point on it would never be read back: use the block before it.
                    case .text(let text) where block == last && EditorContextNote.isNoteText(text): continue
                    case .text(let text): replacement = .cache(.init(text: text, cacheControl: .init(type: .ephemeral)))
                    case .toolResult(let id, let text, let error, _): replacement = .toolResult(id, text, error, .init(type: .ephemeral))
                    default: continue
                    }
                    turns[index].blocks[block] = replacement
                    remaining -= 1
                    break
                }
            }
        }
        return (turns.map { .init(role: $0.role == .user ? .user : .assistant, content: .list($0.blocks)) }, images)
    }

    static func tools(_ definitions: [AgentToolDefinition]) -> [MessageParameter.Tool] {
        definitions.map { tool in
            let properties = tool.parameters.mapValues { value -> JSONSchema.Property in
                let type: JSONSchema.JSONType
                switch value.type { case .string: type = .string; case .integer: type = .integer; case .boolean: type = .boolean }
                return .init(type: type, description: value.description, enumValues: value.enumValues)
            }
            return .function(name: tool.name, description: tool.description,
                inputSchema: JSONSchema(type: .object, properties: properties, required: tool.required))
        }
    }

    static func reasoning(_ input: [AgentMessage]) -> [String?] {
        var groups: [[String]] = []
        var previousAssistant = false
        for message in input {
            if message.role == .assistant {
                if !previousAssistant { groups.append([]) }
                if let text = message.reasoningContent, !text.isEmpty { groups[groups.count - 1].append(text) }
            }
            previousAssistant = message.role == .assistant
        }
        return groups.map { $0.isEmpty ? nil : $0.joined(separator: "\n") }
    }

    private static func shrink(_ data: Data) -> (data: Data, changed: Bool) {
        guard let image = UIImage(data: data) else { return (data, false) }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > 2000 else { return (data, false) }
        let size = CGSize(width: pixels.width * 2000 / longest, height: pixels.height * 2000 / longest)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = resized.jpegData(compressionQuality: 0.85) else { return (data, false) }
        return (jpeg, true)
    }
}
