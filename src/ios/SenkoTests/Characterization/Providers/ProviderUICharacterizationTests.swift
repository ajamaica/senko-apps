import Foundation
import XCTest
@testable import Senko

/// Pins the provider settings UI contracts that outside harnesses rely on
/// (providers spec §7.15, §7.19, §7.13; test gaps §7.24 2, 9, 19): the
/// accessibility identifiers used by `scripts/tests/*/ui_check.py` and
/// SenkoUITests, the quick-test kinds exposed to the debug RPC, the credential
/// row cache, and the session model display text.
@MainActor
final class ProviderUICharacterizationTests: XCTestCase {

    // MARK: §7.19 — identifier inventory

    private static var viewSources: String {
        let ios = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var text = ""
        for folder in ["Views/Providers", "SenkoProviders/Settings"] {
            let dir = ios.appendingPathComponent(folder)
            let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "swift" {
                text += (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            }
        }
        return text
    }

    /// Every identifier the UI harnesses query must still be declared in the
    /// provider views. Patterned ids are matched on their fixed prefix.
    func testAccessibilityIdentifiersReferencedByHarnesses() throws {
        let source = Self.viewSources
        try XCTSkipIf(source.isEmpty, "view sources not reachable from the test bundle")
        let exact = [
            "setup.cancel", "setup.back", "setup.name", "setup.endpoint", "setup.save", "setup.sign-in",
            "setup.options", "setup.manual", "setup.bearer", "setup.key", "setup.responses", "setup.append-v1",
            "setup.voice-services",
            "provider.label", "provider.api-key", "provider.endpoint", "provider.api-format", "provider.azure",
            "provider.enabled", "provider.refresh", "provider.export", "provider.manual-token", "provider.token-draft",
            "provider.remove-token", "provider.delete", "provider.reveal-key", "provider.user-agent",
            "provider.image-endpoint", "provider.append-v1",
            "model-editor.save", "model-editor.reset", "model-editor.force-thinking",
            "model-editor.thinking-supported", "model-editor.limit-warning",
            "picker.done", "picker.confirm", "picker.manage-groups", "picker.cancel", "picker.create-group",
            "probe.rerun", "models.addMenu",
        ]
        let prefixes = [
            "setup.provider.", "setup.voice.", "setup.method.", "provider.hide.", "provider.model.", "provider.remove.",
            "picker.entry.", "picker.group.", "picker.unavailable.", "picker.member.", "picker.expand-group.",
            "picker.expand-provider.", "probe.result.",
        ]
        let missingExact = exact.filter { !source.contains("accessibilityIdentifier(\"\($0)\")") }
        let missingPrefix = prefixes.filter { !source.contains("accessibilityIdentifier(\"\($0)") }
        XCTAssertEqual(missingExact, [])
        XCTAssertEqual(missingPrefix, [])
    }

    // MARK: Gap 19 — quick-test kinds (debug RPC contract)

    func testQuickTestKinds() {
        XCTAssertEqual(ModelProbeKind.allCases.map(\.rawValue), ["text", "imageGen", "speechOut", "transcription"])
        XCTAssertEqual(ModelProbeKind.plan(image: false, speech: false, transcription: false, text: false), [.text])
        XCTAssertEqual(ModelProbeKind.plan(image: true, speech: true, transcription: true, text: true),
                       [.imageGen, .speechOut, .transcription])
    }

    // MARK: Gap 2 — credential row cache

    func testCredentialRowCacheRevisionTTLAndInvalidate() {
        let cache = ProviderRowCredentialCache.shared
        let id = "char-row-\(UUID().uuidString)"
        var probes = 0
        let probe = { () -> ProviderRowCredentialCache.Display in
            probes += 1
            return .init(isConfigured: true, summary: "probe \(probes)")
        }
        XCTAssertEqual(cache.value(for: id, revision: 1, probe: probe).summary, "probe 1")
        XCTAssertEqual(cache.value(for: id, revision: 1, probe: probe).summary, "probe 1", "same revision within 15 s")
        XCTAssertEqual(cache.value(for: id, revision: 2, probe: probe).summary, "probe 2", "bumped revision re-probes")
        cache.invalidateAll()
        XCTAssertEqual(cache.value(for: id, revision: 2, probe: probe).summary, "probe 3", "invalidateAll re-probes")
        XCTAssertEqual(probes, 3)
    }

    // MARK: Gap 9 — session model display

    func testSessionModelDisplayTable() {
        let dir = CharTemp.directory("ui-display")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ProviderConfigStore(fileURL: dir.appendingPathComponent("provider-config.json"))
        let ok = "char-ui-ok-\(UUID().uuidString.prefix(6))", off = "char-ui-off-\(UUID().uuidString.prefix(6))"
        defer { [ok, off].forEach { ProviderKeychainHelper.deleteAPIKey(instanceId: $0) } }
        ProviderKeychainHelper.saveAPIKey("k", instanceId: ok)
        ProviderKeychainHelper.saveAPIKey("k", instanceId: off)
        store.addInstance(ProviderInstance(id: ok, label: "Good", providerType: .openAI, credentialType: .apiKey))
        store.addInstance(ProviderInstance(id: off, label: "Off", providerType: .openAI, credentialType: .apiKey, isEnabled: false))
        let hidden = ModelEntry(providerInstanceId: ok, model: LLMModel(id: "h", displayName: "Hidden One", provider: "x"), isHidden: true)
        let disabled = ModelEntry(providerInstanceId: off, model: LLMModel(id: "d", displayName: "Disabled One", provider: "x"))
        let good = ModelEntry(providerInstanceId: ok, model: LLMModel(id: "g", displayName: "Good One", provider: "x"))
        [hidden, disabled, good].forEach { _ = store.addEntry($0) }
        store.addGroup(ModelGroup(id: "grp", name: "Team", memberEntryIds: [hidden.id, disabled.id, good.id]))
        store.setBinding(SessionModelBinding(sessionId: "direct-missing",
                                             primarySource: .directEntry(modelEntryId: "gone/model")), for: "direct-missing")
        store.setBinding(SessionModelBinding(sessionId: "group-missing",
                                             primarySource: .group(groupId: "nope", resolvedEntryId: "")), for: "group-missing")
        store.setBinding(SessionModelBinding(sessionId: "direct", primarySource: .directEntry(modelEntryId: good.id)), for: "direct")

        let draft = SessionModelDisplay(store: store, draftGroupId: "grp")
        let plain = SessionModelDisplay(store: store)
        func detail(_ d: (providerLabel: String, modelName: String)?) -> String { d.map { "\($0.providerLabel)/\($0.modelName)" } ?? "nil" }
        let rows = [
            "draft-group name=\(draft.displayName(for: nil)) detail=\(detail(draft.resolvedDetail(for: nil)))",
            "no-binding name=\(plain.displayName(for: "unbound")) detail=\(detail(plain.resolvedDetail(for: "unbound")))",
            "direct-missing name=\(plain.displayName(for: "direct-missing"))",
            "group-missing name=\(plain.displayName(for: "group-missing"))",
            "direct name=\(plain.displayName(for: "direct")) detail=\(detail(plain.resolvedDetail(for: "direct")))",
        ]
        CharGolden.assertEqual(rows.joined(separator: "\n"), #"""
            draft-group name=Team detail=Good/Good One
            no-binding name=No model selected detail=nil
            direct-missing name=gone/model
            group-missing name=Group
            direct name=Good One detail=Good/Good One
            """#, "ui-session-model-display")
    }
}
