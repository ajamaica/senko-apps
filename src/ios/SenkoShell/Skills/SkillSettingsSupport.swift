import Foundation
import SwiftUI
struct SkillFileDraft {
    var content: String
    private var saved: String
    init(content: String) { self.content = content; saved = content }
    var isDirty: Bool { content != saved }
    mutating func save(writer: (String) throws -> Void) throws {
        try writer(content)
        saved = content
    }
}

enum SkillOperation {
    case idle, running, message(String), failed(String), share(URL)
    var isRunning: Bool { if case .running = self { return true }; return false }
    var shareURL: URL? { if case .share(let url) = self { return url }; return nil }
}

struct SkillOperationRow: View {
    let operation: SkillOperation
    var body: some View {
        switch operation {
        case .running: SenkoSpinner()
        case .message(let text): Text(text).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
        case .failed(let text): Text(text).senkoType(.caption).foregroundStyle(SenkoColor.ember)
        case .idle, .share: EmptyView()
        }
    }
}

func projectSkills(_ userSkills: [Skill], query: String, sort: SkillSortKey, ascending: Bool) -> [Skill] {
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let matches = userSkills.filter { term.isEmpty || $0.name.lowercased().contains(term) || $0.description.lowercased().contains(term) }
    let sorted = matches.sorted {
        sort == .modified ? $0.updatedAt < $1.updatedAt : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
    }
    return ascending ? sorted : sorted.reversed()
}

func skillRelativeTime(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.locale = .current
    formatter.unitsStyle = .short
    formatter.dateTimeStyle = .named
    return formatter.localizedString(for: date, relativeTo: Date())
}

/// Settings owns bounded reads and temporary files; SkillStore owns archive contents.
struct SkillSettingsFiles {
    let temporaryRoot: URL
    init(temporaryRoot: URL = FileManager.default.temporaryDirectory) { self.temporaryRoot = temporaryRoot }
    private let fm = FileManager.default
    private enum Failure: Error { case tooLarge, unreadable, emptyExport }

    func read(_ stream: InputStream, limit: Int = 20 * 1024 * 1024) throws -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? Failure.unreadable }
            if count == 0 { return data }
            guard count <= limit - data.count else { throw Failure.tooLarge }
            data.append(contentsOf: buffer.prefix(count))
        }
    }

    func pick(_ url: URL) -> SkillFilePickResult {
        do {
            guard let stream = InputStream(url: url) else { throw Failure.unreadable }
            let bytes = try read(stream)
            if ["zip", "skill"].contains(url.pathExtension.lowercased()) {
                let destination = temporaryRoot.appendingPathComponent("\(UUID()).zip")
                try bytes.write(to: destination, options: .atomic)
                return .archiveURL(destination)
            }
            guard let text = String(data: bytes, encoding: .utf8) else { throw Failure.unreadable }
            return .text(text)
        } catch Failure.tooLarge {
            return .failure(AppLocalized("Choose a skill file no larger than 20 MB."))
        } catch {
            return .failure(AppLocalized("Couldn’t read this skill file."))
        }
    }

    func latestModification(in directory: URL) -> Date? {
        let entries = fm.enumerator(at: directory, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        return entries?.compactMap { entry -> Date? in
            guard let url = entry as? URL else { return nil }
            return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.max()
    }

    func sweep(now: Date = Date()) {
        guard let entries = try? fm.contentsOfDirectory(at: temporaryRoot, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]) else { return }
        for url in entries where url.lastPathComponent.hasPrefix("skill-export-") {
            guard UUID(uuidString: String(url.lastPathComponent.dropFirst("skill-export-".count))) != nil,
                  let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]),
                  values.isDirectory == true, let modified = values.contentModificationDate,
                  modified < now.addingTimeInterval(-24 * 3600) else { continue }
            try? fm.removeItem(at: url)
        }
    }

    func export(directory: URL, name: String) throws -> URL {
        sweep()
        let destination = temporaryRoot.appendingPathComponent("skill-export-\(UUID())", isDirectory: true)
        let safeName = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        let zip = destination.appendingPathComponent("\(safeName.isEmpty ? "skill" : safeName).zip")
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt: directory, options: [.forUploading], error: &coordinationError) { uploaded in
                do { try fm.copyItem(at: uploaded, to: zip) } catch { copyError = error }
            }
            if let coordinationError { throw coordinationError }
            if let copyError { throw copyError }
            let size = try zip.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0 else { throw Failure.emptyExport }
            return zip
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }
}


enum SkillSortKey: String, CaseIterable, Identifiable {
    case name, modified
    var id: String { rawValue }
}
enum SkillFilePickResult {
 case text(String)
 case archiveURL(URL)
 case failure(String)
    func apply(text: (String) throws -> Void, archive: (URL) throws -> Skill) throws -> String {
        switch self {
        case .failure(let message):
            throw NSError(domain: "SkillImport", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        case .text(let content):
            try text(content)
            return AppLocalized("Done")
        case .archiveURL(let url):
            defer { try? FileManager.default.removeItem(at: url) }
            let imported = try archive(url)
            return AppLocalized("\(imported.name) imported")
        }
    }
}
