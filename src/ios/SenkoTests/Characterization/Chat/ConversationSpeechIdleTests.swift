import XCTest
import AVFoundation
import ObjectiveC
import CryptoKit
@testable import Senko

private final class SpeakingStateProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var speaking = false
    func set(_ value: Bool) { lock.lock(); speaking = value; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return speaking }
}

@MainActor final class ConversationSpeechIdleTests: XCTestCase {
    func testFinishedAndCancelledCallbacksRespectSpeakingState() async throws {
        let state = SpeakingStateProbe()
        let method = try XCTUnwrap(class_getInstanceMethod(AVSpeechSynthesizer.self, #selector(getter: AVSpeechSynthesizer.isSpeaking)))
        let original = method_getImplementation(method)
        let getter: @convention(block) (AnyObject) -> Bool = { _ in state.get() }
        let replacement = imp_implementationWithBlock(getter)
        method_setImplementation(method, replacement)
        defer { method_setImplementation(method, original); imp_removeBlock(replacement) }
        let keepAlive = BackgroundKeepAliveManager.shared
        let enabled = keepAlive.backgroundSpeakEnabled
        keepAlive.backgroundSpeakEnabled = false
        defer { keepAlive.backgroundSpeakEnabled = enabled }
        let synth = AVSpeechSynthesizer()
        let delegate = SpeechFinishedDelegate()
        var idleCount = 0
        delegate.onIdle = { idleCount += 1 }
        var records: [[String: Any]] = []
        for (name, speaking, cancel) in [("finished-with-more-speech", true, false),
                                        ("cancelled-with-more-speech", true, true),
                                        ("finished-idle", false, false), ("cancelled-idle", false, true)] {
            state.set(speaking)
            let utterance = AVSpeechUtterance(string: "Fixture")
            if cancel { delegate.speechSynthesizer(synth, didCancel: utterance) }
            else { delegate.speechSynthesizer(synth, didFinish: utterance) }
            try await Task.sleep(nanoseconds: 200_000_000)
            records.append(["case": name, "idleCount": idleCount])
        }
        let bytes = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), "d7dcde8d66c1830667f5600f5502f6133a846edf5dc1585e2f2cef94da0ba8ac")
        print("SPEECH_IDLE_JSON " + bytes.base64EncodedString() + " END_RECORD")
        print("SPEECH_IDLE_SHA256 " + SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(records.count, 4)
    }
}
