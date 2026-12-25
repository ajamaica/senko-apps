import Foundation

enum SettingsDestination: Hashable {
    case aiConnection
    case providers
    case providerDetail(instanceId: String)
    case modelGroups
    case modelGroupDetail(groupId: String)
    case usage
    case skills
    // [T-ios-assistant-header-open-soul]
    case soul
    case memory
    case storage
    case mountedFolders
    case sharedFolders
    case logs
    case appearance
    case background
    case about
    case permissions
    case environments
    case mcpIntegrations
    case mcpServerDetail(serverId: String)
    case buildMachines
    case integrations
    case automations
}

struct SettingsNavigationState: Equatable {
    var path: [SettingsDestination] = []
    var advanced = false

    mutating func receive(_ target: SettingsDeepLinkTarget) {
        switch target {
        case .home:
            path = []
        case .providers:
            path = [.providers]
        case .providerDetail(let id):
            path = [.providers, .providerDetail(instanceId: id)]
        case .modelGroups:
            path = [.modelGroups]
        case .modelGroupDetail(let id):
            path = [.modelGroups, .modelGroupDetail(groupId: id)]
        case .usage:
            path = [.usage]
        case .skills:
            path = [.skills]
        case .soul:
            path = [.soul]
        case .memory:
            path = [.memory]
        case .storage:
            path = [.storage]
        case .mountedFolders:
            path = [.mountedFolders]
        case .sharedFolders:
            path = [.sharedFolders]
        case .logs:
            path = [.logs]
        case .appearance:
            path = [.appearance]
        case .background:
            path = [.background]
        case .about:
            path = [.about]
        case .permissions:
            path = [.permissions]
        case .environments:
            path = [.environments]
        case .mcpIntegrations:
            path = [.mcpIntegrations]
        case .mcpServerDetail(let id):
            path = [.mcpServerDetail(serverId: id)]
        case .buildMachines:
            path = [.buildMachines]
        case .integrations:
            path = [.integrations]
        case .automations:
            path = [.automations]
        }
    }

    @MainActor
    mutating func consumePendingTarget(from coordinator: DeepLinkCoordinator) {
        guard let target = coordinator.pendingSettingsTarget else { return }
        receive(target)
        coordinator.pendingSettingsTarget = nil
    }
}
