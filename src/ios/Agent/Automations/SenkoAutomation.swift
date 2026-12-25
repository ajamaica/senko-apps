import Combine
import Foundation

/// A saved task that runs without anyone typing: from a place Senko watches, or
/// from a Shortcuts automation (Time of Day, Notification) through
/// `RunAutomationIntent`. iOS gives apps no exact background timer, so times
/// stay in Shortcuts rather than in a scheduler that would fire late.
struct SenkoAutomation: Codable, Identifiable, Equatable {
    enum PlaceEvent: String, Codable, CaseIterable { case arrive, leave }

    struct Place: Codable, Equatable {
        var name: String
        var latitude: Double
        var longitude: Double
        var radius: Double = 200
        var event: PlaceEvent = .arrive
    }

    struct Webhook: Codable, Equatable {
        /// The server's id.
        var id: String
        /// The full URL, kept only on this device.
        var url: String
        /// A rename or on/off change the server has not taken yet.
        var needsSync = false
        /// The account it belongs to. Nil until a list from the server names it.
        var owner: String?
        /// The URL was being replaced and no answer says whether it was.
        var urlUncertain = false

        /// The URL, only for its own account and only while it is known to work.
        func shownURL(to accountId: String?) -> String? {
            guard let owner, owner == accountId, !urlUncertain else { return nil }
            return url
        }
    }

    struct Run: Codable, Equatable, Identifiable {
        var id = UUID().uuidString
        var firedAt: Date
        var sessionId: String?
        /// Nil while the run is going, and for good if Senko is killed mid-run.
        var ok: Bool?
    }

    /// GPS drifts around a boundary; a second crossing inside this gap is the same visit.
    static let placeCooldown: TimeInterval = 15 * 60
    static let maxRuns = 20

    var id = UUID().uuidString
    var name = ""
    var prompt = ""
    var place: Place?
    var enabled = true
    /// Newest first.
    var runs: [Run] = []
    var webhook: Webhook?

    var hasPrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasPrompt
    }

    func firesOnPlaceChange(inside: Bool, at date: Date) -> Bool {
        guard enabled, let place, inside == (place.event == .arrive) else { return false }
        guard let last = runs.first?.firedAt else { return true }
        return date.timeIntervalSince(last) >= Self.placeCooldown
    }

    /// Changes when a condition has to be replaced, so an edited place re-registers.
    var monitorIdentifier: String? {
        guard enabled, let place else { return nil }
        return "\(id)@\(place.latitude),\(place.longitude),\(place.radius)"
    }

    static func id(fromMonitorIdentifier identifier: String) -> String {
        String(identifier.prefix { $0 != "@" })
    }
}

extension SenkoAutomation.Webhook {
    /// A missing key must not fail: the store drops its whole list on a decoding error.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        url = try values.decode(String.self, forKey: .url)
        needsSync = try values.decodeIfPresent(Bool.self, forKey: .needsSync) ?? false
        owner = try values.decodeIfPresent(String.self, forKey: .owner)
        urlUncertain = try values.decodeIfPresent(Bool.self, forKey: .urlUncertain) ?? false
    }
}

/// The message sent to the model. Event text comes from other apps and senders,
/// so it stays fenced, can't close its own tag and can't pass for a hidden app note.
/// Model-facing English, not localized.
enum AutomationPrompt {
    static let maxEventLength = 4_000

    static func build(instructions: String, event: String?, source: String) -> String {
        let text = (event ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return instructions }
        // Counted in scalars: one character can carry any number of combining marks.
        let excerpt = String(String.UnicodeScalarView(text.unicodeScalars.prefix(maxEventLength)))
        let safe = WaitPlanner.neutralize(excerpt)
            .replacingOccurrences(of: "<(?=\\s*/?\\s*external_event)", with: "(",
                                  options: [.regularExpression, .caseInsensitive])
        return "\(instructions)\n\n<external_event source=\"\(source)\">\n\(safe)\n</external_event>"
    }
}

@MainActor
final class AutomationStore: ObservableObject {
    static let shared = AutomationStore(url: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("SenkoAutomations.json"))

    @Published private(set) var automations: [SenkoAutomation]
    private let url: URL

    init(url: URL) {
        self.url = url
        automations = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([SenkoAutomation].self, from: $0) } ?? []
    }

    func automation(id: String) -> SenkoAutomation? { automations.first { $0.id == id } }

    /// The editor holds a snapshot, so runs always stay the store's own.
    func save(_ automation: SenkoAutomation) {
        if let index = automations.firstIndex(where: { $0.id == automation.id }) {
            var updated = automation
            updated.runs = automations[index].runs
            automations[index] = updated
        } else {
            automations.append(automation)
        }
        persist()
    }

    func delete(id: String) {
        automations.removeAll { $0.id == id }
        persist()
    }

    /// Recorded before the run starts, so the place cooldown covers a run still going.
    @discardableResult
    func begin(_ id: String, at date: Date = .now) -> String? {
        guard let index = automations.firstIndex(where: { $0.id == id }) else { return nil }
        let run = SenkoAutomation.Run(firedAt: date)
        automations[index].runs.insert(run, at: 0)
        automations[index].runs = Array(automations[index].runs.prefix(SenkoAutomation.maxRuns))
        persist()
        return run.id
    }

    func finish(_ runId: String?, of id: String, sessionId: String?, ok: Bool) {
        guard let index = automations.firstIndex(where: { $0.id == id }),
              let run = automations[index].runs.firstIndex(where: { $0.id == runId }) else { return }
        automations[index].runs[run].sessionId = sessionId
        automations[index].runs[run].ok = ok
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(automations) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A place can fire while the phone is locked, so the file must stay readable after first unlock.
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
