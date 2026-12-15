import Foundation

/// `manifest.json`: what a package holds and how to open it.
///
/// Every wire key is snake_case. Decoding is tolerant on purpose: a missing
/// field takes its documented default and unknown fields are ignored, so a
/// package from an older or newer build (or from Android) still opens. The two
/// exceptions are `encryption.kdf.alg` and `encryption.kdf.salt`; guessing
/// those would derive the wrong key and look like a wrong passphrase.
struct BackupManifest: Codable, Equatable, Sendable {
    var format: String = BackupFormat.current
    var createdAt: Date = Date(timeIntervalSince1970: 0)
    var snapshotAt: Date?
    var app: AppInfo = AppInfo()
    var deviceName: String = "Unknown device"
    var backupId: String = UUID().uuidString
    /// Raw category value → stat. Kept as strings so a category this build does
    /// not know survives a decode/encode round trip.
    var categories: [String: CategoryStat] = [:]
    var limits: Limits = Limits()
    var encryption: Encryption?
    var integrity: [String: String] = [:]
    var manifestMac: String?

    struct AppInfo: Codable, Equatable, Sendable {
        var platform: String = "unknown"
        var version: String = "?"
        var build: String = "?"

        init(platform: String = "unknown", version: String = "?", build: String = "?") {
            self.platform = platform
            self.version = version
            self.build = build
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            platform = c.lenient(String.self, "platform") ?? "unknown"
            version = c.lenient(String.self, "version") ?? "?"
            build = c.lenient(String.self, "build") ?? "?"
        }
    }

    struct CategoryStat: Codable, Equatable, Sendable {
        var entries: Int = 0
        var bytes: Int64 = 0
        var encrypted: Bool = false
        var messages: Int?
        var files: Int?
        var thinkingRules: Int?
        var includesCredentials: Bool?

        init(entries: Int = 0, bytes: Int64 = 0, encrypted: Bool = false, messages: Int? = nil,
             files: Int? = nil, thinkingRules: Int? = nil, includesCredentials: Bool? = nil) {
            self.entries = entries
            self.bytes = bytes
            self.encrypted = encrypted
            self.messages = messages
            self.files = files
            self.thinkingRules = thinkingRules
            self.includesCredentials = includesCredentials
        }

        private enum CodingKeys: String, CodingKey {
            case entries, bytes, encrypted, messages, files
            case thinkingRules = "thinking_rules"
            case includesCredentials = "includes_credentials"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            entries = c.lenientInt64("entries").map(Int.init) ?? 0
            bytes = c.lenientInt64("bytes") ?? 0
            encrypted = c.lenient(Bool.self, "encrypted") ?? false
            messages = c.lenientInt64("messages").map(Int.init)
            files = c.lenientInt64("files").map(Int.init)
            thinkingRules = c.lenientInt64("thinking_rules").map(Int.init)
            includesCredentials = c.lenient(Bool.self, "includes_credentials")
        }
    }

    struct Limits: Codable, Equatable, Sendable {
        /// nil = no per-file cap; 0 = file contents not included.
        var maxFileBytes: Int64?
        var skippedFiles: Int = 0
        var skippedBytes: Int64 = 0

        init(maxFileBytes: Int64? = nil, skippedFiles: Int = 0, skippedBytes: Int64 = 0) {
            self.maxFileBytes = maxFileBytes
            self.skippedFiles = skippedFiles
            self.skippedBytes = skippedBytes
        }

        private enum CodingKeys: String, CodingKey {
            case maxFileBytes = "max_file_bytes"
            case skippedFiles = "skipped_files"
            case skippedBytes = "skipped_bytes"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            maxFileBytes = c.lenientInt64("max_file_bytes")
            skippedFiles = c.lenientInt64("skipped_files").map(Int.init) ?? 0
            skippedBytes = c.lenientInt64("skipped_bytes") ?? 0
        }
    }

    struct Encryption: Codable, Equatable, Sendable {
        var scheme: String
        var kdf: KDF
        var verifier: String

        struct KDF: Codable, Equatable, Sendable {
            var alg: String
            var iterations: Int = BackupCrypto.defaultIterations
            var salt: String
            /// Reserved for Argon2; read and carried, never used.
            var mKiB: Int?
            var t: Int?
            var p: Int?

            init(alg: String, iterations: Int = BackupCrypto.defaultIterations, salt: String,
                 mKiB: Int? = nil, t: Int? = nil, p: Int? = nil) {
                self.alg = alg
                self.iterations = iterations
                self.salt = salt
                self.mKiB = mKiB
                self.t = t
                self.p = p
            }

            private enum CodingKeys: String, CodingKey {
                case alg, iterations, salt, t, p
                case mKiB = "m_kib"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                alg = try c.decode(String.self, forKey: .alg)
                salt = try c.decode(String.self, forKey: .salt)
                iterations = (try? c.decodeIfPresent(Int.self, forKey: .iterations)) ?? nil ?? BackupCrypto.defaultIterations
                mKiB = (try? c.decodeIfPresent(Int.self, forKey: .mKiB)) ?? nil
                t = (try? c.decodeIfPresent(Int.self, forKey: .t)) ?? nil
                p = (try? c.decodeIfPresent(Int.self, forKey: .p)) ?? nil
            }
        }

        init(scheme: String, kdf: KDF, verifier: String) {
            self.scheme = scheme
            self.kdf = kdf
            self.verifier = verifier
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: BackupAnyKey.self)
            scheme = c.lenient(String.self, "scheme") ?? BackupCrypto.scheme
            kdf = try c.decode(KDF.self, forKey: BackupAnyKey("kdf"))
            verifier = c.lenient(String.self, "verifier") ?? ""
        }
    }

    private enum CodingKeys: String, CodingKey {
        case format, app, categories, limits, encryption, integrity
        case createdAt = "created_at"
        case snapshotAt = "snapshot_at"
        case deviceName = "device_name"
        case backupId = "backup_id"
        case manifestMac = "manifest_mac"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BackupAnyKey.self)
        format = c.lenient(String.self, "format") ?? BackupFormat.current
        createdAt = c.lenientDate("created_at") ?? Date(timeIntervalSince1970: 0)
        snapshotAt = c.lenientDate("snapshot_at")
        app = c.lenient(AppInfo.self, "app") ?? AppInfo()
        deviceName = c.lenient(String.self, "device_name") ?? "Unknown device"
        backupId = c.lenient(String.self, "backup_id") ?? UUID().uuidString
        categories = c.lenient([String: CategoryStat].self, "categories") ?? [:]
        limits = c.lenient(Limits.self, "limits") ?? Limits()
        // A present-but-malformed encryption block must fail loudly rather than
        // read as "not encrypted".
        if c.contains(BackupAnyKey("encryption")), !((try? c.decodeNil(forKey: BackupAnyKey("encryption"))) ?? false) {
            encryption = try c.decode(Encryption.self, forKey: BackupAnyKey("encryption"))
        }
        integrity = c.lenient([String: String].self, "integrity") ?? [:]
        manifestMac = c.lenient(String.self, "manifest_mac")
    }

    /// Category stats this build knows, in restore order.
    var knownCategories: [BackupCategory] {
        BackupCategory.restoreOrder.filter { categories[$0.rawValue] != nil }
    }

    func stat(_ category: BackupCategory) -> CategoryStat? { categories[category.rawValue] }

    var isEncrypted: Bool { encryption != nil }

    var totalCategoryBytes: Int64 { categories.values.reduce(0) { $0 + max(0, $1.bytes) } }
}

/// Format string handling: `<prefix>/<major>[.<minor>…]`.
enum BackupFormat {
    static let current = "senkobak/1"
    static let legacyPrefix = "minisbak"
    static let prefix = "senkobak"
    static let supportedMajor = 1

    /// True only for the `senkobak` or `minisbak` prefix (case-sensitive) at major 1.
    static func accepts(_ format: String) -> Bool {
        let parts = format.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0] == prefix || parts[0] == legacyPrefix else { return false }
        let version = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard let first = version.first, !first.isEmpty, first.allSatisfy(\.isASCII),
              first.allSatisfy(\.isNumber), let major = Int(first) else { return false }
        for minor in version.dropFirst() where minor.isEmpty || !minor.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return false
        }
        return major == supportedMajor
    }
}
