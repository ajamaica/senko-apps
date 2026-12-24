import XCTest
@testable import Senko

@MainActor
final class SettingsNavigationStateTests: XCTestCase {
    func testTargetsReplaceExistingPathAndRetainAdvancedRoot() {
        let cases: [(SettingsDeepLinkTarget, [SettingsDestination])] = [
            (.home, []),
            (.providers, [.providers]),
            (.providerDetail(instanceId: "provider"), [.providers, .providerDetail(instanceId: "provider")]),
            (.modelGroups, [.modelGroups]),
            (.modelGroupDetail(groupId: "group"), [.modelGroups, .modelGroupDetail(groupId: "group")]),
            (.usage, [.usage]),
            (.skills, [.skills]),
            (.soul, [.soul]),
            (.memory, [.memory]),
            (.storage, [.storage]),
            (.mountedFolders, [.mountedFolders]),
            (.sharedFolders, [.sharedFolders]),
            (.logs, [.logs]),
            (.appearance, [.appearance]),
            (.background, [.background]),
            (.about, [.about]),
            (.permissions, [.permissions]),
            (.environments, [.environments]),
            (.mcpIntegrations, [.mcpIntegrations]),
            (.mcpServerDetail(serverId: "server"), [.mcpServerDetail(serverId: "server")]),
            (.buildMachines, [.buildMachines]),
            (.integrations, [.integrations]),
            (.automations, [.automations])
        ]

        for (target, expectedPath) in cases {
            var state = SettingsNavigationState(path: [.about], advanced: true)
            state.receive(target)
            XCTAssertEqual(state.path, expectedPath, "Target: \(target)")
            XCTAssertTrue(state.advanced, "Target: \(target)")
        }
    }

    func testProviderDetailPreservesSlashIdentifier() {
        var state = SettingsNavigationState()
        state.receive(.providerDetail(instanceId: "provider/id"))
        XCTAssertEqual(state.path, [.providers, .providerDetail(instanceId: "provider/id")])
    }

    func testModelGroupDetailPreservesSlashIdentifier() {
        var state = SettingsNavigationState()
        state.receive(.modelGroupDetail(groupId: "group/id"))
        XCTAssertEqual(state.path, [.modelGroups, .modelGroupDetail(groupId: "group/id")])
    }

    func testMCPServerDetailPreservesSlashIdentifier() {
        var state = SettingsNavigationState()
        state.receive(.mcpServerDetail(serverId: "server/id"))
        XCTAssertEqual(state.path, [.mcpServerDetail(serverId: "server/id")])
    }

    func testPendingTargetIsConsumedOnceWithoutConsumingDestinationPayloads() {
        let coordinator = DeepLinkCoordinator()
        coordinator.pendingSettingsTarget = .logs
        coordinator.pendingLogsTab = "config-audit"
        coordinator.pendingEnvVarCreate = .init(key: "EXAMPLE", value: "fixture")
        coordinator.setFocus(rawQueryValue: "enhancedBackgroundExecution:true")
        let pendingFocus = coordinator.pendingFocus
        var state = SettingsNavigationState()

        state.consumePendingTarget(from: coordinator)

        XCTAssertEqual(state.path, [.logs])
        XCTAssertNil(coordinator.pendingSettingsTarget)
        XCTAssertEqual(coordinator.pendingLogsTab, "config-audit")
        XCTAssertEqual(coordinator.pendingEnvVarCreate?.key, "EXAMPLE")
        XCTAssertEqual(coordinator.pendingEnvVarCreate?.value, "fixture")
        XCTAssertEqual(coordinator.pendingEnvVarCreate?.note, "")
        XCTAssertEqual(coordinator.pendingFocus, pendingFocus)

        state.path.append(.about)
        state.consumePendingTarget(from: coordinator)

        XCTAssertEqual(state.path, [.logs, .about])
        XCTAssertEqual(coordinator.pendingLogsTab, "config-audit")
        XCTAssertEqual(coordinator.pendingEnvVarCreate?.key, "EXAMPLE")
        XCTAssertEqual(coordinator.pendingEnvVarCreate?.value, "fixture")
        XCTAssertEqual(coordinator.pendingFocus, pendingFocus)
    }
}
