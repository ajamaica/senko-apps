import SwiftUI
import UIKit

extension Notification.Name {
    /// `object` is the block's `UUID`. Tells the list to drop that block's cached height.
    static let thinkingBlockToggled = Notification.Name("thinkingBlockToggled")
    /// See `ChatInputAppendRequest` for the payload.
    static let chatInputAppendRequested = Notification.Name("chatInputAppendRequested")
    /// `object` is the source URL string, for logging only. The list re-measures visible cells.
    static let senkoAttachmentSizeChanged = Notification.Name("senkoAttachmentSizeChanged")
    /// `userInfo["blockId"]` is the tool block's `UUID`.
    static let rerunFromToolBlock = Notification.Name("rerunFromToolBlock")
}

// MARK: - Add to Chat Input

/// The payload of `.chatInputAppendRequested`. Posters are views, so they name
/// their window; a chat in another window ignores the request.
enum ChatInputAppendRequest {
    private static let textKey = "text"
    private static let windowKey = "window"

    static func userInfo(text: String, from window: UIWindow?) -> [String: Any] {
        var info: [String: Any] = [textKey: text]
        if let window { info[windowKey] = window }
        return info
    }

    /// The text to append, or nil when the note is malformed or came from
    /// another window. A note that names no window, or a chat whose window is
    /// unknown, takes the text.
    static func text(in note: Notification, forChatIn window: UIWindow?) -> String? {
        guard let text = note.userInfo?[textKey] as? String else { return nil }
        guard let source = note.userInfo?[windowKey] as? UIWindow, let window else { return text }
        return source === window ? text : nil
    }
}

struct ChatInputAppendListener: ViewModifier {
    let vm: AIChatViewModel
    @Binding var inputFocused: Bool
    /// The scene's window, published at the app window root.
    @Environment(\.senkoWindow) private var chatWindow

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .chatInputAppendRequested)) { note in
            guard let text = ChatInputAppendRequest.text(in: note, forChatIn: chatWindow?.window) else { return }
            vm.appendToInputText(text)
            // The next turn, so the poster's own resignFirstResponder lands first.
            DispatchQueue.main.async { inputFocused = true }
        }
    }
}

// MARK: - Re-run from a tool block

struct RerunFromToolBlockListener: ViewModifier {
    let vm: AIChatViewModel

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .rerunFromToolBlock)) { note in
            Self.handle(note, vm: vm)
        }
    }

    /// Every mounted chat hears this; only the one holding the block acts. A
    /// second screen on the same view model finds the turn running or the
    /// block gone.
    static func handle(_ note: Notification, vm: AIChatViewModel) {
        guard let blockId = note.userInfo?["blockId"] as? UUID, !vm.isProcessing,
              vm.messages.contains(where: { message in message.blocks.contains { $0.id == blockId } })
        else { return }
        vm.retryFromToolBlock(blockId: blockId)
        vm.forceScrollToBottom.send()
    }
}

// MARK: - Immersive covers

struct DismissImmersiveCoversListener: ViewModifier {
    let onDismiss: () -> Void

    func body(content: Content) -> some View {
        content.onReceive(NotificationCenter.default.publisher(for: .dismissAllImmersivePresentations)
            .receive(on: DispatchQueue.main)) { _ in onDismiss() }
    }
}
