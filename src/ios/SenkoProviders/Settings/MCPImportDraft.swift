import Foundation
struct MCPImportDraft {
    var text = "" {
        didSet {
            parsed = []
            errorMessage = nil
        }
    }
    private(set) var parsed: [MCPServerConfig] = []
    private(set) var errorMessage: String?

    mutating func parse(using parse: (String) throws -> [MCPServerConfig]) {
        do {
            parsed = try parse(text)
            errorMessage = nil
        } catch {
            parsed = []
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func commit(using commit: ([MCPServerConfig]) -> Void) -> Bool {
        guard !parsed.isEmpty else { return false }
        commit(parsed)
        return true
    }
}
