import Foundation

enum ScoreSport: String, Equatable { case soccer, baseball, basketball, football, hockey, rugby, other }

enum ScoreStatus: String, Equatable { case scheduled, live, halftime, final, postponed, cancelled, unknown }

enum ScoreSide: String, Equatable { case home, away }

struct ScoreTeam: Equatable {
    var name: String
    var abbr: String?
    var score: Int?
    /// Contract "Label shown".
    var label: String { abbr ?? name }
}

struct ScorePeriod: Equatable {
    var label: String
    var home: Int?
    var away: Int?
}

struct ScoreEvent: Equatable {
    var time: String?
    var team: ScoreSide?
    var text: String
}

/// Parsed ```score block (model-authored, untrusted). Contract and limits: src/shared/blocks/score/README.md.
struct ScoreBlock: Equatable {
    static let language = "score"
    static let maxBytes = 8192, maxPeriods = 20, maxEvents = 20

    var sport: ScoreSport
    var league: String?
    var status: ScoreStatus
    var clock: String?
    var home: ScoreTeam
    var away: ScoreTeam
    var start: Date?
    var venue: String?
    var periods: [ScorePeriod]
    var events: [ScoreEvent]
    var sourceURL: URL?
    var checkedAt: Date?

    /// Only for a final with two different scores.
    var winner: ScoreSide? {
        guard status == .final, let h = home.score, let a = away.score, h != a else { return nil }
        return h > a ? .home : .away
    }

    /// What "Refresh" sends (same text on Android).
    var refreshPrompt: String { "Check the latest score of \(away.name) vs \(home.name) and show it as a score card." }

    func team(_ side: ScoreSide) -> ScoreTeam { side == .home ? home : away }

    static func parse(_ text: String) -> ScoreBlock? {
        guard let obj = BlockJSON.object(text, maxBytes: maxBytes),
              let home = team(obj["home"]), let away = team(obj["away"]) else { return nil }
        let sport = (obj["sport"] as? String).flatMap(ScoreSport.init(rawValue:)).flatMap { $0 == .other ? nil : $0 } ?? .other
        let status = (obj["status"] as? String).flatMap(ScoreStatus.init(rawValue:)).flatMap { $0 == .unknown ? nil : $0 } ?? .unknown
        let periods = ((obj["periods"] as? [Any]) ?? []).compactMap { entry -> ScorePeriod? in
            guard let p = entry as? [String: Any], let label = (p["label"] as? String)?.trimmedTruncated(6) else { return nil }
            return ScorePeriod(label: label, home: score(p["home"]), away: score(p["away"]))
        }.prefix(maxPeriods)
        let events = ((obj["events"] as? [Any]) ?? []).compactMap { entry -> ScoreEvent? in
            guard let e = entry as? [String: Any], let text = (e["text"] as? String)?.trimmedTruncated(120) else { return nil }
            return ScoreEvent(time: (e["time"] as? String)?.trimmedTruncated(10),
                              team: (e["team"] as? String).flatMap(ScoreSide.init(rawValue:)), text: text)
        }.prefix(maxEvents)
        return ScoreBlock(sport: sport, league: (obj["league"] as? String)?.trimmedTruncated(40), status: status,
                          clock: (obj["clock"] as? String)?.trimmedTruncated(16), home: home, away: away,
                          start: TrackBlock.parseInstant(obj["start"] as? String),
                          venue: (obj["venue"] as? String)?.trimmedTruncated(80),
                          periods: Array(periods), events: Array(events),
                          sourceURL: TrackBlock.safeURL(obj["source_url"] as? String),
                          checkedAt: TrackBlock.parseInstant(obj["checked_at"] as? String))
    }

    private static func team(_ v: Any?) -> ScoreTeam? {
        guard let o = v as? [String: Any], let name = (o["name"] as? String)?.trimmedTruncated(40) else { return nil }
        return ScoreTeam(name: name, abbr: (o["abbr"] as? String)?.trimmedTruncated(5), score: score(o["score"]))
    }

    /// Contract "Score": an integer in [0, 999], never a boolean.
    static func score(_ v: Any?) -> Int? {
        WeatherBlock.number(v).flatMap { $0 == $0.rounded(.down) && (0...999).contains($0) ? Int($0) : nil }
    }
}
