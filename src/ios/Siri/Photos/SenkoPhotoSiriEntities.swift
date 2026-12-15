import AppIntents
import Foundation
import GeoToolbox

// Senko Images in Siri's photos vocabulary: each image project in the Images library is a photo.
// Images has no albums, people, favourites or hidden items, so those parts of the schema stay out.

@AppEnum(schema: .photos.assetType)
enum SenkoPhotoAssetType: String {
    case image

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .image: "Image"
    ]
}

@AppEnum(schema: .photos.rotationDirection)
enum SenkoPhotoRotationDirection: String {
    case clockwise
    case counterclockwise

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .clockwise: "Clockwise",
        .counterclockwise: "Counterclockwise",
    ]

    var operation: ImagesOperation { self == .clockwise ? .rotate(90) : .rotate(270) }
}

/// The one-step looks Images applies without asking for settings.
@AppEnum(schema: .photos.filterType)
enum SenkoPhotoFilterType: String {
    case mono
    case invert
    case blur
    case sharpen
    case solarize
    case findEdges

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .mono: "Desaturate",
        .invert: "Invert",
        .blur: "Blur",
        .sharpen: "Sharpen",
        .solarize: "Solarize",
        .findEdges: "Find edges",
    ]

    /// The engine command, as Images' Adjust and Effects panels run it.
    var command: String {
        switch self {
        case .mono: "image.adjustments.desaturate"
        case .invert: "image.adjustments.invert"
        case .blur: "filter.blur.blur"
        case .sharpen: "filter.sharpen.sharpen"
        case .solarize: "filter.stylize.solarize"
        case .findEdges: "filter.stylize.findEdges"
        }
    }
}

@AppEntity(schema: .photos.asset)
struct SenkoPhotoEntity {
    static let defaultQuery = SenkoPhotoEntityQuery()

    let id: String
    let title: String
    let modified: Date
    let thumbnail: Data

    var creationDate: Date?
    var location: GeoToolbox.PlaceDescriptor?
    var assetType: SenkoPhotoAssetType?
    var isFavorite: Bool
    var isHidden: Bool
    var hasSuggestedEdits: Bool
    var aperture: Double?
    var exposure: Double?
    var saturation: Double?
    var warmth: Double?
    var filter: SenkoPhotoFilterType?
    var isPortraitModeEnabled: Bool?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)",
                              subtitle: "\(modified.formatted(date: .abbreviated, time: .shortened))",
                              image: thumbnail.isEmpty ? .init(systemName: "photo") : .init(data: thumbnail))
    }

    init(project: ImagesSummary) {
        id = project.id.rawValue.uuidString
        title = project.title
        modified = project.modified
        thumbnail = project.thumbnail
        // Images keeps when a project last changed, not when it was made.
        creationDate = nil
        location = nil
        assetType = .image
        isFavorite = false
        isHidden = false
        hasSuggestedEdits = false
        // A project is a stack of edits, not one setting per photo, so there is no single value to report.
        aperture = nil
        exposure = nil
        saturation = nil
        warmth = nil
        filter = nil
        isPortraitModeEnabled = nil
    }

    var projectID: ImagesProjectID? { UUID(uuidString: id).map { ImagesProjectID($0) } }
}

struct SenkoPhotoEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoPhotoEntity] {
        let all = await SenkoPhotoSiri.library()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [SenkoPhotoEntity] {
        Array(await SenkoPhotoSiri.library().prefix(50))
    }

    func entities(matching string: String) async throws -> [SenkoPhotoEntity] {
        func folded(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        let needle = folded(string.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return [] }
        return await SenkoPhotoSiri.library().filter { folded($0.title).contains(needle) }
    }
}

enum SenkoPhotoSiriError: LocalizedError {
    case missing

    var errorDescription: String? {
        switch self {
        case .missing: AppLocalized("That image is no longer in Images.")
        }
    }
}

/// The Images library and editor, as Siri's intents reach them.
enum SenkoPhotoSiri {
    /// Tools the next open of an image should start on (Crop for "crop" and "straighten").
    @MainActor private static var pendingTool: (project: ImagesProjectID, tool: ImagesTool.Inspector)?

    /// The library opening image `id` takes the tool Siri asked for: once, and only for that image.
    @MainActor
    static func takeTool(for id: ImagesProjectID) -> ImagesTool.Inspector? {
        defer { pendingTool = nil }
        return pendingTool?.project == id ? pendingTool?.tool : nil
    }

    /// Every project, newest first; empty while Senko is locked.
    static func library() async -> [SenkoPhotoEntity] {
        guard await SenkoSuiteSiriAccess.isOpen,
              let listing = try? await ImagesCoordinator.shared.list() else { return [] }
        return listing.projects.sorted { $0.modified > $1.modified }.map(SenkoPhotoEntity.init(project:))
    }

    static func entity(_ id: ImagesProjectID) async -> SenkoPhotoEntity? {
        await library().first { $0.id == id.rawValue.uuidString }
    }

    /// Shows the image in its editor through Images' own presenter, as a card or the agent's `open` does.
    @MainActor
    static func open(_ entity: SenkoPhotoEntity, tool: ImagesTool.Inspector? = nil) async throws {
        guard let id = entity.projectID else { throw SenkoPhotoSiriError.missing }
        pendingTool = tool.map { (id, $0) }
        DeepLinkCoordinator.shared.requestImageProject(await ImagesCoordinator.shared.projectURL(id))
    }

    /// One edit, as one History step, through the coordinator's single-step path (`applyDetached`): an image open
    /// in its editor shows the change at once; one that isn't is saved with it.
    static func apply(_ edit: ImagesCoordinator.DetachedEdit, to entity: SenkoPhotoEntity) async throws {
        try await SenkoSuiteSiriAccess.admit()
        guard let id = entity.projectID else { throw SenkoPhotoSiriError.missing }
        _ = try await ImagesCoordinator.shared.applyDetached(edit, to: id)
    }
}
