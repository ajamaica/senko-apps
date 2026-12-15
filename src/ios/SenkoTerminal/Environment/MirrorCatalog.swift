import Foundation

/// A package source the device environment can be pointed at. Ids, base URLs and the
/// `mirror.*` keys are shared with Android and must not change.
enum MirrorCategory: String, CaseIterable, Identifiable, Sendable {
    case alpine, pip, npm

    var id: String { rawValue }

    /// The guest config file written for this category, without the leading slash.
    var configPath: String {
        switch self {
        case .alpine: "etc/apk/repositories"
        case .pip: "etc/pip/pip.conf"
        case .npm: "root/.npmrc"
        }
    }

    var title: String {
        switch self {
        case .alpine: AppLocalized("System packages (apk)")
        case .pip: AppLocalized("Python packages (pip)")
        case .npm: AppLocalized("Node.js packages (npm)")
        }
    }

    var symbol: String {
        switch self {
        case .alpine: "mountain.2"
        case .pip: "shippingbox"
        case .npm: "cube"
        }
    }

    var selectedKey: String { "mirror.selected.\(rawValue)" }
    var useCustomKey: String { "mirror.useCustom.\(rawValue)" }
}

struct MirrorEntry: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let baseURL: String
    let region: String
    let isOfficial: Bool
    let category: MirrorCategory

    /// Alpine mirrors are checked with the index of the bundled release; the others with the base.
    /// The release and architecture must match the bundled seed (`deps/prepare_alpine_rootfs.sh`).
    static let alpineRelease = "v3.21"
    static let alpineArch = "aarch64"

    var testURL: String {
        category == .alpine ? baseURL + "\(Self.alpineRelease)/main/\(Self.alpineArch)/APKINDEX.tar.gz" : baseURL
    }

    /// Region names are shown in the UI; the stored values are the English names.
    var regionTitle: String {
        switch region {
        case "Global": AppLocalized("Global")
        case "China": AppLocalized("China")
        case "Europe": AppLocalized("Europe")
        case "Asia": AppLocalized("Asia")
        default: region
        }
    }

    private init(_ category: MirrorCategory, _ suffix: String, _ name: String, _ baseURL: String, _ region: String,
                 official: Bool = false) {
        id = "\(category.rawValue).\(suffix)"
        self.name = name
        self.baseURL = baseURL
        self.region = region
        isOfficial = official
        self.category = category
    }

    static let allMirrors: [MirrorEntry] = [
        .init(.alpine, "official", "Official CDN", "https://dl-cdn.alpinelinux.org/alpine/", "Global", official: true),
        .init(.alpine, "tuna", "Tsinghua TUNA", "https://mirrors.tuna.tsinghua.edu.cn/alpine/", "China"),
        .init(.alpine, "aliyun", "Alibaba", "https://mirrors.aliyun.com/alpine/", "China"),
        .init(.alpine, "ustc", "USTC", "https://mirrors.ustc.edu.cn/alpine/", "China"),
        .init(.alpine, "huawei", "Huawei", "https://repo.huaweicloud.com/alpine/", "China"),
        .init(.alpine, "tencent", "Tencent", "https://mirrors.cloud.tencent.com/alpine/", "China"),
        .init(.alpine, "leaseweb", "LEASEWEB UK", "https://mirror.leaseweb.com/alpine/", "Europe"),
        .init(.alpine, "rwth", "RWTH Germany", "https://ftp.halifax.rwth-aachen.de/alpine/", "Europe"),
        .init(.alpine, "jaist", "JAIST Japan", "https://ftp.jaist.ac.jp/pub/Linux/alpine/", "Asia"),
        .init(.alpine, "kakao", "Kakao Korea", "https://mirror.kakao.com/alpine/", "Asia"),
        .init(.pip, "official", "Official PyPI", "https://pypi.org/simple/", "Global", official: true),
        .init(.pip, "tuna", "Tsinghua TUNA", "https://pypi.tuna.tsinghua.edu.cn/simple/", "China"),
        .init(.pip, "aliyun", "Alibaba", "https://mirrors.aliyun.com/pypi/simple/", "China"),
        .init(.pip, "ustc", "USTC", "https://mirrors.ustc.edu.cn/pypi/web/simple/", "China"),
        .init(.pip, "huawei", "Huawei", "https://repo.huaweicloud.com/repository/pypi/simple/", "China"),
        .init(.pip, "tencent", "Tencent", "https://mirrors.cloud.tencent.com/pypi/simple/", "China"),
        .init(.npm, "official", "Official npm", "https://registry.npmjs.org/", "Global", official: true),
        .init(.npm, "npmmirror", "npmmirror", "https://registry.npmmirror.com/", "China"),
        .init(.npm, "huawei", "Huawei", "https://repo.huaweicloud.com/repository/npm/", "China"),
        .init(.npm, "tencent", "Tencent", "https://mirrors.cloud.tencent.com/npm/", "China"),
    ]

    static func mirrors(for category: MirrorCategory) -> [MirrorEntry] { allMirrors.filter { $0.category == category } }

    /// The stored selection is a base URL; only an exact match selects a mirror.
    static func find(baseURL: String) -> MirrorEntry? { allMirrors.first { $0.baseURL == baseURL } }

    static func find(id: String) -> MirrorEntry? { allMirrors.first { $0.id == id } }

    /// The guest config file contents for this mirror (§9.5).
    var configContents: String {
        switch category {
        case .alpine:
            return "\(baseURL)\(Self.alpineRelease)/main\n\(baseURL)\(Self.alpineRelease)/community\n"
        case .pip:
            let host = URL(string: baseURL)?.host ?? ""
            return "[global]\nbreak-system-packages = true\nindex-url = \(baseURL)\ntrusted-host = \(host)\n"
        case .npm:
            return "registry=\(baseURL)\n"
        }
    }
}

/// The three speed bands of a measured latency.
enum MirrorLatencyBand: Equatable {
    case fast, moderate, slow

    init(ms: Int) {
        self = ms < 200 ? .fast : (ms < 500 ? .moderate : .slow)
    }
}

/// One mirror's speed-test outcome. `latencyMs` is nil on failure.
struct MirrorTestResult: Identifiable, Sendable, Equatable {
    let mirror: MirrorEntry
    let latencyMs: Int?
    let error: String?
    var id: String { mirror.id }

    /// Fastest first, failures last (in catalog order).
    static func sorted(_ results: [MirrorTestResult]) -> [MirrorTestResult] {
        let order = Dictionary(uniqueKeysWithValues: MirrorEntry.allMirrors.enumerated().map { ($1.id, $0) })
        return results.sorted { a, b in
            switch (a.latencyMs, b.latencyMs) {
            case let (x?, y?): return x != y ? x < y : (order[a.id] ?? 0) < (order[b.id] ?? 0)
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return (order[a.id] ?? 0) < (order[b.id] ?? 0)
            }
        }
    }
}
