import Combine
import Foundation
import UIKit

@MainActor
struct PermissionSettingsAdapter {
    let defaults: UserDefaults
    let notifications: NotificationCenter
    let commands: [OffloadCommandInfo]
    let changes: AnyPublisher<Void, Never>
    let writeLevel: (OffloadPermissionLevel, String) -> Void
    let readConfigEnabled: () -> Bool
    let writeConfigEnabled: (Bool) -> Void
    let readLearningEnabled: () -> Bool
    let writeLearningEnabled: (Bool) -> Void
    let beginClearSession: () -> ((String) async -> Bool)?
    let openSettings: () -> Void

    static func live() -> Self {
        let gate = SenkoConfigPermissionStore.shared
        let consent = VoiceCorrectionCollectionConsent.shared
        return Self(
            defaults: .standard, notifications: .default,
            commands: OffloadPermissionManager.allCommands,
            changes: Publishers.Merge(gate.objectWillChange, consent.objectWillChange)
                .eraseToAnyPublisher(),
            writeLevel: { OffloadPermissionManager.shared.setPermissionLevel($0, for: $1) },
            readConfigEnabled: { gate.enabled },
            writeConfigEnabled: { gate.enabled = $0 },
            readLearningEnabled: { consent.isEnabled },
            writeLearningEnabled: { consent.isEnabled = $0 },
            beginClearSession: {
                guard let db = VoiceCorrectionDB.shared else { return nil }
                return { table in await db.clearTable(table) }
            },
            openSettings: {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            })
    }
}
