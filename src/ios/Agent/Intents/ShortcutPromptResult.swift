import AppIntents

struct SendPromptResult: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Prompt Result", numericFormat: "Prompt Result")
    static var defaultQuery = SendPromptResultQuery()
    var id: String { sessionId }
    @Property(title: "Session ID") var sessionId: String
    @Property(title: "Run ID") var runId: String
    @Property(title: "Model") var modelName: String
    @Property(title: "Status") var status: String
    @Property(title: "Is New Session") var isNewSession: Bool
    @Property(title: "Prompt") var prompt: String
    @Property(title: "Response") var responseText: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(sessionId)", subtitle: "\(modelName) · \(status)") }
    init(sessionId: String, modelName: String, status: String, isNewSession: Bool,
         prompt: String = "", responseText: String = "", runId: String = "") {
        self.sessionId = sessionId; self.modelName = modelName; self.status = status
        self.isNewSession = isNewSession; self.prompt = prompt; self.responseText = responseText; self.runId = runId
    }
}
struct SendPromptResultQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SendPromptResult] { [] }
    func suggestedEntities() async throws -> [SendPromptResult] { [] }
}
