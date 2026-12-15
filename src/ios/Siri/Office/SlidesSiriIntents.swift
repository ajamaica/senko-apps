import AppIntents
import Foundation

// Senko Slides for Siri (App Intents `presentation` schemas). A presentation is a `.deckcraft` file in the
// Documents folder; its id is the project id that rides on the file (`DeckWorker.projectID`), so a rename keeps
// it. A slide's id is "<project id>/<DeckCraft slide id>", which survives reordering.

@AppEntity(schema: .presentation.document)
struct SenkoPresentationEntity {
    static let defaultQuery = SenkoPresentationEntityQuery()

    let id: String

    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "rectangle.on.rectangle"))
    }

    init(_ project: DeckProject) {
        id = project.id.uuidString
        name = project.title
    }

    /// The project id, or `missing` when the id isn't one.
    func projectID() throws -> UUID {
        guard let project = UUID(uuidString: id) else { throw OfficeSiriError.missing }
        return project
    }
}

struct SenkoPresentationEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoPresentationEntity] {
        let all = try await available()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [SenkoPresentationEntity] { Array(try await available().prefix(100)) }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoPresentationEntity] {
        OfficeSiriRouter.rank(try await available(), matching: string) { $0.name }
    }

    /// Newest first, as Documents › Slides lists them; nothing while App Lock is on.
    private func available() async throws -> [SenkoPresentationEntity] {
        guard await !OfficeSiriRouter.isLocked else { return [] }
        return try await DeckWorker.shared.list().map(SenkoPresentationEntity.init)
    }
}

/// Senko makes one kind of new presentation, a blank deck.
@AppEntity(schema: .presentation.template)
struct SenkoPresentationTemplateEntity {
    static let defaultQuery = SenkoPresentationTemplateEntityQuery()

    let id: String

    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

extension SenkoPresentationTemplateEntity {
    static var blank: SenkoPresentationTemplateEntity { SenkoPresentationTemplateEntity(id: "blank", name: AppLocalized("Blank")) }
}

struct SenkoPresentationTemplateEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoPresentationTemplateEntity] {
        identifiers.contains(SenkoPresentationTemplateEntity.blank.id) ? [.blank] : []
    }

    func suggestedEntities() async throws -> [SenkoPresentationTemplateEntity] { [.blank] }

    func entities(matching string: String) async throws -> [SenkoPresentationTemplateEntity] { [.blank] }
}

@AppEntity(schema: .presentation.slide)
struct SenkoSlideEntity {
    static let defaultQuery = SenkoSlideEntityQuery()

    let id: String

    var presentation: SenkoPresentationEntity
    /// 0 for the first slide, as DeckCraft counts.
    var slideIndex: Int?
    var title: String?

    var displayRepresentation: DisplayRepresentation {
        let number = (slideIndex ?? 0) + 1
        let shown = title.flatMap { $0.isEmpty ? nil : $0 } ?? AppLocalized("Slide \(number)")
        return DisplayRepresentation(title: "\(shown)", subtitle: "\(presentation.name)")
    }

    /// `slide` is one of the deck state's `document.slides`.
    init(presentation: SenkoPresentationEntity, slide: DeckValue) {
        id = presentation.id + "/" + String(Int(slide["id"].number))
        self.presentation = presentation
        slideIndex = Int(slide["index"].number)
        let text = slide["title"].text
        title = text.isEmpty ? nil : text
    }

    /// The project id and DeckCraft slide id an id holds.
    static func parts(_ id: String) -> (project: UUID, slide: Int)? {
        let pieces = id.split(separator: "/")
        guard pieces.count == 2, let project = UUID(uuidString: String(pieces[0])), let slide = Int(pieces[1]) else { return nil }
        return (project, slide)
    }

    /// DeckCraft's id for this slide.
    func slideID() throws -> Int {
        guard let parts = Self.parts(id) else { throw OfficeSiriError.missing }
        return parts.slide
    }
}

struct SenkoSlideEntityQuery: EntityStringQuery {
    /// How many presentations (the newest) are opened to suggest or search slides; the worker keeps five sessions.
    private static let searched = 5

    func entities(for identifiers: [String]) async throws -> [SenkoSlideEntity] {
        guard await !OfficeSiriRouter.isLocked else { return [] }
        let decks = try await DeckWorker.shared.list()
        var loaded: [UUID: [SenkoSlideEntity]] = [:]
        var found: [SenkoSlideEntity] = []
        for id in identifiers {
            guard let parts = SenkoSlideEntity.parts(id) else { continue }
            if loaded[parts.project] == nil, let deck = decks.first(where: { $0.id == parts.project }) {
                loaded[parts.project] = (try? await SlidesSiri.slides(of: SenkoPresentationEntity(deck))) ?? []
            }
            if let slide = loaded[parts.project]?.first(where: { $0.id == id }) { found.append(slide) }
        }
        return found
    }

    func suggestedEntities() async throws -> [SenkoSlideEntity] { await recent() }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoSlideEntity] {
        OfficeSiriRouter.rank(await recent(), matching: string) { $0.title ?? "" }
    }

    /// The slides of the newest presentations; nothing while App Lock is on.
    private func recent() async -> [SenkoSlideEntity] {
        guard await !OfficeSiriRouter.isLocked, let decks = try? await DeckWorker.shared.list() else { return [] }
        var slides: [SenkoSlideEntity] = []
        for deck in decks.prefix(Self.searched) {
            slides += (try? await SlidesSiri.slides(of: SenkoPresentationEntity(deck))) ?? []
        }
        return slides
    }
}

/// Reads and edits of a presentation for the Siri actions, the way `senko-slides` makes them (`DecksOffloadBridge`):
/// on the worker's session for the deck, at the revision and version just read, saved atomically, one undo step
/// per batch. An open Slides screen refreshes on `senkoDecksChanged`.
enum SlidesSiri {
    /// The deck's state (`SD_INSPECT`) with its revision and version.
    private static func head(_ project: UUID) async throws -> DeckValue {
        do {
            return try await DeckWorker.shared.agentRead(project, action: "inspect")
        } catch {
            throw OfficeSiriError.missing
        }
    }

    static func slides(of presentation: SenkoPresentationEntity) async throws -> [SenkoSlideEntity] {
        try await slides(of: presentation, in: head(presentation.projectID()))
    }

    private static func slides(of presentation: SenkoPresentationEntity, in result: DeckValue) -> [SenkoSlideEntity] {
        result["document"]["document"]["slides"].array.map { SenkoSlideEntity(presentation: presentation, slide: $0) }
    }

    static func command(_ id: String, _ params: [String: DeckValue] = [:]) -> DeckValue {
        .object(["id": .string(id), "params": .object(params)])
    }

    /// `slide.go`: the commands after it act on this slide. The engine takes `{index} | {id}` and resolves the
    /// id itself (DeckCraft `cmd/slide.rs`, `go`); an id survives slides moving, an index does not.
    /// `SenkoSlidesSiriEngineTests` runs this against the engine.
    static func go(_ slide: SenkoSlideEntity) throws -> DeckValue {
        command("slide.go", ["id": .number(Double(try slide.slideID()))])
    }

    /// One edit batch; returns the presentation's slides after it.
    @discardableResult
    static func edit(_ presentation: SenkoPresentationEntity, _ ops: [DeckValue]) async throws -> [SenkoSlideEntity] {
        try await OfficeSiriRouter.admit()
        let project = try presentation.projectID()
        let head = try await head(project)
        let result: DeckValue
        do {
            result = try await DeckWorker.shared.agentEdit(project, revision: UInt64(head["revision"].number),
                                                           expectedVersion: head["version"].text, ops: .array(ops))
        } catch {
            // The engine's messages are in English.
            throw OfficeSiriError.failed(nil)
        }
        await MainActor.run { NotificationCenter.default.post(name: .senkoDecksChanged, object: nil) }
        return slides(of: presentation, in: result)
    }

    /// A picture, sound or video from Siri onto `slide`, by the Insert tab's own import (`DeckWorker.importMedia`).
    static func insert(_ file: IntentFile, as command: String, on slide: SenkoSlideEntity) async throws {
        try await OfficeSiriRouter.admit()
        let project = try slide.presentation.projectID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SiriSlides-" + UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = URL(fileURLWithPath: file.filename).lastPathComponent
        let source = folder.appendingPathComponent(name.isEmpty ? "media" : name)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try file.data.write(to: source)
            let head = try await head(project)
            // The import lands on the current slide, so the deck goes to this one first (no undo step of its own).
            let at = try await DeckWorker.shared.agentEdit(project, revision: UInt64(head["revision"].number),
                                                           expectedVersion: head["version"].text, ops: .array([try go(slide)]))
            _ = try await DeckWorker.shared.importMedia(source, id: command, expected: at["revision"].number, projectID: project)
        } catch let error as OfficeSiriError {
            throw error
        } catch {
            throw OfficeSiriError.failed(nil)
        }
        await MainActor.run { NotificationCenter.default.post(name: .senkoDecksChanged, object: nil) }
    }
}

@AppIntent(schema: .presentation.create)
struct SenkoCreatePresentationIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    /// Only the blank deck exists.
    var template: SenkoPresentationTemplateEntity?

    /// As New Presentation on the Documents screen: a blank deck, then its Slides screen.
    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoPresentationEntity> {
        try OfficeSiriRouter.admit()
        let documents = OfficeDocumentsModel()
        guard let id = await documents.createPresentation(),
              let project = documents.presentations.first(where: { $0.id == id }) else {
            throw OfficeSiriError.failed(documents.errorMessage)
        }
        NotificationCenter.default.post(name: .senkoDecksChanged, object: nil)
        OfficeSiriRouter.showDeck(id)
        return .result(value: SenkoPresentationEntity(project))
    }
}

@AppIntent(schema: .presentation.open)
struct SenkoOpenPresentationIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoPresentationEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        let project = try target.projectID()
        guard DeckWorker.hasProject(project) else { throw OfficeSiriError.missing }
        OfficeSiriRouter.showDeck(project)
        return .result()
    }
}

@AppIntent(schema: .presentation.openSlide)
struct SenkoOpenSlideIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoSlideEntity

    /// Slides shows the deck and then goes to the slide, as a tap in its slide rail does
    /// (`OfficeSiriRouter.selectPendingSlide`). Nothing is read or written here, so like every other open it waits
    /// for an unlock while App Lock is on.
    @MainActor
    func perform() async throws -> some IntentResult {
        let project = try target.presentation.projectID()
        guard DeckWorker.hasProject(project) else { throw OfficeSiriError.missing }
        OfficeSiriRouter.showDeck(project, slide: try target.slideID())
        return .result()
    }
}

@AppIntent(schema: .presentation.update)
struct SenkoUpdatePresentationIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoPresentationEntity
    var name: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw $name.needsValueError() }
        let id = try target.projectID()
        guard let project = try await DeckWorker.shared.list().first(where: { $0.id == id }) else { throw OfficeSiriError.missing }
        do {
            try await DeckWorker.shared.rename(project, title: name)
        } catch {
            throw OfficeSiriError.failed(nil)
        }
        NotificationCenter.default.post(name: .senkoDecksChanged, object: nil)
        return .result()
    }
}

@AppIntent(schema: .presentation.createSlide)
struct SenkoCreateSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var presentation: SenkoPresentationEntity
    /// A layout's name in the deck, or a kind DeckCraft knows ("title", "blank", "two content"…).
    var slideLayout: String?

    /// A new slide after the last one. A layout the deck doesn't have gets the layout New Slide picks itself.
    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoSlideEntity> {
        let before = try await SlidesSiri.slides(of: presentation)
        let params: [String: DeckValue] = ["at": .number(Double(before.count))]
        let after: [SenkoSlideEntity]
        if let layout = slideLayout?.trimmingCharacters(in: .whitespacesAndNewlines), !layout.isEmpty {
            do {
                after = try await SlidesSiri.edit(presentation, [SlidesSiri.command("slide.new", params.merging(["layout": .string(layout)]) { $1 })])
            } catch OfficeSiriError.failed {
                after = try await SlidesSiri.edit(presentation, [SlidesSiri.command("slide.new", params)])
            }
        } else {
            after = try await SlidesSiri.edit(presentation, [SlidesSiri.command("slide.new", params)])
        }
        let known = Set(before.map(\.id))
        guard let added = after.first(where: { !known.contains($0.id) }) else { throw OfficeSiriError.failed(nil) }
        return .result(value: added)
    }
}

@AppIntent(schema: .presentation.deleteSlide)
struct SenkoDeleteSlideIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoSlideEntity]

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        // One batch per presentation, so its slides go together or not at all.
        var order: [String] = []
        var groups: [String: (presentation: SenkoPresentationEntity, slides: [DeckValue])] = [:]
        for slide in entities {
            if groups[slide.presentation.id] == nil {
                order.append(slide.presentation.id)
                groups[slide.presentation.id] = (slide.presentation, [])
            }
            let slideID = try slide.slideID()
            groups[slide.presentation.id]?.slides.append(.number(Double(slideID)))
        }
        for id in order {
            guard let project = try groups[id]?.presentation.projectID(), DeckWorker.hasProject(project) else { throw OfficeSiriError.missing }
        }
        try await requestConfirmation()
        // After the prompt each batch checks App Lock and reads the deck again (`SlidesSiri.edit`), and only the
        // slides still in it are deleted: one removed meanwhile is simply gone already.
        for id in order {
            guard let group = groups[id] else { continue }
            let present = Set(try await SlidesSiri.slides(of: group.presentation).map(\.id))
            let ids = try entities.filter { $0.presentation.id == id && present.contains($0.id) }.map { DeckValue.number(Double(try $0.slideID())) }
            guard !ids.isEmpty else { continue }
            // `slide.delete {ids}` removes exactly these slides: the engine reads `ids` before the selection, and
            // fails with "no such slide" if none resolves rather than falling back to the current slide
            // (`SenkoSlidesSiriEngineTests` deletes a slide that is not the selected one).
            try await SlidesSiri.edit(group.presentation, [SlidesSiri.command("slide.delete", ["ids": .array(ids)])])
        }
        return .result()
    }
}

@AppIntent(schema: .presentation.setSlideTitle)
struct SenkoSetSlideTitleIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoSlideEntity
    var title: String

    /// The text of the slide's title placeholder (`ui.outline` names it); a slide whose layout has none is refused.
    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        let project = try target.presentation.projectID()
        let slide = try target.slideID()
        let outline: DeckValue
        do {
            outline = try await DeckWorker.shared.agentRead(project, action: "query", query: "ui.outline")
        } catch {
            throw OfficeSiriError.missing
        }
        guard let entry = outline.array.first(where: { Int($0["id"].number) == slide }) else { throw OfficeSiriError.missing }
        guard let placeholder = entry["items"].array.first(where: { $0["title"].flag }) else { throw OfficeSiriError.noSlideTitle }
        try await SlidesSiri.edit(target.presentation, [
            try SlidesSiri.go(target),
            SlidesSiri.command("text.set", ["id": placeholder["id"], "text": .string(title)]),
        ])
        return .result()
    }
}

@AppIntent(schema: .presentation.addTextBoxToSlide)
struct SenkoAddTextBoxToSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var text: String
    var target: SenkoSlideEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try await SlidesSiri.edit(target.presentation, [try SlidesSiri.go(target), SlidesSiri.command("insert.textBox", ["text": .string(text)])])
        return .result()
    }
}

@AppIntent(schema: .presentation.addCommentToSlide)
struct SenkoAddCommentToSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var comment: String?
    var target: SenkoSlideEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let comment, !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw $comment.needsValueError() }
        try await SlidesSiri.edit(target.presentation, [try SlidesSiri.go(target), SlidesSiri.command("comment.add", ["text": .string(comment)])])
        return .result()
    }
}

@AppIntent(schema: .presentation.addImageToSlide)
struct SenkoAddImageToSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var image: IntentFile
    var target: SenkoSlideEntity

    func perform() async throws -> some IntentResult {
        try await SlidesSiri.insert(image, as: "insert.picture", on: target)
        return .result()
    }
}

@AppIntent(schema: .presentation.addAudioToSlide)
struct SenkoAddAudioToSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var audio: IntentFile
    var target: SenkoSlideEntity

    func perform() async throws -> some IntentResult {
        try await SlidesSiri.insert(audio, as: "insert.audio", on: target)
        return .result()
    }
}

@AppIntent(schema: .presentation.addVideoToSlide)
struct SenkoAddVideoToSlideIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var video: IntentFile
    var target: SenkoSlideEntity

    func perform() async throws -> some IntentResult {
        try await SlidesSiri.insert(video, as: "insert.video", on: target)
        return .result()
    }
}
