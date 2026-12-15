import Foundation

/// Turns one MetricKit diagnostic (its `jsonRepresentation()`) into report
/// text. Everything in the header comes from the diagnostic itself, never
/// from the process that happens to receive it.
enum MetricKitReport {
    enum Kind: Equatable {
        case crash
        case hang(durationMs: Int?)
    }

    struct Rendered {
        /// When the event happened, from the payload's time range.
        var date: Date
        var title: String
        var text: String
        /// The stack section on its own, for appending to an existing report.
        var stackSection: String
        var appBuild: String?
    }

    static func render(diagnosticJSON json: [String: Any], kind: Kind, window: DateInterval) -> Rendered {
        let meta = json["diagnosticMetaData"] as? [String: Any] ?? [:]
        let appVersion = string(meta["appVersion"])
        let appBuild = string(meta["appBuildVersion"])

        let title: String
        switch kind {
        case .crash:
            let exception = string(meta["exceptionType"]) ?? "?"
            let signal = string(meta["signal"]) ?? "?"
            title = "MetricKit crash — Exception: \(exception) / Signal: \(signal)"
        case .hang(let durationMs):
            let duration = durationMs.map { "\($0)ms" } ?? string(meta["hangDuration"]) ?? "?"
            title = "MetricKit hang — Hang: \(duration)"
        }

        var header: [String] = []
        header.append("=== Senko Crash Report ===")
        header.append("Date: \(RunContext.timestamp(window.end))")
        header.append("Reported window: \(RunContext.timestamp(window.start)) – \(RunContext.timestamp(window.end))")
        header.append("Type: \(title)")
        let build = [appVersion, appBuild.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        header.append("Build: \(build.isEmpty ? "unknown" : build)")
        header.append("OS: \(string(meta["osVersion"]) ?? "unknown")")
        header.append("Device: \(string(meta["deviceType"]) ?? "unknown")")
        if let arch = string(meta["platformArchitecture"]) { header.append("Architecture: \(arch)") }
        if case .crash = kind {
            if let code = string(meta["exceptionCode"]) { header.append("Exception code: \(code)") }
            if let reason = string(meta["terminationReason"]) { header.append("Termination reason: \(reason)") }
            if let region = string(meta["virtualMemoryRegionInfo"]) { header.append("VM region: \(region)") }
        }
        if let reason = meta["exceptionReason"] as? [String: Any] {
            let name = string(reason["exceptionName"]) ?? string(reason["className"]) ?? "NSException"
            let message = string(reason["composedMessage"]) ?? string(reason["formatString"]) ?? ""
            header.append("Exception reason: \(name) — \(message)")
        }

        let stack = stackSection(json["callStackTree"] as? [String: Any], kind: kind)
        let text = header.joined(separator: "\n") + "\n\n" + stack + "\n=== End ===\n"
        return Rendered(date: window.end, title: title, text: text, stackSection: stack, appBuild: appBuild)
    }

    // MARK: - Call-stack tree

    /// One block per thread. A frame prints binary, address, offset into the
    /// text segment and binary UUID; the load address for `atos -l` is
    /// address − offset.
    static func stackSection(_ tree: [String: Any]?, kind: Kind) -> String {
        var lines = ["--- MetricKit Call Stack ---",
                     "(symbolicate: atos -arch arm64 -o <dSYM> -l <address − offset> <address>)"]
        let threads = tree?["callStacks"] as? [[String: Any]] ?? []
        if threads.isEmpty {
            lines.append("(no call stack in diagnostic)")
        }
        let marker = kind == .crash ? "Crashed" : "Hung"
        for (index, thread) in threads.enumerated() {
            let attributed = thread["threadAttributed"] as? Bool ?? false
            lines.append("Thread \(index)\(attributed ? " (\(marker))" : ""):")
            var counter = 0
            let roots = thread["callStackRootFrames"] as? [[String: Any]] ?? []
            for root in roots {
                appendFrames(root, indent: 1, counter: &counter, into: &lines)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func appendFrames(_ frame: [String: Any], indent: Int, counter: inout Int, into lines: inout [String]) {
        // Walk a single-child chain iteratively at one indent; only branches
        // (sampled hang trees) step the indent in.
        var current: [String: Any]? = frame
        while let node = current {
            lines.append(String(repeating: "  ", count: indent) + frameLine(node, number: counter))
            counter += 1
            let children = node["subFrames"] as? [[String: Any]] ?? []
            if children.count == 1 {
                current = children[0]
            } else {
                for child in children {
                    appendFrames(child, indent: indent + 1, counter: &counter, into: &lines)
                }
                current = nil
            }
        }
    }

    private static func frameLine(_ frame: [String: Any], number: Int) -> String {
        let binary = string(frame["binaryName"]) ?? "???"
        let address = uint(frame["address"])
        let offset = uint(frame["offsetIntoBinaryTextSegment"])
        var line = String(format: "#%-3d ", number) + binary
        if let address { line += " 0x" + String(address, radix: 16) }
        if let offset { line += " +0x" + String(offset, radix: 16) }
        if let uuid = string(frame["binaryUUID"]) { line += " [\(uuid)]" }
        if let samples = frame["sampleCount"] as? Int, samples > 1 { line += " ×\(samples)" }
        return line
    }

    // MARK: - JSON helpers

    private static func string(_ value: Any?) -> String? {
        switch value {
        case let s as String: s.isEmpty ? nil : s
        case let n as NSNumber: n.stringValue
        default: nil
        }
    }

    private static func uint(_ value: Any?) -> UInt64? {
        switch value {
        case let n as NSNumber: n.uint64Value
        case let s as String: UInt64(s)
        default: nil
        }
    }
}
