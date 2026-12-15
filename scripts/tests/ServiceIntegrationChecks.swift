// Run: swiftc src/ios/Shared/ServiceIntegration.swift scripts/tests/ServiceIntegrationChecks.swift -o /tmp/integration-checks
// Then: /tmp/integration-checks src/shared/integrations/catalog.json
import Foundation

@main
struct ServiceIntegrationChecks {
    static func main() throws {
        let catalog = try JSONDecoder().decode([ServiceIntegration].self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
        let github = catalog.first { $0.id == "github" }!
        let notion = catalog.first { $0.id == "notion" }!
        let home = catalog.first { $0.id == "home_assistant" }!
        precondition(github.effectiveKey(values: ["GH_TOKEN": "first", "GITHUB_TOKEN": "second"]) == "GH_TOKEN")
        precondition(github.effectiveKey(values: ["GH_TOKEN": " ", "GITHUB_TOKEN": "second"]) == "GITHUB_TOKEN")
        precondition(notion.effectiveKey(values: ["NOTION_API_KEY": "existing"]) == "NOTION_API_KEY")
        precondition(home.environmentKeys == ["HOME_ASSISTANT_TOKEN", "HOME_ASSISTANT_URL"])
        let clean = try ServiceIntegration.cleanToken(" test_token\n")
        precondition(clean == "test_token")
        for invalid in ["", "a b", "a\r\nX-Header: value", "a\tb", "非ascii", String(repeating: "a", count: 1025)] {
            try rejects { _ = try ServiceIntegration.cleanToken(invalid) }
        }
        for invalid in ["", "homeassistant.local:8123", "file:///tmp/test", "https://user:pass@home.local", "https://home.local/api", "https://home.local/?token=test", "https://home.local/#secret", "https://home.local:70000", "http://home.local:8123"] {
            try rejects { _ = try IntegrationConnectionClient.serverURL(invalid, allowHTTP: false) }
        }
        let local = try IntegrationConnectionClient.request(integration: home, token: "test", server: "http://homeassistant.local:8123/", allowHTTP: true)
        precondition(local.url?.absoluteString == "http://homeassistant.local:8123/api/")
        precondition(local.value(forHTTPHeaderField: "Notion-Version") == nil)
        let request = try IntegrationConnectionClient.request(integration: notion, token: "test")
        precondition(request.url?.absoluteString == "https://api.notion.com/v1/users/me")
        precondition(request.value(forHTTPHeaderField: "Notion-Version") == "2026-03-11")
        let account = try IntegrationConnectionClient.account(data: Data(#"{"object":"user","id":"bot","name":"Workspace bot"}"#.utf8), status: 200, integration: notion)
        precondition(account == "Workspace bot")
        let api = try IntegrationConnectionClient.account(data: Data(#"{"message":"API running."}"#.utf8), status: 200, integration: home)
        precondition(api == "Home Assistant")
        for integration in catalog {
            for body in ["{}", "<html>Sign in</html>"] {
                try rejects { _ = try IntegrationConnectionClient.account(data: Data(body.utf8), status: 200, integration: integration) }
            }
            for status in [302, 401, 403, 429, 500] {
                try rejects { _ = try IntegrationConnectionClient.account(data: Data(), status: status, integration: integration) }
            }
        }

        let endpoints = ["todoist": "https://api.todoist.com/api/v1/user", "linear": "https://api.linear.app/graphql", "airtable": "https://api.airtable.com/v0/meta/whoami", "gitlab": "https://gitlab.com/api/v4/user"]
        for (id, endpoint) in endpoints {
            let request = try IntegrationConnectionClient.request(integration: catalog.first { $0.id == id }!, token: "test_secret")
            precondition(request.url?.absoluteString == endpoint)
            precondition(request.httpMethod == (id == "linear" ? "POST" : "GET"))
            if id == "gitlab" {
                precondition(request.value(forHTTPHeaderField: "PRIVATE-TOKEN") == "test_secret")
                precondition(request.value(forHTTPHeaderField: "Authorization") == nil)
            } else {
                precondition(request.value(forHTTPHeaderField: "Authorization") == (id == "linear" ? "test_secret" : "Bearer test_secret"))
            }
            if id == "linear" {
                let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: String]
                precondition(body["query"]!.contains("viewer { id name }"))
                precondition(!body["query"]!.contains("test_secret"))
            }
        }
        let samples: [(String, String, String)] = [
            ("todoist", #"{"id":"123","full_name":"Test User","token":"must-not-display"}"#, "Test User"),
            ("linear", #"{"data":{"viewer":{"id":"123","name":"Test User"}}}"#, "Test User"),
            ("airtable", #"{"id":"usr123"}"#, "usr123"),
            ("gitlab", #"{"id":123,"username":"tester"}"#, "@tester")]
        for (id, body, expected) in samples {
            let account = try IntegrationConnectionClient.account(data: Data(body.utf8), status: 200, integration: catalog.first { $0.id == id }!)
            precondition(account == expected)
        }
        try rejects {
            _ = try IntegrationConnectionClient.account(data: Data(#"{"data":{"viewer":{"id":"123","name":"Test"}},"errors":[{"message":"must-not-display"}]}"#.utf8), status: 200, integration: catalog.first { $0.id == "linear" }!)
        }
        print("Swift integration checks passed")
    }

    private static func rejects(_ block: () throws -> Void) throws {
        do { try block(); fatalError("Expected invalid configuration or response to be rejected") }
        catch is ServiceIntegration.ConnectionError { }
    }
}
