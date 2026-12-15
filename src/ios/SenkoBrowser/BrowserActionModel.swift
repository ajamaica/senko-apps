import Foundation

// The agent-facing `browser_use` vocabulary: the action list, input parsing,
// user-agent profiles and the result type (browser-automation spec §2, §3.1).

/// Every `browser_use` action, in tool-schema order. The raw values are the
/// tool's `action` enum (contract); `allCases` feeds the schema directly.
enum BrowserAction: String, CaseIterable, Sendable {
    case navigate
    case screenshot
    case click
    case type
    case getText = "get_text"
    case scroll
    case getPageInfo = "get_page_info"
    case executeJS = "execute_js"
    case findElements = "find_elements"
    case hover
    case getReadable = "get_readable"
    case setUserAgent = "set_user_agent"
    case setViewport = "set_viewport"
    case getBackbone = "get_backbone"
    case fetch
    case newTab = "new_tab"
    case closeTab = "close_tab"
    case listTabs = "list_tabs"
    case getCookies = "get_cookies"
    case setCookies = "set_cookies"
    case scrollAndCollect = "scroll_and_collect"
    case waitForDomStable = "wait_for_dom_stable"
}

// MARK: - User-agent profiles

/// Browser identity (spec §3.1). The UA strings are product behaviour: sites
/// sniff them, so they stay byte-identical.
enum UserAgentProfile: String, CaseIterable, Identifiable, Sendable {
    case mobileSafari = "mobile_safari"
    case desktopSafari = "desktop_safari"
    case custom

    var id: String { rawValue }

    static let mobileUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    /// The profile's own UA string; nil for `custom`, whose string is stored
    /// separately (see `effectiveUserAgent(custom:)`).
    var userAgentString: String? {
        switch self {
        case .mobileSafari: return Self.mobileUserAgent
        case .desktopSafari: return Self.desktopUserAgent
        case .custom: return nil
        }
    }

    /// The UA a web view runs with: a non-empty custom string wins, then the
    /// profile's string, then the mobile string. Never WebKit's default.
    func effectiveUserAgent(custom: String?) -> String {
        if let custom, !custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return custom }
        return userAgentString ?? Self.mobileUserAgent
    }

    /// Default viewport in CSS pixels.
    var viewportSize: (width: Int, height: Int) {
        self == .desktopSafari ? (width: 1280, height: 800) : (width: 390, height: 844)
    }

    var displayName: String {
        switch self {
        case .mobileSafari: return "Mobile Safari"
        case .desktopSafari: return "Desktop Safari"
        case .custom: return "Custom"
        }
    }

    /// SF Symbol name.
    var icon: String {
        switch self {
        case .mobileSafari: return "iphone"
        case .desktopSafari: return "desktopcomputer"
        case .custom: return "pencil.line"
        }
    }

    var isDesktop: Bool { self == .desktopSafari }
}

// MARK: - Input

/// One parsed `browser_use` call (spec §2.2). Missing or wrong-typed fields
/// are absent (nil), never an error.
struct BrowserActionInput {
    let action: BrowserAction
    let url: String?
    let selector: String?
    let text: String?
    let coordinateX: Int?
    let coordinateY: Int?
    let direction: ScrollDirection?
    let amount: Int?
    let script: String?
    let userAgent: UserAgentProfile?
    let maxDepth: Int?
    let tabId: Int?
    let scrollCount: Int?
    let itemSelector: String?
    let keywords: [String]?
    let fuzzy: Bool?
    let timeout: Int?
    let viewportWidth: Int?
    let viewportHeight: Int?
    let viewportReset: Bool?
    let fullPage: Bool?
    /// Cookie objects for `set_cookies`, as decoded JSON.
    let cookies: [[String: Any]]?
    /// The HTTP method of a `fetch`, for the confirmations (`BrowserActionGuard`): nil is GET. Not parsed from the
    /// tool's JSON: `fetch` only GETs today (its script sends no method), so nothing sets it yet; a method-taking
    /// `fetch` sets it, and a write then asks first.
    let method: String?

    /// `direction` for `scroll` and `scroll_and_collect`.
    enum ScrollDirection: String, CaseIterable, Sendable {
        case up
        case down
    }

    init(action: BrowserAction, url: String?, selector: String?, text: String?, coordinateX: Int?,
         coordinateY: Int?, direction: ScrollDirection?, amount: Int?, script: String?, userAgent: UserAgentProfile?,
         maxDepth: Int?, tabId: Int?, scrollCount: Int? = nil, itemSelector: String? = nil,
         keywords: [String]? = nil, fuzzy: Bool? = nil, timeout: Int? = nil, viewportWidth: Int? = nil,
         viewportHeight: Int? = nil, viewportReset: Bool? = nil, fullPage: Bool? = nil,
         cookies: [[String: Any]]? = nil, method: String? = nil) {
        self.action = action
        self.url = url
        self.selector = selector
        self.text = text
        self.coordinateX = coordinateX
        self.coordinateY = coordinateY
        self.direction = direction
        self.amount = amount
        self.script = script
        self.userAgent = userAgent
        self.maxDepth = maxDepth
        self.tabId = tabId
        self.scrollCount = scrollCount
        self.itemSelector = itemSelector
        self.keywords = keywords
        self.fuzzy = fuzzy
        self.timeout = timeout
        self.viewportWidth = viewportWidth
        self.viewportHeight = viewportHeight
        self.viewportReset = viewportReset
        self.fullPage = fullPage
        self.cookies = cookies
        self.method = method
    }

    /// Parses a JSON object string. Nil when the text is not a JSON object or
    /// `action` is missing or not one of the raw values.
    static func parse(from json: String) -> BrowserActionInput? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let dict = object as? [String: Any] else { return nil }
        return parse(dict: dict)
    }

    /// Same rules as `parse(from:)`, for an already-decoded object.
    static func parse(dict: [String: Any]) -> BrowserActionInput? {
        guard let raw = dict["action"] as? String, let action = BrowserAction(rawValue: raw) else { return nil }
        let field = BrowserInputField(dict)
        return BrowserActionInput(
            action: action,
            url: field.string("url"),
            selector: field.string("selector"),
            text: field.string("text"),
            coordinateX: field.integer("coordinate_x", clamp: -1_000_000...1_000_000),
            coordinateY: field.integer("coordinate_y", clamp: -1_000_000...1_000_000),
            direction: field.string("direction").flatMap(ScrollDirection.init(rawValue:)),
            amount: field.integer("amount", clamp: -1_000_000...1_000_000),
            script: field.string("script"),
            userAgent: field.string("user_agent").flatMap(UserAgentProfile.init(rawValue:)),
            maxDepth: field.integer("max_depth", clamp: 0...1_000),
            tabId: field.integer("tab_id"),
            scrollCount: field.integer("scroll_count", clamp: 0...1_000),
            itemSelector: field.string("item_selector"),
            keywords: field.keywords("keywords"),
            fuzzy: field.bool("fuzzy"),
            timeout: field.integer("timeout", clamp: 0...3_600),
            viewportWidth: field.integer("viewport_width", clamp: 0...BrowserInputField.maxViewportSide),
            viewportHeight: field.integer("viewport_height", clamp: 0...BrowserInputField.maxViewportSide),
            viewportReset: field.bool("reset"),
            fullPage: field.bool("full_page"),
            cookies: field.cookies("cookies"))
    }
}

/// Typed, lenient reads from a decoded JSON object.
struct BrowserInputField {
    let dict: [String: Any]
    init(_ dict: [String: Any]) { self.dict = dict }

    func string(_ key: String) -> String? { dict[key] as? String }

    /// A JSON boolean only; numbers and strings are absent.
    func bool(_ key: String) -> Bool? {
        guard let n = dict[key] as? NSNumber, Self.isBoolean(n) else { return nil }
        return n.boolValue
    }

    /// An integral JSON number that fits in `Int`. Booleans, fractional or
    /// out-of-range numbers, and numeric strings are absent.
    func integer(_ key: String) -> Int? { dict[key].flatMap(Self.integer(from:)) }

    /// An integer pulled into `range`. Values far outside any sensible range
    /// (negative timeouts, billion-pixel viewports) are clamped here, so no
    /// later conversion (to `UInt64` nanoseconds, to a frame size) can trap.
    func integer(_ key: String, clamp range: ClosedRange<Int>) -> Int? {
        integer(key).map { min(max($0, range.lowerBound), range.upperBound) }
    }

    /// Largest accepted viewport side in CSS px.
    static let maxViewportSide = 8_192

    static func integer(from value: Any) -> Int? {
        guard let n = value as? NSNumber, !isBoolean(n) else { return nil }
        if !(n is NSDecimalNumber) {
            switch n.objCType.pointee {
            case 0x63, 0x73, 0x69, 0x6C, 0x71: // c s i l q (signed integers)
                return Int(exactly: n.int64Value)
            case 0x43, 0x53, 0x49, 0x4C, 0x51: // C S I L Q (unsigned)
                return Int(exactly: n.uint64Value)
            default:
                break
            }
        }
        let d = n.doubleValue
        guard d.isFinite, d.rounded(.towardZero) == d else { return nil }
        return Int(exactly: d)
    }

    static func isBoolean(_ n: NSNumber) -> Bool {
        CFGetTypeID(n as CFTypeRef) == CFBooleanGetTypeID()
    }

    /// An array of strings (each trimmed of spaces and tabs, empties dropped)
    /// or one string split on whitespace and newlines. Empty → absent.
    func keywords(_ key: String) -> [String]? {
        var out: [String] = []
        if let list = dict[key] as? [Any] {
            out = list.compactMap { $0 as? String }
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        } else if let text = dict[key] as? String {
            out = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        }
        return out.isEmpty ? nil : out
    }

    /// An array of objects, or a string holding one (trimmed). Anything else,
    /// including an array with a non-object item, is absent.
    func cookies(_ key: String) -> [[String: Any]]? {
        if let list = dict[key] as? [Any] { return Self.objects(list) }
        guard let text = (dict[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, let data = text.data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else { return nil }
        return Self.objects(list)
    }

    private static func objects(_ list: [Any]) -> [[String: Any]]? {
        var out: [[String: Any]] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let object = item as? [String: Any] else { return nil }
            out.append(object)
        }
        return out
    }
}

// MARK: - Result

/// What an action produced (spec §2.3).
struct BrowserActionResult {
    /// Model-facing text.
    var text: String
    var success: Bool
    /// Base64 JPEG the model sees (screenshot only).
    var base64Image: String?
    /// Host path of an image for the UI preview (screenshot or post-action
    /// snapshot).
    var imageFilePath: String?
    /// Page URL, stamped by the pool after the action.
    var pageURL: String?
    /// The tab the action ran on, stamped by the pool.
    var tabId: Int?
    /// `fetch` only: the body and the file name to save it under.
    var fetchedFileData: Data?
    var fetchedFileName: String?

    init(text: String, success: Bool = true, base64Image: String? = nil, imageFilePath: String? = nil,
         pageURL: String? = nil, tabId: Int? = nil, fetchedFileData: Data? = nil, fetchedFileName: String? = nil) {
        self.text = text
        self.success = success
        self.base64Image = base64Image
        self.imageFilePath = imageFilePath
        self.pageURL = pageURL
        self.tabId = tabId
        self.fetchedFileData = fetchedFileData
        self.fetchedFileName = fetchedFileName
    }

    /// A failed result. The `Error: ` prefix is contract: the CLI and the
    /// chat surface it verbatim.
    static func error(_ message: String) -> BrowserActionResult {
        BrowserActionResult(text: "Error: \(message)", success: false)
    }
}

// MARK: - Submit intent

/// Whether a `browser_use` click or Enter would submit a form, and whether that form has a password or payment field
/// (src/shared/browser/fixtures/submit-intent-cases.json `_rule`). The confirmations (Task 7) read it before the action
/// runs. Android twin: browser/BrowserFormFill.kt.
struct BrowserSubmitIntent: Decodable, Equatable {
    let submits: Bool
    let sensitive: Bool
    /// The submit control's label ("Send"), for the confirmation card; nil when it doesn't submit or has none.
    let label: String?

    /// What a page that didn't answer gets: treated as a submit, so Senko asks rather than submits unasked.
    static let unknown = BrowserSubmitIntent(submits: true, sensitive: false, label: nil)

    /// A `type` presses Enter when its text ends with a line break.
    static func pressesEnter(_ text: String?) -> Bool {
        guard let last = text?.unicodeScalars.last else { return false }
        return last == "\n" || last == "\r"
    }
}
