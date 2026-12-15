import Foundation
import Combine
import Darwin

/// One reader owns each pipe; one serial queue owns all log descriptors.
final class LoggingManager: ObservableObject {
    static let shared = LoggingManager()
    @Published var isEnabled: Bool { didSet { configure(isEnabled) } }
    let logDirectory: URL

    private let lifecycle = NSRecursiveLock()
    private var enabled: Bool
    private var capture: Capture?
    private let writer = DispatchQueue(label: "com.usesenko.logs.writer", qos: .utility)
    private var file: Int32 = -1
    private var fileDay: String?
    private var diagnostic: Int32 = -1
    private var chunkCount = 0
    private let budget = NSLock()
    private var pending = 0
    private var droppedChunks = 0
    private var droppedBytes = 0
    private let capacity = 8 * 1024 * 1024

    private init() {
        let initial = UserDefaults.standard.bool(forKey: "loggingEnabled")
        isEnabled = initial
        enabled = initial
        logDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
    }

    private final class Capture: @unchecked Sendable {
        let input: Int32
        let output: Int32
        let error: Int32
        let finished = DispatchGroup()
        private let lock = NSLock()
        private var stopped = false
        /// Self-pipe that wakes the reader out of a blocking poll on stop.
        let wakeRead: Int32
        private let wakeWrite: Int32
        init(input: Int32, output: Int32, error: Int32, wake: [Int32]) {
            self.input = input; self.output = output; self.error = error
            wakeRead = wake[0]; wakeWrite = wake[1]
        }
        func stop() {
            lock.lock(); stopped = true; lock.unlock()
            var byte: UInt8 = 1
            _ = Darwin.write(wakeWrite, &byte, 1)
        }
        func closeWake() { close(wakeRead); close(wakeWrite) }
        var shouldStop: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    }

    func startIfEnabled() {
        lifecycle.lock(); defer { lifecycle.unlock() }
        if enabled { start() }
    }

    private func configure(_ value: Bool) {
        lifecycle.lock(); defer { lifecycle.unlock() }
        UserDefaults.standard.set(value, forKey: "loggingEnabled")
        enabled = value
        if value { start() } else { stop() }
    }

    private func start() {
        guard capture == nil else { return }
        fflush(stdout); fflush(stderr)
        var descriptors: [Int32] = [-1, -1]
        guard pipe(&descriptors) == 0 else { return }
        let savedOut = dup(STDOUT_FILENO), savedErr = dup(STDERR_FILENO)
        guard savedOut >= 0, savedErr >= 0 else {
            if savedOut >= 0 { close(savedOut) }
            if savedErr >= 0 { close(savedErr) }
            close(descriptors[0]); close(descriptors[1]); return
        }
        guard dup2(descriptors[1], STDOUT_FILENO) >= 0, dup2(descriptors[1], STDERR_FILENO) >= 0 else {
            dup2(savedOut, STDOUT_FILENO); dup2(savedErr, STDERR_FILENO)
            close(savedOut); close(savedErr); close(descriptors[0]); close(descriptors[1]); return
        }
        var wake: [Int32] = [-1, -1]
        guard pipe(&wake) == 0 else {
            dup2(savedOut, STDOUT_FILENO); dup2(savedErr, STDERR_FILENO)
            close(savedOut); close(savedErr); close(descriptors[0]); close(descriptors[1]); return
        }
        for descriptor in wake { _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC) }
        close(descriptors[1])
        _ = fcntl(descriptors[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(descriptors[0], F_SETFD, FD_CLOEXEC)
        _ = fcntl(savedOut, F_SETFD, FD_CLOEXEC)
        _ = fcntl(savedErr, F_SETFD, FD_CLOEXEC)
        let session = Capture(input: descriptors[0], output: savedOut, error: savedErr, wake: wake)
        capture = session
        writer.sync { diagnostic = dup(savedErr) }
        session.finished.enter()
        let reader = Thread { [self] in
            defer { close(session.input); session.finished.leave() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !session.shouldStop {
                // Block until output or the stop wake-up arrives; a timed poll
                // would wake an idle app ten times a second.
                var descriptors = [pollfd(fd: session.input, events: Int16(POLLIN), revents: 0),
                                   pollfd(fd: session.wakeRead, events: Int16(POLLIN), revents: 0)]
                let available = poll(&descriptors, 2, -1)
                if available < 0 { if errno == EINTR { continue }; break }
                if descriptors[0].revents == 0 { continue }
                let count = read(session.input, &buffer, buffer.count)
                if count < 0 { if errno == EAGAIN || errno == EINTR { continue }; break }
                if count == 0 { break }
                let timestamp = Date()
                let data = Data(buffer.prefix(count))
                Self.writeAll(data, to: session.output)
                enqueue(data, timestamp: timestamp)
            }
        }
        reader.name = "com.usesenko.logs.reader"
        reader.qualityOfService = .utility
        reader.start()
    }

    private func stop() {
        if let session = capture {
            fflush(stdout); fflush(stderr)
            dup2(session.output, STDOUT_FILENO); dup2(session.error, STDERR_FILENO)
            session.stop()
            session.finished.wait()
            session.closeWake()
            close(session.output); close(session.error)
            capture = nil
        }
        writer.sync {
            resetFile()
            if diagnostic >= 0 { close(diagnostic); diagnostic = -1 }
            chunkCount = 0
        }
        budget.lock(); pending = 0; droppedBytes = 0; droppedChunks = 0; budget.unlock()
    }

    private func enqueue(_ data: Data, timestamp: Date) {
        budget.lock()
        if data.count > capacity - pending {
            droppedChunks += 1; droppedBytes += data.count; budget.unlock(); return
        }
        pending += data.count
        budget.unlock()
        writer.async { [self] in
            defer { budget.lock(); pending -= data.count; budget.unlock() }
            budget.lock()
            let lost = (droppedChunks, droppedBytes)
            droppedChunks = 0; droppedBytes = 0
            budget.unlock()
            if lost.0 > 0 {
                append(Data("[\(Self.clock(timestamp))] Logging dropped \(lost.0) chunks (\(lost.1) bytes) under backpressure.\n".utf8))
            }
            if let text = String(data: data, encoding: .utf8) {
                var lines = text.components(separatedBy: "\n")
                if lines.last == "" { lines.removeLast() }
                let prefix = "[\(Self.clock(timestamp))] "
                append(Data(lines.map { prefix + $0 + "\n" }.joined().utf8))
            } else { append(data) }
            chunkCount += 1
            if chunkCount >= 1000 { chunkCount = 0; trimIfNeeded() }
        }
    }

    /// Read without holding `lifecycle` across queue work, so a caller on the
    /// main thread never waits behind a flush or the writer backlog.
    private var isCapturing: Bool {
        lifecycle.lock(); defer { lifecycle.unlock() }
        return enabled
    }

    func writeRawLine(category: String, level: String = "INFO", message: String) {
        guard isCapturing else { return }
        let data = Data("[\(Self.clock(Date()))] [\(category)] [\(level)] \(message)\n".utf8)
        writer.async { [self] in append(data) }
    }

    func flush() {
        guard isCapturing else { return }
        writer.async { [self] in synchronize() }
    }

    func flushSync() {
        guard isCapturing else { return }
        writer.sync { synchronize() }
    }

    private func synchronize() {
        if file >= 0, fsync(file) != 0 { failed("synchronizing") }
    }

    private static func formatter(_ pattern: String) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = pattern
        return format
    }
    // Built once: these run per captured chunk and from main-thread hot paths.
    private static let clockFormatter = formatter("HH:mm:ss")
    private static let dayFormatter = formatter("yyyy-MM-dd")
    private static func clock(_ date: Date) -> String { clockFormatter.string(from: date) }
    private static func day(_ date: Date) -> String { dayFormatter.string(from: date) }

    private func append(_ data: Data) {
        let day = Self.day(Date())
        if file < 0 || fileDay != day {
            resetFile()
            try? FileManager.default.createDirectory(at: logDirectory, withIntermediateDirectories: true)
            let url = logDirectory.appendingPathComponent("senko-\(day).log")
            file = open(url.path, O_CREAT | O_RDWR | O_CLOEXEC, S_IRUSR | S_IWUSR)
            guard file >= 0 else { failed("opening"); return }
            guard lseek(file, 0, SEEK_END) >= 0 else { failed("seeking"); return }
            fileDay = day
            DispatchQueue.global(qos: .utility).async { [self] in Self.pruneOldLogs(in: logDirectory) }
        }
        if !Self.writeAll(data, to: file) { failed("writing") }
    }

    @discardableResult
    private static func writeAll(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress!.advanced(by: sent), bytes.count - sent)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                sent += count
            }
            return true
        }
    }

    private func resetFile() {
        if file >= 0 { close(file) }
        file = -1; fileDay = nil
    }

    private func failed(_ operation: String) {
        let code = errno
        resetFile()
        let data = Data("Senko logging failed while \(operation) (errno \(code)).\n".utf8)
        Self.writeAll(data, to: diagnostic >= 0 ? diagnostic : STDERR_FILENO)
    }

    private func trimIfNeeded() {
        guard file >= 0 else { return }
        let length = lseek(file, 0, SEEK_CUR)
        guard length > 100 * 1024 * 1024 else { return }
        let keep = 50 * 1024 * 1024
        var tail = Data(count: keep)
        let ok = tail.withUnsafeMutableBytes { bytes -> Bool in
            var done = 0
            while done < keep {
                let count = pread(file, bytes.baseAddress!.advanced(by: done), keep - done, length - off_t(keep) + off_t(done))
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                done += count
            }
            return true
        }
        guard ok, lseek(file, 0, SEEK_SET) >= 0 else { failed("reading the retained tail"); return }
        let marker = Data("… Earlier log output removed; retaining the last 50 MiB.\n".utf8)
        guard Self.writeAll(marker, to: file), Self.writeAll(tail, to: file),
              ftruncate(file, off_t(marker.count + tail.count)) == 0 else { failed("trimming"); return }
    }

    func logFiles() -> [(name: String, url: URL, date: Date, size: Int64, type: String)] {
        Self.entries(in: logDirectory)
    }

    private static func entries(in directory: URL) -> [(name: String, url: URL, date: Date, size: Int64, type: String)] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension == "log" }.map { url in
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let name = url.lastPathComponent
            let type = name.hasPrefix("senko-") || name.hasPrefix("minis-") ? "running" : (name.hasPrefix("crash-") ? "crash" : "other")
            return (name, url, values?.contentModificationDate ?? .distantPast, Int64(values?.fileSize ?? 0), type)
        }.sorted { $0.2 > $1.2 }
    }

    func totalLogSize() -> Int64 { logFiles().reduce(0) { $0 + $1.size } }

    func readLog(at url: URL, maxBytes: Int = 2 * 1024 * 1024) -> String {
        guard maxBytes > 0, let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        do {
            let length = try handle.seekToEnd()
            let offset = length > UInt64(maxBytes) ? length - UInt64(maxBytes) : 0
            try handle.seek(toOffset: offset)
            guard let data = try handle.read(upToCount: maxBytes), let text = String(data: data, encoding: .utf8) else { return "" }
            guard offset > 0, let newline = text.firstIndex(of: "\n") else { return text }
            let total = ByteCountFormatter.string(fromByteCount: Int64(length), countStyle: .file)
            let shown = ByteCountFormatter.string(fromByteCount: Int64(maxBytes), countStyle: .file)
            return "… (\(total) total, showing last \(shown))\n" + text[text.index(after: newline)...]
        } catch { return "" }
    }

    func deleteLog(at url: URL) {
        writer.sync {
            if let fileDay, url.standardizedFileURL == logDirectory.appendingPathComponent("senko-\(fileDay).log").standardizedFileURL { resetFile() }
            try? FileManager.default.removeItem(at: url)
        }
    }

    func deleteAllLogs() {
        writer.sync {
            resetFile()
            for entry in logFiles() { try? FileManager.default.removeItem(at: entry.url) }
        }
    }

    static func pruneOldLogs(in directory: URL) {
        let cutoff = Date().addingTimeInterval(-15 * 86400)
        let daily = Self.formatter("yyyy-MM-dd"), crash = Self.formatter("yyyyMMdd-HHmmss")
        var removed: [String] = []
        for entry in entries(in: directory) {
            let stem = entry.url.deletingPathExtension().lastPathComponent
            var parsed: Date?
            if stem.hasPrefix("senko-") || stem.hasPrefix("minis-") { parsed = daily.date(from: String(stem.dropFirst(6))) }
            else if stem.hasPrefix("crash-") { parsed = crash.date(from: String(stem.dropFirst(6))) }
            let date = parsed ?? (try? entry.url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let date, date < cutoff else { continue }
            do { try FileManager.default.removeItem(at: entry.url); removed.append(entry.name) }
            catch { NSLog("Log retention could not remove %@: %@", entry.name, error.localizedDescription) }
        }
        if !removed.isEmpty { NSLog("Log retention removed: %@", removed.joined(separator: ", ")) }
    }
}
