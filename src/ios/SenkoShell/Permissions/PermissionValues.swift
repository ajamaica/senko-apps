import Foundation

enum OffloadPermissionLevel: Int, CaseIterable {
    case bypass = 0, askOnce = 1, notAllowed = 2
}
enum PermissionResult {
    case allowed
    case denied(String)
}
enum OffloadCommandCategory: String, CaseIterable {
    case privacy = "Privacy", media = "Media", system = "System"
}
struct OffloadCommandInfo {
    let name: String
    let displayLabel: String
    private let literalDescription: String
    private let descriptionTemplate: String?
    var description: String {
        guard let descriptionTemplate else { return literalDescription }
        let format = Bundle.main.localizedString(forKey: descriptionTemplate, value: descriptionTemplate, table: nil)
        let label = Bundle.main.localizedString(forKey: displayLabel, value: displayLabel, table: nil)
        return String(format: format, label)
    }
    let category: OffloadCommandCategory
    let showInSettings: Bool
    var defaultLevel: OffloadPermissionLevel = .bypass
    var checkedAtDispatch = false

    init(name: String, displayLabel: String, description: String, category: OffloadCommandCategory,
         showInSettings: Bool, defaultLevel: OffloadPermissionLevel = .bypass,
         checkedAtDispatch: Bool = false, descriptionTemplate: String? = nil) {
        self.name = name
        self.displayLabel = displayLabel
        self.literalDescription = description
        self.category = category
        self.showInSettings = showInSettings
        self.defaultLevel = defaultLevel
        self.checkedAtDispatch = checkedAtDispatch
        self.descriptionTemplate = descriptionTemplate
    }
}
let OFFLOAD_GLOBAL_SESSION_ID = "offload-global"

struct PermissionRequest: Identifiable {
    let id: String
    let commandName: String
    let displayLabel: String
    let description: String
    let fullCommand: String
    let continuation: CheckedContinuation<Bool, Never>

    var parsedArguments: [(key: String, value: String)] {
        let separators: Set<String> = ["&&", "||", ";", "|", ">", ">>", "<", "<<", "&"]
        let tokens = Array(fullCommand.split(whereSeparator: \.isWhitespace).dropFirst().map(String.init).prefix { !separators.contains($0) })
        var result: [(key: String, value: String)] = []
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            if token.hasPrefix("-") {
                let key = String(token.drop(while: { $0 == "-" }))
                if index + 1 < tokens.count, !tokens[index + 1].hasPrefix("-") {
                    result.append((key, tokens[index + 1])); index += 2
                } else {
                    result.append((key, "true")); index += 1
                }
            } else {
                result.append((index == 0 ? "Action" : "arg", token)); index += 1
            }
        }
        return result
    }
}
