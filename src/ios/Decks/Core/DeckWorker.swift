import Foundation
import CoreText
import CryptoKit
import SenkoDecks

actor DeckWorker {
    static let shared = DeckWorker()
    private var pendingHostRequests: [UUID: DeckValue] = [:]
    private var cachedSessions: [UUID: DeckSession] = [:]
    private var session: DeckSession?
    private var project: DeckProject?
    private var nextShowProject: UUID?
    private var nextShowSlide: Int?
    private var nextShowPNG = Data()
    private var registeredFonts = Set<URL>()
    /// Presentations are `.deckcraft` files in the Office Documents folder (`/var/senko/shared/Documents`),
    /// beside Docs and Sheets, so Documents, Files and the agent all see one store.
    static func root() throws -> URL {
        let root = OfficeEnvironment.documentsURL
        if FileManager.default.fileExists(atPath: root.path), try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true {
            throw DeckSession.Failure(message: "Presentation storage cannot contain symbolic links.")
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    static let fileExtension = "deckcraft"
    /// A presentation's project id rides on its file, so a rename (in Documents or Files) keeps open
    /// editors, chat cards and the agent pointing at it.
    private static let idAttribute = "com.usesenko.deck.id"
    nonisolated static func projectID(of url: URL) -> UUID? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = getxattr(url.path, idAttribute, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        guard count > 0 else { return nil }
        return UUID(uuidString: String(decoding: bytes.prefix(count), as: UTF8.self))
    }
    /// Whether a presentation file in Documents carries `id` now: renamed or moved, it still does. A plain read of the
    /// folder (no id is assigned), quick enough for a tap on the main thread.
    nonisolated static func hasProject(_ id: UUID) -> Bool {
        guard let root = try? root(),
              let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return false }
        return files.contains { $0.pathExtension.lowercased() == fileExtension && projectID(of: $0) == id }
    }
    private static func setProjectID(_ id: UUID, on url: URL) throws {
        let value = Array(id.uuidString.utf8)
        guard setxattr(url.path, idAttribute, value, value.count, 0, XATTR_NOFOLLOW) == 0 else {
            throw DeckSession.Failure(message: "Could not save this presentation.")
        }
    }
    /// The presentation file for `id`, wherever its name has moved.
    private func file(_ id: UUID) throws -> URL {
        guard let url = try list().first(where: { $0.id == id })?.url else { throw DeckSession.Failure(message: "Presentation no longer exists.") }
        return url
    }
    /// Newest first. A file without an id (copied in from Files, or written by the agent's shell) gets one;
    /// of two files sharing an id (a copy made outside Senko), the older keeps it.
    func list() throws -> [DeckProject] {
        let root = try Self.root()
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .creationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension.lowercased() == Self.fileExtension }
            .compactMap { url -> (URL, URLResourceValues)? in
                guard let info = try? url.resourceValues(forKeys: Set(keys)), info.isRegularFile == true, info.isSymbolicLink != true else { return nil }
                return (url, info)
            }
            .sorted { ($0.1.creationDate ?? .distantPast, $0.0.lastPathComponent) < ($1.1.creationDate ?? .distantPast, $1.0.lastPathComponent) }
        var seen = Set<UUID>()
        return files.compactMap { url, info -> DeckProject? in
            var id = Self.projectID(of: url)
            if id == nil || seen.contains(id!) {
                let next = UUID()
                guard (try? Self.setProjectID(next, on: url)) != nil else { return nil }
                id = next
            }
            seen.insert(id!)
            return DeckProject(id: id!, title: url.deletingPathExtension().lastPathComponent, modified: info.contentModificationDate ?? .distantPast, url: url)
        }.sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.title < $1.title }
    }
    /// Writes a presentation's bytes atomically; the replaced file's id is put back on the new one.
    private func write(_ bytes: Data, to url: URL, id: UUID) throws {
        try bytes.write(to: url, options: .atomic)
        try Self.setProjectID(id, on: url)
    }
    /// A new presentation file named after `title` ("Title 2" if taken).
    private func store(_ bytes: Data, title: String) throws -> DeckProject {
        let url = DocumentStore(root: try Self.root()).uniqueURL(for: title, extension: Self.fileExtension)
        let id = UUID()
        do { try write(bytes, to: url, id: id) } catch { try? FileManager.default.removeItem(at: url); throw error }
        return DeckProject(id: id, title: url.deletingPathExtension().lastPathComponent, modified: Date(), url: url)
    }
    func create(title: String) throws -> DeckSnapshot {
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let next = try DeckSession(create: DeckValue.object(["title": .string(name.isEmpty ? "Untitled Presentation" : name)]).data())
        let project = try store(next.call(UInt32(SD_SAVE)), title: name.isEmpty ? "Untitled Presentation" : name)
        cacheCurrent(); session = next; self.project = project
        return try snapshot()
    }
    func open(_ project: DeckProject) throws -> DeckSnapshot {
        let url = try file(project.id)
        let bytes = try readBounded(url)
        cacheCurrent()
        let next = try cachedSession(project.id, bytes: bytes, name: url.lastPathComponent)
        cacheCurrent(); session = next; self.project = project
        return try snapshot()
    }
    func importFile(_ source: URL) throws -> DeckSnapshot {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let next = try DeckSession(file: readBounded(source), name: source.lastPathComponent)
        let project = try store(next.call(UInt32(SD_SAVE)), title: String(source.deletingPathExtension().lastPathComponent.prefix(80)))
        cacheCurrent(); session = next; self.project = project
        return try snapshot()
    }
    func delete(_ project: DeckProject) throws {
        try FileManager.default.removeItem(at: file(project.id))
        cachedSessions.removeValue(forKey: project.id)
    }
    /// Renames the file, as Documents does for Docs and Sheets; the id moves with it.
    func rename(_ project: DeckProject, title: String) throws {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw DeckSession.Failure(message: "Enter a presentation name.") }
        let url = try DocumentStore(root: Self.root()).rename(file(project.id), to: clean)
        if self.project?.id == project.id { self.project?.title = url.deletingPathExtension().lastPathComponent; self.project?.url = url }
    }
    /// "Title copy", a separate presentation with its own id.
    func duplicate(_ project: DeckProject) throws -> DeckProject {
        try store(readBounded(file(project.id)), title: project.title + " copy")
    }
    func clipboardRead(projectID: UUID? = nil) throws -> (Data, String) {
        let (session, _) = try context(projectID)
        return (try session.call(UInt32(SD_CLIPBOARD_READ)), try query("ui.clipboardText", projectID: projectID)["text"].text)
    }
    func clipboardWrite(_ bytes: Data, projectID: UUID? = nil) throws {
        let (session, _) = try context(projectID)
        _ = try session.call(UInt32(SD_CLIPBOARD_WRITE), bytes)
    }
    func gesturePreview(_ ops: [DeckValue], expected: Double, projectID: UUID? = nil) throws -> DeckGestureSnapshot {
        let (session, _) = try context(projectID)
        guard Double(session.revision) == expected else { throw DeckSession.Failure(message: "Presentation changed during this gesture.") }
        let png = try session.call(UInt32(SD_GESTURE_PREVIEW), DeckValue.object(["ops": .array(ops), "maxSide": .number(640)]).data())
        let state = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_GESTURE_INFO)))
        return DeckGestureSnapshot(state: state, png: png)
    }
    func preferences(_ values: DeckValue, projectID: UUID? = nil) throws {
        let (session, _) = try context(projectID)
        _ = try session.call(UInt32(SD_PREFERENCES), values.data())
        UserDefaults.standard.set(try values.data(), forKey: "Decks.preferences")
    }
    func canvasFrame(projectID: UUID?) throws -> Data {
        let (session, _) = try context(projectID)
        return try session.call(UInt32(SD_PREVIEW), DeckValue.object(["maxSide": .number(1200)]).data())
    }
    func thumbnail(_ slide: Int, projectID: UUID? = nil) throws -> Data {
        let (session, _) = try context(projectID)
        return try session.call(UInt32(SD_PREVIEW), DeckValue.object(["slide": .number(Double(slide)), "maxSide": .number(480), "edit": .bool(false)]).data())
    }
    private func context(_ id: UUID?) throws -> (DeckSession, DeckProject) {
        if let id {
            guard let info = try list().first(where: { $0.id == id }) else { throw DeckSession.Failure(message: "Presentation no longer exists.") }
            if let cached = cachedSessions[id] { return (cached, info) }
            return (try agentSession(id), info)
        }
        guard let session, let project else { throw DeckSession.Failure(message: "Open a presentation first.") }
        return (session, project)
    }
    func edit(_ ops: [DeckValue], expected: Double? = nil, projectID: UUID? = nil) throws -> DeckSnapshot {
        let (session, info) = try context(projectID); var project = info
        if let expected, Double(session.revision) != expected { throw DeckSession.Failure(message: "Presentation changed. Refresh these slides before editing.") }
        for op in ops where op["id"].text == "format.font" { registerFonts([op["params"]["family"].text], session: session) }
        let prepared = try session.call(UInt32(SD_PREPARE), DeckValue.array(ops).data())
        do {
            // File is the commit record. Metadata failures do not invalidate a saved edit.
            try write(prepared, to: file(project.id), id: project.id)
        } catch { _ = try? session.call(UInt32(SD_CANCEL)); throw error }
        let committed = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_COMMIT)))
        project.modified = Date(); if self.project?.id == project.id { self.project = project }
        return try snapshot(state: committed, projectID: project.id)
    }
    func nativeText(_ params: DeckValue, expected: Double, projectID: UUID? = nil) throws -> DeckSnapshot {
        let (session, info) = try context(projectID); var project = info
        guard Double(session.revision) == expected else { throw DeckSession.Failure(message: "stale_revision: These slides changed. Reopen the text editor.") }
        let prepared = try session.call(UInt32(SD_NATIVE_TEXT), params.data())
        do { try write(prepared, to: file(project.id), id: project.id) } catch { _ = try? session.call(UInt32(SD_CANCEL)); throw error }
        let committed = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_COMMIT))); project.modified = Date(); if self.project?.id == project.id { self.project = project }
        return try snapshot(state: committed, projectID: project.id)
    }
    func importMedia(_ source: URL, id: String, media: DeckValue? = nil, expected: Double, projectID: UUID? = nil) throws -> DeckSnapshot {
        let (session, info) = try context(projectID); var project = info
        guard Double(session.revision) == expected else { throw DeckSession.Failure(message: "Presentation changed. Choose the media file again.") }
        let scoped = source.startAccessingSecurityScopedResource(); defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var meta: [String: DeckValue] = ["id": .string(id), "name": .string(source.lastPathComponent)]
        if let media { meta["media"] = media }
        return try importPacket(meta, bytes: try readBounded(source), session: session, project: &project)
    }
    /// The same import from bytes already read (Reuse Slides lists the file first; Compare; Browse for Themes), with the
    /// import's own `params`.
    func importData(_ bytes: Data, name: String, id: String, params: [String: DeckValue] = [:], expected: Double, projectID: UUID? = nil) throws -> DeckSnapshot {
        let (session, info) = try context(projectID); var project = info
        guard Double(session.revision) == expected else { throw DeckSession.Failure(message: "Presentation changed. Choose the media file again.") }
        var meta: [String: DeckValue] = ["id": .string(id), "name": .string(name)]
        if !params.isEmpty { meta["params"] = .object(params) }
        return try importPacket(meta, bytes: bytes, session: session, project: &project)
    }
    private func importPacket(_ meta: [String: DeckValue], bytes: Data, session: DeckSession, project: inout DeckProject) throws -> DeckSnapshot {
        let metadata = try DeckValue.object(meta).data()
        guard metadata.count <= 2048 else { throw DeckSession.Failure(message: "Choose a shorter file name.") }
        var packet = Data([UInt8(metadata.count & 255), UInt8(metadata.count >> 8)]); packet.append(metadata); packet.append(bytes)
        let prepared = try session.call(UInt32(SD_IMPORT_MEDIA), packet)
        do { try write(prepared, to: file(project.id), id: project.id) }
        catch { _ = try? session.call(UInt32(SD_CANCEL)); throw error }
        let committed = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_COMMIT))); project.modified = Date(); if self.project?.id == project.id { self.project = project }
        return try snapshot(state: committed, projectID: project.id)
    }
    func snapshot(state initialState: DeckValue? = nil, projectID: UUID? = nil) throws -> DeckSnapshot {
        let (session, project) = try context(projectID)
        if let saved = UserDefaults.standard.data(forKey: "Decks.preferences") { _ = try session.call(UInt32(SD_PREFERENCES), saved) }
        let requests = try query("ui.fontRequests", projectID: project.id).array.map(\.text)
        registerFonts(requests + ["Arial", "Times New Roman", "Helvetica Neue"], session: session)
        var state = try initialState ?? JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_INSPECT)))
        if let pending=pendingHostRequests.removeValue(forKey:project.id),case .object(var fields)=state {fields["requests"]=pending["requests"];fields["warnings"]=pending["warnings"];state = .object(fields)}
        let preview = state["document"]["slides"].array.isEmpty && state["document"]["selection"]["target"]["kind"].text == "slides" ? Data() : try session.call(UInt32(SD_PREVIEW), DeckValue.object(["maxSide": .number(1200)]).data())
        let commands = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_COMMANDS)))
        return DeckSnapshot(projectID: project.id, title: project.title, state: state, png: preview, commands: commands, catalog: try query("ui.catalog", projectID: project.id))
    }
    func query(_ id: String, _ params: [String: DeckValue] = [:], projectID: UUID? = nil) throws -> DeckValue {
        let (session, _) = try context(projectID)
        return try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_QUERY), DeckValue.object(["id": .string(id), "params": .object(params)]).data()))
    }
    func media(_ action: String, id: DeckValue? = nil, ms: Double? = nil, projectID: UUID? = nil) throws -> DeckValue {
        let (session, _) = try context(projectID)
        var input: [String: DeckValue] = ["action": .string(action)]
        if let id { input["id"] = id }; if let ms { input["ms"] = .number(ms); input["from"] = .number(ms) }
        return try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_MEDIA_CONTROL), DeckValue.object(input).data()))
    }
    func audioChunk(queuedFrames: UInt64, valid: @Sendable () -> Bool, projectID: UUID? = nil) throws -> Data {
        guard valid() else { return Data(repeating: 0, count: 4800 * 2 * 4) }
        let (session, _) = try context(projectID)
        return try session.call(UInt32(SD_AUDIO_PCM), DeckValue.object(["frames": .number(4800), "rate": .number(48000), "queuedFrames": .number(Double(queuedFrames))]).data())
    }
    func show(_ action: String, from: Int? = nil, slide: Int? = nil, params: [String: DeckValue] = [:], projectID: UUID? = nil) throws -> DeckShowSnapshot {
        let (session, _) = try context(projectID)
        var input = params; input["action"] = .string(action)
        if let from { input["from"] = .number(Double(from)) }
        if let slide { input["slide"] = .number(Double(slide)) }
        let state = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_SHOW), DeckValue.object(input).data()))
        let png = try session.call(UInt32(SD_SHOW_FRAME), DeckValue.object(["maxSide": .number(1200)]).data())
        let next = state["next"] == .null ? nil : Int(state["next"].number)
        if next != nextShowSlide || action == "start" || nextShowProject != projectID {
            nextShowProject = projectID
            nextShowSlide = next
            nextShowPNG = try next.map { try session.call(UInt32(SD_PREVIEW), DeckValue.object(["slide": .number(Double($0)), "maxSide": .number(360), "edit": .bool(false)]).data()) } ?? Data()
        }
        return DeckShowSnapshot(state: state, png: png, next: nextShowPNG)
    }
    func export(format: String, options: [String: DeckValue] = [:], projectID: UUID? = nil) throws -> URL {
        let (session, _) = try context(projectID)
        let bytes = try session.call(UInt32(SD_EXPORT), DeckValue.object(["format": .string(format), "options": .object(options)]).data())
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DeckExports").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = ["png", "jpeg"].contains(format) && (options["all"]?.flag == true || options["slides"]?.array.isEmpty == false) ? "zip" : format == "outline" ? "txt" : format
        let url = dir.appendingPathComponent("Presentation").appendingPathExtension(ext)
        try bytes.write(to: url, options: .atomic)
        return url
    }
    func close(projectID: UUID? = nil) { if projectID == nil || project?.id == projectID { cacheCurrent(); session = nil; project = nil } }
    private func cacheCurrent() {
        if let session, let project { cachedSessions[project.id] = session }
        while cachedSessions.count > 5 { if let id = cachedSessions.keys.first(where: { $0 != project?.id }) { cachedSessions.removeValue(forKey: id) } else { break } }
    }
    private func cachedSession(_ id: UUID, bytes: Data, name: String) throws -> DeckSession {
        if let current = cachedSessions[id], try current.call(UInt32(SD_SAVE)) == bytes { return current }
        cachedSessions.removeValue(forKey: id)
        while cachedSessions.count > 5 { cachedSessions.removeValue(forKey: cachedSessions.keys.first!) }
        let next = try DeckSession(file: bytes, name: name); cachedSessions[id] = next; return next
    }
    private func agentSession(_ id: UUID) throws -> DeckSession {
        if project?.id == id, let session { return session }
        let url = try file(id)
        return try cachedSession(id, bytes: readBounded(url), name: url.lastPathComponent)
    }
    private func version(_ session: DeckSession) throws -> String { SHA256.hash(data: try session.call(UInt32(SD_SAVE))).map { String(format: "%02x", $0) }.joined() }
    private func agentResult(_ session: DeckSession, project: DeckProject) throws -> DeckValue {
        let state = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_INSPECT)))
        let path = Self.agentPath(project.id)
        let card = DeckValue.object(["path": .string(path), "title": .string(project.title), "slides": .number(Double(state["document"]["slides"].array.count))])
        return .object(["path": .string(path), "file": .string(Self.guestFile(project.url)), "project": .string(project.id.uuidString), "revision": .number(Double(session.revision)), "version": .string(try version(session)), "document": state,
            "card": .string("```slide-project\n" + String(decoding: try card.data(), as: UTF8.self) + "\n```")])
    }
    /// The agent's stable name for a presentation (chat cards keep working after a rename). The file
    /// itself is `guestFile`, in the shared Documents folder.
    nonisolated static let agentPrefix = "/var/senko/shared/Presentations/"
    nonisolated static func agentPath(_ id: UUID) -> String { agentPrefix + id.uuidString + "." + fileExtension }
    nonisolated static func guestFile(_ url: URL) -> String {
        let shared = AIChatViewModel.senkoSharedPersistentDir.standardizedFileURL.path + "/"
        let path = url.standardizedFileURL.path
        return path.hasPrefix(shared) ? AIChatViewModel.senkoSharedLinuxDir + "/" + path.dropFirst(shared.count) : path
    }
    func agentList() throws -> DeckValue { .array(try list().map { .object(["project": .string($0.id.uuidString), "path": .string(Self.agentPath($0.id)), "file": .string(Self.guestFile($0.url)), "title": .string($0.title)]) }) }
    func agentRead(_ id: UUID, action: String, query: String? = nil, params: DeckValue = .object([:]), filter: String? = nil, slide: Int? = nil) throws -> DeckValue {
        guard let project = try list().first(where: { $0.id == id }) else { throw DeckSession.Failure(message: "Presentation no longer exists.") }
        let current = try agentSession(id)
        if action == "tools" {
            let all = try JSONDecoder().decode(DeckValue.self, from: current.call(UInt32(SD_COMMANDS)))
            let needle = (filter ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !needle.isEmpty else { return all }
            let matched = all.array.filter { item in
                item["id"].text.lowercased().contains(needle) || item["label"].text.lowercased().contains(needle) || item["name"].text.lowercased().contains(needle)
            }
            return .array(matched)
        }
        if let query { return try JSONDecoder().decode(DeckValue.self, from: current.call(UInt32(SD_QUERY), DeckValue.object(["id": .string(query), "params": params]).data())) }
        var result = try agentResult(current, project: project)
        if let slide {
            guard slide >= 1 else { throw DeckSession.Failure(message: "Slide numbers start at 1.") }
            let slideInfo = try JSONDecoder().decode(DeckValue.self, from: current.call(UInt32(SD_QUERY), DeckValue.object(["id": .string("slide.inspect"), "params": .object(["index": .number(Double(slide - 1))])]).data()))
            if case .object(var dict) = result {
                dict["slide"] = slideInfo
                result = .object(dict)
            }
        }
        return result
    }
    /// One slide's objects (`slide.inspect` at `index`, 0 for the first) and the deck's revision and version, read in one
    /// actor call so no other writer's step can land between them (Ask Senko's `read`; Android: SlidesAskHost.readSlideAt).
    func agentReadSlide(_ id: UUID, index: Int) throws -> (slide: DeckValue, revision: UInt64, version: String) {
        let slide = try agentRead(id, action: "query", query: "slide.inspect", params: .object(["index": .number(Double(index))]))
        let head = try agentRead(id, action: "inspect")
        return (slide, UInt64(head["revision"].number), head["version"].text)
    }
    func agentCreate(_ title: String) throws -> DeckValue {
        let name = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        let next = try DeckSession(create: DeckValue.object(["title": .string(name.isEmpty ? "Untitled Presentation" : name)]).data())
        let project = try store(next.call(UInt32(SD_SAVE)), title: name.isEmpty ? "Untitled Presentation" : name); cachedSessions[project.id] = next; cacheCurrent()
        return try agentResult(next, project: project)
    }
    func agentEdit(_ id: UUID, revision: UInt64, expectedVersion: String, ops: DeckValue) throws -> DeckValue {
        guard let project = try list().first(where: { $0.id == id }) else { throw DeckSession.Failure(message: "Presentation no longer exists.") }
        let current = try agentSession(id)
        guard current.revision == revision, try version(current) == expectedVersion else { throw DeckSession.Failure(message: "stale_revision: Presentation changed. Inspect again before editing.") }
        for op in ops.array where op["id"].text == "format.font" { registerFonts([op["params"]["family"].text], session: current) }
        let prepared = try current.call(UInt32(SD_PREPARE), ops.data())
        do { try write(prepared, to: project.url, id: id) } catch { _ = try? current.call(UInt32(SD_CANCEL)); throw error }
        let committed=try JSONDecoder().decode(DeckValue.self,from:current.call(UInt32(SD_COMMIT)));if !committed["requests"].array.isEmpty || !committed["warnings"].array.isEmpty {pendingHostRequests[id] = .object(["requests":committed["requests"],"warnings":committed["warnings"]])}
        if self.project?.id == id { self.project = project }
        return try agentResult(current, project: project)
    }
    func agentPlace(_ id: UUID, revision: UInt64, expectedVersion: String, fileName: String, imageBytes: Data, slide: Int? = nil, rect: [Double]? = nil) throws -> DeckValue {
        var ops: [DeckValue] = []
        if let slide {
            guard slide >= 1 else { throw DeckSession.Failure(message: "Slide numbers start at 1.") }
            ops.append(.object(["id": .string("slide.go"), "params": .object(["index": .number(Double(slide - 1))])]))
        }
        var params: [String: DeckValue] = ["name": .string(fileName), "data": .string(imageBytes.base64EncodedString())]
        if let rect { params["rect"] = .array(rect.map { .number($0) }) }
        ops.append(.object(["id": .string("insert.picture"), "params": .object(params)]))
        return try agentEdit(id, revision: revision, expectedVersion: expectedVersion, ops: .array(ops))
    }
    /// SD_HISTORY_MARK on the deck's session: an Ask Senko request starts changing it. Returns the session's revision.
    func historyMark(projectID: UUID? = nil) throws -> UInt64 {
        let (session, _) = try context(projectID)
        _ = try session.call(UInt32(SD_HISTORY_MARK))
        return session.revision
    }

    /// SD_HISTORY_SQUASH at `revision` (the revision after Ask Senko's last change): true when the steps since the mark
    /// were merged into one "Senko edit" step. Throws the stale-revision error, changing nothing, when the deck moved on.
    /// Unlike Android's `DeckModel.historySquash`, this doesn't refresh the editor: the caller (on the main actor) runs
    /// `DeckModel.refresh()`, whose snapshot carries the revision after the squash.
    func historySquash(revision: UInt64, projectID: UUID? = nil) throws -> Bool {
        try historySquashResult(revision: revision, projectID: projectID).squashed
    }

    /// `historySquash` plus the deck's revision after it, taken from the same SD_HISTORY_SQUASH reply (the engine's
    /// `revision`), so no other writer's step can slip in between the squash and the revision Ask Senko guards its Undo by.
    func historySquashResult(revision: UInt64, projectID: UUID? = nil) throws -> (squashed: Bool, revision: UInt64) {
        let (session, _) = try context(projectID)
        let reply = try JSONDecoder().decode(DeckValue.self, from: session.call(UInt32(SD_HISTORY_SQUASH), revision: revision))
        let after = reply["revision"] == .null ? session.revision : UInt64(reply["revision"].number)
        return (reply["squashed"].flag, after)
    }
    func agentThumbnail(_ id: UUID) throws -> Data {
        let current = try agentSession(id)
        let request = try JSONDecoder().decode(DeckValue.self, from: current.call(UInt32(SD_QUERY), DeckValue.object(["id": .string("ui.fontRequests")]).data()))
        registerFonts(request.array.map(\.text), session: current)
        return try current.call(UInt32(SD_PREVIEW), DeckValue.object(["slide": .number(0), "maxSide": .number(360), "edit": .bool(false)]).data())
    }
    func agentExport(_ id: UUID, format: String, options: DeckValue = .object([:])) throws -> Data {
        let current = try agentSession(id)
        let request = try JSONDecoder().decode(DeckValue.self, from: current.call(UInt32(SD_QUERY), DeckValue.object(["id": .string("ui.fontRequests")]).data()))
        registerFonts(request.array.map(\.text) + ["Arial", "Times New Roman", "Helvetica Neue"], session: current)
        return try current.call(UInt32(SD_EXPORT), DeckValue.object(["format": .string(format), "options": options]).data())
    }
    private func registerFonts(_ families: [String], session: DeckSession) {
        var fonts = families.filter { !$0.isEmpty && !$0.hasPrefix("+") }.map { CTFontCreateWithName($0 as CFString, 18, nil) }
        let base = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        for sample in ["日本語", "中文", "한글", "العربية", "עברית", "हिन्दी", "ไทย", "🙂"] {
            fonts.append(CTFontCreateForString(base, sample as CFString, CFRange(location: 0, length: (sample as NSString).length)))
        }
        for font in fonts {
            guard let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL, !registeredFonts.contains(url),
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0, size <= 32 << 20,
                  let bytes = try? Data(contentsOf: url), (try? session.call(UInt32(SD_REGISTER_FONT), bytes)) != nil else { continue }
            registeredFonts.insert(url)
        }
    }
    private func readBounded(_ url: URL) throws -> Data {
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        var bytes = Data()
        while let block = try input.read(upToCount: 65536), !block.isEmpty {
            guard bytes.count + block.count <= 128 << 20 else { throw DeckSession.Failure(message: "Presentations must be 128 MiB or smaller.") }
            bytes.append(block)
        }
        return bytes
    }
}
