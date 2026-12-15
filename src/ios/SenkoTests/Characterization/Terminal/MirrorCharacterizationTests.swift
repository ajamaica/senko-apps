import Foundation
import XCTest
@testable import Senko

/// TF0 §9 / §15.3 M1–M5: mirror catalog, persisted keys, speed-test ordering
/// and auto-selection (HEAD requests answered by a URL-protocol stub), and the
/// guest config files written for each category.
@MainActor
final class MirrorCharacterizationTests: XCTestCase {
    private let vm = MirrorSpeedTestViewModel.shared
    private var savedDefaults: [String: Any?] = [:]
    private var savedSelection: [MirrorCategory: String] = [:]
    private var savedCustom: [MirrorCategory: Bool] = [:]
    private static let keys = MirrorCategory.allCases.flatMap { ["mirror.selected.\($0.rawValue)", "mirror.useCustom.\($0.rawValue)"] }
        + ["rootfs.freshInstall"]

    override func setUp() async throws {
        for key in Self.keys { savedDefaults[key] = UserDefaults.standard.object(forKey: key) }
        savedSelection = vm.selectedMirrorId
        savedCustom = vm.useCustomMirror
        MirrorStubProtocol.reset()
        URLProtocol.registerClass(MirrorStubProtocol.self)
    }

    override func tearDown() async throws {
        URLProtocol.unregisterClass(MirrorStubProtocol.self)
        vm.selectedMirrorId = savedSelection
        vm.useCustomMirror = savedCustom
        vm.results = [:]
        for (key, value) in savedDefaults {
            if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
    }

    // MARK: Catalog (§9.1)

    func testCatalogIdsBaseURLsRegionsAndOfficialFlags() {
        let rows = MirrorEntry.allMirrors.map { [$0.id, $0.baseURL, $0.region, $0.isOfficial ? "official" : "", $0.category.rawValue] }
        XCTAssertEqual(rows, [
            ["alpine.official", "https://dl-cdn.alpinelinux.org/alpine/", "Global", "official", "alpine"],
            ["alpine.tuna", "https://mirrors.tuna.tsinghua.edu.cn/alpine/", "China", "", "alpine"],
            ["alpine.aliyun", "https://mirrors.aliyun.com/alpine/", "China", "", "alpine"],
            ["alpine.ustc", "https://mirrors.ustc.edu.cn/alpine/", "China", "", "alpine"],
            ["alpine.huawei", "https://repo.huaweicloud.com/alpine/", "China", "", "alpine"],
            ["alpine.tencent", "https://mirrors.cloud.tencent.com/alpine/", "China", "", "alpine"],
            ["alpine.leaseweb", "https://mirror.leaseweb.com/alpine/", "Europe", "", "alpine"],
            ["alpine.rwth", "https://ftp.halifax.rwth-aachen.de/alpine/", "Europe", "", "alpine"],
            ["alpine.jaist", "https://ftp.jaist.ac.jp/pub/Linux/alpine/", "Asia", "", "alpine"],
            ["alpine.kakao", "https://mirror.kakao.com/alpine/", "Asia", "", "alpine"],
            ["pip.official", "https://pypi.org/simple/", "Global", "official", "pip"],
            ["pip.tuna", "https://pypi.tuna.tsinghua.edu.cn/simple/", "China", "", "pip"],
            ["pip.aliyun", "https://mirrors.aliyun.com/pypi/simple/", "China", "", "pip"],
            ["pip.ustc", "https://mirrors.ustc.edu.cn/pypi/web/simple/", "China", "", "pip"],
            ["pip.huawei", "https://repo.huaweicloud.com/repository/pypi/simple/", "China", "", "pip"],
            ["pip.tencent", "https://mirrors.cloud.tencent.com/pypi/simple/", "China", "", "pip"],
            ["npm.official", "https://registry.npmjs.org/", "Global", "official", "npm"],
            ["npm.npmmirror", "https://registry.npmmirror.com/", "China", "", "npm"],
            ["npm.huawei", "https://repo.huaweicloud.com/repository/npm/", "China", "", "npm"],
            ["npm.tencent", "https://mirrors.cloud.tencent.com/npm/", "China", "", "npm"],
        ])
        XCTAssertEqual(MirrorEntry.allMirrors.map(\.name), [
            "Official CDN", "Tsinghua TUNA", "Alibaba", "USTC", "Huawei", "Tencent", "LEASEWEB UK", "RWTH Germany",
            "JAIST Japan", "Kakao Korea", "Official PyPI", "Tsinghua TUNA", "Alibaba", "USTC", "Huawei", "Tencent",
            "Official npm", "npmmirror", "Huawei", "Tencent",
        ])
        XCTAssertEqual(MirrorCategory.allCases.map(\.rawValue), ["alpine", "pip", "npm"])
        XCTAssertEqual(MirrorCategory.allCases.map(\.configPath), ["etc/apk/repositories", "etc/pip/pip.conf", "root/.npmrc"])
    }

    func testTestURLs() {
        let alpine = MirrorEntry.mirrors(for: .alpine)
        XCTAssertTrue(alpine.allSatisfy { $0.testURL == $0.baseURL + "v3.21/main/aarch64/APKINDEX.tar.gz" })
        XCTAssertTrue((MirrorEntry.mirrors(for: .pip) + MirrorEntry.mirrors(for: .npm)).allSatisfy { $0.testURL == $0.baseURL })
    }

    // M5: stored values are matched back by base URL; ids and unknown URLs do not match.
    func testSelectionIsMatchedBackByBaseURL() {
        XCTAssertEqual(MirrorEntry.find(baseURL: "https://pypi.tuna.tsinghua.edu.cn/simple/")?.id, "pip.tuna")
        XCTAssertNil(MirrorEntry.find(baseURL: "pip.tuna"))
        XCTAssertNil(MirrorEntry.find(baseURL: "https://example.com/simple/"))
        XCTAssertNil(MirrorEntry.find(baseURL: "https://pypi.tuna.tsinghua.edu.cn/simple"), "exact match only")
        vm.selectedMirrorId[.pip] = nil
        vm.useCustomMirror[.pip] = true
        XCTAssertFalse(vm.isActive(for: .pip), "custom without a selection is not active")
        XCTAssertNil(vm.selectedMirror(for: .pip))
    }

    // §9.2 persisted keys
    func testSelectingPersistsBaseURLNotId() {
        vm.useCustomMirror[.npm] = false
        let entry = MirrorEntry.mirrors(for: .npm)[1]
        vm.selectMirror(entry)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "mirror.selected.npm"), "https://registry.npmmirror.com/")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "mirror.useCustom.npm") as? Bool, false)
        XCTAssertEqual(vm.selectedMirrorId[.npm], "npm.npmmirror")
        XCTAssertFalse(vm.isActive(for: .npm))
    }

    // M1
    func testCategoryRunSortsByLatencyWithFailuresLast() async throws {
        MirrorStubProtocol.plan = [
            "pypi.org": .ok(ms: 300),
            "pypi.tuna.tsinghua.edu.cn": .ok(ms: 100),
            "mirrors.aliyun.com": .status(503),
            "mirrors.ustc.edu.cn": .ok(ms: 50),
            "repo.huaweicloud.com": .fail,
            "mirrors.cloud.tencent.com": .status(404),
        ]
        vm.runTest(for: .pip)
        try await waitForTestEnd()
        let results = try XCTUnwrap(vm.results[.pip])
        XCTAssertEqual(results.prefix(3).map(\.mirror.id), ["pip.ustc", "pip.tuna", "pip.official"])
        XCTAssertEqual(Set(results.suffix(3).map(\.mirror.id)), ["pip.aliyun", "pip.huawei", "pip.tencent"])
        XCTAssertTrue(results.suffix(3).allSatisfy { $0.latencyMs == nil })
        let errors = Dictionary(uniqueKeysWithValues: results.map { ($0.mirror.id, $0.error ?? "") })
        XCTAssertEqual(errors["pip.aliyun"], "HTTP 503")
        XCTAssertEqual(errors["pip.tencent"], "HTTP 404")
        XCTAssertEqual(errors["pip.ustc"], "")
        let ustc = try XCTUnwrap(results.first?.latencyMs)
        XCTAssertGreaterThanOrEqual(ustc, 50)
        XCTAssertEqual(vm.testProgress, 1.0)
        XCTAssertEqual(vm.fastestResult(for: .pip)?.mirror.id, "pip.ustc")
        // Requests are HEAD with the 8 s timeout.
        let seen = MirrorStubProtocol.seen()
        XCTAssertEqual(Set(seen.map(\.method)), ["HEAD"])
        XCTAssertEqual(Set(seen.map(\.timeout)), [8])
        XCTAssertEqual(seen.count, 6)
    }

    func testCategoryRunDoesNotAutoSelect() async throws {
        vm.selectedMirrorId[.npm] = nil
        UserDefaults.standard.removeObject(forKey: "mirror.selected.npm")
        MirrorStubProtocol.plan = ["registry.npmmirror.com": .ok(ms: 10)]
        vm.runTest(for: .npm)
        try await waitForTestEnd()
        XCTAssertNil(vm.selectedMirrorId[.npm])
        XCTAssertNil(UserDefaults.standard.string(forKey: "mirror.selected.npm"))
    }

    // M2
    func testRunAllSelectsFastestForUnselectedCategoriesOnly() async throws {
        vm.selectedMirrorId[.pip] = nil
        vm.selectedMirrorId[.npm] = nil
        vm.selectedMirrorId[.alpine] = "alpine.kakao"
        vm.useCustomMirror[.pip] = false
        UserDefaults.standard.removeObject(forKey: "mirror.selected.pip")
        UserDefaults.standard.set(false, forKey: "mirror.useCustom.pip")
        MirrorStubProtocol.plan = [
            "pypi.tuna.tsinghua.edu.cn": .ok(ms: 40),
            "pypi.org": .ok(ms: 200),
            "registry.npmjs.org": .ok(ms: 30),
            "dl-cdn.alpinelinux.org": .ok(ms: 10),
        ]
        vm.runAllTests()
        try await waitForTestEnd()
        XCTAssertEqual(vm.selectedMirrorId[.pip], "pip.tuna")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "mirror.selected.pip"), "https://pypi.tuna.tsinghua.edu.cn/simple/")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "mirror.useCustom.pip") as? Bool, false, "custom is not turned on")
        XCTAssertEqual(vm.selectedMirrorId[.npm], "npm.official")
        XCTAssertEqual(vm.selectedMirrorId[.alpine], "alpine.kakao", "an existing selection is kept")
        XCTAssertEqual(vm.results.keys.count, 3)
        XCTAssertEqual(MirrorStubProtocol.seen().count, MirrorEntry.allMirrors.count)
    }

    // M3: auto-detect only on a fresh install, once.
    func testAutoDetectRequiresFreshInstallFlagAndClearsIt() async throws {
        UserDefaults.standard.removeObject(forKey: "rootfs.freshInstall")
        vm.autoDetectOnceIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(MirrorStubProtocol.seen().count, 0)

        for cat in MirrorCategory.allCases { vm.useCustomMirror[cat] = false }
        UserDefaults.standard.set(true, forKey: "rootfs.freshInstall")
        MirrorStubProtocol.plan = [
            "dl-cdn.alpinelinux.org": .ok(ms: 5),
            "pypi.org": .ok(ms: 5),
            "registry.npmjs.org": .ok(ms: 5),
        ]
        vm.autoDetectOnceIfNeeded()
        XCTAssertNil(UserDefaults.standard.object(forKey: "rootfs.freshInstall"), "removed before testing")
        try await waitForCount(MirrorEntry.allMirrors.count)
        try await waitForTestEnd()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(MirrorCategory.allCases.map { vm.useCustomMirror[$0] }, [false, false, false],
                       "official fastest → nothing enabled")
    }

    // M3 + M4: fastest non-official → custom on, persisted and applied; exact file bytes.
    func testAutoDetectAppliesNonOfficialAndWritesExactConfigFiles() async throws {
        let guard_ = try await Task.detached { try GuestConfigGuard() }.value
        defer { guard_.restore() }
        for cat in MirrorCategory.allCases { vm.useCustomMirror[cat] = false }
        UserDefaults.standard.set(true, forKey: "rootfs.freshInstall")
        MirrorStubProtocol.plan = [
            "mirrors.tuna.tsinghua.edu.cn": .ok(ms: 5),
            "pypi.tuna.tsinghua.edu.cn": .ok(ms: 5),
            "registry.npmmirror.com": .ok(ms: 5),
            "dl-cdn.alpinelinux.org": .ok(ms: 250),
            "pypi.org": .ok(ms: 250),
            "registry.npmjs.org": .ok(ms: 250),
        ]
        vm.autoDetectOnceIfNeeded()
        try await waitFor { MirrorCategory.allCases.allSatisfy { self.vm.useCustomMirror[$0] == true } }
        XCTAssertEqual(vm.selectedMirrorId[.alpine], "alpine.tuna")
        XCTAssertEqual(vm.selectedMirrorId[.pip], "pip.tuna")
        XCTAssertEqual(vm.selectedMirrorId[.npm], "npm.npmmirror")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "mirror.useCustom.alpine") as? Bool, true)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "mirror.selected.alpine"), "https://mirrors.tuna.tsinghua.edu.cn/alpine/")

        let expected: [MirrorCategory: String] = [
            .alpine: "https://mirrors.tuna.tsinghua.edu.cn/alpine/v3.21/main\nhttps://mirrors.tuna.tsinghua.edu.cn/alpine/v3.21/community\n",
            .pip: "[global]\nbreak-system-packages = true\nindex-url = https://pypi.tuna.tsinghua.edu.cn/simple/\ntrusted-host = pypi.tuna.tsinghua.edu.cn\n",
            .npm: "registry=https://registry.npmmirror.com/\n",
        ]
        for cat in MirrorCategory.allCases {
            let path = "/" + cat.configPath
            try await waitFor { (try? GuestConfigGuard.read(path)) == expected[cat] }
            XCTAssertEqual(try GuestConfigGuard.read(path), expected[cat], path)
            // The .bak is written once: an existing one is kept, else the original is copied.
            if let bak = (guard_.backups[path] ?? nil) ?? (guard_.originals[path] ?? nil) {
                XCTAssertEqual(try GuestConfigGuard.read(path + ".bak"), bak, "backup of the original")
            }
        }

        // Selecting another mirror while custom is on re-applies; the .bak is created once.
        vm.selectMirror(MirrorEntry.mirrors(for: .npm)[2])
        try await waitFor { (try? GuestConfigGuard.read("/root/.npmrc")) == "registry=https://repo.huaweicloud.com/repository/npm/\n" }
        if let bak = (guard_.backups["/root/.npmrc"] ?? nil) ?? (guard_.originals["/root/.npmrc"] ?? nil) {
            XCTAssertEqual(try GuestConfigGuard.read("/root/.npmrc.bak"), bak, ".bak is not overwritten")
        }

        // M4: turning custom off restores from .bak and keeps it.
        vm.setUseCustom(false, for: .alpine)
        XCTAssertEqual(UserDefaults.standard.object(forKey: "mirror.useCustom.alpine") as? Bool, false)
        let path = "/etc/apk/repositories"
        if let bak = (guard_.backups[path] ?? nil) ?? (guard_.originals[path] ?? nil) {
            try await waitFor { (try? GuestConfigGuard.read(path)) == bak }
            XCTAssertEqual(try GuestConfigGuard.read(path), bak, "restored from .bak")
            XCTAssertEqual(try GuestConfigGuard.read(path + ".bak"), bak, ".bak remains")
        }
    }

    // MARK: helpers

    private func waitForTestEnd(timeout: TimeInterval = 15) async throws {
        try await Task.sleep(for: .milliseconds(50))
        try await waitFor(timeout: timeout) { !self.vm.isTesting }
    }

    private func waitForCount(_ n: Int) async throws {
        try await waitFor { MirrorStubProtocol.seen().count >= n }
    }

    private func waitFor(timeout: TimeInterval = 15, _ cond: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !cond() {
            if Date() > end { return XCTFail("timed out waiting") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }
}

/// Snapshots the three guest config files (and whether a `.bak` existed) and
/// puts them back afterwards.
final class GuestConfigGuard: @unchecked Sendable {
    let originals: [String: String?]
    let backups: [String: String?]

    init() throws {
        try SandboxKernel.shared.boot()
        var o: [String: String?] = [:]
        var b: [String: String?] = [:]
        for cat in MirrorCategory.allCases {
            let path = "/" + cat.configPath
            o[path] = try? Self.read(path)
            b[path] = try? Self.read(path + ".bak")
        }
        originals = o
        backups = b
    }

    static func read(_ path: String) throws -> String {
        try SandboxKernel.shared.withFiles { files in String(decoding: try files.read(path), as: UTF8.self) }
    }

    func restore() {
        // Mirror writes run on the view model's own serial queue; give queued
        // applies time to land before putting the originals back.
        Thread.sleep(forTimeInterval: 1.5)
        for (path, original) in originals {
            if let original {
                try? SandboxKernel.shared.withFiles(writing: true) { files in
                    try Data(original.utf8).write(to: files.path(path, writing: true))
                }
            } else {
                try? RuntimeBrowserFiles.command("rm -f -- " + RuntimeBrowserFiles.quote(path))
            }
            if let bak = backups[path] ?? nil {
                try? SandboxKernel.shared.withFiles(writing: true) { files in
                    try Data(bak.utf8).write(to: files.path(path + ".bak", writing: true))
                }
            } else {
                try? RuntimeBrowserFiles.command("rm -f -- " + RuntimeBrowserFiles.quote(path + ".bak"))
            }
        }
    }
}

/// Answers the mirror HEAD requests: per-host latency, status or transport failure.
final class MirrorStubProtocol: URLProtocol, @unchecked Sendable {
    enum Answer { case ok(ms: Int), status(Int), fail }
    struct Seen { let host: String; let method: String; let timeout: TimeInterval }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _plan: [String: Answer] = [:]
    nonisolated(unsafe) private static var _seen: [Seen] = []
    private static let hosts = Set(MirrorEntry.allMirrors.compactMap { URL(string: $0.testURL)?.host })

    static var plan: [String: Answer] {
        get { lock.lock(); defer { lock.unlock() }; return _plan }
        set { lock.lock(); _plan = newValue; lock.unlock() }
    }
    static func seen() -> [Seen] { lock.lock(); defer { lock.unlock() }; return _seen }
    static func reset() { lock.lock(); _plan = [:]; _seen = []; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return hosts.contains(host)
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let host = request.url?.host ?? ""
        Self.lock.lock()
        Self._seen.append(Seen(host: host, method: request.httpMethod ?? "", timeout: request.timeoutInterval))
        let answer = Self._plan[host] ?? .status(404)
        Self.lock.unlock()
        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            switch answer {
            case .fail:
                self.client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            case .status(let code):
                self.respond(code)
            case .ok:
                self.respond(200)
            }
        }
        if case .ok(let ms) = answer {
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(ms), execute: finish)
        } else {
            DispatchQueue.global().async(execute: finish)
        }
    }

    private func respond(_ code: Int) {
        let r = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: r, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
