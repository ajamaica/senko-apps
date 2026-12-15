import Darwin
import XCTest
@testable import Senko

final class OAuthCallbackServerTests: XCTestCase {
    private var server: OAuthCallbackServer?

    override func tearDown() {
        server?.stop()
        server = nil
        super.tearDown()
    }

    private func start(path: String = "/callback", cors: [String] = []) throws -> OAuthCallbackServer {
        // Ports above the ones Senko registers (54545, 54546) and spread per test run. They sit in the host's
        // ephemeral range, so another process can hold one; try a few before failing.
        var attempt = 0
        while true {
            let port = UInt16(55_000 + Int.random(in: 0..<4_000))
            let made = OAuthCallbackServer(port: port, callbackPath: path, optionsCORSAllowedHosts: cors)
            do {
                try made.start()
                server = made
                return made
            } catch where attempt < 4 && providerMessage(error).contains("(errno \(EADDRINUSE))") {
                attempt += 1
            }
        }
    }

    func testSuccessfulCallbackDeliversCodeAndStateAndAnswers200() async throws {
        let server = try start()
        async let result = server.waitForCallback(timeout: 10)
        let reply = try Loopback.send("GET /callback?code=abc%2B1&state=s-1 HTTP/1.1\r\nHost: localhost\r\n\r\n", port: server.port)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 200 OK"), reply)
        XCTAssertTrue(reply.contains("Content-Type: text/html"))
        let value = try await result
        XCTAssertEqual(value, OAuthCallbackResult(code: "abc+1", state: "s-1"))
    }

    func testCallbackThatArrivesBeforeTheWaitIsKept() async throws {
        let server = try start(path: "/oauth2callback")
        _ = try Loopback.send("GET /oauth2callback?code=early HTTP/1.1\r\n\r\n", port: server.port)
        let value = try await server.waitForCallback(timeout: 5)
        XCTAssertEqual(value, OAuthCallbackResult(code: "early", state: nil))
    }

    func testMissingCodeAnswers400FailsWithProviderErrorAndKeepsListening() async throws {
        let server = try start()
        async let first = server.waitForCallback(timeout: 10)
        let reply = try Loopback.send("GET /callback?error=access_denied HTTP/1.1\r\n\r\n", port: server.port)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 400"), reply)
        do {
            _ = try await first
            XCTFail("expected a failure")
        } catch {
            let message = providerMessage(error)
            XCTAssertTrue(message.contains("access_denied"), message)
        }
        async let second = server.waitForCallback(timeout: 10)
        _ = try Loopback.send("GET /callback?code=retry HTTP/1.1\r\n\r\n", port: server.port)
        let value = try await second
        XCTAssertEqual(value.code, "retry")
    }

    func testEmptyCodeCountsAsMissing() throws {
        let server = try start()
        let reply = try Loopback.send("GET /callback?code=&state=x HTTP/1.1\r\n\r\n", port: server.port)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 400"), reply)
    }

    func testOtherPathsAnswer404() throws {
        let server = try start()
        let reply = try Loopback.send("GET /favicon.ico HTTP/1.1\r\n\r\n", port: server.port)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 404"), reply)
    }

    func testOptionsPreflightEchoesAllowedOriginOnly() throws {
        let server = try start(cors: ["auth.x.ai"])
        let allowed = try Loopback.send("OPTIONS /callback HTTP/1.1\r\nOrigin: https://auth.x.ai\r\n\r\n", port: server.port)
        XCTAssertTrue(allowed.hasPrefix("HTTP/1.1 204"), allowed)
        XCTAssertTrue(allowed.contains("Access-Control-Allow-Origin: https://auth.x.ai\r\n"))
        XCTAssertTrue(allowed.contains("Access-Control-Allow-Methods: GET, OPTIONS\r\n"))
        XCTAssertTrue(allowed.contains("Access-Control-Allow-Headers: *\r\n"))
        XCTAssertTrue(allowed.contains("Access-Control-Max-Age: 600\r\n"))
        let other = try Loopback.send("OPTIONS /callback HTTP/1.1\r\nOrigin: https://evil.example\r\n\r\n", port: server.port)
        XCTAssertTrue(other.contains("Access-Control-Allow-Origin: null\r\n"))
    }

    func testTimeoutFailsTheWait() async throws {
        let server = try start()
        do {
            _ = try await server.waitForCallback(timeout: 0.2)
            XCTFail("expected a timeout")
        } catch {
            let message = providerMessage(error)
            XCTAssertTrue(message.contains("timeout"), message)
        }
    }

    func testStopCancelsAPendingWait() async throws {
        let server = try start()
        let wait = Task { try await server.waitForCallback(timeout: 30) }
        try await Task.sleep(for: .milliseconds(100))
        server.stop()
        do {
            _ = try await wait.value
            XCTFail("expected cancellation")
        } catch {
            let message = providerMessage(error)
            XCTAssertTrue(message.contains("cancelled"), message)
        }
    }

    func testStopAfterSuccessKeepsTheResult() async throws {
        let server = try start()
        let wait = Task { try await server.waitForCallback(timeout: 30) }
        try await Task.sleep(for: .milliseconds(100))
        _ = try Loopback.send("GET /callback?code=done HTTP/1.1\r\n\r\n", port: server.port)
        server.stop()
        let value = try await wait.value
        XCTAssertEqual(value.code, "done")
    }

    /// Greptile on #511: stop() (for example from a Safari dismissal) landing
    /// between the callback and its HTTP reply must not cancel a success.
    func testStopBetweenCallbackAndReplyKeepsTheSuccess() async throws {
        let server = try start()
        let wait = Task { try await server.waitForCallback(timeout: 30) }
        try await Task.sleep(for: .milliseconds(100))
        server.beforeResponse = { [weak server] in server?.stop() }
        let reply = try Loopback.send("GET /callback?code=won&state=s HTTP/1.1\r\n\r\n", port: server.port)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 200 OK"), reply)
        let value = try await wait.value
        XCTAssertEqual(value, OAuthCallbackResult(code: "won", state: "s"))
    }

    func testStopBetweenCallbackAndReplyBeforeAnyWaitKeepsTheSuccess() async throws {
        let server = try start()
        server.beforeResponse = { [weak server] in server?.stop() }
        _ = try Loopback.send("GET /callback?code=early-win HTTP/1.1\r\n\r\n", port: server.port)
        let value = try await server.waitForCallback(timeout: 5)
        XCTAssertEqual(value.code, "early-win")
    }

    func testPortInUseThrows() throws {
        let first = try start()
        let blocker = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        defer { close(blocker) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(first.port + 1).bigEndian
        address.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(blocker, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        listen(blocker, 1)
        let second = OAuthCallbackServer(port: first.port + 1)
        XCTAssertThrowsError(try second.start())
    }

    func testRequestParsing() {
        let request = LoopbackRequest("GET /cb/x?code=a&state=b&code=ignored HTTP/1.1\r\nORIGIN:  https://a.test \r\nX: y\r\n\r\nbody")
        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.path, "/cb/x")
        XCTAssertEqual(request.query, ["code": "a", "state": "b"])
        XCTAssertEqual(request.headers["origin"], "https://a.test")
        XCTAssertEqual(LoopbackRequest("garbage").method, "")
        let malformed = LoopbackRequest("GET /callback?code=%zz%&state HTTP/1.1\r\nno-colon-line\r\n\r\n")
        XCTAssertTrue(malformed.path.hasPrefix("/callback"))
        XCTAssertTrue(malformed.headers.isEmpty)
        XCTAssertEqual(LoopbackRequest("").path, "")
    }

    func testTimeoutIsClampedToAFiniteDeadline() {
        XCTAssertEqual(OAuthCallbackServer.clampedTimeout(300), 300)
        XCTAssertEqual(OAuthCallbackServer.clampedTimeout(-5), 0)
        XCTAssertEqual(OAuthCallbackServer.clampedTimeout(.nan), 0)
        XCTAssertEqual(OAuthCallbackServer.clampedTimeout(.infinity), 86_400)
        XCTAssertEqual(OAuthCallbackServer.clampedTimeout(1e100), 86_400)
    }

    func testStartingTwiceKeepsOneListener() async throws {
        let server = try start()
        try server.start()
        async let result = server.waitForCallback(timeout: 10)
        _ = try Loopback.send("GET /callback?code=again HTTP/1.1\r\n\r\n", port: server.port)
        let value = try await result
        XCTAssertEqual(value.code, "again")
    }
}

/// The message of a `providerError`, or "" for any other error. The app's
/// `LLMError` may not cast to the test target's copy, so this reads it
/// through `CharEvents.error`, which handles both.
func providerMessage(_ error: Error) -> String {
    let text = CharEvents.error(error)
    guard text.hasPrefix("providerError("), text.hasSuffix(")") else { return "" }
    return String(text.dropFirst("providerError(".count).dropLast())
}

/// Minimal blocking HTTP client over a TCP socket, so the tests do not depend
/// on URLSession stubs or App Transport Security.
enum Loopback {
    struct Failure: Error { let step: String }

    static func send(_ request: String, port: UInt16) throws -> String {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw Failure(step: "socket") }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard connected == 0 else { throw Failure(step: "connect") }
        let bytes = Array(request.utf8)
        guard write(fd, bytes, bytes.count) == bytes.count else { throw Failure(step: "write") }
        var reply = [UInt8]()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = read(fd, &buffer, buffer.count)
            guard count > 0 else { break }
            reply += buffer[0..<count]
        }
        return String(decoding: reply, as: UTF8.self)
    }
}
