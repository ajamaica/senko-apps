import Foundation

actor OnDemandBash {
    static let shared = OnDemandBash()
    struct Executor: Sendable { let run: @Sendable (String, TimeInterval) async -> Int }
    enum Outcome: Sendable { case available; case unavailable(reason: String) }
    private var knownPresent = false
    private var nextCheck: Date?
    private var attemptedInstallation = false
    private var pendingCheck: Task<Outcome, Never>?
    private var revision = 0

    /// `mayInstall: false` (a Code project's shell, which can't write system folders): only look for bash. Never
    /// installs and never counts a failure, so a Code shell can't use up the app's install attempts.
    func ensureBash(executor: Executor, mayInstall: Bool = true) async -> Outcome {
        if knownPresent { return .available }
        guard mayInstall else {
            if await executor.run("command -v bash >/dev/null 2>&1", 15) == 0 { return .available }
            // l10n-ok: model-only text.
            return .unavailable(reason: "bash isn't installed, and a Code project's shell can't install system packages")
        }
        if let nextCheck, Date() < nextCheck { return .unavailable(reason: "bash not installed") }
        if let pendingCheck { return await pendingCheck.value }
        let capturedRevision = revision
        let operation = Task { await self.checkAndInstall(executor) }
        pendingCheck = operation
        let outcome = await operation.value
        pendingCheck = nil
        if capturedRevision == revision {
            switch outcome {
            case .available: knownPresent = true; nextCheck = nil
            case .unavailable: nextCheck = Date().addingTimeInterval(600)
            }
        }
        return outcome
    }
    func markDisappeared() {
        revision += 1
        knownPresent = false
        nextCheck = nil
    }
    private func checkAndInstall(_ executor: Executor) async -> Outcome {
        let probe = "command -v bash >/dev/null 2>&1"
        if await executor.run(probe, 15) == 0 { return .available }
        if attemptedInstallation { return .unavailable(reason: "bash install already attempted this session") }
        let defaults = UserDefaults.standard
        let failures = defaults.integer(forKey: "bash.install.failCount")
        if failures >= 3 { return .unavailable(reason: "bash install disabled after 3 failures (retry manually: apk add bash)") }
        let lastFailure = defaults.double(forKey: "bash.install.lastFailAt")
        if lastFailure > 0 && Date().timeIntervalSince1970 - lastFailure < 86400 {
            return .unavailable(reason: "bash install backing off (recent failure)")
        }
        attemptedInstallation = true
        var request = URLRequest(url: URL(string: "https://dl-cdn.alpinelinux.org/alpine")!)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5
        let reachable: Bool
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            reachable = (response as? HTTPURLResponse).map { (200..<500).contains($0.statusCode) } ?? false
        } catch { reachable = false }
        guard reachable else { return recordFailure("network/apk mirror unreachable") }
        let exit = await executor.run("apk add --no-cache bash", 60)
        if exit == 0, await executor.run(probe, 15) == 0 {
            defaults.removeObject(forKey: "bash.install.failCount")
            defaults.removeObject(forKey: "bash.install.lastFailAt")
            return .available
        }
        return recordFailure("apk add bash failed (rc=\(exit))")
    }
    private func recordFailure(_ reason: String) -> Outcome {
        let defaults = UserDefaults.standard
        defaults.set(defaults.integer(forKey: "bash.install.failCount") + 1, forKey: "bash.install.failCount")
        defaults.set(Date().timeIntervalSince1970, forKey: "bash.install.lastFailAt")
        return .unavailable(reason: reason)
    }
}
