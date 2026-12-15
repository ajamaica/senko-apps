import Contacts
import Foundation

/// Pure parts of `apple-contacts`: argument parsing, matching and contact
/// serialization. Mirrors android-contacts' ContactsCommand.kt.
enum ContactsCommand {
    static let defaultListMax = 50
    static let defaultSearchMax = 20
    /// Shortest number treated as the same line when one number ends with the other.
    private static let minSuffixDigits = 7

    /// Scalars: nil = unchanged, "" = clear. iOS has no `note`: Apple limits
    /// contact notes to apps with the contacts.notes entitlement.
    struct Fields: Equatable {
        var given: String?
        var family: String?
        var org: String?
        var phones: [String] = []
        var emails: [String] = []
    }

    struct Removals: Equatable {
        var phones: [String] = []
        var emails: [String] = []
    }

    enum Request: Equatable {
        case list(max: Int)
        case search(query: String, max: Int)
        case get(id: String)
        case create(Fields)
        case update(id: String, fields: Fields, removals: Removals)
        case delete(id: String)

        var action: String {
            switch self {
            case .list: "list"
            case .search: "search"
            case .get: "get"
            case .create: "create"
            case .update: "update"
            case .delete: "delete"
            }
        }
    }

    struct ParseError: Error, Equatable {
        let message: String
    }

    private static let valueFlags: Set<String> = [
        "max", "n", "given", "family", "org", "note",
        "phone", "email", "add-phone", "remove-phone", "add-email", "remove-email",
    ]
    private static let outputFlags: Set<String> = ["compact", "q", "quiet"]

    /// `args` excludes argv[0], e.g. `["search", "ana", "--max", "5"]`.
    static func parse(_ args: [String]) -> Result<Request, ParseError> {
        var sub: String?
        var positional: [String] = []
        var values: [String: [String]] = [:]
        var i = 0
        while i < args.count {
            let a = args[i]
            guard a.hasPrefix("-"), a.count > 1 else {
                if sub == nil { sub = a } else { positional.append(a) }
                i += 1
                continue
            }
            let name = String(a.drop(while: { $0 == "-" }))
            let key: String
            var value: String?
            if let eq = name.firstIndex(of: "=") {
                key = String(name[..<eq])
                value = String(name[name.index(after: eq)...])
            } else {
                key = name
            }
            if outputFlags.contains(key), value == nil {
                i += 1
                continue
            }
            let label = "apple-contacts" + (sub.map { " \($0)" } ?? "")
            guard valueFlags.contains(key) else {
                return .failure(.init(message: "\(label): unknown option '\(a)'"))
            }
            if value == nil {
                i += 1
                guard i < args.count else { return .failure(.init(message: "\(label): --\(key) needs a value")) }
                value = args[i]
            }
            values[key, default: []].append(value ?? "")
            i += 1
        }
        guard let cmd = sub else { return .failure(.init(message: "apple-contacts: missing command")) }

        if values["note"] != nil {
            return .failure(.init(message: "apple-contacts \(cmd): --note is not supported on iOS (Apple restricts contact notes)"))
        }
        func all(_ keys: String...) -> [String] { keys.flatMap { values[$0] ?? [] } }

        var max: Int?
        if let raw = values["max"]?.last ?? values["n"]?.last {
            guard let n = Int(raw), n > 0 else {
                return .failure(.init(message: "apple-contacts \(cmd): --max must be a positive number"))
            }
            max = n
        }
        let fields = Fields(given: values["given"]?.last, family: values["family"]?.last, org: values["org"]?.last,
                            phones: all("phone", "add-phone"), emails: all("email", "add-email"))
        let removals = Removals(phones: all("remove-phone"), emails: all("remove-email"))
        let isBlank = { (s: String) in s.trimmingCharacters(in: .whitespaces).isEmpty }
        if (fields.phones + fields.emails + removals.phones + removals.emails).contains(where: isBlank) {
            return .failure(.init(message: "apple-contacts \(cmd): phone and email values must not be empty"))
        }
        let id = positional.first

        switch cmd {
        case "list":
            return .success(.list(max: max ?? defaultListMax))
        case "search":
            let query = positional.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !query.isEmpty else { return .failure(.init(message: "apple-contacts search: missing <query>")) }
            return .success(.search(query: query, max: max ?? defaultSearchMax))
        case "get":
            guard let id else { return .failure(.init(message: "apple-contacts get: missing <id>")) }
            return .success(.get(id: id))
        case "delete":
            guard let id else { return .failure(.init(message: "apple-contacts delete: missing <id>")) }
            return .success(.delete(id: id))
        case "create":
            guard [fields.given, fields.family, fields.org].contains(where: { !isBlank($0 ?? "") }) else {
                return .failure(.init(message: "apple-contacts create: needs --given, --family or --org"))
            }
            return .success(.create(fields))
        case "update":
            guard let id else { return .failure(.init(message: "apple-contacts update: missing <id>")) }
            guard fields != Fields() || removals != Removals() else {
                return .failure(.init(message: "apple-contacts update: nothing to change"))
            }
            return .success(.update(id: id, fields: fields, removals: removals))
        default:
            return .failure(.init(message: "apple-contacts: unknown command '\(cmd)'. Valid commands: list, search, get, create, update, delete."))
        }
    }

    // MARK: - Authorization

    enum Access: Equatable { case full, limited, denied, unanswered }

    /// `.notDetermined` after a prompt means it was dismissed, cancelled or timed out, not denied.
    static func access(for status: CNAuthorizationStatus) -> Access {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .unanswered
        default: .denied
        }
    }

    // MARK: - Matching

    /// Case- and accent-insensitive substring match ("jose" finds "José").
    static func textMatches(_ query: String, _ text: String) -> Bool {
        text.range(of: query.trimmingCharacters(in: .whitespaces),
                   options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    static func digits(_ s: String) -> String { String(s.filter { $0.isASCII && $0.isNumber }) }

    /// Digits to match phone numbers against, or nil when the query has fewer than 3.
    static func searchDigits(_ query: String) -> String? {
        let d = digits(query)
        return d.count >= 3 ? d : nil
    }

    /// Search match on `phone` for query digits `wanted`: the phone contains them, or the query
    /// is a fuller form of the phone (country code typed, local number stored, 7+ digits).
    static func phoneMatches(_ wanted: String, _ phone: String) -> Bool {
        let d = digits(phone)
        return d.contains(wanted) || (d.count >= minSuffixDigits && wanted.hasSuffix(d))
    }

    /// Same line: equal digits, or one ends with the other (7+ digits, so a country code may be missing).
    static func samePhone(_ a: String, _ b: String) -> Bool {
        let x = digits(a), y = digits(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let (short, long) = x.count <= y.count ? (x, y) : (y, x)
        return short.count >= minSuffixDigits && long.hasSuffix(short)
    }

    static func sameEmail(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(b.trimmingCharacters(in: .whitespaces)) == .orderedSame
    }

    /// Name substring, phone digit match (3+ digits), or email substring; case- and accent-insensitive.
    static func matches(_ query: String, name: String, phones: [String], emails: [String]) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        if textMatches(q, name) { return true }
        if let d = searchDigits(q), phones.contains(where: { phoneMatches(d, $0) }) { return true }
        return emails.contains { textMatches(q, $0) }
    }

    // MARK: - Serialization

    /// Keys for summaries, list and search. Never includes CNContactNoteKey.
    static var summaryKeys: [CNKeyDescriptor] {
        [CNContactIdentifierKey, CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey,
         CNContactPhoneNumbersKey, CNContactEmailAddressesKey].map { $0 as CNKeyDescriptor }
            + [CNContactFormatter.descriptorForRequiredKeys(for: .fullName)]
    }

    /// Keys for get, create and update results.
    static var detailKeys: [CNKeyDescriptor] {
        summaryKeys + [CNContactBirthdayKey, CNContactPostalAddressesKey].map { $0 as CNKeyDescriptor }
    }

    static func displayName(_ c: CNContact) -> String {
        if let n = CNContactFormatter.string(from: c, style: .fullName), !n.isEmpty { return n }
        let joined = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        return joined.isEmpty ? c.organizationName : joined
    }

    static func summary(_ c: CNContact) -> [String: Any] {
        var d: [String: Any] = ["id": c.identifier, "name": displayName(c)]
        let phones = c.phoneNumbers.map(\.value.stringValue).filter { !$0.isEmpty }
        if !phones.isEmpty { d["phones"] = phones }
        let emails = c.emailAddresses.map { $0.value as String }.filter { !$0.isEmpty }
        if !emails.isEmpty { d["emails"] = emails }
        return d
    }

    static func detail(_ c: CNContact) -> [String: Any] {
        var d = summary(c)
        if !c.givenName.isEmpty { d["given"] = c.givenName }
        if !c.familyName.isEmpty { d["family"] = c.familyName }
        if !c.organizationName.isEmpty { d["organization"] = c.organizationName }
        if let b = c.birthday, let s = birthday(b) { d["birthday"] = s }
        let addresses = c.postalAddresses
            .map { singleLine(CNPostalAddressFormatter.string(from: $0.value, style: .mailingAddress)) }
            .filter { !$0.isEmpty }
        if !addresses.isEmpty { d["addresses"] = addresses }
        return d
    }

    /// `YYYY-MM-DD`, or `--MM-DD` when the year is unknown.
    static func birthday(_ c: DateComponents) -> String? {
        guard let month = c.month, let day = c.day else { return nil }
        if let year = c.year { return String(format: "%04d-%02d-%02d", year, month, day) }
        return String(format: "--%02d-%02d", month, day)
    }

    static func singleLine(_ s: String) -> String {
        s.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// Applies scalar edits, removals, then additions. Returns the values actually removed.
    @discardableResult
    static func apply(_ f: Fields, removals: Removals, to c: CNMutableContact) -> (phones: [String], emails: [String]) {
        if let given = f.given { c.givenName = given }
        if let family = f.family { c.familyName = family }
        if let org = f.org { c.organizationName = org }
        var removedPhones: [String] = []
        c.phoneNumbers = c.phoneNumbers.filter { lv in
            let hit = removals.phones.contains { samePhone($0, lv.value.stringValue) }
            if hit { removedPhones.append(lv.value.stringValue) }
            return !hit
        }
        var removedEmails: [String] = []
        c.emailAddresses = c.emailAddresses.filter { lv in
            let hit = removals.emails.contains { sameEmail($0, lv.value as String) }
            if hit { removedEmails.append(lv.value as String) }
            return !hit
        }
        c.phoneNumbers += f.phones.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
        c.emailAddresses += f.emails.map { CNLabeledValue(label: CNLabelHome, value: $0 as NSString) }
        return (removedPhones, removedEmails)
    }
}
