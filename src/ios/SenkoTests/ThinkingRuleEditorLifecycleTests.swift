import XCTest
import SwiftUI
@testable import Senko

@MainActor
final class ThinkingRuleEditorLifecycleTests: XCTestCase {
    func testHostedEditorPendingFailureAndRetryKeepDraftAndDismissOnlyAfterSuccess() async throws {
        let submission = ThinkingRuleEditorSubmission()
        let original = ThinkingRule(kind: .custom, scope: .allModels, wireFormat: .reasoningEffort(offValue: nil), label: "Retained draft")
        var pending: CheckedContinuation<Bool, Never>?
        var attempts = 0
        var dismissals = 0
        let editor = ThinkingRuleEditorView(instanceId: "test", existing: original, submission: submission,
            onSave: { draft in
                XCTAssertEqual(draft.label, "Retained draft")
                attempts += 1
                return await withCheckedContinuation { pending = $0 }
            }, onDismiss: { dismissals += 1 })
        let host = UIHostingController(rootView: editor)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true; window.rootViewController = nil }
        host.loadViewIfNeeded()
        for _ in 0..<100 where submission.saveAction == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(submission.saveAction, "Actual editor must install its Save action")
        submission.saveAction?()
        for _ in 0..<100 where pending == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(submission.isSaving)
        XCTAssertFalse(submission.canDismiss)
        XCTAssertEqual(dismissals, 0)
        submission.saveAction?()
        XCTAssertEqual(attempts, 1, "A pending save must not submit twice")
        pending?.resume(returning: false)
        pending = nil
        for _ in 0..<100 where submission.isSaving { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(submission.showError)
        XCTAssertTrue(submission.canDismiss)
        XCTAssertEqual(dismissals, 0)
        submission.showError = false
        submission.saveAction?()
        for _ in 0..<100 where pending == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(attempts, 2)
        pending?.resume(returning: true)
        pending = nil
        for _ in 0..<100 where submission.isSaving { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(dismissals, 1)
        submission.saveAction?()
        XCTAssertEqual(attempts, 2, "The closing editor must not submit again")
        XCTAssertEqual(dismissals, 1)
    }
}
