import Combine
import Foundation

/// The screen owns async work; services own credentials and model persistence.
@MainActor final class ProviderDetailActivity: ObservableObject {
    enum Operation: Hashable { case authentication, modelRefresh, tokenCopy }
    struct Receipt {
        var source: String?
        var warnings: [String] = []
    }
    @Published private(set) var running: Set<Operation> = []
    @Published private(set) var source: String?
    @Published private(set) var warnings: [String] = []
    @Published private(set) var error: String?
    @Published private(set) var revision = 0
    private var jobs: [Operation: Task<Void, Never>] = [:]
    private var generations: [Operation: Int] = [:]

    func start(_ operation: Operation, perform: @escaping @MainActor () async throws -> Receipt) {
        guard !running.contains(operation) else { return }
        let attempt = (generations[operation] ?? 0) + 1
        generations[operation] = attempt
        running.insert(operation)
        error = nil
        if operation == .modelRefresh { source = nil; warnings = [] }
        jobs[operation] = Task { @MainActor [weak self] in
            let result: Result<Receipt, Error>
            do { result = .success(try await perform()) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self, self.generations[operation] == attempt else { return }
            switch result {
            case .success(let receipt):
                if operation == .modelRefresh { self.source = receipt.source; self.warnings = receipt.warnings }
            case .failure(let error):
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
            self.running.remove(operation)
            self.jobs[operation] = nil
            self.revision += 1
        }
    }

    func cancel(_ operation: Operation) {
        generations[operation] = (generations[operation] ?? 0) + 1
        jobs.removeValue(forKey: operation)?.cancel()
        running.remove(operation)
    }

    func cancelAll() {
        for operation in Array(running) { cancel(operation) }
    }

    deinit { jobs.values.forEach { $0.cancel() } }
}
