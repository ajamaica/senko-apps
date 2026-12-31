import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A staged preview's pixels; MainActor turns them into a CGImage.
struct ImagesStagedFrame: Sendable {
    let rgba: Data
    let width: Int
    let height: Int
}

/// The sole owner of native sessions and project writes. Actor methods deliberately
/// contain no suspension points during engine/storage transactions. MainActor never
/// receives PhotoCraftSession or its Output. Future assistant transport must use
/// this coordinator, with permission checks before calling apply(expected:).
actor ImagesCoordinator {
    static let shared = ImagesCoordinator(store: ImagesStore.applicationStore())
    private let store: ImagesStore
    private struct Live {
        let engine: PhotoCraftSession
        let identity: UUID
        var title: String
        var savedRevision: UInt64?
        var owners: Set<UUID>
        var agentRevision: UInt64?
        var snapshot: ImagesSnapshot?
        var diskFingerprint: String?
    }
    private var sessions: [ImagesProjectID: Live] = [:]
    private var observers: [ImagesProjectID: [UUID: AsyncStream<ImagesSnapshot>.Continuation]] = [:]
    init(store: ImagesStore) { self.store = store }

    func list() throws -> ImagesLibraryListing { try store.list() }

    func importPNG(from url: URL, owner: UUID) throws -> ImagesSnapshot {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try importPNG(ImagesStore.readSource(url), title: url.deletingPathExtension().lastPathComponent, owner: owner)
    }

    func importPNG(_ bytes: Data, title: String, owner: UUID) throws -> ImagesSnapshot {
        let id = ImagesProjectID()
        let engine = try PhotoCraftSession(bytes: bytes)
        sessions[id] = Live(engine: engine, identity: UUID(), title: try ImagesStore.title(title), owners: [owner])
        do {
            _ = try save(project: id)
            return try snapshot(id)
        } catch {
            sessions.removeValue(forKey: id)
            throw error
        }
    }

    func open(_ id: ImagesProjectID, owner: UUID) throws -> ImagesSnapshot {
        if sessions[id] != nil {
            sessions[id]!.owners.insert(owner)
            return try snapshot(id)
        }
        let record = try store.load(id)
        let engine = try PhotoCraftSession(bytes: record.native, native: true)
        sessions[id] = Live(engine: engine, identity: UUID(), title: record.title, savedRevision: 1, owners: [owner])
        sessions[id]?.diskFingerprint = ImagesStore.fingerprint(record.native)
        do { return try snapshot(id) }
        catch { sessions.removeValue(forKey: id); throw error }
    }

    func current(_ id: ImagesProjectID) throws -> ImagesSnapshot { try snapshot(id) }

    func updates(_ id: ImagesProjectID) -> AsyncStream<ImagesSnapshot> {
        let token = UUID()
        let (stream, continuation) = AsyncStream<ImagesSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(1))
        observers[id, default: [:]][token] = continuation
        if let snapshot = sessions[id]?.snapshot { continuation.yield(snapshot) }
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeObserver(project: id, token: token) }
        }
        return stream
    }
    private func removeObserver(project: ImagesProjectID, token: UUID) { observers[project]?[token] = nil }

    func create(title: String, width: Int, height: Int, background: String = "transparent", owner: UUID) throws -> ImagesSnapshot {
        let title = try ImagesStore.title(title)
        let params: [String: ImagesJSON] = ["name":.string(title), "width":.number(Double(width)), "height":.number(Double(height)), "background":.string(background)]
        let engine = try PhotoCraftSession(createJSON: JSONEncoder().encode(params))
        let id = ImagesProjectID()
        sessions[id] = Live(engine:engine, identity:UUID(), title:title, owners:[owner])
        do { _ = try save(project:id); return try snapshot(id) }
        catch { sessions[id] = nil; throw error }
    }

    func importFile(from url: URL, owner: UUID) throws -> ImagesSnapshot {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let image = try ImagesImportedImage.decode(ImagesStore.readSource(url), name:url.lastPathComponent)
        return try importImage(image, owner:owner)
    }
    func importPickedFile(from url: URL, owner: UUID) throws -> ImagesSnapshot {
        try importImage(ImagesImportedImage.readPickedFile(url), owner:owner)
    }
    func importImage(_ image: ImagesImportedImage, owner: UUID) throws -> ImagesSnapshot {
        let engine = try PhotoCraftSession(file:image.bytes, name:image.name)
        let id = ImagesProjectID()
        // Saved projects and the ones open and not yet saved under a name of their own.
        let taken = ((try? store.list().projects.map(\.title)) ?? []) + sessions.values.map(\.title)
        let title = ImagesStore.uniqueTitle(try ImagesStore.title((image.name as NSString).deletingPathExtension), taken: taken)
        sessions[id] = Live(engine:engine, identity:UUID(), title:title, owners:[owner])
        do { _ = try save(project:id); return try snapshot(id) }
        catch { sessions[id] = nil; throw error }
    }

    func placeImage(_ image: ImagesImportedImage, expected: ImagesVersion) throws -> ImagesSnapshot {
        let live = try live(expected:expected)
        _ = try live.engine.place(file:image.bytes, name:image.name, expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        return try snapshot(expected.project, refresh:true)
    }
    func placeImage(from url: URL, expected: ImagesVersion) throws -> ImagesSnapshot {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let image = try ImagesImportedImage.decode(ImagesStore.readSource(url), name:url.lastPathComponent)
        return try placeImage(image, expected:expected)
    }
    func placePickedFile(from url: URL, expected: ImagesVersion) throws -> ImagesSnapshot {
        try placeImage(ImagesImportedImage.readPickedFile(url), expected:expected)
    }

    private func live(expected: ImagesVersion) throws -> Live {
        guard let live = sessions[expected.project], live.identity == expected.session else { throw ImagesFailure.stale }
        return live
    }
    func apply(_ operation: ImagesOperation, expected: ImagesVersion) throws -> ImagesSnapshot {
        let live = try live(expected:expected)
        _ = try live.engine.apply(json:operation.json, expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        return try snapshot(expected.project, refresh:true)
    }
    func run(_ command: ImagesCommandRequest, expected: ImagesVersion) throws -> ImagesSnapshot {
        let live = try live(expected:expected)
        _ = try live.engine.run(json:JSONEncoder().encode(command), expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        return try snapshot(expected.project, refresh:true)
    }
    /// Runs a read-only command (`document.sampleColor`'s `[r,g,b,a]`) for its result. The engine answers it
    /// without a new revision (`READ_ONLY_COMMANDS`), so the snapshot, history and saved state stay as they are.
    /// With a floating selection up the engine drops it first, an edit with a new revision: then the refreshed
    /// snapshot comes back too.
    func read(_ command: ImagesCommandRequest, expected: ImagesVersion) throws -> (result: ImagesJSON, changed: ImagesSnapshot?) {
        let live = try live(expected:expected)
        let output = try live.engine.run(json:JSONEncoder().encode(command), expectedRevision:expected.revision)
        let result: ImagesJSON = output.bytes.isEmpty ? .null : try JSONDecoder().decode(ImagesJSON.self, from:output.bytes)
        guard output.revision != expected.revision else { return (result, nil) }
        sessions[expected.project]?.snapshot = nil
        return (result, try snapshot(expected.project, refresh:true))
    }
    /// A host command run for its answer (Ask Senko's `senko.history.mark`, `.squash` and `.unmark`), through the same
    /// run path as any other command. The snapshot is always refreshed: a squash with no net change puts the marked
    /// History (and its redo steps) back without a new revision.
    func runResult(_ command: ImagesCommandRequest, expected: ImagesVersion) throws -> (result: ImagesJSON, snapshot: ImagesSnapshot) {
        let live = try live(expected:expected)
        let output = try live.engine.run(json:JSONEncoder().encode(command), expectedRevision:expected.revision)
        let result: ImagesJSON = output.bytes.isEmpty ? .null : try JSONDecoder().decode(ImagesJSON.self, from:output.bytes)
        sessions[expected.project]?.snapshot = nil
        return (result, try snapshot(expected.project, refresh:true))
    }
    /// Ask Senko's live batch (SI_EDIT): `commands` applied all or nothing at `expected` as one "Senko Edit" step, checked
    /// by the engine's agent policy. Refused stale when the image moved on since `expected`. Not the chat agent's path
    /// (`agentEdit`): it writes no file and sets no `agentRevision`, so the editor's "Updated by Senko" banner stays down.
    func edit(_ commands: [ImagesCommandRequest], expected: ImagesVersion) throws -> ImagesSnapshot {
        let live = try live(expected:expected)
        _ = try live.engine.edit(json:JSONEncoder().encode(commands), expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        return try snapshot(expected.project, refresh:true)
    }
    /// `edit`, with what each command answered (the box a selection found, a sampled color), in order.
    func editResults(_ commands: [ImagesCommandRequest], expected: ImagesVersion) throws -> (results: [ImagesJSON], snapshot: ImagesSnapshot) {
        let live = try live(expected:expected)
        let output = try live.engine.edit(json:JSONEncoder().encode(commands), expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        var results: [ImagesJSON] = []
        if case .object(let answer)? = try? JSONDecoder().decode(ImagesJSON.self, from:output.bytes),
           case .array(let list)? = answer["results"] { results = list }
        return (results, try snapshot(expected.project, refresh:true))
    }
    /// The RGBA frame of `steps` ([{id, params}]) staged on a private copy at `expected`: a live preview (Move's drag,
    /// a pending transform). Nothing is committed; the revision, history and snapshot stay as they are.
    func stagePreview(_ steps: [[String: ImagesJSON]], expected: ImagesVersion) throws -> ImagesStagedFrame {
        let live = try live(expected:expected)
        guard let json = try JSONSerialization.jsonObject(with:JSONEncoder().encode(steps)) as? [[String: Any]] else { throw ImagesFailure.corrupt }
        let output = try live.engine.stagePreview(json, revision:expected.revision)
        return ImagesStagedFrame(rgba:output.bytes, width:Int(output.width), height:Int(output.height))
    }
    /// One layer's thumbnail (RGBA, at most `size` on its long side, aspect kept) at `expected`. A read: the revision,
    /// history and saved state stay as they are. A revision that moved on since the request is stale.
    func layerThumbnail(_ layer: UInt64, size: Int, expected: ImagesVersion) throws -> ImagesStagedFrame {
        let live = try live(expected:expected)
        let output = try live.engine.layerThumbnail(layer:layer, size:size)
        guard output.revision == expected.revision else { throw ImagesFailure.stale }
        return ImagesStagedFrame(rgba:output.bytes, width:Int(output.width), height:Int(output.height))
    }
    /// `layerThumbnail` with `steps` applied to the small copy (Adjust's look tiles). A read; stale as `layerThumbnail`.
    func layerPreview(_ layer: UInt64, size: Int, steps: [ImagesCommandRequest], expected: ImagesVersion) throws -> ImagesStagedFrame {
        let live = try live(expected:expected)
        let output = try live.engine.layerPreview(layer:layer, size:size, steps:JSONEncoder().encode(steps))
        guard output.revision == expected.revision else { throw ImagesFailure.stale }
        return ImagesStagedFrame(rgba:output.bytes, width:Int(output.width), height:Int(output.height))
    }
    /// `steps` committed all or nothing at `expected` as one History step labelled `label` (Adjust's "Adjust"). Not
    /// Ask's batch (`edit`): no agent policy, no "Senko Edit" label, Ask's mark untouched. Stale when the image moved on.
    func commit(_ steps: [ImagesCommandRequest], label: String, expected: ImagesVersion) throws -> ImagesSnapshot {
        let live = try live(expected:expected)
        _ = try live.engine.commitSteps(label:label, steps:JSONEncoder().encode(steps), expectedRevision:expected.revision)
        sessions[expected.project]?.snapshot = nil
        return try snapshot(expected.project, refresh:true)
    }
    func commands(_ id: ImagesProjectID) throws -> [ImagesRegisteredCommand] {
        guard let live = sessions[id] else { throw ImagesFailure.notOpen }
        return try JSONDecoder().decode([ImagesRegisteredCommand].self, from:live.engine.commands().bytes)
    }
    func inspect(_ id: ImagesProjectID) throws -> ImagesDocument {
        if let live = sessions[id] { return try JSONDecoder().decode(ImagesDocument.self, from:live.engine.inspect().bytes) }
        let engine = try PhotoCraftSession(bytes:store.load(id).native, native:true)
        defer { try? engine.close() }
        return try JSONDecoder().decode(ImagesDocument.self, from:engine.inspect().bytes)
    }
    func projectID(for url: URL) throws -> ImagesProjectID { try store.projectID(for:url) }
    func projectURL(_ id: ImagesProjectID) -> URL { store.projectURL(id) }
    func agentVersion(_ id: ImagesProjectID) throws -> String {
        if let live = sessions[id] {
            return "live:\(live.identity.uuidString):\(try snapshot(id).version.revision)"
        }
        return "file:" + ImagesStore.fingerprint(try store.load(id).native)
    }
    func inspectJSON(_ id: ImagesProjectID, contents: [[Int]]? = nil) throws -> Data {
        let paths = try contents.map { try JSONEncoder().encode($0) }
        let bytes: Data
        let version: String
        if let live = sessions[id] {
            bytes = try (paths.map { try live.engine.inspectContents(json:$0) } ?? live.engine.inspect()).bytes
            version = try agentVersion(id)
        }
        else {
            let native = try store.load(id).native
            let engine = try PhotoCraftSession(bytes:native, native:true)
            defer { try? engine.close() }
            bytes = try (paths.map { try engine.inspectContents(json:$0) } ?? engine.inspect()).bytes
            version = "file:" + ImagesStore.fingerprint(native)
        }
        var document = Self.agentDocument(try JSONSerialization.jsonObject(with:bytes) as! [String:Any])
        document["version"] = version
        return try JSONSerialization.data(withJSONObject:document, options:[.sortedKeys])
    }
    /// Canvas-only inspect keys (UI overlays) kept out of agent context: outlines can reach ~300 KB.
    static let canvasOnlyInspectKeys = ["selectionOutline", "layerBounds"]
    static func agentDocument(_ document: [String:Any]) -> [String:Any] {
        document.filter { !canvasOnlyInspectKeys.contains($0.key) }
    }
    func commandJSON(_ id: ImagesProjectID) throws -> Data {
        if let live = sessions[id] { return try live.engine.commands().bytes }
        let engine = try PhotoCraftSession(bytes:store.load(id).native, native:true)
        defer { try? engine.close() }
        return try engine.commands().bytes
    }
    func agentEdit(_ id: ImagesProjectID, revision: UInt64, commands: [ImagesCommandRequest], version: String? = nil) throws -> ImagesSnapshot {
        try agentMutation(id, revision:revision, version:version) { engine in
            try engine.prepareEdit(json:JSONEncoder().encode(commands), expectedRevision:revision)
        }
    }
    func agentPlace(_ id: ImagesProjectID, revision: UInt64, from url: URL, version: String? = nil) throws -> ImagesSnapshot {
        let image = try ImagesImportedImage.decode(ImagesStore.readSource(url), name:url.lastPathComponent)
        return try agentMutation(id, revision:revision, version:version) { engine in
            try engine.place(file:image.bytes, name:image.name, expectedRevision:revision, prepared:true)
        }
    }
    private func agentMutation(_ id: ImagesProjectID, revision: UInt64, version: String?, prepare: (PhotoCraftSession) throws -> PhotoCraftSession.Output) throws -> ImagesSnapshot {
        if let version { guard version == (try agentVersion(id)) else { throw ImagesFailure.stale } }
        let wasOpen = sessions[id] != nil
        let owner = UUID()
        let before = try open(id, owner:owner)
        defer { try? close(id, owner:owner, saving:false) }
        guard before.version.revision == revision else { throw ImagesFailure.stale }
        guard var live = sessions[id] else { throw ImagesFailure.notOpen }
        if !wasOpen, let version {
            guard version == "file:" + (live.diskFingerprint ?? "") else { throw ImagesFailure.stale }
        }
        let prepared = try prepare(live.engine)
        defer { try? live.engine.cancelEdit() }
        if let fingerprint = live.diskFingerprint {
            guard ImagesStore.fingerprint(try store.load(id).native) == fingerprint else { throw ImagesFailure.stale }
        }
        try store.write(.init(id:id, title:live.title, modified:Date(), native:prepared.bytes, thumbnail:Data()))
        let committed = try live.engine.commitEdit(expectedRevision:revision)
        live.savedRevision = committed.revision
        live.diskFingerprint = ImagesStore.fingerprint(prepared.bytes)
        live.agentRevision = committed.revision
        live.snapshot = nil
        sessions[id] = live
        let result = try snapshot(id, refresh:true)
        if let thumbnail = try? Self.thumbnail(live.engine.projectPreview()) {
            try? store.cache(.init(id:id, title:live.title, modified:Date(), native:prepared.bytes, thumbnail:thumbnail))
        }
        return result
    }
    enum DetachedEdit: Sendable { case operation(ImagesOperation), command(ImagesCommandRequest) }
    /// One edit from outside any editor (Siri's rotate and filter, SenkoPhotoSiri), as one History step. No suspension
    /// between open and close, so whether an editor has the image can't change midway: an image open in an editor shows
    /// the step and keeps its own save state; one opened only for this is saved, and the edit fails when the save does.
    /// The lease taken here is always let go, or the project would stay "busy" until relaunch.
    func applyDetached(_ edit: DetachedEdit, to id: ImagesProjectID) throws -> ImagesSnapshot {
        let wasOpen = sessions[id] != nil
        let owner = UUID()
        let before = try open(id, owner:owner)
        defer {
            do { try close(id, owner:owner, saving:false) }
            catch {
                if wasOpen { sessions[id]?.owners.remove(owner) }
                else {
                    sessions[id] = nil
                    observers.removeValue(forKey:id)?.values.forEach { $0.finish() }
                }
            }
        }
        let result: ImagesSnapshot
        switch edit {
        case .operation(let operation): result = try apply(operation, expected:before.version)
        case .command(let command): result = try run(command, expected:before.version)
        }
        if !wasOpen { _ = try save(project:id) }
        return result
    }
    func export(_ id: ImagesProjectID, format: String) throws -> PhotoCraftSession.Export {
        if let live = sessions[id] { return try live.engine.export(format:format) }
        let engine = try PhotoCraftSession(bytes:store.load(id).native, native:true)
        defer { try? engine.close() }
        return try engine.export(format:format)
    }

    func save(expected: ImagesVersion) throws -> ImagesSaveReceipt {
        guard let live = sessions[expected.project], live.identity == expected.session,
              try snapshot(expected.project).version.revision == expected.revision else { throw ImagesFailure.stale }
        return try save(project: expected.project)
    }
    private func save(project id: ImagesProjectID) throws -> ImagesSaveReceipt {
        guard var live = sessions[id] else { throw ImagesFailure.notOpen }
        let native = try live.engine.saveNative()
        if let fingerprint = live.diskFingerprint {
            guard ImagesStore.fingerprint(try store.load(id).native) == fingerprint else { throw ImagesFailure.stale }
        }
        let preview = try snapshot(id)
        let thumbnail = try Self.thumbnail(live.engine.projectPreview())
        try store.write(.init(id: id, title: live.title, modified: Date(), native: native.bytes, thumbnail: thumbnail))
        live.savedRevision = native.revision
        live.diskFingerprint = ImagesStore.fingerprint(native.bytes)
        let saved = ImagesSnapshot(version: preview.version, title: live.title, width: preview.width, height: preview.height,
                                   rgba: preview.rgba, savedRevision: native.revision, canUndo: preview.canUndo, canRedo: preview.canRedo, document:preview.document, agentRevision:preview.agentRevision)
        live.snapshot = saved
        sessions[id] = live
        observers[id]?.values.forEach { $0.yield(saved) }
        return ImagesSaveReceipt(version: saved.version)
    }

    func rename(_ id: ImagesProjectID, title: String) throws {
        let title = try ImagesStore.title(title)
        let current: ImagesSnapshot?
        if sessions[id] == nil { current = nil } else { current = try snapshot(id) }
        var record = try store.load(id)
        record.title = title
        record.modified = Date()
        try store.cache(record)
        if let current {
            let renamed = ImagesSnapshot(version: current.version, title: title, width: current.width, height: current.height,
                                         rgba: current.rgba, savedRevision: current.savedRevision, canUndo: current.canUndo, canRedo: current.canRedo, document:current.document, agentRevision:current.agentRevision)
            sessions[id]!.title = title
            sessions[id]!.snapshot = renamed
            observers[id]?.values.forEach { $0.yield(renamed) }
        }
    }

    /// Copies the project as it was last saved; the copy's title.
    func duplicate(_ id: ImagesProjectID) throws -> String {
        try store.load(store.duplicate(id)).title
    }

    /// The saved project's size on disk, in bytes.
    nonisolated func fileSize(_ id: ImagesProjectID) -> Int? {
        try? store.projectURL(id).resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    func delete(_ id: ImagesProjectID) throws {
        guard sessions[id] == nil else { throw ImagesFailure.busy }
        try store.delete(id)
    }

    func exportPNG(_ id: ImagesProjectID) throws -> Data {
        if let live = sessions[id] { return try live.engine.exportPNG().bytes }
        let record = try store.load(id)
        let engine = try PhotoCraftSession(bytes: record.native, native: true)
        defer { try? engine.close() }
        return try engine.exportPNG().bytes
    }

    /// Explicit close only: rotation, inspector and share-sheet changes never release.
    /// A failed save keeps the owner and its live session available for retry.
    func close(_ id: ImagesProjectID, owner: UUID, saving: Bool = true) throws {
        guard var live = sessions[id], live.owners.contains(owner) else { return }
        if saving { _ = try save(project: id); live = sessions[id]! }
        live.owners.remove(owner)
        if live.owners.isEmpty {
            try live.engine.close()
            sessions[id] = nil
            observers.removeValue(forKey: id)?.values.forEach { $0.finish() }
        } else { sessions[id] = live }
    }

    /// Window destruction is distinct from geometry/sheet changes. If persistence
    /// fails, keep the live edits recoverable by reopening, but remove the dead lease.
    func detach(_ id: ImagesProjectID, owner: UUID) {
        do { try close(id, owner: owner) }
        catch { sessions[id]?.owners.remove(owner) }
    }

    private func snapshot(_ id: ImagesProjectID, refresh: Bool = false) throws -> ImagesSnapshot {
        guard var live = sessions[id] else { throw ImagesFailure.notOpen }
        if !refresh, let cached = live.snapshot { return cached }
        let output = try live.engine.preview()
        let document = try JSONDecoder().decode(ImagesDocument.self, from:live.engine.inspect().bytes)
        let snapshot = ImagesSnapshot(version: .init(project: id, session: live.identity, revision: output.revision),
                                      title: live.title, width: Int(output.width), height: Int(output.height),
                                      rgba: output.bytes, savedRevision: live.savedRevision,
                                      canUndo:document.canUndo, canRedo:document.canRedo, document:document, agentRevision:live.agentRevision)
        live.snapshot = snapshot
        sessions[id] = live
        observers[id]?.values.forEach { $0.yield(snapshot) }
        return snapshot
    }

    private static func thumbnail(_ output: PhotoCraftSession.Output) throws -> Data {
        guard let image = ImagesRaster.cgImage(bytes: output.bytes, width: Int(output.width), height: Int(output.height)) else {
            throw ImagesFailure.corrupt
        }
        let scale = min(1, 160 / Double(max(output.width, output.height)))
        let width = max(1, Int(Double(output.width) * scale)), height = max(1, Int(Double(output.height) * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ImagesFailure.storage("Couldn’t create a thumbnail.")
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        let data = NSMutableData()
        guard let small = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw ImagesFailure.corrupt
        }
        CGImageDestinationAddImage(destination, small, nil)
        guard CGImageDestinationFinalize(destination) else { throw ImagesFailure.corrupt }
        return data as Data
    }
}

enum ImagesRaster {
    static func cgImage(bytes: Data, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0, width <= Int.max / 4 / height,
              bytes.count == width * height * 4, let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
