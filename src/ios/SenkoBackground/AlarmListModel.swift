//
//  AlarmListModel.swift
//  SenkoApp
//
//  Loads and cancels the alarms shown in AlarmListView. The system's list is the truth; a cancel
//  that fails must never leave the screen saying an alarm is gone while it can still ring.
//

import Foundation

/// The two system calls the list makes.
struct AlarmService: Sendable {
    var list: @Sendable () async throws -> [AlarmItem]
    var cancel: @Sendable (String) async throws -> Void

    private struct CancelRefused: Error {}

    /// The bridge calls back off the main actor, so results cross as `AlarmItem`s and awaiting
    /// them is what hops back.
    static let live = AlarmService(
        list: {
            try await withCheckedThrowingContinuation { continuation in
                AlarmOffloadBridge.listAlarms { rows, error in
                    if let error { return continuation.resume(throwing: error) }
                    let items = (rows ?? []).map(AlarmItem.init(record:))
                    continuation.resume(returning: items)
                }
            }
        },
        cancel: { id in
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                AlarmOffloadBridge.cancelAlarm(withId: id) { cancelled, error in
                    if cancelled { continuation.resume() }
                    else { continuation.resume(throwing: error ?? CancelRefused()) }
                }
            }
        })
}

@MainActor
final class AlarmListViewModel: ObservableObject {
    @Published var alarms: [AlarmItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var loadError: String?
    /// How many alarms the last delete failed to cancel; the screen shows an alert while non-zero.
    @Published var failedCancelCount = 0

    private let service: AlarmService
    private let calendar: () -> Calendar
    private let clock: () -> Date
    /// Bumped by every load, delete and clear. A list result is only used if it still holds this.
    private var loadToken = 0
    /// Ids being cancelled. A list that overlaps a cancel can still contain them.
    private var cancelling: Set<String> = []
    private var cancelBatches = 0
    private var reloadAfterCancels = false

    init(service: AlarmService = .live, calendar: @escaping () -> Calendar = { .current },
         clock: @escaping () -> Date = { Date() }) {
        self.service = service
        self.calendar = calendar
        self.clock = clock
    }

    var groupedByWeek: [AlarmSection] {
        AlarmSection.build(alarms, now: clock(), calendar: calendar())
    }

    func load() {
        loadToken &+= 1
        let token = loadToken
        isLoading = true
        loadError = nil
        let service = service
        Task { [weak self] in
            do {
                let items = try await service.list()
                self?.finishLoad(token, items: items, error: nil)
            } catch {
                self?.finishLoad(token, items: [], error: error)
            }
        }
    }

    private func finishLoad(_ token: Int, items: [AlarmItem], error: Error?) {
        guard token == loadToken else { return }
        isLoading = false
        alarms = items.filter { !cancelling.contains($0.id) }
        loadError = error?.localizedDescription
    }

    func delete(id: String) {
        guard alarms.contains(where: { $0.id == id }) else { return }
        cancel([id], reloadAfter: false)
    }

    /// Cancels the alarms on screen, not every alarm: one the agent set a moment ago isn't listed
    /// here, and the user hasn't agreed to lose it.
    func clearAll() {
        var seen: Set<String> = []
        cancel(alarms.map(\.id).filter { seen.insert($0).inserted }, reloadAfter: true)
    }

    private func cancel(_ ids: [String], reloadAfter: Bool) {
        guard !ids.isEmpty else { return }
        let removed = Set(ids)
        alarms.removeAll { removed.contains($0.id) }
        cancelling.formUnion(removed)
        cancelBatches += 1
        // A list already on its way can't be trusted now. If one is dropped, read again afterwards.
        reloadAfterCancels = reloadAfterCancels || reloadAfter || isLoading
        loadToken &+= 1
        isLoading = false
        // Holds the model on purpose: closing the screen must not stop a clear halfway through.
        Task {
            var failed = 0
            for id in ids {
                do { try await service.cancel(id) } catch { failed += 1 }
            }
            finishCancelling(removed, failed: failed)
        }
    }

    private func finishCancelling(_ ids: Set<String>, failed: Int) {
        cancelling.subtract(ids)
        cancelBatches -= 1
        failedCancelCount += failed
        // A list running now may have read the system before this cancel took effect.
        reloadAfterCancels = reloadAfterCancels || failed > 0 || isLoading
        guard cancelBatches == 0, reloadAfterCancels else { return }
        reloadAfterCancels = false
        load()
    }
}
