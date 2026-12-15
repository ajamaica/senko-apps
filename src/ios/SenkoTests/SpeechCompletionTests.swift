import AVFoundation
import XCTest
@testable import Senko

final class SpeechCompletionTests: XCTestCase {
    @MainActor
    func testFinishedSpeechNotifiesConversationEvenWithoutBackgroundSpeech() async {
        let delegate = SpeechFinishedDelegate()
        let completed = expectation(description: "Speech completion reaches the conversation")
        delegate.onIdle = { completed.fulfill() }
        delegate.speechSynthesizer(AVSpeechSynthesizer(), didFinish: AVSpeechUtterance(string: "Done"))
        await fulfillment(of: [completed], timeout: 2)
    }

    @MainActor
    func testCancelledSpeechAlsoClearsWaitingState() async {
        let delegate = SpeechFinishedDelegate()
        let completed = expectation(description: "Cancellation reaches the conversation")
        delegate.onIdle = { completed.fulfill() }
        delegate.speechSynthesizer(AVSpeechSynthesizer(), didCancel: AVSpeechUtterance(string: "Cancelled"))
        await fulfillment(of: [completed], timeout: 2)
    }
}
