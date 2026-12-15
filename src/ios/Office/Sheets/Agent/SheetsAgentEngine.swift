import Foundation

/// `SS_AGENT` on one workbook session (R4a: `SheetsEngine.agent`, src/shared/sheets/agent.md): the
/// outline, the capped Markdown read, the edit allowlist and the change summary all live in the
/// engine. A closure, so tests can stand in for the engine's answers.
typealias SheetsAgentCall = @Sendable (SheetsEngine, Data) async throws -> SheetsEngine.Output

enum SheetsAgentEngine {
    /// The engine's own `SS_AGENT`.
    static let live: SheetsAgentCall = { engine, request in try await engine.agent(request) }

    /// A request's JSON (`{"op": …}`).
    static func request(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    /// An answer as a JSON object; anything else is an `engine` failure.
    static func object(_ output: SheetsEngine.Output) throws -> [String: Any] {
        guard let object = (try? JSONSerialization.jsonObject(with: output.bytes)) as? [String: Any] else {
            throw SheetsCommand.Failure(code: .engine, message: "The spreadsheet engine gave an answer Senko can't read.")
        }
        return object
    }

    /// `SS_AGENT` with `object` as the request, its answer as a JSON object.
    static func call(_ call: SheetsAgentCall, _ engine: SheetsEngine, _ object: [String: Any]) async throws -> [String: Any] {
        do {
            return try self.object(try await call(engine, request(object)))
        } catch let error as SheetsEngine.BridgeError {
            throw SheetsCommand.Failure(error)
        }
    }

    /// `check_edit`: the allowlist. The batch text is spliced into the request as given (agent.md:
    /// never re-serialized). A refusal (thrown, or `"allowed": false`) keeps its code and message.
    static func checkEdit(_ call: SheetsAgentCall, _ engine: SheetsEngine, batch: String) async throws {
        let request = Data(("{\"op\":\"check_edit\",\"commands\":" + batch + "}").utf8)
        let answer: [String: Any]
        do {
            answer = try object(try await call(engine, request))
        } catch let error as SheetsEngine.BridgeError {
            throw SheetsCommand.Failure(error)
        }
        guard answer["allowed"] as? Bool == false else { return }
        let code = (answer["code"] as? String).flatMap(SheetsCommand.Code.init(rawValue:)) ?? .blocked
        throw SheetsCommand.Failure(code: code, message: answer["message"] as? String ?? "")
    }

    /// `summarize` since `before`: the engine's answer, or nil when it couldn't say (the edit
    /// itself is done; the summary is only a description).
    static func summarize(_ call: SheetsAgentCall, _ engine: SheetsEngine, before: UInt64) async -> [String: Any]? {
        try? await self.call(call, engine, ["op": "summarize", "before": before])
    }
}
