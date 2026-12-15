import AppIntents
import Foundation

// Senko Sheets for Siri (App Intents `spreadsheet` schemas). A spreadsheet is a file of the Sheets tab, directly
// in the Documents folder; its id is its file name there. A sheet's id is "<file name>/<sheet name>": a file
// name never holds a slash, and a workbook's sheet names are unique.

@AppEntity(schema: .spreadsheet.document)
struct SenkoSpreadsheetEntity {
    static let defaultQuery = SenkoSpreadsheetEntityQuery()

    let id: String

    var name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "tablecells"))
    }

    init(_ url: URL) {
        id = url.lastPathComponent
        name = url.deletingPathExtension().lastPathComponent
    }

    /// The spreadsheet's file, or `missing` when it was renamed or deleted since Siri resolved it.
    func fileURL() throws -> URL {
        let url = OfficeEnvironment.documentsURL.appendingPathComponent(id)
        guard !id.contains("/"), DocumentStore.Kind.of(url) == .spreadsheets,
              FileManager.default.fileExists(atPath: url.path) else { throw OfficeSiriError.missing }
        return url
    }
}

struct SenkoSpreadsheetEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoSpreadsheetEntity] {
        let all = try available()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoSpreadsheetEntity] { Array(try available().prefix(100)) }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoSpreadsheetEntity] {
        OfficeSiriRouter.rank(try available(), matching: string) { $0.name }
    }

    /// Newest first, as Documents › Sheets lists them; nothing while App Lock is on.
    @MainActor
    private func available() throws -> [SenkoSpreadsheetEntity] {
        guard !OfficeSiriRouter.isLocked else { return [] }
        return try OfficeEnvironment.store.list(.spreadsheets).map { SenkoSpreadsheetEntity($0.url) }
    }
}

/// Senko makes one kind of new spreadsheet, a blank workbook.
@AppEntity(schema: .spreadsheet.template)
struct SenkoSpreadsheetTemplateEntity {
    static let defaultQuery = SenkoSpreadsheetTemplateEntityQuery()

    let id: String

    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

extension SenkoSpreadsheetTemplateEntity {
    static var blank: SenkoSpreadsheetTemplateEntity { SenkoSpreadsheetTemplateEntity(id: "blank", name: AppLocalized("Blank")) }
}

struct SenkoSpreadsheetTemplateEntityQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [SenkoSpreadsheetTemplateEntity] {
        identifiers.contains(SenkoSpreadsheetTemplateEntity.blank.id) ? [.blank] : []
    }

    func suggestedEntities() async throws -> [SenkoSpreadsheetTemplateEntity] { [.blank] }

    func entities(matching string: String) async throws -> [SenkoSpreadsheetTemplateEntity] { [.blank] }
}

@AppEntity(schema: .spreadsheet.sheet)
struct SenkoSheetEntity {
    static let defaultQuery = SenkoSheetEntityQuery()

    let id: String

    var name: String
    /// The sheet's place in tab order, 0 for the first (hidden sheets count).
    var sheetIndex: Int
    var spreadsheet: SenkoSpreadsheetEntity

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(spreadsheet.name)", image: .init(systemName: "tablecells"))
    }

    init(spreadsheet: SenkoSpreadsheetEntity, name: String, index: Int) {
        id = spreadsheet.id + "/" + name
        self.name = name
        sheetIndex = index
        self.spreadsheet = spreadsheet
    }

    /// The file name and sheet name an id holds.
    static func parts(_ id: String) -> (file: String, sheet: String)? {
        guard let slash = id.firstIndex(of: "/") else { return nil }
        return (String(id[..<slash]), String(id[id.index(after: slash)...]))
    }
}

struct SenkoSheetEntityQuery: EntityStringQuery {
    /// How many spreadsheets (the newest) are opened to suggest or search sheets: each is a whole workbook read.
    private static let searched = 5

    @MainActor
    func entities(for identifiers: [String]) async throws -> [SenkoSheetEntity] {
        guard !OfficeSiriRouter.isLocked else { return [] }
        var loaded: [String: [SenkoSheetEntity]] = [:]
        var found: [SenkoSheetEntity] = []
        for id in identifiers {
            guard let parts = SenkoSheetEntity.parts(id) else { continue }
            if loaded[parts.file] == nil {
                let url = OfficeEnvironment.documentsURL.appendingPathComponent(parts.file)
                loaded[parts.file] = (try? await SheetsSiri.sheets(of: SenkoSpreadsheetEntity(url))) ?? []
            }
            if let sheet = loaded[parts.file]?.first(where: { $0.id == id }) { found.append(sheet) }
        }
        return found
    }

    @MainActor
    func suggestedEntities() async throws -> [SenkoSheetEntity] { await recent() }

    @MainActor
    func entities(matching string: String) async throws -> [SenkoSheetEntity] {
        OfficeSiriRouter.rank(await recent(), matching: string) { $0.name }
    }

    /// The visible sheets of the newest spreadsheets; nothing while App Lock is on.
    @MainActor
    private func recent() async -> [SenkoSheetEntity] {
        guard !OfficeSiriRouter.isLocked, let files = try? OfficeEnvironment.store.list(.spreadsheets) else { return [] }
        var sheets: [SenkoSheetEntity] = []
        for file in files.prefix(Self.searched) {
            sheets += (try? await SheetsSiri.sheets(of: SenkoSpreadsheetEntity(file.url), visibleOnly: true)) ?? []
        }
        return sheets
    }
}

/// Reads and edits of a workbook for the Siri actions, by `senko-sheets`' own rules (`SheetsCommand`): through the
/// Sheets screen's session when the file is open there, else headless with the file's claim held.
@MainActor
enum SheetsSiri {
    private static var environment: SheetsCommandEnvironment { SheetsOffloadBridge.environment(stdin: nil, sessionId: nil) }

    static func sheets(of spreadsheet: SenkoSpreadsheetEntity, visibleOnly: Bool = false) async throws -> [SenkoSheetEntity] {
        let url = try spreadsheet.fileURL()
        let list: SheetList
        do {
            if let open = OfficeOpenDocuments.sheetModel(for: url) {
                list = try await open.agentStep { engine, _ in try await engine.sheets() }
            } else {
                list = try await SheetsCommand.headless(url, env: environment) { engine, _ in try await engine.sheets() }
            }
        } catch {
            throw OfficeSiriError.failed(nil)
        }
        return list.sheets.enumerated().compactMap { index, sheet in
            visibleOnly && sheet.visibility != .visible ? nil : SenkoSheetEntity(spreadsheet: spreadsheet, name: sheet.name, index: index)
        }
    }

    /// One `senko-sheets edit` batch: all or nothing, one undo step in an open Sheets screen.
    static func edit(_ spreadsheet: SenkoSpreadsheetEntity, _ commands: [[String: Any]]) async throws {
        try OfficeSiriRouter.admit()
        let url = try spreadsheet.fileURL()
        guard let json = try? JSONSerialization.data(withJSONObject: commands) else { throw OfficeSiriError.failed(nil) }
        let arguments = ["edit", "--commands", String(decoding: json, as: UTF8.self), "--", url.lastPathComponent]
        let output = await SheetsCommand.run(arguments, env: environment)
        switch output.code {
        case nil: return
        case SheetsCommand.Code.notFound.rawValue: throw OfficeSiriError.missing
        // The engine's and the command's messages are written for the agent, in English.
        default: throw OfficeSiriError.failed(nil)
        }
    }

    /// A rename or delete would be undone by a Sheets screen's next save, or land under a headless edit.
    static func requireClosed(_ url: URL) throws {
        if OfficeOpenDocuments.isSheetOpen(url) || OfficeOpenDocuments.isClaimedForAgent(url) { throw OfficeSiriError.openSpreadsheet }
    }
}

@AppIntent(schema: .spreadsheet.create)
struct SenkoCreateSpreadsheetIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    /// Only the blank workbook exists.
    var template: SenkoSpreadsheetTemplateEntity?

    /// As New Spreadsheet on the Documents screen: a blank workbook, then its Sheets screen.
    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoSpreadsheetEntity> {
        try OfficeSiriRouter.admit()
        let documents = OfficeDocumentsModel()
        guard let url = await documents.createSpreadsheet() else { throw OfficeSiriError.failed(documents.errorMessage) }
        try OfficeSiriRouter.show(url)
        return .result(value: SenkoSpreadsheetEntity(url))
    }
}

@AppIntent(schema: .spreadsheet.open)
struct SenkoOpenSpreadsheetIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoSpreadsheetEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.show(target.fileURL())
        return .result()
    }
}

@AppIntent(schema: .spreadsheet.openSheet)
struct SenkoOpenSheetIntent: OpenIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static let supportedModes: IntentModes = .foreground

    var target: SenkoSheetEntity

    /// As a spreadsheet card's Open: the workbook's screen, on this sheet (now when it is open, else once it opens).
    @MainActor
    func perform() async throws -> some IntentResult {
        let url = try target.spreadsheet.fileURL()
        try OfficeSiriRouter.show(url)
        OfficeOpenDocuments.requestSheet(target.name, for: url)
        return .result()
    }
}

@AppIntent(schema: .spreadsheet.update)
struct SenkoUpdateSpreadsheetIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoSpreadsheetEntity
    var name: String?

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw $name.needsValueError() }
        let url = try target.fileURL()
        try SheetsSiri.requireClosed(url)
        do {
            _ = try OfficeEnvironment.store.rename(url, to: name)
        } catch {
            throw OfficeSiriError.failed(error.localizedDescription)
        }
        return .result()
    }
}

@AppIntent(schema: .spreadsheet.delete)
struct SenkoDeleteSpreadsheetIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoSpreadsheetEntity]

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        for entity in entities { try SheetsSiri.requireClosed(entity.fileURL()) }
        // Documents asks before it deletes, too.
        try await requestConfirmation()
        // The prompt can stay up a while: Senko may have been locked, or a file renamed, deleted or opened (by the
        // user or the agent) meanwhile, so each one is checked again in the same main-actor step that removes it.
        for entity in entities {
            try OfficeSiriRouter.admit()
            let url = try entity.fileURL()
            try SheetsSiri.requireClosed(url)
            do {
                try OfficeEnvironment.store.delete(url)
            } catch {
                throw OfficeSiriError.failed(error.localizedDescription)
            }
        }
        return .result()
    }
}

@AppIntent(schema: .spreadsheet.createSheet)
struct SenkoCreateSheetIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var spreadsheet: SenkoSpreadsheetEntity

    @MainActor
    func perform() async throws -> some ReturnsValue<SenkoSheetEntity> {
        try OfficeSiriRouter.admit()
        let before = Set(try await SheetsSiri.sheets(of: spreadsheet).map(\.name))
        try await SheetsSiri.edit(spreadsheet, [["id": "home.insertSheet", "params": [String: Any]()]])
        let after = try await SheetsSiri.sheets(of: spreadsheet)
        guard let added = after.first(where: { !before.contains($0.name) }) else { throw OfficeSiriError.failed(nil) }
        return .result(value: added)
    }
}

@AppIntent(schema: .spreadsheet.updateSheet)
struct SenkoUpdateSheetIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var target: SenkoSheetEntity
    var name: String?
    /// The sheet's new place in tab order, counted as `SenkoSheetEntity.sheetIndex` is.
    var position: Int?

    @MainActor
    func perform() async throws -> some IntentResult {
        let newName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        var commands: [[String: Any]] = []
        if let position { commands.append(["id": "sheet.move", "params": ["sheet": target.name, "to": max(0, position)]]) }
        if let newName, !newName.isEmpty, newName != target.name {
            commands.append(["id": "sheet.rename", "params": ["sheet": target.name, "name": newName]])
        }
        guard !commands.isEmpty else { throw $name.needsValueError() }
        try await SheetsSiri.edit(target.spreadsheet, commands)
        return .result()
    }
}

@AppIntent(schema: .spreadsheet.deleteSheet)
struct SenkoDeleteSheetIntent: DeleteIntent {
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var entities: [SenkoSheetEntity]

    @MainActor
    func perform() async throws -> some IntentResult {
        try OfficeSiriRouter.admit()
        for sheet in entities { _ = try sheet.spreadsheet.fileURL() }
        try await requestConfirmation()
        // One batch per workbook, so its sheets go together or not at all. After the prompt each batch checks App
        // Lock and its file again (`SheetsSiri.edit`), and the engine refuses a sheet that is gone by then.
        var order: [String] = []
        var groups: [String: (spreadsheet: SenkoSpreadsheetEntity, sheets: [String])] = [:]
        for sheet in entities {
            if groups[sheet.spreadsheet.id] == nil {
                order.append(sheet.spreadsheet.id)
                groups[sheet.spreadsheet.id] = (sheet.spreadsheet, [])
            }
            groups[sheet.spreadsheet.id]?.sheets.append(sheet.name)
        }
        for id in order {
            guard let group = groups[id] else { continue }
            try await SheetsSiri.edit(group.spreadsheet, group.sheets.map { ["id": "home.deleteSheet", "params": ["sheet": $0]] })
        }
        return .result()
    }
}
