import Foundation
func AppLocalized(_ key: String.LocalizationValue, comment: StaticString? = nil) -> String { String(localized: key, comment: comment) }
enum ModelsDevAPI { static func enrichModel(_ model: LLMModel) -> LLMModel { model } }
enum AppleAI { static let models: [LLMModel] = [] }
enum XAIModelsAPI { static let allModels: [LLMModel] = [] }
enum KimiModelsAPI { static let allModels: [LLMModel] = [] }
enum SenkoManaged {
 static let instanceID = "senko-managed"
 static var baseURL: URL? = URL(string: "https://managed.test")
 static var outputTokenLimit: Int { 4096 }
 static func prepareBackend() async throws {}
}
enum SenkoSessionKeychain { static func load() -> Data? { nil } }
struct ClaudeTokenStorage: Codable { var accessToken: String }
struct GeminiTokenStorage: Codable { var accessToken: String }
struct CodexTokenStorage: Codable { var accessToken: String }
struct XAITokenStorage: Codable { var accessToken: String }
struct KimiTokenStorage: Codable { var accessToken: String }
enum ProviderKeychainHelper {
 static var keys: [String:String] = [:]
 static func saveAPIKey(_ key: String, instanceId: String) { keys[instanceId] = key }
 static func deleteAPIKey(instanceId: String) { keys[instanceId] = nil }
 static func loadAPIKey(instanceId: String, caller: String = "") -> String? { keys[instanceId] }
 static func loadOAuthString(instanceId: String, account: String, caller: String = "") -> String? { nil }
 static func loadOAuthToken<T: Decodable>(instanceId: String, as: T.Type, caller: String = "") -> T? { nil }
}

enum AIDataSharingConsent { static func require() async throws {} }
enum SenkoUserAgent { static let `default` = "SenkoTest/1" }
enum VisionGroupResolver { static func attachmentPlaceholder(linuxPath: String?) -> String { "[Image]" } }
@MainActor final class ProviderConfigStore {
 static let shared = ProviderConfigStore()
 var instances: [ProviderInstance] = []
 var modelEntries: [ModelEntry] = []
 func instance(for id: String) -> ProviderInstance? { instances.first { $0.id == id } }
 func entries(for id: String) -> [ModelEntry] { modelEntries.filter { $0.providerInstanceId == id } }
}

@MainActor final class CodexOAuthManager {
 static let shared = CodexOAuthManager()
 func validAccessToken(instanceId: String) async throws -> String { "codex-token" }
 func accountId(instanceId: String) -> String? { nil }
}
@MainActor final class SenkoSessionStore {
 static let shared = SenkoSessionStore()
 var refreshes: [Bool] = []
 var signOutCount = 0
 func accessToken(forceRefresh: Bool = false) async throws -> String {
  refreshes.append(forceRefresh)
  return forceRefresh ? "refreshed-managed-token" : "managed-token"
 }
 func signOut() { signOutCount += 1 }
}

enum HostMemory { static var available: UInt64 = 1_073_741_824 }
func hostAvailableMemory() -> UInt64 { HostMemory.available }
enum SenkoAccountError: Error { case unavailable, signInRequired, accessPending, invalidResponse, storage, http(Int) }
enum SenkoAllowanceNotice { static func report(status: Int, body: Data) {} }
final class SenkoManagedStreams {
 static let shared = SenkoManagedStreams()
 func makeSession() -> URLSession { URLSession(configuration: .default) }
 func remove(_ session: URLSession) {}
}
enum SenkoManagedMedia {
 static func request(_ path: String, body: [String: Any]) async throws -> Data { throw SenkoAccountError.unavailable }
}
