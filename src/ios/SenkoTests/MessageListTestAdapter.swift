import UIKit
@testable import Senko

/// Routes the characterisation tests to the message-list planning and
/// estimation code. The pre-rewrite copy of this file (kept with the PR's
/// verification scripts) called the old Coordinator statics; the tests
/// themselves are identical on both sides.
@MainActor
enum MLAdapter {
    static func estimateTextBlockHeight(_ s: String, width: CGFloat, scale: CGFloat, lineHeight: CGFloat) -> CGFloat {
        MessageListHeightEstimator.markdownHeight(s, width: width, scale: scale, lineHeight: lineHeight)
    }

    static func estimateItemHeight(_ item: MessageListItem, messages: [ChatMessage], width: CGFloat) -> CGFloat {
        MessageListHeightEstimator.estimate(item, in: messages, width: width)
    }

    static func measureUserBubbleHeight(_ m: ChatMessage, width: CGFloat) -> CGFloat? {
        var cache: [String: CGFloat] = [:]
        return MessageListHeightEstimator.userBubbleHeight(m, width: width, cache: &cache)
    }

    static func measureAttributedStringHeight(_ s: NSAttributedString, width: CGFloat) -> CGFloat {
        MessageListHeightEstimator.renderedTextHeight(s, width: width)
    }

    static func contentKey(_ item: MessageListItem, messages: [ChatMessage]) -> String {
        MessageListPlan.heightKey(for: item, in: MessageListTranscript(messages))
    }

    static func liveIds(_ messages: [ChatMessage], isProcessing: Bool) -> Set<UUID> {
        MessageListPlan.growingMessages(in: messages, isProcessing: isProcessing)
    }

    static func owner(_ item: MessageListItem) -> UUID? { item.messageId }

    static func belongs(_ item: MessageListItem, to id: UUID) -> Bool { item.continuesTurn(of: id) }
}
