import Combine
import Foundation
import UIKit

struct SenkoMascotEvent: Codable, Equatable, Sendable {
    let id: String
    /// Inclusive `yyyy-MM-dd` days, so plain string comparison orders them.
    let starts: String
    let ends: String
    let image: String

    /// `image` becomes a file name on disk, so it never passes through unchecked.
    var isWellFormed: Bool {
        [starts, ends].allSatisfy { $0.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil }
            && image.range(of: #"^[a-z0-9-]{1,64}\.png$"#, options: .regularExpression) != nil
    }
    func covers(_ day: String) -> Bool { starts <= day && day <= ends }
}

/// Holiday art for the Home cat. Home never waits on the network: it draws the
/// bundled cat unless art for today is already on disk, and new art only takes
/// effect the next time Home appears. Add events in `docs/mascot/README.md`.
@MainActor
final class SenkoMascotStore: ObservableObject {
    static let enabledKey = "showHomeMascot"
    static let nextCheckKey = "homeMascotNextCheck"
    static let checkInterval: TimeInterval = 6 * 60 * 60
    static let retryInterval: TimeInterval = 60 * 60
    static let leadDays = 14
    static let maxImageBytes = 1_000_000
    static let maxImagePixels: CGFloat = 2048
    static let shared = SenkoMascotStore(
        directory: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoMascot", isDirectory: true),
        defaults: .standard, now: { Date() },
        loadEvents: {
            struct Schedule: Decodable { let events: [SenkoMascotEvent] }
            let schedule: Schedule = try await SenkoAPIClient.get("v1/mascot/events", authenticated: false)
            return schedule.events
        },
        loadImage: { name in
            try await SenkoManaged.prepareBackend()
            guard let base = SenkoManaged.baseURL else { throw SenkoAccountError.unavailable }
            let url = base.appendingPathComponent("site/mascot").appendingPathComponent(name)
            let (bytes, response) = try await SenkoAPIClient.session.bytes(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try await collect(bytes, limit: maxImageBytes)
        })

    /// nil means the bundled cat.
    @Published private(set) var eventImage: UIImage?
    private var shownImage: String?
    private var events: [SenkoMascotEvent]
    private(set) var refreshTask: Task<Void, Never>?
    private let directory: URL
    private let defaults: UserDefaults
    private let now: () -> Date
    private let loadEvents: @Sendable () async throws -> [SenkoMascotEvent]
    private let loadImage: @Sendable (String) async throws -> Data

    init(directory: URL, defaults: UserDefaults, now: @escaping () -> Date,
         loadEvents: @escaping @Sendable () async throws -> [SenkoMascotEvent],
         loadImage: @escaping @Sendable (String) async throws -> Data) {
        self.directory = directory
        self.defaults = defaults
        self.now = now
        self.loadEvents = loadEvents
        self.loadImage = loadImage
        let saved = (try? Data(contentsOf: directory.appendingPathComponent("events.json")))
            .flatMap { try? JSONDecoder().decode([SenkoMascotEvent].self, from: $0) } ?? []
        events = saved.filter(\.isWellFormed)
        showCurrent()
    }

    /// Picks the art for today. Call only while the swap can't be seen.
    func showCurrent() {
        let today = Self.day(now())
        let event = events.first { $0.covers(today) }
        guard event?.image != shownImage else { return }
        let image = event.flatMap { try? Data(contentsOf: file($0.image)) }.flatMap(UIImage.init(data:))
        shownImage = image == nil ? nil : event?.image
        eventImage = image
    }

    func refreshIfDue() {
        let wait = defaults.double(forKey: Self.nextCheckKey) - now().timeIntervalSince1970
        // A longer wait than any schedule means the device clock moved back.
        guard refreshTask == nil, wait <= 0 || wait > Self.checkInterval else { return }
        refreshTask = Task {
            await refresh()
            if !Task.isCancelled { refreshTask = nil }
        }
    }

    /// Stops work in progress when the cat is turned off.
    func cancelRefresh() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    /// Saves upcoming art ahead of its dates and forgets anything withdrawn.
    /// A cancelled refresh leaves the saved schedule and the next check alone.
    func refresh() async {
        let remote = try? await loadEvents()
        guard !Task.isCancelled else { return }
        guard let remote else { return scheduleNextCheck(after: Self.retryInterval) }
        let today = Self.day(now())
        let horizon = Self.day(Self.calendar.date(byAdding: .day, value: Self.leadDays, to: now()) ?? now())
        var kept: [SenkoMascotEvent] = []
        var complete = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for event in remote where event.isWellFormed && event.ends >= today && event.starts <= horizon {
            if await ensureImage(event.image) { kept.append(event) } else { complete = false }
            guard !Task.isCancelled else { return }
        }
        events = kept
        if let data = try? JSONEncoder().encode(kept) {
            try? data.write(to: directory.appendingPathComponent("events.json"), options: .atomic)
        }
        let keep = Set(kept.map(\.image) + ["events.json"])
        for url in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        where !keep.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
        scheduleNextCheck(after: complete ? Self.checkInterval : Self.retryInterval)
    }

    private func scheduleNextCheck(after interval: TimeInterval) {
        defaults.set(now().timeIntervalSince1970 + interval, forKey: Self.nextCheckKey)
    }

    private func ensureImage(_ name: String) async -> Bool {
        if FileManager.default.fileExists(atPath: file(name).path) { return true }
        guard let data = try? await loadImage(name), Self.isUsableImage(data) else { return false }
        return (try? data.write(to: file(name), options: .atomic)) != nil
    }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    private static let calendar = Calendar(identifier: .gregorian)

    /// Device-local, so a holiday starts at each user's own midnight.
    static func day(_ date: Date) -> String {
        var calendar = calendar
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Stops reading as soon as the response passes `limit`.
    static func collect<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws -> Data where Bytes.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    static func isUsableImage(_ data: Data) -> Bool {
        guard data.count <= maxImageBytes, data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
              let image = UIImage(data: data) else { return false }
        return image.size.width * image.scale <= maxImagePixels && image.size.height * image.scale <= maxImagePixels
    }
}
