#if !targetEnvironment(macCatalyst)
import CoreNFC
import Foundation

/// Raw tag commands: tag-info, tag-read, tag-write, apdu, felica.
extension NFCTool {

    static func tagInfo(_ call: NativeToolCall) -> Int32 {
        let message = call.value("--message") ?? "Hold your iPhone near the NFC tag"
        let timeout = timeout(call)

        let info = NFCOutput()
        let reader = TagReader()
        reader.onConnected = {
            info["tag_type"] = reader.detectedType ?? "unknown"
            if let tag = reader.miFare {
                info["uid"] = hex(tag.identifier)
                info["uid_bytes"] = tag.identifier.count
                info["mifare_family"] = reader.detectedType
                info["historical_bytes"] = tag.historicalBytes.map(hex) ?? NSNull()
                info["hint"] = "MIFARE tag. Use 'apple-nfc tag-read --page 0 --pages 16' to dump memory, or 'tag-write --page <n> --data <hex>' to write."
            } else if let tag = reader.iso7816 {
                info["uid"] = hex(tag.identifier)
                info["uid_bytes"] = tag.identifier.count
                info["historical_bytes"] = tag.historicalBytes.map(hex) ?? NSNull()
                info["application_data"] = tag.applicationData.map(hex) ?? NSNull()
                info["initial_selected_aid"] = tag.initialSelectedAID
                info["hint"] = "ISO 7816 smart card. Use 'apple-nfc apdu --cla 00 --ins B0 --p1 00 --p2 00 --le 256' to send APDU commands."
            } else if let tag = reader.iso15693 {
                info["uid"] = hex(tag.identifier)
                info["uid_bytes"] = tag.identifier.count
                info["ic_manufacturer_code"] = tag.icManufacturerCode
                info["ic_serial_number"] = hex(tag.icSerialNumber)
                info["hint"] = "ISO 15693 tag. Use 'apple-nfc tag-read --block 0 --blocks 8' to read blocks."
            } else if let tag = reader.feliCa {
                info["idm"] = hex(tag.currentIDm)
                info["system_code"] = hex(tag.currentSystemCode)
                info["hint"] = "FeliCa tag. Use 'apple-nfc felica --sc <service-code-hex> --bc 1 --bl 8000' to read blocks."
            }
            reader.finish()
        }

        reader.begin([.iso14443, .iso15693, .iso18092], message: message)
        guard reader.wait(timeout) else {
            DispatchQueue.main.async { reader.session?.invalidate(errorMessage: "Timed out") }
            return call.fail("tag-info", .internalError, "Timed out. Hold the top of the iPhone directly against the tag.")
        }
        if let error = reader.errorMessage { return call.fail("tag-info", .internalError, error) }
        return call.ok("tag-info", info.values)
    }

    static func tagRead(_ call: NativeToolCall) -> Int32 {
        let pageText = call.value("--page")
        let pagesText = call.value("--pages")
        let blockText = call.value("--block")
        let blocksText = call.value("--blocks")
        let start = Int((pageText ?? blockText).map { ($0 as NSString).intValue } ?? 0)
        let requested = Int((pagesText ?? blocksText).map { ($0 as NSString).intValue } ?? 4)
        let count = requested <= 0 ? 4 : min(requested, 64)
        let message = call.value("--message") ?? "Hold near tag to read"
        let timeout = timeout(call)

        let output = NFCOutput()
        let reader = TagReader()
        reader.onConnected = {
            let done = DispatchSemaphore(value: 0)
            if let found = reader.miFare {
                nonisolated(unsafe) let tag = found
                // MIFARE Ultralight READ (0x30) returns 4 pages (16 bytes) per command.
                let pages = NFCList()
                let cursor = NFCCounter(start)
                let remaining = NFCCounter(count)
                @Sendable func readNext() {
                    guard remaining.value > 0 else { done.signal(); return }
                    tag.sendMiFareCommand(commandPacket: Data([0x30, UInt8(truncatingIfNeeded: cursor.value)])) { response, error in
                        // An error or an empty reply means we read past the end: stop.
                        guard error == nil, !response.isEmpty else { done.signal(); return }
                        let bytes = [UInt8](response)
                        for i in 0..<4 where remaining.value > 0 && i * 4 < bytes.count {
                            let page = Data(bytes[(i * 4)..<(i * 4 + min(4, bytes.count - i * 4))])
                            pages.append(["page": cursor.value, "hex": hex(page), "ascii": string(page, .ascii) ?? ""])
                            cursor.value += 1
                            remaining.value -= 1
                        }
                        readNext()
                    }
                }
                readNext()
                let finished = done.wait(timeout: .now() + 10) == .success
                let read = pages.items
                output["tag_type"] = reader.detectedType
                output["pages"] = read
                if !finished || read.count < count {
                    output["partial"] = true
                    output["pages_requested"] = count
                    output["pages_read"] = read.count
                    output["hint"] = "Partial read — tag may have been moved. Hold steady and retry with 'apple-nfc tag-read'."
                } else {
                    output["hint"] = "Use 'apple-nfc tag-write --page <n> --data <hex>' to write pages. Each MIFARE Ultralight page is 4 bytes."
                }
            } else if let found = reader.iso15693 {
                nonisolated(unsafe) let tag = found
                // One block at a time: parallel reads can drop the tag connection.
                let blocks = NFCList()
                let index = NFCCounter(0)
                @Sendable func readNext() {
                    guard index.value < count else { done.signal(); return }
                    let number = UInt8(truncatingIfNeeded: start + index.value)
                    tag.readSingleBlock(requestFlags: .highDataRate, blockNumber: number) { data, error in
                        if error == nil {
                            blocks.append(["block": Int(number), "hex": hex(data), "bytes": data.count])
                        }
                        index.value += 1
                        readNext()
                    }
                }
                readNext()
                let finished = done.wait(timeout: .now() + 10) == .success
                let read = blocks.items
                output["tag_type"] = "iso15693"
                output["blocks"] = read
                if !finished || read.count < count {
                    output["partial"] = true
                    output["blocks_requested"] = count
                    output["blocks_read"] = read.count
                    output["hint"] = "Partial read — tag may have been moved. Hold steady and retry."
                } else {
                    output["hint"] = "Use 'apple-nfc tag-write --block <n> --data <hex>' to write blocks."
                }
            } else {
                output.error = "Tag type '\(reader.detectedType ?? "(null)")' does not support page/block reads. Use 'apple-nfc apdu' for ISO 7816 or 'felica' for FeliCa."
            }
            reader.finish(alert: "Read complete")
        }

        reader.begin([.iso14443, .iso15693], message: message)
        let finished = reader.wait(timeout)
        let readError = output.error
        if !finished || reader.errorMessage != nil || readError != nil {
            return call.fail("tag-read", .internalError, readError ?? reader.errorMessage ?? "Timed out.")
        }
        return call.ok("tag-read", output.values)
    }

    static func tagWrite(_ call: NativeToolCall) -> Int32 {
        guard let hexData = call.value("--data") else {
            return call.usage("tag-write", "--data <hex> is required. Each MIFARE page is 4 bytes (8 hex chars). Example: --data 48656C6C")
        }
        let bytes = [UInt8](data(fromHex: hexData))
        // Page 4 is the first user data page on NTAG.
        let page = Int((call.value("--page") ?? call.value("--block")).map { ($0 as NSString).intValue } ?? 4)
        let message = call.value("--message") ?? "Hold near tag to write"
        let timeout = timeout(call)

        let output = NFCOutput()
        let succeeded = NFCFlag()
        let reader = TagReader()
        reader.onConnected = {
            let failed = NFCFlag()
            if let found = reader.miFare {
                nonisolated(unsafe) let tag = found
                // MIFARE Ultralight WRITE (0xA2) writes one 4-byte page; the last page is zero-padded.
                let totalPages = (bytes.count + 3) / 4
                let done = DispatchSemaphore(value: 0)
                @Sendable func writePage(_ offset: Int) {
                    guard !failed.value, offset < totalPages else { done.signal(); return }
                    var pageData = [UInt8](repeating: 0, count: 4)
                    let start = offset * 4
                    for k in 0..<min(4, bytes.count - start) { pageData[k] = bytes[start + k] }
                    let command = Data([0xA2, UInt8(truncatingIfNeeded: page + offset)] + pageData)
                    tag.sendMiFareCommand(commandPacket: command) { _, error in
                        if let error {
                            output.error = error.localizedDescription
                            failed.value = true
                            done.signal()
                            return
                        }
                        writePage(offset + 1)
                    }
                }
                writePage(0)
                if done.wait(timeout: .now() + 10) != .success {
                    // The tag probably moved during the write.
                    failed.value = true
                    if output.error == nil { output.error = "Write timed out — tag may have been moved. Hold steady and retry." }
                }
                succeeded.value = !failed.value
            } else if let found = reader.iso15693 {
                nonisolated(unsafe) let tag = found
                // Block size from the system info, 4 when the tag doesn't say.
                let blockSize = NFCCounter(4)
                let info = DispatchSemaphore(value: 0)
                tag.getSystemInfo(requestFlags: .highDataRate) { result in
                    if case .success(let systemInfo) = result, systemInfo.blockSize > 0 { blockSize.value = systemInfo.blockSize }
                    info.signal()
                }
                _ = info.wait(timeout: .now() + 5)

                let size = blockSize.value
                let totalBlocks = (bytes.count + size - 1) / size
                let done = DispatchSemaphore(value: 0)
                let index = NFCCounter(0)
                @Sendable func writeNext() {
                    guard !failed.value, index.value < totalBlocks else { done.signal(); return }
                    let number = UInt8(truncatingIfNeeded: page + index.value)
                    let start = index.value * size
                    var block = [UInt8](repeating: 0, count: size)
                    for k in 0..<min(size, bytes.count - start) { block[k] = bytes[start + k] }
                    tag.writeSingleBlock(requestFlags: .highDataRate, blockNumber: number, dataBlock: Data(block)) { error in
                        if let error {
                            output.error = error.localizedDescription
                            failed.value = true
                            done.signal()
                            return
                        }
                        index.value += 1
                        writeNext()
                    }
                }
                writeNext()
                if done.wait(timeout: .now() + 10) != .success, output.error == nil {
                    output.error = "Write timed out — tag may have been moved. Hold steady and retry."
                    failed.value = true
                }
                succeeded.value = !failed.value
            } else {
                output.error = "Tag type '\(reader.detectedType ?? "(null)")' does not support raw writes. Use 'apple-nfc write' for NDEF or 'apdu' for smart cards."
            }
            reader.finish(alert: succeeded.value ? "Write successful!" : "Write failed")
        }

        reader.begin([.iso14443, .iso15693], message: message)
        let finished = reader.wait(timeout)
        if !finished || output.error != nil {
            return call.fail("tag-write", .internalError, output.error ?? "Timed out.")
        }
        return call.ok("tag-write", [
            "page": page,
            "bytes_written": bytes.count,
            "success": succeeded.value,
            "hint": "Use 'apple-nfc tag-read' to verify the written data.",
        ])
    }

    static func apdu(_ call: NativeToolCall) -> Int32 {
        let raw = call.value("--apdu")
        let message = call.value("--message") ?? "Hold near smart card"
        let timeout = timeout(call)
        // Semantic SELECT shortcuts: --select-aid <hex-or-alias>, --select-name <ascii>.
        let selectAID = call.value("--select-aid")
        let selectName = call.value("--select-name")

        let command: NFCISO7816APDU?
        var resolvedAID: String?
        if let raw {
            let bytes = data(fromHex: raw)
            guard bytes.count >= 4 else {
                return call.usage("apdu", "APDU must be at least 4 bytes (CLA INS P1 P2). Example: --apdu 00B0000000")
            }
            command = NFCISO7816APDU(data: bytes)
        } else if selectAID != nil || selectName != nil {
            // SELECT by DF name / AID: 00 A4 04 00 <Lc> <data> 00
            let body: Data
            if let selectAID {
                guard let aid = EMV.resolveAID(selectAID) else {
                    return call.usage("apdu", "Could not resolve '\(selectAID)' to an AID. Use hex directly or a known alias (ppse, pse, unionpay, visa, mastercard, amex, jcb, piv, openpgp, passport, ...).")
                }
                resolvedAID = aid
                body = data(fromHex: aid)
            } else {
                body = (selectName! as NSString).data(using: String.Encoding.ascii.rawValue) ?? Data()
            }
            command = NFCISO7816APDU(instructionClass: 0x00, instructionCode: 0xA4, p1Parameter: 0x04, p2Parameter: 0x00,
                                     data: body, expectedResponseLength: 256)
        } else {
            guard let ins = call.value("--ins") else {
                return call.usage("apdu", "Use --apdu <hex> for raw APDU, --select-aid <hex-or-alias> / --select-name <ascii> for SELECT, or --ins <hex> with --cla/--p1/--p2/--le for structured. Examples:\n  --select-aid ppse\n  --select-aid unionpay\n  --select-aid A0000000041010\n  --select-name \"2PAY.SYS.DDF01\"\n  --cla 00 --ins B0 --p1 00 --p2 00 --le 256\n  --apdu 00B0000000")
            }
            let body = call.value("--data").map(data(fromHex:)) ?? Data()
            let le = call.value("--le").map { ($0 as NSString).integerValue } ?? -1
            command = NFCISO7816APDU(instructionClass: hexByte(call.value("--cla") ?? "00"), instructionCode: hexByte(ins),
                                     p1Parameter: hexByte(call.value("--p1") ?? "00"), p2Parameter: hexByte(call.value("--p2") ?? "00"),
                                     data: body, expectedResponseLength: le)
        }
        guard let built = command else { return call.usage("apdu", "Failed to build APDU.") }
        nonisolated(unsafe) let apdu = built

        let output = NFCOutput()
        // Echo what was actually selected.
        if let resolvedAID {
            output["selected_aid"] = resolvedAID
            if let name = EMV.aidName(resolvedAID) { output["selected_aid_name"] = name }
        } else if let selectName {
            output["selected_name"] = selectName
        }

        let reader = TagReader()
        reader.onConnected = {
            // ISO 7816 first, then MIFARE tags that also speak it (DESFire).
            guard let tag = reader.iso7816 ?? (reader.miFare as? any NFCISO7816Tag) else {
                output.error = "Tag type '\(reader.detectedType ?? "(null)")' does not support APDU commands. APDU requires ISO 7816 compatible tags (smart cards, MIFARE DESFire)."
                reader.finish()
                return
            }
            let done = DispatchSemaphore(value: 0)
            tag.sendCommand(apdu: apdu) { response, sw1, sw2, error in
                if let error {
                    output.error = error.localizedDescription
                } else {
                    output["sw1"] = String(format: "%02X", sw1)
                    output["sw2"] = String(format: "%02X", sw2)
                    output["status_word"] = String(format: "%02X%02X", sw1, sw2)
                    output["response_hex"] = hex(response)
                    output["response_bytes"] = response.count
                    if let text = string(response, .utf8) { output["response_utf8"] = text }
                    output["success"] = sw1 == 0x90 && sw2 == 0x00 ? 1 : 0 // printed as a number
                    output["hint"] = if sw1 == 0x90 && sw2 == 0x00 {
                        "Command succeeded (SW=9000). Send more APDU commands as needed."
                    } else if sw1 == 0x6C {
                        "Wrong Le. Retry with --le \(sw2)"
                    } else if sw1 == 0x61 {
                        "More data available. Send GET RESPONSE: --cla 00 --ins C0 --p1 00 --p2 00 --le \(sw2)"
                    } else {
                        String(format: "Non-success status %02X%02X. Check the command parameters.", sw1, sw2)
                    }
                }
                done.signal()
            }
            _ = done.wait(timeout: .now() + 10)
            reader.finish()
        }

        reader.begin(.iso14443, message: message)
        let finished = reader.wait(timeout)
        if !finished || output.error != nil {
            return call.fail("apdu", .internalError, output.error ?? "Timed out.")
        }
        return call.ok("apdu", output.values)
    }

    /// Most blocks one FeliCa Read Without Encryption may ask for.
    static let feliCaMaxBlocks = 15

    /// `count` block list elements for consecutive blocks, starting with
    /// `element`: a 2-byte element (length bit 0x80 set, 1-byte block number)
    /// or a 3-byte one (2-byte little-endian block number). Nil when `element`
    /// is neither or the block numbers would overflow.
    static func feliCaBlockList(_ element: Data, count: Int) -> [Data]? {
        let bytes = [UInt8](element)
        guard count >= 1, let head = bytes.first else { return nil }
        if head & 0x80 != 0 {
            guard bytes.count == 2, Int(bytes[1]) + count - 1 <= 0xFF else { return nil }
            return (0..<count).map { Data([head, bytes[1] + UInt8($0)]) }
        }
        guard bytes.count == 3 else { return nil }
        let first = Int(bytes[1]) | Int(bytes[2]) << 8
        guard first + count - 1 <= 0xFFFF else { return nil }
        return (0..<count).map { offset in
            let block = first + offset
            return Data([head, UInt8(block & 0xFF), UInt8(block >> 8)])
        }
    }

    static func feliCa(_ call: NativeToolCall) -> Int32 {
        guard let serviceCode = call.value("--sc"), serviceCode.utf16.count >= 4 else {
            return call.usage("felica", "--sc <service-code-hex> is required (2 bytes, little-endian). Example: --sc 0B00 for Suica balance.")
        }
        let blockListHex = call.value("--bl") ?? "8000"
        // --bc N reads N consecutive blocks starting at the --bl element.
        let blockCount = call.value("--bc").map { ($0 as NSString).integerValue } ?? 1
        guard (1...feliCaMaxBlocks).contains(blockCount) else {
            return call.usage("felica", "--bc must be 1-\(feliCaMaxBlocks) (FeliCa reads at most \(feliCaMaxBlocks) blocks per command).")
        }
        let blockList: [Data]
        if blockCount == 1 {
            blockList = [data(fromHex: blockListHex)]
        } else if let expanded = feliCaBlockList(data(fromHex: blockListHex), count: blockCount) {
            blockList = expanded
        } else {
            return call.usage("felica", "With --bc > 1, --bl must be one block list element (2 bytes like 8000, or 3 bytes like 000000) whose block number leaves room for \(blockCount) blocks.")
        }
        let message = call.value("--message") ?? "Hold near FeliCa card"
        let timeout = timeout(call)

        let output = NFCOutput()
        let reader = TagReader()
        reader.onConnected = {
            guard let found = reader.feliCa else {
                output.error = "Tag type '\(reader.detectedType ?? "(null)")' is not FeliCa. FeliCa is used by Japanese transit cards (Suica, PASMO, etc.)."
                reader.finish()
                return
            }
            nonisolated(unsafe) let tag = found
            let done = DispatchSemaphore(value: 0)
            tag.readWithoutEncryption(serviceCodeList: [data(fromHex: serviceCode)], blockList: blockList) {
                status1, status2, blocks, error in
                if let error {
                    output.error = error.localizedDescription
                } else {
                    output["status_flag1"] = status1
                    output["status_flag2"] = status2
                    output["idm"] = hex(tag.currentIDm)
                    output["blocks"] = blocks.map { ["hex": hex($0), "bytes": $0.count] }
                    output["hint"] = "Read successful. Change --sc and --bl to read different service/block combinations."
                }
                done.signal()
            }
            _ = done.wait(timeout: .now() + 10)
            reader.finish()
        }

        reader.begin(.iso18092, message: message)
        let finished = reader.wait(timeout)
        if !finished || output.error != nil {
            return call.fail("felica", .internalError, output.error ?? "Timed out.")
        }
        return call.ok("felica", output.values)
    }
}

// MARK: - Session and shared state

/// One NFCTagReaderSession: identifies the first tag, connects, then runs `onConnected`
/// on CoreNFC's queue. `onConnected` must end with `finish()`.
final class TagReader: NSObject, NFCTagReaderSessionDelegate, @unchecked Sendable {
    private let semaphore = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var _session: NFCTagReaderSession?
    private var _errorMessage: String?
    private(set) var miFare: (any NFCMiFareTag)?
    private(set) var iso7816: (any NFCISO7816Tag)?
    private(set) var iso15693: (any NFCISO15693Tag)?
    private(set) var feliCa: (any NFCFeliCaTag)?
    private(set) var detectedType: String?
    var onConnected: (@Sendable () -> Void)?

    var session: NFCTagReaderSession? {
        lock.lock(); defer { lock.unlock() }
        return _session
    }

    var errorMessage: String? {
        lock.lock(); defer { lock.unlock() }
        return _errorMessage
    }

    private func setError(_ message: String, onlyIfUnset: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        if !onlyIfUnset || _errorMessage == nil { _errorMessage = message }
    }

    func begin(_ polling: NFCTagReaderSession.PollingOption, message: String) {
        DispatchQueue.main.async {
            let session = NFCTagReaderSession(pollingOption: polling, delegate: self, queue: nil)
            self.lock.lock(); self._session = session; self.lock.unlock()
            session?.alertMessage = message
            session?.begin()
        }
    }

    /// Waits for the command to finish; false on timeout.
    func wait(_ seconds: Double) -> Bool {
        semaphore.wait(timeout: NFCTool.deadline(seconds)) == .success
    }

    func finish(alert: String? = nil) {
        if let alert { session?.alertMessage = alert }
        session?.invalidate()
        semaphore.signal()
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: any Error) {
        // 200 = the user cancelled.
        if (error as NSError).code != 200 { setError(error.localizedDescription, onlyIfUnset: true) }
        semaphore.signal()
    }

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        // Classify by protocol conformance, in this order, so a DESFire tag counts as MIFARE.
        let object: AnyObject? = switch tag {
        case .miFare(let t): t
        case .iso7816(let t): t
        case .iso15693(let t): t
        case .feliCa(let t): t
        @unknown default: nil
        }
        if let t = object as? any NFCMiFareTag {
            miFare = t
            detectedType = switch t.mifareFamily {
            case .ultralight: "mifare_ultralight"
            case .plus: "mifare_plus"
            case .desfire: "mifare_desfire"
            default: "mifare_unknown"
            }
        } else if let t = object as? any NFCISO7816Tag {
            iso7816 = t
            detectedType = "iso7816"
        } else if let t = object as? any NFCISO15693Tag {
            iso15693 = t
            detectedType = "iso15693"
        } else if let t = object as? any NFCFeliCaTag {
            feliCa = t
            detectedType = "felica"
        } else {
            setError("Unsupported tag type.")
            session.invalidate(errorMessage: "Unsupported tag")
            return
        }

        nonisolated(unsafe) let session = session
        session.connect(to: tag) { error in
            if let error {
                self.setError(error.localizedDescription)
                session.invalidate()
                self.semaphore.signal()
                return
            }
            if let onConnected = self.onConnected {
                onConnected()
            } else {
                session.invalidate()
                self.semaphore.signal()
            }
        }
    }
}

/// A command's `data` object (and error), filled in on CoreNFC's queue.
final class NFCOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: Any] = [:]
    private var storedError: String?

    subscript(key: String) -> Any? {
        get { lock.lock(); defer { lock.unlock() }; return stored[key] }
        set { lock.lock(); stored[key] = newValue; lock.unlock() }
    }

    var values: [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var error: String? {
        get { lock.lock(); defer { lock.unlock() }; return storedError }
        set { lock.lock(); storedError = newValue; lock.unlock() }
    }
}

final class NFCList: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [[String: Any]] = []
    func append(_ item: [String: Any]) { lock.lock(); stored.append(item); lock.unlock() }
    var items: [[String: Any]] { lock.lock(); defer { lock.unlock() }; return stored }
}

final class NFCCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Int
    init(_ value: Int) { stored = value }
    var value: Int {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

final class NFCFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
#endif
