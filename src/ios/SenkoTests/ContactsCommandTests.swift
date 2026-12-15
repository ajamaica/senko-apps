import Contacts
import XCTest
@testable import Senko

final class ContactsCommandTests: XCTestCase {
    private func ok(_ args: String...) throws -> ContactsCommand.Request {
        try ContactsCommand.parse(args).get()
    }

    private func invalid(_ args: String..., file: StaticString = #filePath, line: UInt = #line) -> String {
        guard case .failure(let e) = ContactsCommand.parse(args) else {
            XCTFail("expected invalid: \(args)", file: file, line: line)
            return ""
        }
        return e.message
    }

    // MARK: - Parsing

    func testListDefaultsAndMax() throws {
        XCTAssertEqual(try ok("list"), .list(max: 50))
        XCTAssertEqual(try ok("list", "--max", "5"), .list(max: 5))
        XCTAssertEqual(try ok("list", "-n", "7"), .list(max: 7))
        XCTAssertEqual(try ok("list", "--max=3"), .list(max: 3))
    }

    func testOutputFlagsAnywhere() throws {
        XCTAssertEqual(try ok("--compact", "list", "-q"), .list(max: 50))
        XCTAssertEqual(try ok("-q", "search", "ana", "--compact"), .search(query: "ana", max: 20))
    }

    func testBadMaxIsInvalid() {
        _ = invalid("list", "--max", "0")
        _ = invalid("list", "--max", "abc")
        _ = invalid("list", "--max")
    }

    func testSearchJoinsWordsAndNeedsQuery() throws {
        XCTAssertEqual(try ok("search", "Ana", "Ruiz", "--max", "4"), .search(query: "Ana Ruiz", max: 4))
        _ = invalid("search")
    }

    func testIdCommands() throws {
        XCTAssertEqual(try ok("get", "ABC:ABPerson"), .get(id: "ABC:ABPerson"))
        XCTAssertEqual(try ok("delete", "X1"), .delete(id: "X1"))
        _ = invalid("get")
        _ = invalid("delete")
    }

    func testCreateKeepsRepeatedValuesAndAliases() throws {
        let r = try ok("create", "--given", "Ana", "--family=Ruiz", "--phone", "+52 55 1", "--add-phone", "555", "--email", "a@x.mx")
        XCTAssertEqual(r, .create(.init(given: "Ana", family: "Ruiz", phones: ["+52 55 1", "555"], emails: ["a@x.mx"])))
    }

    func testCreateAcceptsOrganizationOnly() throws {
        XCTAssertEqual(try ok("create", "--org", "Taqueria Lupe"), .create(.init(org: "Taqueria Lupe")))
    }

    func testCreateNeedsAName() {
        _ = invalid("create", "--phone", "555")
        _ = invalid("create", "--given", "  ")
    }

    func testBlankPhoneOrEmailIsInvalid() {
        _ = invalid("create", "--given", "Ana", "--phone", "")
        _ = invalid("update", "3", "--remove-email", " ")
    }

    func testNoteIsRejectedOnIOS() {
        XCTAssertTrue(invalid("create", "--given", "Ana", "--note", "hi").contains("not supported on iOS"))
        XCTAssertTrue(invalid("update", "X", "--note", "").contains("not supported on iOS"))
    }

    func testUpdateParsesChangesAndRemovals() throws {
        let r = try ok("update", "X", "--org", "", "--add-email", "b@x.mx", "--remove-phone", "(55) 1234", "--remove-email", "A@X.MX")
        XCTAssertEqual(r, .update(id: "X", fields: .init(org: "", emails: ["b@x.mx"]),
                                  removals: .init(phones: ["(55) 1234"], emails: ["A@X.MX"])))
    }

    func testUpdateNeedsIdAndAChange() {
        _ = invalid("update", "--given", "Ana")
        _ = invalid("update", "X")
        _ = invalid("update", "X", "--compact")
    }

    func testLastScalarWins() throws {
        XCTAssertEqual(try ok("update", "1", "--given", "A", "--given", "B"),
                       .update(id: "1", fields: .init(given: "B"), removals: .init()))
    }

    func testUnknownOptionAndSubcommand() {
        XCTAssertTrue(invalid("list", "--bogus", "1").contains("unknown option"))
        XCTAssertTrue(invalid("frobnicate").contains("unknown command"))
        _ = invalid()
    }

    // MARK: - Matching

    func testPhoneMatchingIgnoresFormatting() {
        XCTAssertEqual(ContactsCommand.digits("+52 (55) 1234-5678"), "525512345678")
        XCTAssertTrue(ContactsCommand.samePhone("+52 55 1234 5678", "525512345678"))
        XCTAssertFalse(ContactsCommand.samePhone("", ""))
        XCTAssertFalse(ContactsCommand.samePhone("5512345678", "5512345679"))
    }

    func testSamePhoneIgnoresCountryCode() {
        XCTAssertTrue(ContactsCommand.samePhone("+52 55 1234-5678", "5512345678"))
        XCTAssertTrue(ContactsCommand.samePhone("(55) 1234 5678", "+52 55 1234 5678"))
        XCTAssertFalse(ContactsCommand.samePhone("1234", "551234"))
        XCTAssertFalse(ContactsCommand.samePhone("5512345678", "5512345670"))
    }

    func testPhoneSearchMatchesEitherDirection() {
        XCTAssertTrue(ContactsCommand.phoneMatches("525512345678", "55 1234 5678"))
        XCTAssertTrue(ContactsCommand.phoneMatches("1234", "+52 55 1234 5678"))
        XCTAssertFalse(ContactsCommand.phoneMatches("999", "55 1234 5678"))
        XCTAssertFalse(ContactsCommand.phoneMatches("525512345678", "5678"))
        XCTAssertTrue(ContactsCommand.matches("+52 55 1234 5678", name: "Ana", phones: ["55 1234 5678"], emails: []))
    }

    func testShortDigitQueriesDoNotMatchPhones() {
        XCTAssertNil(ContactsCommand.searchDigits("Al 12"))
        XCTAssertEqual(ContactsCommand.searchDigits("12-34"), "1234")
        XCTAssertFalse(ContactsCommand.matches("Al 12", name: "Ana Ruiz", phones: ["5512"], emails: []))
    }

    func testMatchesNamePhoneOrEmail() {
        let phones = ["+52 55 1234 5678"], emails = ["ana@example.com"]
        XCTAssertTrue(ContactsCommand.matches("ruiz", name: "Ana Ruiz", phones: phones, emails: emails))
        XCTAssertTrue(ContactsCommand.matches("(55) 1234", name: "Ana Ruiz", phones: phones, emails: emails))
        XCTAssertTrue(ContactsCommand.matches("EXAMPLE.com", name: "Ana Ruiz", phones: phones, emails: emails))
        XCTAssertFalse(ContactsCommand.matches("pedro", name: "Ana Ruiz", phones: phones, emails: emails))
    }

    func testSearchIgnoresAccents() {
        XCTAssertTrue(ContactsCommand.textMatches("jose", "José Pérez"))
        XCTAssertTrue(ContactsCommand.textMatches("JOSÉ", "jose perez"))
        XCTAssertFalse(ContactsCommand.textMatches("ana", "José Pérez"))
        XCTAssertTrue(ContactsCommand.matches("Jose", name: "José Pérez", phones: [], emails: []))
        XCTAssertTrue(ContactsCommand.matches("munoz", name: "Ana", phones: [], emails: ["ana.muñoz@x.mx"]))
    }

    func testEmailMatchingIgnoresCaseAndSpaces() {
        XCTAssertTrue(ContactsCommand.sameEmail(" Ana@X.mx", "ana@x.MX "))
        XCTAssertFalse(ContactsCommand.sameEmail("ana@x.mx", "ana@y.mx"))
    }

    // MARK: - Serialization

    func testBirthdayFormats() {
        XCTAssertEqual(ContactsCommand.birthday(DateComponents(year: 1990, month: 5, day: 21)), "1990-05-21")
        XCTAssertEqual(ContactsCommand.birthday(DateComponents(month: 5, day: 21)), "--05-21")
        XCTAssertNil(ContactsCommand.birthday(DateComponents(year: 1990)))
    }

    func testSingleLineJoinsAddressLines() {
        XCTAssertEqual(ContactsCommand.singleLine("Av. Reforma 222\n Juárez\n\nCDMX "), "Av. Reforma 222, Juárez, CDMX")
    }

    func testSummaryOmitsEmpties() {
        let c = CNMutableContact()
        c.givenName = "Ana"
        c.familyName = "Ruiz"
        let d = ContactsCommand.summary(c)
        XCTAssertEqual(d["name"] as? String, "Ana Ruiz")
        XCTAssertEqual(d["id"] as? String, c.identifier)
        XCTAssertNil(d["phones"])
        XCTAssertNil(d["emails"])
    }

    func testDisplayNameFallsBackToOrganization() {
        let c = CNMutableContact()
        c.organizationName = "Taqueria Lupe"
        XCTAssertEqual(ContactsCommand.displayName(c), "Taqueria Lupe")
    }

    func testDetailHasExtraFieldsAndNoNote() {
        let c = CNMutableContact()
        c.givenName = "Ana"
        c.organizationName = "Lupe"
        c.birthday = DateComponents(month: 2, day: 3)
        let addr = CNMutablePostalAddress()
        addr.street = "Av. Reforma 222"
        addr.city = "CDMX"
        c.postalAddresses = [CNLabeledValue(label: CNLabelHome, value: addr)]
        let d = ContactsCommand.detail(c)
        XCTAssertEqual(d["given"] as? String, "Ana")
        XCTAssertNil(d["family"])
        XCTAssertEqual(d["organization"] as? String, "Lupe")
        XCTAssertEqual(d["birthday"] as? String, "--02-03")
        XCTAssertEqual((d["addresses"] as? [String])?.count, 1)
        XCTAssertFalse((d["addresses"] as? [String])?.first?.contains("\n") ?? true)
        XCTAssertNil(d["note"])
    }

    func testApplyRemovesBeforeAddingAndReportsRemovals() {
        let c = CNMutableContact()
        c.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: "+52 55 1234 5678"))]
        c.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: "Ana@X.mx" as NSString)]
        let removed = ContactsCommand.apply(
            .init(given: "Ana", phones: ["5512345678"], emails: ["new@x.mx"]),
            removals: .init(phones: ["525512345678", "999"], emails: ["ana@x.mx"]),
            to: c)
        XCTAssertEqual(removed.phones, ["+52 55 1234 5678"])
        XCTAssertEqual(removed.emails, ["Ana@X.mx"])
        XCTAssertEqual(c.givenName, "Ana")
        XCTAssertEqual(c.phoneNumbers.map(\.value.stringValue), ["5512345678"])
        XCTAssertEqual(c.phoneNumbers.first?.label, CNLabelPhoneNumberMobile)
        XCTAssertEqual(c.emailAddresses.map { $0.value as String }, ["new@x.mx"])
        XCTAssertEqual(c.emailAddresses.first?.label, CNLabelHome)
    }

    func testApplyEmptyStringClearsAndNilKeeps() {
        let c = CNMutableContact()
        c.givenName = "Ana"
        c.organizationName = "Lupe"
        _ = ContactsCommand.apply(.init(org: ""), removals: .init(), to: c)
        XCTAssertEqual(c.givenName, "Ana")
        XCTAssertEqual(c.organizationName, "")
    }

    // MARK: - Authorization

    func testUnansweredPromptIsNotReportedAsDenied() {
        XCTAssertEqual(ContactsCommand.access(for: .notDetermined), .unanswered)
        XCTAssertEqual(ContactsCommand.access(for: .denied), .denied)
        XCTAssertEqual(ContactsCommand.access(for: .restricted), .denied)
        XCTAssertEqual(ContactsCommand.access(for: .authorized), .full)
        XCTAssertEqual(ContactsCommand.access(for: .limited), .limited)
    }
}
