import Foundation

/// Requests the transcript takes from code that cannot reach its coordinator.
extension Notification.Name {
    /// The usage row was toggled on a block: re-snapshot so the footer row is
    /// added or removed.
    static let messageListNeedsResnapshot = Notification.Name("messageListNeedsResnapshot")

    /// The send queue mounted attachments onto a user message that is already
    /// on screen (`object` is the message id). The row's identity does not
    /// change, so nothing else would re-measure it, and a height measured
    /// before the tiles arrived would stick for the rest of the turn.
    static let senkoUserAttachmentsMounted = Notification.Name("senkoUserAttachmentsMounted")

    /// A row drew something of another height in place (a host's tool card changed state; `object` is the block id):
    /// its heights are dropped and it is measured again (`MessageListBlockResize` for the user info).
    static let messageListBlockResized = Notification.Name("messageListBlockResized")
}

/// `messageListBlockResized`'s user info.
enum MessageListBlockResize {
    /// True: the row brings itself into view (`MessageListViewport`), so a list following the bottom doesn't follow it.
    static let keepsPosition = "keepsPosition"
}
