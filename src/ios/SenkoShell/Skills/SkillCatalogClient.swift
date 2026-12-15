import Foundation
import CryptoKit
@MainActor
struct SkillCatalogClient {
    enum Failure: Error { case invalidSlug, catalogChanged }
    private let request: @MainActor (String, Int) async throws -> Data
    private let temporaryRoot: URL
    init(request: (@MainActor (String, Int) async throws -> Data)? = nil,
         temporaryRoot: URL = FileManager.default.temporaryDirectory) {
        self.request = request ?? Self.liveRequest
        self.temporaryRoot = temporaryRoot
    }
    private func validSlug(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }
    private func bytes(_ path: String, limit: Int) async throws -> Data {
        let data = try await request(path, limit)
        guard data.count <= limit else { throw URLError(.dataLengthExceedsMaximum) }
        return data
    }
    func load() async throws -> [CatalogSkill] {
        let catalog = try JSONDecoder().decode(SkillCatalog.self, from: await bytes("", limit: 2 * 1024 * 1024))
        guard catalog.skills.allSatisfy({ validSlug($0.id) }) else { throw Failure.invalidSlug }
        return catalog.skills
    }
    func install(_ skill: CatalogSkill, importArchive: (URL) throws -> Void) async throws {
        guard validSlug(skill.id) else { throw Failure.invalidSlug }
        let data = try await bytes("/\(skill.id)/download", limit: 20 * 1024 * 1024)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard hash == skill.sha256 else { throw Failure.catalogChanged }
        try Task.checkCancellation()
        let file = temporaryRoot.appendingPathComponent("\(UUID()).zip")
        defer { try? FileManager.default.removeItem(at: file) }
        try data.write(to: file, options: .atomic)
        try Task.checkCancellation()
        try importArchive(file)
    }
    private static func liveRequest(_ path: String, limit: Int) async throws -> Data {
        #if DEBUG
        // Explicit UI-test transport fixture. Release builds always use the API;
        // decoding, digest validation, and archive installation stay unchanged.
        if ProcessInfo.processInfo.arguments.contains("--uitest-skill-catalog") {
            let environment = ProcessInfo.processInfo.environment
            let data: Data?
            if path.isEmpty {
                data = environment["UITEST_SKILL_CATALOG_JSON"]?.data(using: .utf8)
            } else if path == "/uitest-web-search/download" {
                data = environment["UITEST_SKILL_ARCHIVE_BASE64"].flatMap { Data(base64Encoded: $0) }
            } else {
                throw URLError(.resourceUnavailable)
            }
            guard let data, data.count <= limit else { throw URLError(.badServerResponse) }
            return data
        }
        #endif
        try await SenkoManaged.prepareBackend()
        guard let base = SenkoManaged.baseURL else { throw URLError(.badURL) }
        let url = base.appendingPathComponent("v1/skills" + path)
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        // Streaming bounds memory even if a response omits Content-Length.
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.expectedContentLength <= Int64(limit), response.url?.host == base.host else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

}


struct CatalogSkill: Decodable, Identifiable {
    let id: String
    let name: String
    let description: String
    let compatibility: String
    let sha256: String
}

private struct SkillCatalog: Decodable { let skills: [CatalogSkill] }
