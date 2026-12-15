import Foundation
import XCTest
@testable import Senko

final class CloudVoiceAdapterTests: XCTestCase {
    private func provider(_ fixture: SocketFixture) -> XunfeiVoiceProvider {
        XunfeiVoiceProvider(providerId: "test", appId: "app", apiKey: "key", apiSecret: "secret", openSocket: fixture.open)
    }

    func testXunfeiCollectsFramesSignsEndpointAndSendsUTF8Text() async throws {
        let fixture = SocketFixture(frames: [
            .data(Data([9])), .string("heartbeat"),
            .string(#"{"code":0,"data":{"audio":"AQI=","status":1}}"#),
            .string(#"{"code":0,"data":{"audio":"%%%","status":1}}"#),
            .string(#"{"code":0,"data":{"audio":"AwQ=","status":2}}"#),
            .string(#"{"code":0,"data":{"audio":"BQY=","status":2}}"#)
        ])
        let result = try await provider(fixture).synthesize(.init(input: "café", voice: "voice-id"))
        XCTAssertEqual(result, VoicePCM.wav(Data([1, 2, 3, 4]), sampleRate: 16000))
        XCTAssertEqual(fixture.readCount, 5)
        XCTAssertEqual(fixture.cancelCount, 1)
        let url = try XCTUnwrap(fixture.url)
        XCTAssertEqual(url.host, "tts-api.xfyun.cn")
        XCTAssertEqual(url.path, "/v2/tts")
        XCTAssertEqual(url.scheme, "https")
        XCTAssertTrue(url.query?.contains("authorization=") == true)
        let sent = try XCTUnwrap(fixture.sent.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
        XCTAssertEqual((json["common"] as? [String: String])?["app_id"], "app")
        XCTAssertEqual(json["business"] as? [String: String], ["aue": "raw", "auf": "audio/L16;rate=16000", "vcn": "voice-id", "tte": "UTF8"])
        let payload = try XCTUnwrap(json["data"] as? [String: Any])
        XCTAssertEqual(payload["status"] as? Int, 2)
        XCTAssertEqual(payload["text"] as? String, Data("café".utf8).base64EncodedString())
    }

    func testXunfeiEmptyAndMissingVoiceUseDefault() async throws {
        for voice: String? in [nil, ""] {
            let fixture = SocketFixture(frames: [.string(#"{"code":0,"data":{"audio":"AQI=","status":2}}"#)])
            _ = try await provider(fixture).synthesize(.init(input: "hi", voice: voice))
            let sent = try XCTUnwrap(fixture.sent.first)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
            XCTAssertEqual((json["business"] as? [String: String])?["vcn"], "xiaoyan")
        }
    }

    func testXunfeiErrorStopsBeforeAudioAndClosesSocket() async {
        let fixture = SocketFixture(frames: [.string(#"{"code":101,"message":"quota","data":{"audio":"AQI=","status":2}}"#)])
        do {
            _ = try await provider(fixture).synthesize(.init(input: "hi"))
            XCTFail("Expected server error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("101"))
            XCTAssertTrue(error.localizedDescription.contains("quota"))
        }
        XCTAssertEqual(fixture.cancelCount, 1)
    }

    func testXunfeiEmptyCompletionAndReceiveFailureCloseSocket() async {
        for frames: [URLSessionWebSocketTask.Message] in [[.string(#"{"code":0,"data":{"status":2}}"#)], []] {
            let fixture = SocketFixture(frames: frames)
            do {
                _ = try await provider(fixture).synthesize(.init(input: "hi"))
                XCTFail("Expected empty audio or transport failure")
            } catch { }
            XCTAssertEqual(fixture.cancelCount, 1)
        }
    }

    func testXunfeiSendFailureClosesSocket() async {
        let fixture = SocketFixture(frames: [], failSend: true)
        do {
            _ = try await provider(fixture).synthesize(.init(input: "hi"))
            XCTFail("Expected send failure")
        } catch { XCTAssertEqual(error as? URLError, URLError(.cannotConnectToHost)) }
        XCTAssertEqual(fixture.cancelCount, 1)
        XCTAssertEqual(fixture.readCount, 0)
    }

    func testXunfeiCancellationClosesPendingReceive() async throws {
        let receiving = expectation(description: "Socket is receiving")
        let gate = PendingSpeechReceive()
        let provider = XunfeiVoiceProvider(providerId: "test", appId: "app", apiKey: "key", apiSecret: "secret", openSocket: { _ in
            SpeechSocket(send: { _ in }, receive: {
                try await withCheckedThrowingContinuation { continuation in
                    gate.install(continuation)
                    receiving.fulfill()
                }
            }, cancel: { gate.cancel() })
        })
        let task = Task { try await provider.synthesize(.init(input: "hi")) }
        await fulfillment(of: [receiving], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(gate.wasCancelled)
    }
}

private final class SocketFixture: @unchecked Sendable {
    let frames: [URLSessionWebSocketTask.Message]
    let failSend: Bool
    var url: URL?
    var sent: [String] = []
    var readCount = 0
    var cancelCount = 0
    init(frames: [URLSessionWebSocketTask.Message], failSend: Bool = false) {
        self.frames = frames
        self.failSend = failSend
    }
    func open(_ url: URL) -> SpeechSocket {
        self.url = url
        return SpeechSocket(send: { [self] text in
            if failSend { throw URLError(.cannotConnectToHost) }
            sent.append(text)
        }, receive: { [self] in
            guard readCount < frames.count else { throw URLError(.networkConnectionLost) }
            defer { readCount += 1 }
            return frames[readCount]
        }, cancel: { [self] in cancelCount += 1 })
    }
}

private final class PendingSpeechReceive: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URLSessionWebSocketTask.Message, Error>?
    private var cancelled = false
    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func install(_ next: CheckedContinuation<URLSessionWebSocketTask.Message, Error>) {
        lock.lock()
        if cancelled { lock.unlock(); next.resume(throwing: CancellationError()); return }
        continuation = next
        lock.unlock()
    }
    func cancel() {
        lock.lock()
        cancelled = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(throwing: CancellationError())
    }
}
