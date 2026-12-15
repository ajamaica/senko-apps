import Foundation

/// Single shared boot task. Import and bootstrap run off the main actor.
enum RuntimeBoot {
    @MainActor private static var booting: Task<Bool, Never>?
    @MainActor private(set) static var lastFailure: String?
    @MainActor static func ensureBooted() async -> Bool {
        if let booting { return await booting.value }
        if SandboxKernel.shared.isBooted { return true }
        let task = Task { @MainActor () -> Bool in
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do { try SandboxKernel.shared.boot(); return nil }
                catch { return error.localizedDescription }
            }.value
            lastFailure = failure
            if let failure { AppLogger(category: "RuntimeBoot").error(failure) }
            return failure == nil
        }
        booting = task
        let result = await task.value
        booting = nil
        return result
    }
}
