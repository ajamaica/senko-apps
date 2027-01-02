#if DEBUG
import Darwin
import Foundation

/// Debug-only HTTP endpoint. Protocol fixtures live in debug-rpc-transport-ios.
final class DebugServer: @unchecked Sendable {
    private let lifecycle = NSLock()
    private var listener: Listener?
    private let capacity = Capacity()
    @MainActor private var dispatcher: DebugJSONRPC?

    /// LAN access is opt-in, including on the simulator. For development launch
    /// with `-debug.server.allowLAN YES`, then restart the listener after changes.
    static var allowsLAN: Bool { UserDefaults.standard.bool(forKey: "debug.server.allowLAN") }

    /// 8321, or the port given at launch with `-debug.server.port N`: simulators share
    /// the Mac's loopback, so two of them running at once need different ports.
    static var port: UInt16 {
        UInt16(exactly: UserDefaults.standard.integer(forKey: "debug.server.port")).flatMap { $0 == 0 ? nil : $0 } ?? 8321
    }

    func start(port: UInt16 = 8321) throws {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        if let listener, !listener.finished { return }
        try bindListener(port: port)
    }

    /// Foreground recovery always replaces the listening socket; a connect probe
    /// cannot establish that a suspended application's accept loop still works.
    func restartIfDead(port: UInt16 = 8321) {
        lifecycle.lock()
        defer { lifecycle.unlock() }
        listener?.stopAndWait()
        listener = nil
        do { try bindListener(port: port) }
        catch { NSLog("Debug RPC restart failed: %@", String(describing: error)) }
    }

    deinit { listener?.requestStop() }

    /// Caller holds lifecycle. The accept thread closes its own descriptor before
    /// restart binds again, preventing a stale loop from touching a reused fd.
    private func bindListener(port: UInt16) throws {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Self.socketError() }
        var transferred = false
        defer { if !transferred { Darwin.close(fd) } }
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw Self.socketError() }
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else { throw Self.socketError() }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr = in_addr(s_addr: inet_addr(Self.allowsLAN ? "0.0.0.0" : "127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(fd, 5) == 0 else { throw Self.socketError() }
        let next = try Listener(fd: fd) { [weak self] client, loopback in
            guard let self else { Darwin.close(client); return }
            self.accept(client, loopback: loopback)
        }
        listener = next
        transferred = true
        next.start()
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.dispatcher == nil { self.dispatcher = DebugJSONRPC(inspector: DebugViewInspector()) }
        }
    }

    private func accept(_ fd: Int32, loopback: Bool) {
        var enabled: Int32 = 1
        var timeout = timeval(tv_sec: 30, tv_usec: 0)
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0, fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0,
              fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0,
              setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            Darwin.close(fd)
            return
        }
        guard capacity.claimClient() else {
            let bytes = Self.busy.wire
            // The accept loop must never wait for a saturated client's socket.
            bytes.withUnsafeBytes { _ = Darwin.send(fd, $0.baseAddress, $0.count, MSG_DONTWAIT) }
            Darwin.close(fd)
            return
        }
        let quota = capacity
        let worker = Thread { [weak self, quota] in
            defer { Darwin.close(fd); quota.releaseClient() }
            do {
                let request = try Self.readRequest(fd, quota: quota)
                guard let owner = self else { return }
                let reply = Reply()
                Task.detached(priority: .utility) {
                    reply.complete(await owner.route(request, loopback: loopback))
                }
                Self.write(reply.wait(), to: fd)
                withExtendedLifetime(request) {}
            } catch let failure as ReadFailure {
                Self.write(failure.response, to: fd)
            } catch {
                // EOF, reset and receive timeout close only this connection.
            }
        }
        worker.name = "SenkoDebugRPC.connection"
        worker.qualityOfService = .utility
        worker.start()
    }

    private struct Request: @unchecked Sendable {
        let method: String
        let path: String
        let accept: String
        let body: Data
        let reservation: Reservation
    }

    private struct Response: Sendable {
        let status: String
        let type: String
        let body: Data
        init(_ status: String, _ text: String, type: String = "application/json") {
            self.status = status
            self.type = type
            body = Data(text.utf8)
        }
        var wire: Data {
            Data("HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(body.count)\r\nConnection: close\r\nAccess-Control-Allow-Origin: *\r\n\r\n".utf8) + body
        }
    }

    private struct ReadFailure: Error { let response: Response }
    private static let busy = rpcError("503 Service Unavailable", -32000, "Debug server is busy")

    private static func readRequest(_ fd: Int32, quota: Capacity) throws -> Request {
        // A trickling peer must not renew the receive timeout for every byte.
        let deadline = ProcessInfo.processInfo.systemUptime + 30
        let delimiter = Data([13, 10, 13, 10])
        let headerLimit = 16 * 1024
        var buffered = Data()
        var boundary: Range<Data.Index>?
        while boundary == nil {
            let chunk = try receive(fd, maximum: 4096, deadline: deadline)
            buffered.append(chunk)
            boundary = buffered.range(of: delimiter)
            if (boundary?.upperBound ?? buffered.count) > headerLimit {
                throw ReadFailure(response: rpcError("431 Request Header Fields Too Large", -32600, "Request headers exceed 16 KiB"))
            }
        }
        guard let boundary,
              let header = String(data: buffered[..<boundary.lowerBound], encoding: .utf8) else {
            throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Malformed request headers"))
        }
        let lines = header.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2 else {
            throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Malformed request line"))
        }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let separator = line.firstIndex(of: ":") else {
                throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Malformed request headers"))
            }
            let name = line[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if name == "content-length", headers[name] != nil {
                throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Duplicate Content-Length"))
            }
            headers[name] = value
        }
        var length = 0
        if let text = headers["content-length"] {
            guard !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }), let decoded = Int(text) else {
                throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Invalid Content-Length"))
            }
            length = decoded
        }
        guard length <= Capacity.maximumBodyBytes else {
            throw ReadFailure(response: rpcError("413 Payload Too Large", -32600, "Request body exceeds 64 MiB"))
        }
        if headers["transfer-encoding"] != nil && headers["content-length"] != nil {
            throw ReadFailure(response: rpcError("400 Bad Request", -32600, "Ambiguous body framing"))
        }
        guard let reservation = quota.reserve(length) else { throw ReadFailure(response: busy) }
        var body = Data(buffered[boundary.upperBound...].prefix(length))
        while body.count < length {
            body.append(try receive(fd, maximum: min(8192, length - body.count), deadline: deadline))
        }
        let path = String(first[1]).components(separatedBy: "?")[0]
        return Request(method: String(first[0]), path: path, accept: headers["accept"] ?? "", body: body, reservation: reservation)
    }

    private static func receive(_ fd: Int32, maximum: Int, deadline: TimeInterval) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: maximum)
        while true {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(ETIMEDOUT)) }
            var timeout = timeval(tv_sec: Int(remaining), tv_usec: Int32((remaining.truncatingRemainder(dividingBy: 1) * 1_000_000).rounded(.up)))
            if timeout.tv_usec == 1_000_000 { timeout.tv_sec += 1; timeout.tv_usec = 0 }
            guard setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
                throw socketError()
            }
            let count = bytes.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, maximum, 0) }
            if count > 0 { return Data(bytes.prefix(count)) }
            if count < 0 && errno == EINTR { continue }
            throw NSError(domain: NSPOSIXErrorDomain, code: count == 0 ? Int(ECONNRESET) : Int(errno))
        }
    }

    private static func write(_ response: Response, to fd: Int32) {
        let bytes = response.wire
        bytes.withUnsafeBytes { buffer in
            var sent = 0
            while sent < buffer.count {
                let count = Darwin.send(fd, buffer.baseAddress!.advanced(by: sent), buffer.count - sent, 0)
                if count > 0 { sent += count }
                else if count < 0 && errno == EINTR { continue }
                else { return }
            }
        }
    }

    private func route(_ request: Request, loopback: Bool) async -> Response {
        if request.method == "GET" {
            let accept = request.accept.lowercased()
            let human = ["text/html", "text/markdown", "text/plain"].contains { accept.contains($0) }
            switch request.path {
            case "/schema": return schema()
            case "/": return human ? manual(human: true) : schema()
            case "/skill", "/skill/": return manual(human: human)
            case "/skill/examples/python", "/skill/examples/senko_rpc.py":
                return client(DebugSkillGenerated.clientPythonB64, type: "text/x-python; charset=utf-8")
            case "/skill/examples/node", "/skill/examples/senko_rpc.mjs":
                return client(DebugSkillGenerated.clientNodeB64, type: "text/javascript; charset=utf-8")
            case "/skill/examples/bash", "/skill/examples/senko_rpc.sh":
                return client(DebugSkillGenerated.clientBashB64, type: "text/x-shellscript; charset=utf-8")
            default: break
            }
        }
        guard request.method == "POST" else { return Self.rpcError("405 Method Not Allowed", -32600, "Only POST accepted") }
        guard !request.body.isEmpty else { return Self.rpcError("400 Bad Request", -32700, "Empty body") }
        guard let text = String(data: request.body, encoding: .utf8) else {
            return Self.rpcError("400 Bad Request", -32700, "Body is not UTF-8")
        }
        let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any] ?? [:]
        let auth = DebugAuthenticator.shared
        if request.path == "/pair" {
            let result = await auth.handlePair(body: object, isLoopback: loopback)
            return Response(result.status, result.json)
        }
        if DebugAuthenticator.looksLikeEnvelope(object) {
            do {
                let opened = try auth.openEnvelope(object)
                guard let result = await forward(opened.plaintext) else { return Self.notReady }
                return Response("200 OK", opened.sealResponse(result))
            } catch let failure as DebugAuthenticator.AuthFailure {
                return Response("401 Unauthorized", DebugAuthenticator.authErrorJSON(failure.code, failure.message))
            } catch {
                return Response("401 Unauthorized", DebugAuthenticator.authErrorJSON("bad_envelope", "Malformed envelope fields"))
            }
        }
        if auth.authRequired {
            return Response("401 Unauthorized", DebugAuthenticator.authErrorJSON("auth_required", "Pair via /pair and use the encrypted envelope"))
        }
        guard let result = await forward(text) else { return Self.notReady }
        return Response("200 OK", result)
    }

    @MainActor private func forward(_ text: String) async -> String? {
        guard let dispatcher else { return nil }
        return await dispatcher.handle(json: text)
    }

    private static let notReady = rpcError("503 Service Unavailable", -32000, "Server not ready")

    private func schema() -> Response {
        Response("200 OK", Self.json(["app": "SenkoApp", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?",
                                      "rpc": "jsonrpc-2.0", "auth": DebugAuthenticator.shared.authRequired ? "v1" : "off",
                                      "pair_path": "/pair", "rpc_path": "/rpc", "skill_path": "/skill"]))
    }

    private func manual(human: Bool) -> Response {
        guard let skill = Self.decode(DebugSkillGenerated.skillMarkdownB64) else {
            return Response("503 Service Unavailable", Self.json(["error": "skill not embedded in this build"]))
        }
        if human { return Response("200 OK", skill, type: "text/markdown; charset=utf-8") }
        return Response("200 OK", Self.json(["skill": skill,
            "clients": ["python": Self.decode(DebugSkillGenerated.clientPythonB64) ?? "",
                        "node": Self.decode(DebugSkillGenerated.clientNodeB64) ?? "",
                        "bash": Self.decode(DebugSkillGenerated.clientBashB64) ?? ""],
            "client_paths": ["python": "/skill/examples/python", "node": "/skill/examples/node", "bash": "/skill/examples/bash"]]))
    }

    private func client(_ encoded: String, type: String) -> Response {
        guard let text = Self.decode(encoded) else { return Response("503 Service Unavailable", Self.json(["error": "client not embedded in this build"])) }
        return Response("200 OK", text, type: type)
    }

    private static func decode(_ text: String) -> String? {
        guard let data = Data(base64Encoded: text), !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func json(_ value: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    private static func rpcError(_ status: String, _ code: Int, _ message: String) -> Response {
        Response(status, json(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": code, "message": message]]))
    }

    private static func socketError() -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }

    private final class Reply: @unchecked Sendable {
        private let condition = NSCondition()
        private var response: Response?
        func complete(_ value: Response) {
            condition.lock(); response = value; condition.signal(); condition.unlock()
        }
        func wait() -> Response {
            condition.lock()
            defer { condition.unlock() }
            while response == nil { condition.wait() }
            return response!
        }
    }

    private final class Capacity: @unchecked Sendable {
        static let maximumBodyBytes = 64 * 1024 * 1024
        private let mutex = NSLock()
        private var clients = 0
        private var bytes = 0
        func claimClient() -> Bool {
            mutex.lock(); defer { mutex.unlock() }
            guard clients < 16 else { return false }
            clients += 1
            return true
        }
        func releaseClient() { mutex.lock(); clients -= 1; mutex.unlock() }
        func reserve(_ count: Int) -> Reservation? {
            mutex.lock(); defer { mutex.unlock() }
            guard count <= Self.maximumBodyBytes - bytes else { return nil }
            bytes += count
            return Reservation(owner: self, count: count)
        }
        func release(_ count: Int) { mutex.lock(); bytes -= count; mutex.unlock() }
    }

    private final class Reservation: @unchecked Sendable {
        let owner: Capacity
        let count: Int
        init(owner: Capacity, count: Int) { self.owner = owner; self.count = count }
        deinit { owner.release(count) }
    }

    private final class Listener: @unchecked Sendable {
        private let fd: Int32
        private let wakeRead: Int32
        private let wakeWrite: Int32
        private let state = NSLock()
        private var stopping = false
        private var ended = false
        private let completion = DispatchSemaphore(value: 0)
        private let onClient: @Sendable (Int32, Bool) -> Void
        var finished: Bool { state.lock(); defer { state.unlock() }; return ended }
        private var shouldStop: Bool { state.lock(); defer { state.unlock() }; return stopping }

        init(fd: Int32, onClient: @escaping @Sendable (Int32, Bool) -> Void) throws {
            var pipeFDs: [Int32] = [0, 0]
            guard Darwin.pipe(&pipeFDs) == 0 else { throw DebugServer.socketError() }
            for pipeFD in pipeFDs {
                guard fcntl(pipeFD, F_SETFD, FD_CLOEXEC) == 0,
                      fcntl(pipeFD, F_SETFL, O_NONBLOCK) == 0 else {
                    let error = DebugServer.socketError()
                    Darwin.close(pipeFDs[0]); Darwin.close(pipeFDs[1])
                    throw error
                }
            }
            self.fd = fd
            wakeRead = pipeFDs[0]
            wakeWrite = pipeFDs[1]
            self.onClient = onClient
        }

        func start() {
            let thread = Thread { [self] in run() }
            thread.name = "SenkoDebugRPC.accept"
            thread.qualityOfService = .utility
            thread.start()
        }

        func requestStop() {
            state.lock(); defer { state.unlock() }
            guard !ended, !stopping else { return }
            stopping = true
            var byte: UInt8 = 1
            while Darwin.write(wakeWrite, &byte, 1) < 0 && errno == EINTR {}
        }

        func stopAndWait() {
            requestStop()
            if !finished { completion.wait() }
        }

        private func run() {
            defer {
                state.lock()
                ended = true
                Darwin.close(fd); Darwin.close(wakeRead); Darwin.close(wakeWrite)
                state.unlock()
                completion.signal()
            }
            while !shouldStop {
                var descriptors = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0),
                                   pollfd(fd: wakeRead, events: Int16(POLLIN), revents: 0)]
                let result = descriptors.withUnsafeMutableBufferPointer { Darwin.poll($0.baseAddress, 2, -1) }
                if result < 0 { if errno == EINTR { continue }; return }
                if descriptors[1].revents != 0 || shouldStop { return }
                if descriptors[0].revents & Int16(POLLERR | POLLHUP | POLLNVAL) != 0 { return }
                while !shouldStop {
                    var peer = sockaddr_in()
                    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
                    let client = withUnsafeMutablePointer(to: &peer) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(fd, $0, &size) }
                    }
                    if client >= 0 {
                        onClient(client, UInt32(bigEndian: peer.sin_addr.s_addr) >> 24 == 127)
                        continue
                    }
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { break }
                    if errno == EBADF || errno == EINVAL || errno == ENOTSOCK { return }
                    Thread.sleep(forTimeInterval: 0.05)
                    break
                }
            }
        }
    }
}
#endif
