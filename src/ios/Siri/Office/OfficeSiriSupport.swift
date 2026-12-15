import AppIntents
import Foundation
import UIKit

/// Why a Docs, Sheets or Slides Siri action couldn't run, in words Siri can say.
enum OfficeSiriError: LocalizedError, CustomLocalizedStringResourceConvertible {
    /// App Lock is on: nothing inside a file is read or changed until the user unlocks Senko.
    case locked
    /// The file, sheet or slide was renamed or deleted since Siri resolved it.
    case missing
    /// An editor already shows another file (`DocsOffloadBridge.show`).
    case busy
    /// A full-screen screen covers the window the editor would show in.
    case covered
    /// The spreadsheet is open in a Sheets screen, which would save over a rename or bring a deleted file back.
    case openSpreadsheet
    case noSlideTitle
    /// A message that is already in the user's language, or nil for the general one.
    case failed(String?)

    var errorDescription: String? {
        switch self {
        case .locked: AppLocalized("Senko is locked. Open Senko and unlock it, then try again.")
        case .missing: AppLocalized("Senko couldn't find that. It may have been renamed or deleted.")
        case .busy: AppLocalized("Another document is open in Senko. Close it first, then try again.")
        case .covered: AppLocalized("Another screen is open in Senko. Close it first, then try again.")
        case .openSpreadsheet: AppLocalized("This spreadsheet is open in another window. Close it there first.")
        case .noSlideTitle: AppLocalized("This slide has no title to change.")
        case .failed(let message): message ?? AppLocalized("Senko couldn't finish that. Nothing was changed.")
        }
    }

    var localizedStringResource: LocalizedStringResource { "\(errorDescription ?? "")" }
}

/// How the Docs, Sheets and Slides Siri actions reach the app: the App Lock check for anything that reads or
/// changes a file's contents, and the presenters that show an editor (`OfficeDocumentPresenter`, `DeckPresenter`).
@MainActor
enum OfficeSiriRouter {
    /// Throws `locked` while App Lock is on. Opening needs no check: the presenters hold it until unlock
    /// (`OfficePresentationGate`).
    static func admit() throws {
        if isLocked { throw OfficeSiriError.locked }
    }

    static var isLocked: Bool { SessionLockStore.shared.refreshedAppLock() }

    /// Shows a document or spreadsheet in its editor, as `senko-docs open` does.
    static func show(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { throw OfficeSiriError.missing }
        // The spreadsheet's own screen is already up (perhaps in another iPad window): bring it forward.
        if OfficeOpenDocuments.isSheetOpen(url) {
            OfficeOpenDocuments.raiseSheet(url, except: nil)
            return
        }
        switch DocsOffloadBridge.show(url) {
        case .shown, .alreadyOpen: return
        case .busy: throw OfficeSiriError.busy
        case .covered: throw OfficeSiriError.covered
        }
    }

    /// A presentation asked for while no window was up (a cold launch): the first `DeckPresenter` takes it.
    private static var pendingDeck: (id: UUID, asked: Date)?

    /// The slide Siri asked for in a presentation: the Slides screen goes to it once the deck is open there
    /// (`selectPendingSlide`), which can be after an unlock.
    private static var pendingSlide: (project: UUID, slide: Int, asked: Date)?

    /// Shows a presentation in Slides, as a chat card's Open does; on `slide` (a DeckCraft slide id) when given.
    static func showDeck(_ id: UUID, slide: Int? = nil) {
        pendingSlide = slide.map { (id, $0, Date()) }
        if SenkoWindowRegistry.shared.target(origin: nil) == nil { pendingDeck = (id, Date()) }
        NotificationCenter.default.post(.senkoDecksOpen(id, from: nil))
    }

    /// The Slides screen just opened a deck: it goes to the slide Siri asked for, the way a tap in the slide rail
    /// does (`slide.go`). A slide deleted meanwhile is skipped.
    static func selectPendingSlide(in model: DeckModel) async {
        guard let pending = pendingSlide, model.snapshot?.projectID == pending.project else { return }
        pendingSlide = nil
        guard Date().timeIntervalSince(pending.asked) < 600,
              model.state["document"]["slides"].array.contains(where: { Int($0["id"].number) == pending.slide }) else { return }
        await model.command("slide.go", ["id": .number(Double(pending.slide))])
    }

    static func takePendingDeck() -> UUID? {
        defer { pendingDeck = nil }
        guard let pendingDeck, Date().timeIntervalSince(pendingDeck.asked) < 30 else { return nil }
        return pendingDeck.id
    }

    /// Entities whose name matches what the user said: exact, then prefix, then anywhere, ignoring case and accents.
    static func rank<Entity>(_ entities: [Entity], matching query: String, by name: (Entity) -> String) -> [Entity] {
        func folded(_ value: String) -> String { value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        let needle = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty else { return [] }
        return entities.enumerated().compactMap { offset, entity -> (Int, Int, Entity)? in
            let title = folded(name(entity))
            let priority = title == needle ? 0 : title.hasPrefix(needle) ? 1 : title.contains(needle) ? 2 : -1
            return priority < 0 ? nil : (priority, offset, entity)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map { $0.2 }
    }
}
