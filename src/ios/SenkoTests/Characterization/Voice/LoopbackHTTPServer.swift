import Foundation
import Network

/// A tiny HTTP/1.1 server on 127.0.0.1 for tests whose code under test builds
/// its own `URLSession` (so a `URLProtocol` stub cannot reach it). Loopback IP
/// addresses are exempt from App Transport Security.
///
/// Each request is answered by `respond(path, body) -> (status, bytes)` and
/// recorded as (path, body).
final class LoopbackHTTPServer: @unchecked Sendable {
    struct Hit { let path: String; let body: Data }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "loopback-http")
    private let lock = NSLock()
    private var log: [Hit] = []
    private let respond: @Sendable (String, Data) -> (Int, Data)
    private(set) var port: UInt16 = 0

    init(respond: @escaping @Sendable (String, Data) -> (Int, Data)) throws {
        self.respond = respond
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
            if case .failed = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    var baseURL: String { "http://127.0.0.1:\(port)" }

    func hits() -> [Hit] { lock.lock(); defer { lock.unlock() }; return log }
    func clear() { lock.lock(); log = []; lock.unlock() }

    func stop() { listener.cancel() }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, done, error in
            guard let self else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let request = Self.parse(buf) {
                self.lock.lock(); self.log.append(Hit(path: request.0, body: request.1)); self.lock.unlock()
                let (status, body) = self.respond(request.0, request.1)
                var head = "HTTP/1.1 \(status) X\r\nContent-Length: \(body.count)\r\nContent-Type: application/octet-stream\r\nConnection: close\r\n\r\n"
                if status == 200 { head = head.replacingOccurrences(of: " X\r", with: " OK\r") }
                c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
            } else if done || error != nil {
                c.cancel()
            } else {
                self.read(c, buf)
            }
        }
    }

    /// (path, body) once headers and Content-Length bytes have arrived.
    private static func parse(_ buf: Data) -> (String, Data)? {
        guard let sep = buf.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buf[..<sep.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        let length = lines.dropFirst().compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        let body = buf[sep.upperBound...]
        guard body.count >= length else { return nil }
        return (path, Data(body.prefix(length)))
    }
}
