import XCTest
@testable import Senko

/// Copy raw row values on the database actor before returning them to a test.
/// Keep boxed nils and their types: a present SQL NULL differs from a missing key.
typealias ProviderConfigTestRow = [String: any Sendable]

extension ProviderConfigDB {
    func testLoadAllInstanceRows() throws -> [ProviderConfigTestRow] {
        try loadAllInstanceRows().map(testRowSnapshot)
    }

    func testLoadAllEntryRows() throws -> [ProviderConfigTestRow] {
        try loadAllEntryRows().map(testRowSnapshot)
    }

    func testLoadAllGroupRows() throws -> [ProviderConfigTestRow] {
        try loadAllGroupRows().map(testRowSnapshot)
    }

    func testInstanceRow(id: String) throws -> ProviderConfigTestRow? {
        try instanceRow(id: id).map(testRowSnapshot)
    }

    func testEntryRow(id: String) throws -> ProviderConfigTestRow? {
        try entryRow(id: id).map(testRowSnapshot)
    }

    func testGroupRow(id: String) throws -> ProviderConfigTestRow? {
        try groupRow(id: id).map(testRowSnapshot)
    }

    func testThinkingRuleRow(id: String) throws -> ProviderConfigTestRow? {
        try thinkingRuleRow(id: id).map(testRowSnapshot)
    }

    private func testRowSnapshot(_ row: [String: Any]) throws -> ProviderConfigTestRow {
        try row.mapValues { value -> any Sendable in
            // Exact type checks avoid bridging/coercing Bool, Int and Double.
            switch type(of: value) {
            case is String.Type: return value as! String
            case is Bool.Type: return value as! Bool
            case is Int.Type: return value as! Int
            case is Double.Type: return value as! Double
            case is Optional<String>.Type: return value as! String?
            case is Optional<Int>.Type: return value as! Int?
            case is Optional<Double>.Type: return value as! Double?
            default:
                throw RowSnapshotError.unsupportedValue(String(reflecting: type(of: value)))
            }
        }
    }

    private enum RowSnapshotError: Error {
        case unsupportedValue(String)
    }
}
