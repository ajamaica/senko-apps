#if !targetEnvironment(macCatalyst)
import CoreNFC
#endif
import Foundation

/// `apple-nfc`: NDEF reading and writing, raw tag access (MIFARE, ISO 7816,
/// ISO 15693, FeliCa), a read-only EMV card reader, and offline EMV lookups.
///
/// Info.plist declares the ISO 7816 AID and FeliCa system-code allow-lists that
/// `NFCTagReaderSession` needs; iOS prefix-matches AIDs and silently filters
/// unlisted ones ("Missing required entitlement"). The entitlement declares the
/// TAG, NDEF and PACE reader formats. Per-AID provenance is in
/// https://github.com/Lakr233/CoreExtendedNFC (docs/NFC-InfoPlist-Reference.md).
///
/// The tag sessions deliver callbacks on CoreNFC's own queue; commands wait for
/// them with plain (not cancellable) timeouts.
enum NFCTool {
    static let name = "apple-nfc"

    static let help = """
        apple-nfc - NFC tag reading and writing

        USAGE:
          apple-nfc <command> [options]

        NDEF COMMANDS (high-level):
          status         Check NFC availability
          scan           Scan and read NDEF records from a tag
          write          Write an NDEF record to a tag

        RAW TAG COMMANDS (low-level):
          tag-info       Detect tag type, UID, and capabilities
          tag-read       Read raw memory pages/blocks from MIFARE/ISO 15693 tags
          tag-write      Write raw data to MIFARE/ISO 15693 tag pages/blocks
          apdu           Send an ISO 7816 APDU command (smart cards, transit cards)
          felica         Send a FeliCa command (Japanese transit cards)

        HIGH-LEVEL COMMANDS:
          read-emv       Read contactless bank card info (PAN, expiry, name, brand)

        LOOKUP COMMANDS (offline, no NFC session):
          lookup-tag <hex>   Look up an EMV TLV tag name (e.g. 9F36 = ATC)
          lookup-aid <hex>   Look up an ISO 7816 AID name (e.g. A0000000041010 = Mastercard)
          search [query]     List/search built-in tags, AIDs, and aliases
                             (use --kind tag|aid|alias to filter)

        NDEF OPTIONS:
          --timeout <seconds>     Scan timeout (default: 30)
          --message <text>        Alert message shown during scan
          --type <ndef-type>      NDEF record type: text, url, mime, prompt (default: text)
                                  prompt: writes senko://action/prompt?text=<payload>, which opens
                                  a new Senko chat with the payload in the composer (not sent).
                                  Android opens it on tap; on iPhone pair the tag with a Shortcuts
                                  automation (NFC trigger -> Open URLs with that link)
          --payload <content>     Content to write
          --mime <type>           MIME type for mime records
          --locale <lang>         Locale for text records (default: en)

        RAW TAG OPTIONS:
          --page <number>         Start page for MIFARE read/write (default: 0)
          --pages <count>         Number of pages to read (default: 4)
          --block <number>        Block number for ISO 15693 (default: 0)
          --blocks <count>        Number of blocks to read (default: 4)
          --data <hex>            Hex data to write (e.g. 48656C6C6F)
          --apdu <hex>            Raw APDU command in hex (for apdu command)
          --select-aid <id>       Semantic SELECT: AID hex or alias (ppse, pse,
                                  unionpay, visa, mastercard, amex, jcb, piv,
                                  openpgp, passport, tmoney, cashbee, ...)
          --select-name <ascii>   SELECT by DF name (ASCII, e.g. "2PAY.SYS.DDF01")
          --cla <hex>             APDU class byte (default: 00)
          --ins <hex>             APDU instruction byte
          --p1 <hex>              APDU P1 (default: 00)
          --p2 <hex>              APDU P2 (default: 00)
          --le <number>           Expected response length (default: 0 = max)
          --sc <hex>              FeliCa service code in hex (2 bytes LE)
          --bc <number>           FeliCa block count, 1-15 (default: 1): reads that
                                  many consecutive blocks starting at --bl
          --bl <hex>              FeliCa block list element in hex (default: 8000)

        WORKFLOW:
          1. apple-nfc status              — check NFC availability
          2. apple-nfc scan                — read NDEF data (text, URLs)
          3. apple-nfc tag-info            — detect tag type & UID
          4. apple-nfc tag-read --page 0   — read raw memory (MIFARE)
          5. apple-nfc apdu --ins B0 ...   — send smart card commands

        EXAMPLES:
          apple-nfc scan
          apple-nfc write --type url --payload "https://example.com"
          apple-nfc tag-info
          apple-nfc tag-read --page 4 --pages 8
          apple-nfc tag-write --page 4 --data 48656C6C6F000000
          apple-nfc apdu --cla 00 --ins B0 --p1 00 --p2 00 --le 256
          apple-nfc apdu --apdu 00B0000000
          apple-nfc apdu --select-aid ppse                  # SELECT PPSE directory
          apple-nfc apdu --select-aid unionpay              # SELECT UnionPay Debit
          apple-nfc apdu --select-aid A0000000041010        # SELECT Mastercard
          apple-nfc apdu --select-name "2PAY.SYS.DDF01"     # SELECT by DF name
          apple-nfc felica --sc 0B00 --bc 1 --bl 8000
          apple-nfc read-emv
          apple-nfc read-emv --verbose   # include APDU trace
          apple-nfc lookup-tag 9F36
          apple-nfc lookup-aid A000000333010101
          apple-nfc search                      # dump everything
          apple-nfc search unionpay             # find UnionPay-related entries
          apple-nfc search --kind alias         # list only aliases usable with --select-aid
          apple-nfc search 57 --kind tag        # find TLV tag 57 / Track2

        """

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        guard let subcommand = call.subcommand else {
            _ = call.help(help)
            return call.usage("unknown", "No command specified. Start with 'apple-nfc status' to check availability, then 'scan' or 'tag-info'.")
        }
        switch subcommand {
        case "status": return status(call)
        case "lookup-tag": return lookupTag(call)
        case "lookup-aid": return lookupAID(call)
        case "search": return search(call)
        #if targetEnvironment(macCatalyst)
        case "scan", "write", "tag-info", "tag-read", "tag-write", "apdu", "felica", "read-emv":
            return call.fail(subcommand, .notAvailable, "NFC is not available on Mac.", exit: NativeTool.Exit.notAvailable)
        #else
        case "scan": return scan(call)
        case "write": return write(call)
        case "tag-info": return tagInfo(call)
        case "tag-read": return tagRead(call)
        case "tag-write": return tagWrite(call)
        case "apdu": return apdu(call)
        case "felica": return feliCa(call)
        case "read-emv": return readEMV(call)
        #endif
        default:
            _ = call.help(help)
            return call.usage(subcommand, "Unknown command '\(subcommand)'. Valid: status, scan, write, tag-info, tag-read, tag-write, apdu, felica, read-emv, lookup-tag, lookup-aid, search.")
        }
    }

    // MARK: - Helpers

    /// `now + seconds`, converted like `(int64_t)(seconds * NSEC_PER_SEC)` on arm64:
    /// NaN becomes 0 and out-of-range values saturate.
    static func deadline(_ seconds: Double) -> DispatchTime {
        let ns = seconds * 1_000_000_000
        let delta: Int = ns.isNaN ? 0 : ns >= 9.2e18 ? .max : ns <= -9.2e18 ? .min : Int(ns)
        return .now() + .nanoseconds(delta)
    }

    /// `--timeout` seconds (`doubleValue` semantics), 30 by default.
    static func timeout(_ call: NativeToolCall) -> Double {
        call.value("--timeout").map { ($0 as NSString).doubleValue } ?? 30
    }

    static func hex(_ data: Data?) -> String {
        (data ?? Data()).map { String(format: "%02x", $0) }.joined()
    }

    /// Bytes from hex, two characters at a time; pairs that don't scan are skipped.
    static func data(fromHex hex: String) -> Data {
        let text = hex as NSString
        var data = Data()
        var i = 0
        while i + 1 < text.length {
            if let byte = scanHex(text.substring(with: NSRange(location: i, length: 2))) {
                data.append(UInt8(truncatingIfNeeded: byte))
            }
            i += 2
        }
        return data
    }

    /// `-[NSScanner scanHexInt:]`: leading hex number, saturating at UInt32.max; nil when none.
    static func scanHex(_ text: String) -> UInt32? {
        Scanner(string: text).scanUInt64(representation: .hexadecimal).map { UInt32(clamping: $0) }
    }

    /// Low byte of a hex string; 0 when it doesn't scan.
    static func hexByte(_ text: String) -> UInt8 {
        UInt8(truncatingIfNeeded: scanHex(text) ?? 0)
    }

    /// Decodes like `-[NSString initWithData:encoding:]`.
    static func string(_ data: Data, _ encoding: String.Encoding) -> String? {
        NSString(data: data, encoding: encoding.rawValue) as String?
    }

    // MARK: - NDEF

    private static func status(_ call: NativeToolCall) -> Int32 {
        #if targetEnvironment(macCatalyst)
        let available = false
        #else
        let available = NFCNDEFReaderSession.readingAvailable
        #endif
        return call.ok("status", [
            "nfc_available": available,
            "ndef_supported": available,
            "raw_tag_supported": available,
            "supported_protocols": ["NDEF", "MIFARE Ultralight/DESFire", "ISO 7816 (smart cards)", "ISO 15693", "FeliCa"],
            "hint": available
                ? "NFC ready. Use 'apple-nfc scan' for NDEF data, 'tag-info' to detect tag type, or 'apdu' for smart card commands."
                : "NFC is not available on this device (requires iPhone 7+).",
        ])
    }

    #if !targetEnvironment(macCatalyst)

    /// --timeout for scan/write: anything outside (0, 120] falls back to 30.
    private static func ndefTimeout(_ call: NativeToolCall) -> Double {
        let timeout = timeout(call)
        return timeout <= 0 || timeout > 120 ? 30 : timeout
    }

    private static func scan(_ call: NativeToolCall) -> Int32 {
        guard NFCNDEFReaderSession.readingAvailable else {
            return call.fail("scan", .notAvailable, "NFC not available.", exit: NativeTool.Exit.notAvailable)
        }
        let message = call.value("--message") ?? "Hold your iPhone near an NFC tag"
        let timeout = ndefTimeout(call)

        let reader = NDEFReader()
        reader.begin(message: message)
        guard reader.semaphore.wait(timeout: deadline(timeout)) == .success else {
            DispatchQueue.main.async { reader.session?.invalidate(errorMessage: "Scan timed out") }
            return call.fail("scan", .internalError, "Scan timed out. Hold the top of the iPhone directly against the tag. Try --timeout 30 for more time.")
        }
        if let error = reader.errorMessage { return call.fail("scan", .internalError, error) }
        let records = reader.records
        var data: [String: Any] = [
            "records": records,
            "record_count": records.count,
            "writable": reader.isWritable,
            "capacity_bytes": reader.capacity,
        ]
        if reader.isWritable {
            data["hint"] = "Tag is writable. Use 'apple-nfc write --type text --payload \"your text\"' to write. For raw access use 'apple-nfc tag-info'."
        } else if records.isEmpty {
            data["hint"] = "No NDEF records. Try 'apple-nfc tag-info' to detect tag type, then 'tag-read' for raw memory."
        }
        return call.ok("scan", data)
    }

    private static func write(_ call: NativeToolCall) -> Int32 {
        guard NFCNDEFReaderSession.readingAvailable else {
            return call.fail("write", .notAvailable, "NFC not available.", exit: NativeTool.Exit.notAvailable)
        }
        let type = call.value("--type") ?? "text"
        let payload = call.value("--payload")
        let mimeType = call.value("--mime") ?? "application/octet-stream"
        let locale = call.value("--locale") ?? "en"
        let message = call.value("--message") ?? "Hold your iPhone near the NFC tag to write"
        let timeout = ndefTimeout(call)

        guard let payload else {
            return call.usage("write", "--payload is required. Use --type text/url/mime with --payload <content>.")
        }

        let record: NFCNDEFPayload?
        switch type {
        case "text":
            record = NFCNDEFPayload.wellKnownTypeTextPayload(string: payload, locale: Locale(identifier: locale))
        case "url":
            guard let url = NSURL(string: payload) as URL? else { return call.usage("write", "Invalid URL.") }
            record = NFCNDEFPayload.wellKnownTypeURIPayload(url: url)
        case "prompt":
            // senko://action/prompt opens a new chat with the text in the composer (never
            // sent). Same link as `android-nfc write --type prompt`.
            if payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || payload.utf16.count > 2000 {
                return call.usage("write", "Prompt must be 1-2000 characters.")
            }
            // ASCII unreserved only (alphanumerics would keep non-ASCII letters).
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            guard let encoded = payload.addingPercentEncoding(withAllowedCharacters: unreserved),
                  let url = NSURL(string: "senko://action/prompt?text=" + encoded) as URL? else {
                return call.usage("write", "Could not encode the prompt.")
            }
            record = NFCNDEFPayload.wellKnownTypeURIPayload(url: url)
        case "mime":
            record = NFCNDEFPayload(format: .media, type: Data(mimeType.utf8), identifier: Data(), payload: Data(payload.utf8))
        default:
            return call.usage("write", "Unknown type '\(type)'. Valid: text, url, mime, prompt.")
        }
        guard let record else { return call.fail("write", .internalError, "Failed to create NDEF record.") }

        let writer = NDEFReader(writing: NFCNDEFMessage(records: [record]))
        writer.begin(message: message)
        guard writer.semaphore.wait(timeout: deadline(timeout)) == .success else {
            DispatchQueue.main.async { writer.session?.invalidate(errorMessage: "Write timed out") }
            return call.fail("write", .internalError, "Write timed out. Hold the top of the iPhone against the tag and keep still.")
        }
        if let error = writer.errorMessage { return call.fail("write", .internalError, error) }
        return call.ok("write", [
            "type": type,
            "payload_bytes": payload.utf8.count,
            "success": writer.writeSucceeded,
            "hint": "Write successful. Use 'apple-nfc scan' to verify.",
        ])
    }
    #endif
}

#if !targetEnvironment(macCatalyst)
/// One NDEF reader session: reads the first tag's records, or writes `message` to it.
private final class NDEFReader: NSObject, NFCNDEFReaderSessionDelegate, @unchecked Sendable {
    let semaphore = DispatchSemaphore(value: 0)
    private let message: NFCNDEFMessage?
    private let lock = NSLock()
    private var _session: NFCNDEFReaderSession?
    private var _records: [[String: Any]] = []
    private var _errorMessage: String?
    private var _isWritable = false
    private var _capacity = 0
    private var _writeSucceeded = false

    init(writing message: NFCNDEFMessage? = nil) {
        self.message = message
    }

    var session: NFCNDEFReaderSession? { locked { _session } }
    var records: [[String: Any]] { locked { _records } }
    var errorMessage: String? { locked { _errorMessage } }
    var isWritable: Bool { locked { _isWritable } }
    var capacity: Int { locked { _capacity } }
    var writeSucceeded: Bool { locked { _writeSucceeded } }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    private func fail(_ message: String) { locked { _errorMessage = message } }

    func begin(message alert: String) {
        DispatchQueue.main.async {
            let session = NFCNDEFReaderSession(delegate: self, queue: nil, invalidateAfterFirstRead: false)
            self.locked { self._session = session }
            session.alertMessage = alert
            session.begin()
        }
    }

    func readerSessionDidBecomeActive(_ session: NFCNDEFReaderSession) {}

    func readerSession(_ session: NFCNDEFReaderSession, didDetectNDEFs messages: [NFCNDEFMessage]) {
        let found = messages.flatMap { $0.records.map(Self.recordDict) }
        locked { _records.append(contentsOf: found) }
        session.invalidate()
        semaphore.signal()
    }

    func readerSession(_ session: NFCNDEFReaderSession, didInvalidateWithError error: any Error) {
        let code = (error as NSError).code
        if code != 200, code != 204 { fail(error.localizedDescription) }
        semaphore.signal()
    }

    func readerSession(_ session: NFCNDEFReaderSession, didDetect tags: [any NFCNDEFTag]) {
        guard let first = tags.first else { return }
        nonisolated(unsafe) let session = session
        nonisolated(unsafe) let tag = first
        session.connect(to: tag) { connectError in
            if let connectError {
                self.fail(connectError.localizedDescription)
                session.invalidate()
                self.semaphore.signal()
                return
            }
            tag.queryNDEFStatus { status, capacity, queryError in
                if let queryError {
                    self.fail(queryError.localizedDescription)
                    session.invalidate()
                    self.semaphore.signal()
                    return
                }
                self.locked {
                    self._isWritable = status == .readWrite
                    self._capacity = capacity
                }
                if let message = self.message {
                    guard status == .readWrite else {
                        self.fail("Tag is read-only.")
                        session.invalidate(errorMessage: "Tag is read-only")
                        self.semaphore.signal()
                        return
                    }
                    tag.writeNDEF(message) { writeError in
                        if let writeError {
                            self.fail(writeError.localizedDescription)
                            session.invalidate(errorMessage: "Write failed")
                        } else {
                            self.locked { self._writeSucceeded = true }
                            session.alertMessage = "Write successful!"
                            session.invalidate()
                        }
                        self.semaphore.signal()
                    }
                } else {
                    tag.readNDEF { message, readError in
                        if let readError {
                            self.fail(readError.localizedDescription)
                        } else if let message {
                            let found = message.records.map(Self.recordDict)
                            self.locked { self._records.append(contentsOf: found) }
                        }
                        session.invalidate()
                        self.semaphore.signal()
                    }
                }
            }
        }
    }

    static func recordDict(_ record: NFCNDEFPayload) -> [String: Any] {
        let tnf = switch record.typeNameFormat {
        case .empty: "empty"
        case .nfcWellKnown: "well_known"
        case .media: "media"
        case .absoluteURI: "absolute_uri"
        case .nfcExternal: "external"
        default: "unknown"
        }
        let payload = record.payload
        var dict: [String: Any] = [
            "tnf": tnf,
            "type": NFCTool.string(record.type, .utf8) ?? "",
            "payload_hex": NFCTool.hex(payload),
            "payload_bytes": payload.count,
        ]
        if let text = NFCTool.string(payload, .utf8) { dict["payload_text"] = text }
        if record.typeNameFormat == .nfcWellKnown {
            let type = NFCTool.string(record.type, .utf8)
            let bytes = [UInt8](payload)
            if type == "T", !bytes.isEmpty {
                dict["parsed_type"] = "text"
                let languageLength = Int(bytes[0] & 0x3F)
                if 1 + languageLength < bytes.count {
                    if let language = NFCTool.string(Data(bytes[1..<(1 + languageLength)]), .utf8) { dict["language"] = language }
                    if let text = NFCTool.string(Data(bytes[(1 + languageLength)...]), .utf8) { dict["text"] = text }
                }
            } else if type == "U", !bytes.isEmpty {
                dict["parsed_type"] = "url"
                if let url = record.wellKnownTypeURIPayload() { dict["url"] = url.absoluteString }
            }
        }
        return dict
    }
}
#endif
