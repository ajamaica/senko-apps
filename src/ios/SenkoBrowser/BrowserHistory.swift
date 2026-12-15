import Combine
import SwiftUI

// Browser history: the last 7 days of visited pages
// (browser-automation spec §8.1, §8.2).

struct BrowserHistoryEntry: Identifiable, Codable, Equatable {
    let id: UUID
    let url: String
    let title: String
    /// Encoded with the default `Date` encoding (reference-date seconds, R10).
    let timestamp: Date

    init(id: UUID = UUID(), url: String, title: String, timestamp: Date = Date()) {
        self.id = id
        self.url = url
        self.title = title
        self.timestamp = timestamp
    }

    var domain: String { BrowserInputResolver.displayHost(url) }
}

@MainActor
final class BrowserHistoryStore: ObservableObject {
    static let shared = BrowserHistoryStore(fileURL: BrowserHistoryStore.defaultFileURL)

    /// Entries older than this are pruned (seconds).
    nonisolated static let retention: TimeInterval = 7 * 86_400
    /// Most entries kept, so a long browsing week cannot grow the file and
    /// every save without bound.
    nonisolated static let maxEntries = 5_000

    struct DayGroup: Identifiable {
        let day: Date
        let entries: [BrowserHistoryEntry]
        var id: Date { day }
    }

    /// Newest first.
    @Published private(set) var entries: [BrowserHistoryEntry] = []

    static var defaultFileURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("SenkoChat/browser_history.json")
    }

    private let fileURL: URL?

    /// `shared` keeps the user's history at `defaultFileURL`; tests pass a file of their own.
    init(fileURL: URL?) {
        self.fileURL = fileURL
        load()
    }

    /// Adds a visit at the front, unless the URL is empty, `about:blank`, or
    /// the same as the newest entry.
    func record(url: String, title: String) {
        guard !url.isEmpty, url != "about:blank", entries.first?.url != url else { return }
        entries.insert(BrowserHistoryEntry(url: url, title: title), at: 0)
        prune()
        save()
    }

    func clearAll() {
        entries = []
        save()
    }

    /// Entries (newest first) whose title or address holds every word of `query`, ignoring case, from the last `days`
    /// days when given.
    func search(_ query: String, days: Int?, now: Date = Date()) -> [BrowserHistoryEntry] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        let cutoff = days.map { now.addingTimeInterval(-TimeInterval(max($0, 0)) * 86_400) }
        return entries.filter { entry in
            if let cutoff, entry.timestamp < cutoff { return false }
            let haystack = (entry.title + " " + entry.url).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    /// The last 7 days by local day, newest day first, entries newest first.
    var groupedByDay: [DayGroup] {
        let calendar = Calendar.current
        let cutoff = Date().addingTimeInterval(-Self.retention)
        var groups: [Date: [BrowserHistoryEntry]] = [:]
        for entry in entries where entry.timestamp >= cutoff {
            groups[calendar.startOfDay(for: entry.timestamp), default: []].append(entry)
        }
        return groups.keys.sorted(by: >).map { day in
            DayGroup(day: day, entries: groups[day]!.sorted { $0.timestamp > $1.timestamp })
        }
    }

    /// Drops entries past retention or the cap. Returns whether any went.
    @discardableResult
    private func prune(now: Date = Date()) -> Bool {
        let kept = Self.pruned(entries, now: now)
        guard kept.count != entries.count else { return false }
        entries = kept
        return true
    }

    /// `entries` (newest first) without those older than `retention`, cut to
    /// `maxEntries`.
    nonisolated static func pruned(_ entries: [BrowserHistoryEntry], now: Date) -> [BrowserHistoryEntry] {
        let cutoff = now.addingTimeInterval(-retention)
        return Array(entries.lazy.filter { $0.timestamp >= cutoff }.prefix(maxEntries))
    }

    private func load() {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return }
        do {
            entries = try JSONDecoder().decode([BrowserHistoryEntry].self, from: data)
                .sorted { $0.timestamp > $1.timestamp }
        } catch {
            AppLogger(category: "BrowserHistory").warning("Ignoring unreadable browser history: \(error.localizedDescription)")
            return
        }
        if prune() { save() }
    }

    private func save() {
        guard let url = fileURL else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch {
            AppLogger(category: "BrowserHistory").warning("Could not save browser history: \(error.localizedDescription)")
        }
    }
}

// MARK: - History sheet

struct BrowserHistoryView: View {
    @ObservedObject var store: BrowserHistoryStore = .shared
    var onOpen: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Group {
                if store.entries.isEmpty {
                    SenkoSectionEmpty("No History", systemImage: "clock", message: "Pages you visit show here for 7 days.")
                        .frame(maxHeight: .infinity)
                } else {
                    List {
                        ForEach(store.groupedByDay) { group in
                            Section {
                                ForEach(group.entries) { entry in
                                    row(entry)
                                }
                            } header: {
                                Text(Self.header(for: group.day))
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(SenkoColor.paper)
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !store.entries.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        // Same weight as Done; the confirmation below carries the destructive action.
                        Button { confirmClear = true } label: {
                            Label("Clear", systemImage: "trash")
                        }
                        .labelStyle(.titleAndIcon)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Label("Done", systemImage: "checkmark") }
                        .labelStyle(.titleAndIcon)
                }
            }
            .confirmationDialog("Clear Browsing History?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button(role: .destructive) { store.clearAll() } label: { Label("Clear All History", systemImage: "trash") }
            } message: {
                Text("This will remove all browsing history from the past 7 days.")
            }
        }
        .tint(SenkoColor.ember)
    }

    private func row(_ entry: BrowserHistoryEntry) -> some View {
        Button {
            onOpen(entry.url)
            dismiss()
        } label: {
            HStack(spacing: SenkoSpace.s12) {
                SenkoRowGlyph("globe", size: SenkoIconSize.control, width: .large)
                    .foregroundStyle(SenkoColor.secondary)
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    Text(entry.title.isEmpty ? entry.domain : entry.title)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(1)
                    Text(entry.url)
                        .senkoType(.caption).monospaced()
                        .foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: SenkoSpace.s8)
                Text(entry.timestamp, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                    .senkoType(.caption).monospacedDigit()
                    .foregroundStyle(SenkoColor.secondary)
            }
            .frame(minHeight: SenkoControl.hitArea)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(SenkoColor.surface)
    }

    /// Today, Yesterday, or the weekday and date.
    static func header(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return AppLocalized("Today") }
        if calendar.isDateInYesterday(day) { return AppLocalized("Yesterday") }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}
