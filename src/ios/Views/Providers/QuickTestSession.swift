import Foundation
import Combine

enum ModelProbeKind: String, CaseIterable, Sendable {
    case text, imageGen, speechOut, transcription

    static func plan(image: Bool, speech: Bool, transcription: Bool, text: Bool) -> [Self] {
        let capabilities: [(Self, Bool)] = [(.imageGen, image), (.speechOut, speech), (.transcription, transcription), (.text, text)]
        let selected = capabilities.compactMap { $0.1 ? $0.0 : nil }
        return selected.isEmpty ? [.text] : Array(selected.prefix(3))
    }
}

// Result spelling remains compatible with the debug Quick Test endpoint.
enum TestRun {
    enum State: Equatable, Sendable {
        case running, text(String), image(Data), audio(Data)
        case transcript(spoken: String, heard: String)
        case failure(String)
    }
}

@MainActor final class TestSession: ObservableObject {
    struct Row: Identifiable {
        let kind: ModelProbeKind
        var id: String { kind.rawValue }
        var state: TestRun.State = .running
        var elapsed: Double = 0
    }
    @Published private(set) var runs: [Row]
    @Published private(set) var generation = 0
    private let perform: @MainActor (ModelProbeKind) async throws -> TestRun.State
    private var work: [Task<Void, Never>] = []
    private var started = false
    var isRunning: Bool { runs.contains { $0.state == .running } }

    init(kinds: [ModelProbeKind], perform: @escaping @MainActor (ModelProbeKind) async throws -> TestRun.State) {
        runs = kinds.map { Row(kind: $0) }
        self.perform = perform
    }

    func runAllIfNeeded() {
        guard !started else { return }
        runAll()
    }

    func runAll() {
        cancel()
        started = true
        runs = runs.map { Row(kind: $0.kind) }
        let batch = generation
        for (index, row) in runs.enumerated() {
            work.append(Task { @MainActor [weak self, perform] in
                let clock = ContinuousClock.now
                let result: TestRun.State
                do { result = try await perform(row.kind) }
                catch is CancellationError { result = .failure(AppLocalized("Cancelled")) }
                catch { result = .failure(error.localizedDescription) }
                guard !Task.isCancelled, let self, self.generation == batch else { return }
                let duration = clock.duration(to: .now).components
                self.runs[index].elapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
                self.runs[index].state = result
            })
        }
    }

    func cancel() {
        generation += 1
        work.forEach { $0.cancel() }
        work.removeAll()
        for index in runs.indices where runs[index].state == .running {
            runs[index].state = .failure(AppLocalized("Cancelled"))
        }
    }
    deinit { work.forEach { $0.cancel() } }
}
