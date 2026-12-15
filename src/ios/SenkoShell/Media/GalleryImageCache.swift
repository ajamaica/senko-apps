import Combine
import Foundation

enum GallerySelection {
    static func index(_ proposed: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(proposed, 0), count - 1)
    }
}

@MainActor
final class GalleryImageCache<Asset>: ObservableObject {
    @Published private(set) var images: [String: Asset] = [:]
    private var attempted: Set<String> = []
    private var jobs: [String: Task<Void, Never>] = [:]

    func load(id: String, using loader: @escaping () async -> Asset?) async {
        if let pending = jobs[id] { await pending.value; return }
        guard attempted.insert(id).inserted else { return }
        let job = Task { @MainActor [weak self] in
            let result = await loader()
            guard let self, !Task.isCancelled else { return }
            if let result { self.images[id] = result }
            self.jobs[id] = nil
        }
        jobs[id] = job
        await job.value
    }

    func stop() {
        for (id, job) in jobs { attempted.remove(id); job.cancel() }
        jobs.removeAll()
    }
}
