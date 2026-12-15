import UIKit
import XCTest
@testable import Senko

/// The transcript takes the chat's row actions as one `ChatTranscriptActions`
/// value. These pin what a row offers with and without it.
@MainActor
final class MessageListActionsTests: XCTestCase {
    private final class Calls {
        var log: [String] = []
    }

    private func actions(_ calls: Calls) -> ChatTranscriptActions {
        ChatTranscriptActions(
            retryMessage: { calls.log.append("retryMessage \($0)") },
            retryLast: { calls.log.append("retryLast") },
            openSoulSettings: { calls.log.append("soul") },
            edit: { calls.log.append("edit \($0)") },
            deleteFrom: { calls.log.append("deleteFrom \($0)") },
            withdraw: { calls.log.append("withdraw \($0)") },
            resume: { calls.log.append("resume") },
            stop: { calls.log.append("stop") },
            compact: { calls.log.append("compact \($0)") },
            revertCompact: { calls.log.append("revertCompact") },
            forceSync: { calls.log.append("forceSync") },
            screenshot: { _ in calls.log.append("screenshot") })
    }

    private func coordinator(_ vm: AIChatViewModel, actions: ChatTranscriptActions?) -> CollectionViewMessageListV3.Coordinator {
        let coordinator = CollectionViewMessageListV3.Coordinator()
        coordinator.vm = vm
        coordinator.actions = actions
        return coordinator
    }

    func testWithoutActionsRowsOfferNoChatActions() {
        let vm = AIChatViewModel()
        let user = ChatMessage(role: .user, content: "Hello")
        let reply = ChatMessage(role: .assistant, content: "Hi", blocks: [AssistantBlock(kind: .text, content: "Hi")])
        let messages = [user, reply]
        let subject = coordinator(vm, actions: nil)
        for message in messages {
            let bridge = CellStateBridgeV2()
            subject.updateBridge(bridge, message: message, in: messages, initialSetup: true)
            XCTAssertNil(bridge.onRetry, "\(message.role)")
            XCTAssertNil(bridge.onEdit, "\(message.role)")
            XCTAssertNil(bridge.onDeleteFrom, "\(message.role)")
            XCTAssertNil(bridge.onCompact, "\(message.role)")
            XCTAssertNil(bridge.onForceSync, "\(message.role)")
            XCTAssertNil(bridge.onResume, "\(message.role)")
            // Not chat actions: copying a screenshot and reading aloud stay.
            XCTAssertNotNil(bridge.onCopyScreenshot)
        }
    }

    func testWithoutActionsRowsOfferNoStopResumeOrWithdraw() {
        let vm = AIChatViewModel()
        let queued = ChatMessage(role: .user, content: "Later", isQueued: true)
        let reply = ChatMessage(role: .assistant, content: "Hi", blocks: [AssistantBlock(kind: .text, content: "Hi")])
        let subject = coordinator(vm, actions: nil)
        let queuedBridge = CellStateBridgeV2()
        subject.updateBridge(queuedBridge, message: queued, in: [reply, queued], initialSetup: true)
        XCTAssertNil(queuedBridge.onWithdraw)
        XCTAssertNil(queuedBridge.onResume)
        vm.isProcessing = true
        defer { vm.isProcessing = false }
        let activeBridge = CellStateBridgeV2()
        subject.updateBridge(activeBridge, message: reply, in: [reply], initialSetup: true)
        XCTAssertTrue(activeBridge.isActiveMessage)
        XCTAssertNil(activeBridge.onStop)
        XCTAssertNil(activeBridge.onResume)

        // The same rows with actions do offer them.
        subject.actions = actions(Calls())
        subject.updateBridge(activeBridge, message: reply, in: [reply], initialSetup: true)
        XCTAssertNotNil(activeBridge.onStop)
        subject.updateBridge(queuedBridge, message: queued, in: [reply, queued], initialSetup: true)
        XCTAssertNotNil(queuedBridge.onWithdraw)
    }

    func testActionsReachTheChatWithTheRowsMessage() {
        let vm = AIChatViewModel()
        let calls = Calls()
        let user = ChatMessage(role: .user, content: "Hello")
        let reply = ChatMessage(role: .assistant, content: "Hi", blocks: [AssistantBlock(kind: .text, content: "Hi")])
        let messages = [user, reply]
        let subject = coordinator(vm, actions: actions(calls))

        let userBridge = CellStateBridgeV2()
        subject.updateBridge(userBridge, message: user, in: messages, initialSetup: true)
        userBridge.onRetry?()
        userBridge.onEdit?()
        userBridge.onDeleteFrom?()
        userBridge.onCompact?()
        userBridge.onForceSync?()

        let replyBridge = CellStateBridgeV2()
        subject.updateBridge(replyBridge, message: reply, in: messages, initialSetup: true)
        XCTAssertNil(replyBridge.onEdit)
        XCTAssertNil(replyBridge.onDeleteFrom)
        replyBridge.onRetry?()
        replyBridge.onResume?()

        XCTAssertEqual(calls.log, [
            "retryMessage \(user.id)", "edit \(user.id)", "deleteFrom \(user.id)", "compact \(user.id)",
            "forceSync", "retryLast", "resume",
        ])
    }

    /// Bridges are rarely rebuilt, so every action must reach the actions
    /// assigned now (a rebound chat), not the ones the row was built with.
    func testRowsCallTheNewestActionsAfterAnUpdate() {
        let vm = AIChatViewModel()
        let first = Calls(), second = Calls()
        let user = ChatMessage(role: .user, content: "Hello")
        let queued = ChatMessage(role: .user, content: "Later", isQueued: true)
        let reply = ChatMessage(role: .assistant, content: "Hi", blocks: [AssistantBlock(kind: .text, content: "Hi")])
        let subject = coordinator(vm, actions: actions(first))
        let userBridge = CellStateBridgeV2(), queuedBridge = CellStateBridgeV2(), replyBridge = CellStateBridgeV2()
        subject.updateBridge(userBridge, message: user, in: [user, reply], initialSetup: true)
        subject.updateBridge(queuedBridge, message: queued, in: [user, queued], initialSetup: true)
        subject.updateBridge(replyBridge, message: reply, in: [user, reply], initialSetup: true)
        vm.isProcessing = true
        let activeBridge = CellStateBridgeV2()
        subject.updateBridge(activeBridge, message: reply, in: [user, reply], initialSetup: true)
        vm.isProcessing = false

        subject.actions = actions(second)
        userBridge.onRetry?()
        userBridge.onEdit?()
        userBridge.onDeleteFrom?()
        userBridge.onCompact?()
        userBridge.onForceSync?()
        queuedBridge.onWithdraw?()
        replyBridge.onRetry?()
        replyBridge.onResume?()
        activeBridge.onStop?()

        XCTAssertEqual(first.log, [])
        XCTAssertEqual(second.log, [
            "retryMessage \(user.id)", "edit \(user.id)", "deleteFrom \(user.id)", "compact \(user.id)",
            "forceSync", "withdraw \(queued.id)", "retryLast", "resume", "stop",
        ])
    }

    func testRowsHoldNoActionsOrViewModelOfTheirOwn() {
        let vm = AIChatViewModel()
        let user = ChatMessage(role: .user, content: "Hello")
        weak var released: Calls?
        var subject: CollectionViewMessageListV3.Coordinator? = coordinator(vm, actions: nil)
        let bridge = CellStateBridgeV2()
        do {
            let calls = Calls()
            released = calls
            subject?.actions = actions(calls)
            subject?.updateBridge(bridge, message: user, in: [user], initialSetup: true)
            subject?.actions = nil
        }
        XCTAssertNil(released, "a built row must not keep an old chat's actions alive")
        XCTAssertNotNil(bridge.onRetry)
        subject = nil
        bridge.onRetry?()
    }
}
