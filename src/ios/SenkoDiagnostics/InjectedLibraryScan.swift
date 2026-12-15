import Foundation
import MachO

/// Detects hook frameworks injected by jailbreak tweaks so crash reports from
/// such devices can be recognised. Detection only: nothing is blocked and
/// nothing is shown to the user.
enum InjectedLibraryScan {
    static let markers = [
        "substrate", "substitute", "ellekit", "libhooker", "tweakinject",
        "rocketbootstrap", "blackjack", "choicy",
    ]

    /// Cached for the life of the process; injection doesn't change at runtime.
    static let detected: [String] = scan()

    /// Basenames of loaded images whose path matches a marker. When anything
    /// matches, the app's own `Frameworks/*.dylib` are listed too, since a
    /// re-signed IPA can carry its tweaks there.
    static func matches(in imagePaths: [String], bundledDylibs: () -> [String]) -> [String] {
        var hits: [String] = []
        for path in imagePaths {
            let lower = path.lowercased()
            if markers.contains(where: { lower.contains($0) }) {
                hits.append((path as NSString).lastPathComponent)
            }
        }
        guard !hits.isEmpty else { return [] }
        return hits + bundledDylibs().map { "Frameworks/\($0)" }
    }

    private static func scan() -> [String] {
        var paths: [String] = []
        for index in 0..<_dyld_image_count() {
            if let name = _dyld_get_image_name(index) {
                paths.append(String(cString: name))
            }
        }
        return matches(in: paths) {
            guard let dir = Bundle.main.privateFrameworksPath,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
            return names.filter { $0.hasSuffix(".dylib") }.sorted()
        }
    }
}
