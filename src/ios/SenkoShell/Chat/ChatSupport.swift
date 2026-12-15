import Foundation
import SwiftUI
import UIKit

private struct SenkoChatSessionEnvironment: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var chatSessionId: String? {
        get { self[SenkoChatSessionEnvironment.self] }
        set { self[SenkoChatSessionEnvironment.self] = newValue }
    }
}

// style: exception (System alerts, menus and lists: holds a tool row's system menu content still)
struct EquatableMenuGate<Key: Equatable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content

    static func ==(lhs: Self, rhs: Self) -> Bool {
        lhs.key == rhs.key
    }

    var body: some View { content() }
}

struct ToolMenuKey: Equatable {
    let blockId: UUID
    let isProcessing: Bool
    let canRevokeMemoryWrite: Bool
}

enum ChatTurnOutcome {
    case finished
    case stopped
    case failed
}

enum ChatAccessibilityAnnouncer {
    @MainActor
    static func announceTurnEnded(_ outcome: ChatTurnOutcome) {
        guard UIAccessibility.isVoiceOverRunning else { return }
        let announcement: String
        switch outcome {
        case .finished: announcement = AppLocalized("Reply complete")
        case .stopped: announcement = AppLocalized("Generation stopped")
        case .failed: announcement = AppLocalized("Reply failed")
        }
        UIAccessibility.post(notification: .announcement, argument: announcement)
    }
}

extension View {
    func announceChatTurnEnd(isProcessing: Bool, outcomeAtEnd: @escaping () -> ChatTurnOutcome) -> some View {
        onChange(of: isProcessing) { previous, current in
            if previous && !current {
                ChatAccessibilityAnnouncer.announceTurnEnded(outcomeAtEnd())
            }
        }
    }
}
