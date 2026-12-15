import Foundation
import FileProvider

final class Events: @unchecked Sendable {
    static let shared = Events()
    private let lock = NSLock()
    private var records: [String] = []
    func add(_ value: String) { lock.lock(); defer { lock.unlock() }; records.append(value) }
    func take() -> [String] { lock.lock(); defer { lock.unlock() }; let result = records; records = []; return result }
}
enum Fixture {
    static let root = URL(fileURLWithPath: CommandLine.arguments[1])
    static let defaults = UserDefaults(suiteName: "senko-watch-fixture-" + UUID().uuidString)!
}
enum FixtureContainer {
    static func url(forSecurityApplicationGroupIdentifier: String) -> URL? { Fixture.root }
}
enum AIChatViewModel {
    static var senkoAppGroupRoot: URL { Fixture.root.appendingPathComponent("SenkoFileProvider") }
    static var senkoConfigRoot: URL { Fixture.root.appendingPathComponent("SenkoConfig") }
    static var senkoSkillsPersistentDir: URL { senkoAppGroupRoot.appendingPathComponent("skills") }
    static var senkoMemoryPersistentDir: URL { senkoAppGroupRoot.appendingPathComponent("memory") }
    static var senkoSharedPersistentDir: URL { senkoAppGroupRoot.appendingPathComponent("shared") }
}
struct AppLogger {
    init(category: String) {}
    func info(_ message: String) { Events.shared.add("info:" + message) }
    func warning(_ message: String) { Events.shared.add("warning:" + message) }
    func error(_ message: String) { Events.shared.add("error:" + message) }
    func debug(_ message: String) { Events.shared.add("debug:" + message) }
}
final class NSFileProviderManager {
    init?(for domain: NSFileProviderDomain) { Events.shared.add("domain:" + domain.identifier.rawValue) }
    static let domain = NSFileProviderDomain(identifier: .init(rawValue: "com.usesenko.app.files"), displayName: "Senko")
    static func getDomainsWithCompletionHandler(_ completion: @escaping ([NSFileProviderDomain], Error?) -> Void) { completion([domain], nil) }
    func signalEnumerator(for id: NSFileProviderItemIdentifier, completionHandler: @escaping (Error?) -> Void) { Events.shared.add("signal:" + id.rawValue); completionHandler(nil) }
}
enum UIApplication {
    static let didBecomeActiveNotification = Notification.Name("fixture.active")
    static let willEnterForegroundNotification = Notification.Name("fixture.foreground")
    static let didEnterBackgroundNotification = Notification.Name("fixture.background")
}
enum SharedFolderVisibility {
    static let allFolderNames = ["memory", "skills", "shared"]
    static var visibleFolderNames = Set(allFolderNames)
}
