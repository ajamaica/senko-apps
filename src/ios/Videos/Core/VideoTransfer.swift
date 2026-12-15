import Foundation
import SenkoVideos

/// Cancellation is independent of the serial Rust and Swift workers.
final class VideoTransfer: @unchecked Sendable {
    let token: UInt64
    init() throws {
        token = sv_transfer_new()
        guard token != 0 else { throw VideoSession.Failure(message: AppLocalized("Too many transfers are running.")) }
    }
    deinit { sv_transfer_release(token) }
    func cancel() { sv_transfer_cancel(token) }
    var fraction: Double? {
        let total = sv_transfer_total(token)
        return total == 0 ? nil : min(1, Double(sv_transfer_done(token)) / Double(total))
    }
    func check() throws {
        if sv_transfer_update(token, sv_transfer_done(token), sv_transfer_total(token)) != 0 { throw CancellationError() }
    }
    func copy(_ source: URL, to destination: URL, limit: UInt64 = 2 << 30) throws {
        let size = UInt64(max(0, (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
        guard size <= limit else { throw VideoSession.Failure(message: AppLocalized("Files are limited to 2 GiB.")) }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else { throw VideoSession.Failure(message: AppLocalized("Could not create the media copy.")) }
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            var done: UInt64 = 0
            while true {
                if sv_transfer_update(token, done, size) != 0 { throw CancellationError() }
                guard let bytes = try input.read(upToCount: 64 << 10), !bytes.isEmpty else { break }
                done += UInt64(bytes.count)
                guard done <= limit else { throw VideoSession.Failure(message: AppLocalized("Files are limited to 2 GiB.")) }
                try output.write(contentsOf: bytes)
            }
            try output.synchronize()
            if sv_transfer_update(token, done, max(size, done)) != 0 { throw CancellationError() }
        } catch { try? FileManager.default.removeItem(at: destination); throw error }
    }
}
