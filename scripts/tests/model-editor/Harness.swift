import Foundation

@main struct EditorChecks {
    static func main() throws {
        let cases = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for line in cases {
            let input = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let entry = try JSONDecoder().decode(ModelEditorPolicy.Entry.self, from: JSONSerialization.data(withJSONObject: input["entry"]!))
            let seeded = try ModelEditorPolicy.evaluate(.seed, entry: entry)
            var draft = try JSONSerialization.jsonObject(with: encoder.encode(seeded.draft)) as! [String: Any]
            draft.merge(input["edits"] as? [String: Any] ?? [:]) { _, new in new }
            let state = try JSONDecoder().decode(ModelEditorPolicy.Draft.self, from: JSONSerialization.data(withJSONObject: draft))
            let operation = ModelEditorPolicy.Operation(rawValue: input["operation"] as! String)!
            let reply = try ModelEditorPolicy.evaluate(operation, entry: entry, draft: operation == .seed ? nil : state)
            print(String(decoding: try encoder.encode(reply), as: UTF8.self))
        }
    }
}
