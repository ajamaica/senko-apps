import CryptoKit
import Foundation
import Security
import WebKit

/// Keeps a local copy of the browser's cookies and puts back the ones WebKit
/// tracking prevention wiped (browser-automation spec §7). Agent browsing
/// never counts as a user gesture, so without this a site's login cookies can
/// vanish after 30 days.
///
/// Storage: `Application Support/BrowserCookieBackup/<site>.txt` (Netscape
/// cookies.txt per registrable domain) plus `.lastVisit.json` (site → Unix
/// seconds), each sealed (AES-GCM, the file name as associated data) with a key
/// kept in the Keychain on this device only, readable after first unlock and
/// never synced. A plain file from an older build is read once and written back
/// sealed; a sealed file that does not open is removed. Without the key nothing
/// is read or written. Logs carry cookie metadata only, never values.
@MainActor
final class CookieBackupStore {
    static let shared = CookieBackupStore()

    /// Sites not visited for this long are dropped (seconds).
    static let retention: TimeInterval = 30 * 86_400
    /// Most sites kept; beyond it the oldest sites without a live cookie go.
    static let maxDomains = 1_000
    /// `syncIfNeeded` runs at most this often (seconds).
    static let syncInterval: TimeInterval = 60

    nonisolated static let header = "# Netscape HTTP Cookie File\n# Written by Senko CookieBackupStore — do not edit while the app runs\n\n"
    private static let visitFileName = ".lastVisit.json"
    nonisolated private static let httpOnlyKey = HTTPCookiePropertyKey("HttpOnly")
    private let logger = AppLogger(category: "CookieBackup")

    /// Keychain item holding the sealing key.
    static let keyService = "com.usesenko.app.browser-cookie-backup"
    private static let keyAccount = "backup-key"
    /// Leads every sealed file; a file without it is a plain one from before.
    nonisolated private static let sealMark = Data("SENKO-SEALED-COOKIES-1\n".utf8)
    private var cachedKey: SymmetricKey?
    /// The backup-exclusion flag was set on the folder in this launch.
    private var exclusionChecked = false

    private var lastSyncStart: Date?
    private var syncing = false
    /// Bumped by `forgetAll`; a sync that started before stops without
    /// writing or restoring anything, so cleared data stays cleared.
    private var generation = 0

    private init() {}

    // MARK: - Locations

    private var supportDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    var directory: URL? { supportDirectory?.appendingPathComponent("BrowserCookieBackup", isDirectory: true) }
    private var legacyFile: URL? { supportDirectory?.appendingPathComponent("BrowserCookieBackup.json") }

    /// Creates the folder when missing and, once per launch (and after
    /// creating it), marks it excluded from device backup. Nil without the key.
    private func ensureDirectory() -> URL? {
        guard var dir = directory, sealingKey() != nil else { return nil }
        do {
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                exclusionChecked = false
            }
            if !exclusionChecked {
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try dir.setResourceValues(values)
                exclusionChecked = true
            }
        } catch {
            logger.warning("Cookie backup folder unavailable: \(error.localizedDescription)")
            return nil
        }
        return dir
    }

    /// Tests: the next use sets the backup-exclusion flag again, as a new launch does.
    func forgetExclusionCheck() { exclusionChecked = false }

    // MARK: - Sealing

    /// The sealing key, made on first use. Nil when the Keychain cannot be read
    /// (before first unlock): a key is never replaced because a read failed.
    private func sealingKey() -> SymmetricKey? {
        if let cachedKey { return cachedKey }
        let item: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.keyService,
            kSecAttrAccount as String: Self.keyAccount,
        ]
        var lookup = item
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &found)
        if status == errSecSuccess, let bytes = found as? Data, bytes.count == 32 {
            cachedKey = SymmetricKey(data: bytes)
            return cachedKey
        }
        guard status == errSecSuccess || status == errSecItemNotFound else {
            logger.warning("Cookie backup key unavailable: \(status)")
            return nil
        }
        let key = SymmetricKey(size: .bits256)
        var add = item
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        add[kSecAttrSynchronizable as String] = kCFBooleanFalse
        SecItemDelete(item as CFDictionary)
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            logger.warning("Cookie backup key not saved: \(added)")
            return nil
        }
        cachedKey = key
        return key
    }

    /// A file's content: opened when sealed, as is when plain (`sealed` false).
    /// A sealed file that does not open is removed and reads as missing.
    private func stored(at url: URL) -> (plain: Data, sealed: Bool)? {
        guard let key = sealingKey(), let data = try? Data(contentsOf: url) else { return nil }
        guard data.starts(with: Self.sealMark) else { return (data, false) }
        do {
            let box = try AES.GCM.SealedBox(combined: data.dropFirst(Self.sealMark.count))
            return (try AES.GCM.open(box, using: key, authenticating: Data(url.lastPathComponent.utf8)), true)
        } catch {
            logger.warning("Cookie backup file did not open; dropped")
            try? FileManager.default.removeItem(at: url)
            return nil
        }
    }

    /// The text of a backup file, opened (tests, diagnostics).
    func backupText(fileNamed name: String) -> String? {
        directory.flatMap { stored(at: $0.appendingPathComponent(name)) }.flatMap { String(data: $0.plain, encoding: .utf8) }
    }

    /// The file for a site; nil for a name that is not a plain file name.
    private func file(for site: String) -> URL? {
        guard !site.isEmpty, !site.contains("/"), !site.contains("\\"), !site.hasPrefix("."), !site.contains("\0") else {
            return nil
        }
        return directory?.appendingPathComponent(site + ".txt")
    }

    /// Seals `data` and writes it at `url`.
    private func write(_ data: Data, to url: URL) {
        do {
            guard let key = sealingKey(),
                  let combined = try AES.GCM.seal(data, using: key, authenticating: Data(url.lastPathComponent.utf8)).combined
            else { return }
            try (Self.sealMark + combined).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            logger.warning("Cookie backup write failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Entries

    /// One backed-up cookie.
    struct Entry: Equatable {
        var domain: String
        var path: String
        var name: String
        var value: String
        var secure: Bool
        var httpOnly: Bool
        /// Unix seconds; 0 = session cookie.
        var expires: Int64

        var key: String { "\(domain)|\(path)|\(name)" }
        var site: String { CookieBackupStore.site(of: domain) }

        init(domain: String, path: String, name: String, value: String, secure: Bool, httpOnly: Bool, expires: Int64) {
            self.domain = domain
            self.path = path
            self.name = name
            self.value = value
            self.secure = secure
            self.httpOnly = httpOnly
            self.expires = expires
        }

        init(_ cookie: HTTPCookie) {
            let expiry = cookie.expiresDate?.timeIntervalSince1970 ?? 0
            self.init(domain: cookie.domain, path: cookie.path.isEmpty ? "/" : cookie.path, name: cookie.name,
                      value: cookie.value, secure: cookie.isSecure, httpOnly: cookie.isHTTPOnly,
                      expires: expiry.isFinite && expiry > 0 ? Int64(min(expiry, 253_402_300_799).rounded(.down)) : 0)
        }

        func isExpired(at now: Date) -> Bool {
            expires > 0 && Double(expires) <= now.timeIntervalSince1970
        }

        var cookie: HTTPCookie? {
            var props: [HTTPCookiePropertyKey: Any] = [.domain: domain, .path: path, .name: name, .value: value]
            if secure { props[.secure] = "TRUE" }
            if httpOnly { props[CookieBackupStore.httpOnlyKey] = "TRUE" }
            if expires > 0 { props[.expires] = Date(timeIntervalSince1970: TimeInterval(expires)) }
            return HTTPCookie(properties: props)
        }
    }

    /// The site a cookie domain is grouped under: the registrable domain
    /// (R5 fix: `a.example.co.uk` → `example.co.uk`, not `co.uk`).
    nonisolated static func site(of domain: String) -> String {
        BrowserDomain.registrable(domain)
    }

    // MARK: - Netscape format

    nonisolated static func render(_ entries: [Entry]) -> String {
        let sorted = entries.sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }
        var text = header
        for e in sorted {
            let domainField = (e.httpOnly ? "#HttpOnly_" : "") + e.domain
            let fields = [domainField, e.domain.hasPrefix(".") ? "TRUE" : "FALSE", e.path, e.secure ? "TRUE" : "FALSE",
                          String(e.expires), e.name, e.value]
            text += fields.joined(separator: "\t") + "\n"
        }
        return text
    }

    /// Parses cookies.txt. Lines need exactly 7 TAB-separated fields;
    /// anything else (and comments) is skipped.
    nonisolated static func parse(_ text: String) -> [Entry] {
        var out: [Entry] = []
        for raw in text.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            var line = String(raw)
            if line.hasSuffix("\r") { line.removeLast() }
            var httpOnly = false
            if line.hasPrefix("#HttpOnly_") {
                httpOnly = true
                line.removeFirst("#HttpOnly_".count)
            } else if line.hasPrefix("#") {
                continue
            }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 7, !f[0].isEmpty, !f[5].isEmpty, let expires = Int64(f[4]), expires >= 0 else { continue }
            var domain = f[0]
            if f[1] == "TRUE", !domain.hasPrefix(".") { domain = "." + domain }
            out.append(Entry(domain: domain, path: f[2].isEmpty ? "/" : f[2], name: f[5], value: f[6],
                             secure: f[3] == "TRUE", httpOnly: httpOnly, expires: expires))
        }
        return out
    }

    // MARK: - Visit map

    private func loadVisits() -> [String: Double] {
        guard let url = directory?.appendingPathComponent(Self.visitFileName),
              let data = stored(at: url)?.plain,
              let map = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return map.filter { $0.value.isFinite }
    }

    private func saveVisits(_ map: [String: Double]) {
        guard let dir = ensureDirectory(), let data = try? JSONEncoder().encode(map) else { return }
        write(data, to: dir.appendingPathComponent(Self.visitFileName))
    }

    /// `navigate` to an http(s) URL: the site counts as visited now.
    func noteVisit(url: URL?) {
        guard let host = url?.host, !host.isEmpty else { return }
        var map = loadVisits()
        map[Self.site(of: host)] = Date().timeIntervalSince1970
        saveVisits(map)
    }

    // MARK: - Sync

    /// Lets the next `syncIfNeeded` run at once (tests).
    func resetSyncThrottle() {
        lastSyncStart = nil
    }

    /// Backs up the live cookies and restores missing ones. Returns at once
    /// within `syncInterval` of the last start or while a sync runs.
    func syncIfNeeded() async {
        if syncing { return }
        if let last = lastSyncStart, Date().timeIntervalSince(last) < Self.syncInterval { return }
        syncing = true
        lastSyncStart = Date()
        defer { syncing = false }
        await sync()
    }

    private func sync() async {
        let started = generation
        guard let dir = ensureDirectory() else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        let live = await store.allCookies().map(Entry.init)
        guard generation == started else { return }
        let now = Date()
        var visits = loadVisits()
        var backup = readBackup(in: dir, visits: &visits)
        backup += takeLegacy()

        // 2. Live sites count as visited now.
        let liveSites = Set(live.map(\.site))
        for site in liveSites { visits[site] = now.timeIntervalSince1970 }
        for site in Set(backup.map(\.site)) where visits[site] == nil { visits[site] = now.timeIntervalSince1970 }

        // 3. Retention and the site cap.
        var dropped = Set(visits.filter { now.timeIntervalSince1970 - $0.value > Self.retention }.keys)
        let surviving = visits.keys.filter { !dropped.contains($0) }
        if surviving.count > Self.maxDomains {
            let removable = surviving.filter { !liveSites.contains($0) }.sorted { visits[$0]! < visits[$1]! }
            dropped.formUnion(removable.prefix(surviving.count - Self.maxDomains))
        }

        // 4. Merge: backup entries still wanted, overwritten by live cookies.
        var merged: [String: Entry] = [:]
        for e in backup where !e.isExpired(at: now) && !dropped.contains(e.site) { merged[e.key] = e }
        for e in live { merged[e.key] = e }

        // 5. Files.
        for site in dropped { visits[site] = nil }
        saveVisits(visits)
        let bySite = Dictionary(grouping: merged.values, by: \.site)
        for (site, entries) in bySite {
            guard let url = file(for: site) else { continue }
            let data = Data(Self.render(entries).utf8)
            // A plain file from an older build is written again, sealed.
            let current = stored(at: url)
            if current?.sealed != true || current?.plain != data { write(data, to: url) }
        }
        for name in existingSiteFiles(in: dir) where bySite[name] == nil {
            if let url = file(for: name) { try? FileManager.default.removeItem(at: url) }
        }

        // 6. Restore what WebKit lost.
        let liveKeys = Set(live.map(\.key))
        var restored = 0
        for key in merged.keys.sorted() where !liveKeys.contains(key) {
            guard generation == started else { return }
            guard let entry = merged[key], let cookie = entry.cookie else { continue }
            await store.setCookie(cookie)
            restored += 1
        }
        if restored > 0 { logger.info("Restored \(restored) cookie(s) wiped from the browser store") }
    }

    /// Site names that have a file.
    private func existingSiteFiles(in dir: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return names.filter { $0.hasSuffix(".txt") && !$0.hasPrefix(".") }.map { String($0.dropLast(4)) }
    }

    /// Every backed-up entry. A file whose name is not its entries' site
    /// (written under the old last-two-labels rule, e.g. `co.uk.txt`) passes
    /// its visit time on to the sites its entries now belong to.
    private func readBackup(in dir: URL, visits: inout [String: Double]) -> [Entry] {
        var all: [Entry] = []
        for name in existingSiteFiles(in: dir) {
            guard let url = file(for: name), let plain = stored(at: url)?.plain,
                  let text = String(data: plain, encoding: .utf8) else { continue }
            let entries = Self.parse(text)
            all += entries
            let sites = Set(entries.map(\.site))
            guard !sites.isEmpty, sites != [name], let visited = visits[name] else { continue }
            for site in sites { visits[site] = max(visits[site] ?? 0, visited) }
            if !sites.contains(name) { visits[name] = nil }
        }
        return all
    }

    /// Entries from the legacy JSON file (folded in once, then deleted).
    private func takeLegacy() -> [Entry] {
        guard let url = legacyFile, FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let data = try? Data(contentsOf: url) else { return [] }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let name = item["name"] as? String, !name.isEmpty, let value = item["value"] as? String,
                  let domain = item["domain"] as? String, !domain.isEmpty else { return nil }
            let expiry = (item["expires"] as? NSNumber)?.doubleValue ?? 0
            return Entry(domain: domain, path: (item["path"] as? String) ?? "/", name: name, value: value,
                         secure: (item["secure"] as? Bool) ?? false, httpOnly: (item["httpOnly"] as? Bool) ?? false,
                         expires: expiry.isFinite && expiry > 0 ? Int64(min(expiry, 253_402_300_799)) : 0)
        }
    }

    // MARK: - Launch

    /// Seals plain files an older build left, without waiting for the next
    /// browser sync (which only browser use starts). Reads no cookie store.
    /// Does nothing without the key (before first unlock): the next launch or
    /// sync does it.
    func sealPlainFiles() {
        guard let dir = ensureDirectory() else { return }
        let names = existingSiteFiles(in: dir).map { $0 + ".txt" } + [Self.visitFileName]
        for name in names {
            let url = dir.appendingPathComponent(name)
            if let current = stored(at: url), !current.sealed { write(current.plain, to: url) }
        }
    }

    // MARK: - User edits

    /// After the settings screen deleted a site's cookies: that site's file
    /// becomes exactly the remaining live cookies, or goes (with its visit)
    /// when none remain.
    func reconcileDomainAfterUserEdit(_ domain: String) async {
        let site = Self.site(of: domain)
        guard ensureDirectory() != nil, let url = file(for: site) else { return }
        let started = generation
        let live = await WKWebsiteDataStore.default().httpCookieStore.allCookies().map(Entry.init)
            .filter { $0.site == site }
        guard generation == started else { return }
        if live.isEmpty {
            try? FileManager.default.removeItem(at: url)
            var visits = loadVisits()
            visits[site] = nil
            saveVisits(visits)
        } else {
            write(Data(Self.render(live).utf8), to: url)
        }
    }

    /// Deletes the whole backup (clear website data).
    func forgetAll() {
        generation &+= 1
        if let dir = directory { try? FileManager.default.removeItem(at: dir) }
        if let legacy = legacyFile { try? FileManager.default.removeItem(at: legacy) }
        lastSyncStart = nil
    }
}
