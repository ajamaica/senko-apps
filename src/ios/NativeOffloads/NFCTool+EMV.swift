#if !targetEnvironment(macCatalyst)
import CoreNFC
#endif
import Foundation

/// `read-emv` (read-only contactless bank card flow) and the offline lookups:
/// lookup-tag, lookup-aid, search.
extension NFCTool {
    #if !targetEnvironment(macCatalyst)

    static func readEMV(_ call: NativeToolCall) -> Int32 {
        let message = call.value("--message") ?? "Hold your iPhone near the bank card"
        let timeout = timeout(call)
        let verbose = call.has("--verbose")

        let output = NFCOutput()
        let trace = NFCList()
        let reader = TagReader()
        reader.onConnected = {
            guard let tag = reader.iso7816 ?? (reader.miFare as? any NFCISO7816Tag) else {
                output.error = "Not an ISO 7816 card. Detected type: \(reader.detectedType ?? "(null)"). EMV read requires contactless bank cards."
                reader.finish()
                return
            }
            func sw(_ r: EMV.Response) -> String { String(format: "%02X%02X", r.sw1, r.sw2) }
            func step(_ entry: [String: Any]) { if verbose { trace.append(entry) } }

            // 1. SELECT PPSE.
            let ppse = EMV.send(tag, 0x00, 0xA4, 0x04, 0x00, Data("2PAY.SYS.DDF01".utf8))
            step(["step": "SELECT PPSE", "sw": sw(ppse), "resp": hex(ppse.data)])
            if ppse.error != nil || ppse.sw1 != 0x90 {
                output.error = "PPSE SELECT failed (SW=\(sw(ppse))). Card may not support contactless EMV."
                reader.finish()
                return
            }

            // 2. AIDs (4F) and labels (50) from the FCI's 61 templates.
            var aids: [[UInt8]] = []
            var labels: [String] = []
            EMV.walk(ppse.bytes) { t, v in
                if t == 0x4F { aids.append(v) } else if t == 0x50 { labels.append(EMV.ascii(v)) }
            }
            guard let selected = aids.first else {
                output.error = "PPSE returned no AIDs. Card may not be a standard EMV card."
                reader.finish()
                return
            }
            let selectedHex = hex(Data(selected))
            output["aid"] = selectedHex.uppercased()
            if let brand = EMV.brand(selectedHex) { output["brand"] = brand }
            if let name = EMV.aidName(selectedHex) { output["aid_name"] = name }
            if let label = labels.first { output["application_label"] = label }
            output["all_aids"] = aids.map { hex(Data($0)).uppercased() }

            // 3. SELECT the first AID (62 83 / 62 85 = selected but blocked/invalidated: carry on).
            let select = EMV.send(tag, 0x00, 0xA4, 0x04, 0x00, Data(selected))
            step(["step": "SELECT AID", "aid": selectedHex.uppercased(), "sw": sw(select), "resp": hex(select.data)])
            if select.error != nil || (select.sw1 != 0x90 && !(select.sw1 == 0x62 && (select.sw2 == 0x83 || select.sw2 == 0x85))) {
                output.error = "SELECT AID failed (SW=\(sw(select)))."
                reader.finish()
                return
            }

            // 4. PDOL (9F38), and a display name: Preferred Name (9F12) / Application Label (50).
            let pdol = EMV.find(select.bytes, 0x9F38) ?? []
            if let name = EMV.find(select.bytes, 0x9F12) { output["preferred_name"] = EMV.ascii(name) }
            if let label = EMV.find(select.bytes, 0x50) { output["application_label"] = EMV.ascii(label) }

            // 5. GET PROCESSING OPTIONS, retried with an empty PDOL.
            var gpo = EMV.send(tag, 0x80, 0xA8, 0x00, 0x00, EMV.gpoData(pdol))
            step(["step": "GPO", "pdol": pdol.isEmpty ? "" : hex(Data(pdol)), "sw": sw(gpo), "resp": hex(gpo.data)])
            if gpo.sw1 != 0x90 {
                gpo = EMV.send(tag, 0x80, 0xA8, 0x00, 0x00, Data([0x83, 0x00]))
                step(["step": "GPO retry (empty PDOL)", "sw": sw(gpo), "resp": hex(gpo.data)])
            }

            // 6. AFL from the GPO response: format 1 (80) or format 2 (77, which may also
            //    carry track 2 / PAN / expiry / name inline).
            var afl: [UInt8]?
            if gpo.sw1 == 0x90 {
                let r = gpo.bytes
                if r.count >= 2, r[0] == 0x80 {
                    // 80 <len> <AIP: 2 bytes> <AFL>
                    let length = Int(r[1])
                    if length >= 2, r.count >= 2 + length, length > 2 { afl = Array(r[4..<(4 + length - 2)]) }
                } else if r.count >= 1, r[0] == 0x77 {
                    afl = EMV.find(r, 0x94)
                    EMV.walk(r) { t, v in
                        if t == 0x57, output["pan"] == nil {
                            let track = EMV.track2(v)
                            if let pan = track.pan { output["pan"] = pan }
                            if let expiry = track.expiry { output["expiry"] = expiry }
                            output["track2"] = hex(Data(v))
                        } else if t == 0x5A, output["pan"] == nil {
                            output["pan"] = EMV.bcd(v)
                        } else if t == 0x5F24, output["expiry"] == nil, v.count >= 2 {
                            output["expiry"] = "20\(EMV.bcd([v[0]]))-\(EMV.bcd([v[1]]))"
                        } else if t == 0x5F20, output["cardholder_name"] == nil {
                            output["cardholder_name"] = EMV.ascii(v)
                        } else if t == 0x9F36, output["atc"] == nil {
                            output["atc"] = hex(Data(v))
                        }
                    }
                }
            }

            // 7. READ RECORD for every record the AFL lists.
            if let afl, afl.count >= 4 {
                var i = 0
                while i + 4 <= afl.count {
                    let sfi = afl[i] >> 3
                    let last = afl[i + 2]
                    let p2 = (sfi << 3) | 0x04
                    // An Int stride: a UInt8 counter wraps at 255 and never passes
                    // `last` = 255, and a first record after `last` reads nothing.
                    for recordNumber in stride(from: Int(afl[i + 1]), through: Int(last), by: 1) {
                        let record = UInt8(recordNumber)
                        let response = EMV.send(tag, 0x00, 0xB2, record, p2, nil)
                        step(["step": "READ RECORD SFI=\(sfi) rec=\(record)", "sw": sw(response), "resp": hex(response.data)])
                        guard response.sw1 == 0x90, response.data != nil else { continue }
                        EMV.walk(response.bytes) { t, v in
                            if t == 0x57, output["pan"] == nil {
                                let track = EMV.track2(v)
                                if let pan = track.pan { output["pan"] = pan }
                                if let expiry = track.expiry { output["expiry"] = expiry }
                                output["track2"] = hex(Data(v))
                            } else if t == 0x5A, output["pan"] == nil {
                                output["pan"] = EMV.bcd(v)
                            } else if t == 0x5F24, output["expiry"] == nil, v.count >= 2 {
                                output["expiry"] = "20\(EMV.bcd([v[0]]))-\(EMV.bcd([v[1]]))"
                            } else if t == 0x5F25, output["effective_date"] == nil, v.count >= 2 {
                                output["effective_date"] = "20\(EMV.bcd([v[0]]))-\(EMV.bcd([v[1]]))"
                            } else if t == 0x5F20, output["cardholder_name"] == nil {
                                output["cardholder_name"] = EMV.ascii(v)
                            } else if t == 0x5F28, output["issuer_country"] == nil {
                                output["issuer_country"] = EMV.bcd(v)
                            } else if t == 0x9F42, output["currency_code"] == nil {
                                output["currency_code"] = EMV.bcd(v)
                            } else if t == 0x5F34, output["pan_sequence"] == nil {
                                output["pan_sequence"] = EMV.bcd(v)
                            }
                        }
                    }
                    i += 4
                }
            }

            // 8. GET DATA 9F36 (ATC) when the records didn't carry it.
            if output["atc"] == nil {
                let response = EMV.send(tag, 0x80, 0xCA, 0x9F, 0x36, nil)
                step(["step": "GET DATA 9F36 (ATC)", "sw": sw(response), "resp": hex(response.data)])
                if response.sw1 == 0x90, !response.bytes.isEmpty, let atc = EMV.find(response.bytes, 0x9F36) {
                    output["atc"] = hex(Data(atc))
                }
            }

            // Masked PAN: first 6 and last 4 digits.
            let pan = output["pan"] as? String
            if let pan, pan.utf16.count >= 10 {
                let units = Array(pan.utf16)
                let n = units.count
                output["pan_masked"] = String(decoding: units[0..<6], as: UTF16.self)
                    + String(repeating: "*", count: n - 10)
                    + String(decoding: units[(n - 4)...], as: UTF16.self)
            }

            if verbose { output["trace"] = trace.items }
            output["hint"] = output["pan"] != nil
                ? "Read successful. PAN is the funding or device account number. Balances/transaction history are NOT on the chip — they require contacting the issuing bank."
                : "Card detected but no PAN extracted. Try --verbose to see the APDU trace."
            reader.finish(alert: output["pan"] != nil ? "Card read" : "Card detected")
        }

        reader.begin(.iso14443, message: message)
        let finished = reader.wait(timeout)
        if !finished || output.error != nil {
            return call.fail("read-emv", .internalError, output.error ?? "Timed out. Hold the card against the top of the iPhone.")
        }
        return call.ok("read-emv", output.values)
    }
    #endif

    // MARK: - Lookups (no NFC session)

    // The value is the first positional after the subcommand (`lookup-tag 9F36`).

    static func lookupTag(_ call: NativeToolCall) -> Int32 {
        guard let tagHex = call.positionals.first else {
            return call.usage("lookup-tag", "Tag hex required. Example: apple-nfc lookup-tag 9F36")
        }
        guard let tag = scanHex(tagHex) else { return call.usage("lookup-tag", "Invalid hex tag '\(tagHex)'.") }
        let name = EMV.tagNames[tag]
        return call.ok("lookup-tag", [
            "tag": tagHex.uppercased(),
            "name": name.map { $0 as Any } ?? NSNull(),
            "known": name != nil ? 1 : 0, // printed as a number
            "hint": name != nil
                ? "This is an EMV tag. Use 'apple-nfc read-emv' for automatic parsing."
                : "Unknown tag. It may be proprietary or not in the built-in EMV dictionary.",
        ])
    }

    static func lookupAID(_ call: NativeToolCall) -> Int32 {
        guard let aid = call.positionals.first else {
            return call.usage("lookup-aid", "AID hex required. Example: apple-nfc lookup-aid A0000000041010")
        }
        let name = EMV.aidName(aid)
        var data: [String: Any] = ["aid": aid.uppercased(), "name": name.map { $0 as Any } ?? NSNull(), "known": name != nil ? 1 : 0]
        if let brand = EMV.brand(aid) { data["brand"] = brand }
        data["hint"] = name != nil
            ? "Resolved via prefix match. Use 'apple-nfc apdu --apdu 00A40400<len><aid>00' to SELECT."
            : "Unknown AID prefix. Check ISO 7816-5 RID registry or vendor docs."
        return call.ok("lookup-aid", data)
    }

    /// Every built-in TLV tag, AID prefix and alias matching an optional query.
    static func search(_ call: NativeToolCall) -> Int32 {
        let query = call.positionals.first
        let kind = call.value("--kind")
        func matches(_ text: String) -> Bool {
            guard let query, !query.isEmpty else { return true }
            return text.range(of: query, options: .caseInsensitive) != nil
        }

        var tags: [[String: Any]] = []
        if kind == nil || kind == "tag" || kind == "tags" {
            for (tag, name) in EMV.tagNames.sorted(by: { $0.key < $1.key }) {
                let hex = String(format: "%X", tag)
                if matches(name) || matches(hex) { tags.append(["tag": hex, "name": name]) }
            }
        }
        var aids: [[String: Any]] = []
        if kind == nil || kind == "aid" || kind == "aids" {
            for (aid, name) in EMV.aidTable where matches(aid) || matches(name) {
                aids.append(["aid": aid, "name": name])
            }
        }
        var aliases: [[String: Any]] = []
        if kind == nil || kind == "alias" || kind == "aliases" {
            for (alias, aid) in EMV.aliases.sorted(by: { $0.key < $1.key }) {
                let name = EMV.aidName(aid)
                guard matches(alias) || matches(aid) || matches(name ?? "") else { continue }
                var row: [String: Any] = ["alias": alias, "aid": aid]
                if let name { row["name"] = name }
                aliases.append(row)
            }
        }
        return call.ok("search", [
            "query": query.map { $0 as Any } ?? NSNull(),
            "tags": tags,
            "aids": aids,
            "aliases": aliases,
            "counts": ["tags": tags.count, "aids": aids.count, "aliases": aliases.count],
            "hint": "Use 'apple-nfc apdu --select-aid <alias>' to SELECT by friendly name, 'apple-nfc lookup-tag <hex>' or 'lookup-aid <hex>' for single-value lookups. Filter with --kind tag|aid|alias.",
        ])
    }
}

// MARK: - EMV

/// EMV helpers: synchronous APDUs, BER-TLV, BCD, and the tag / AID dictionaries.
enum EMV {

    struct Response {
        /// Nil when the card never answered within 5 s.
        var data: Data?
        var sw1: UInt8 = 0
        var sw2: UInt8 = 0
        var error: (any Error)?
        var bytes: [UInt8] { data.map { [UInt8]($0) } ?? [] }
    }

    #if !targetEnvironment(macCatalyst)
    /// Sends one APDU and blocks up to 5 s for the answer.
    static func send(_ tag: any NFCISO7816Tag, _ cla: UInt8, _ ins: UInt8, _ p1: UInt8, _ p2: UInt8,
                     _ data: Data?, le: Int = 256) -> Response {
        let apdu = NFCISO7816APDU(instructionClass: cla, instructionCode: ins, p1Parameter: p1, p2Parameter: p2,
                                  data: data ?? Data(), expectedResponseLength: le)
        let box = ResponseBox()
        let done = DispatchSemaphore(value: 0)
        tag.sendCommand(apdu: apdu) { response, sw1, sw2, error in
            box.set(Response(data: response, sw1: sw1, sw2: sw2, error: error))
            done.signal()
        }
        _ = done.wait(timeout: .now() + 5)
        return box.get()
    }
    #endif

    private final class ResponseBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored = Response()
        func set(_ value: Response) { lock.lock(); stored = value; lock.unlock() }
        func get() -> Response { lock.lock(); defer { lock.unlock() }; return stored }
    }

    // MARK: BER-TLV

    /// One TLV at `cursor`, skipping 00/FF padding; advances `cursor`. Nil when malformed or at the end.
    private static func parse(_ buf: [UInt8], _ cursor: inout Int) -> (tag: UInt32, value: [UInt8])? {
        let len = buf.count
        var i = cursor
        while i < len, buf[i] == 0x00 || buf[i] == 0xFF { i += 1 }
        if i >= len { return nil }

        // Multi-byte tag when the low 5 bits of the first byte are all set.
        var tag = UInt32(buf[i])
        i += 1
        if tag & 0x1F == 0x1F {
            var more = true
            while more {
                if i >= len { return nil }
                tag = (tag << 8) | UInt32(buf[i])
                more = buf[i] & 0x80 != 0
                i += 1
            }
        }

        if i >= len { return nil }
        // Short length (bit 7 clear), or long: the low 7 bits count the length octets.
        let lengthByte = buf[i]
        i += 1
        var valueLength = 0
        if lengthByte & 0x80 == 0 {
            valueLength = Int(lengthByte)
        } else {
            let octets = Int(lengthByte & 0x7F)
            if octets == 0 || octets > 4 || i + octets > len { return nil }
            for _ in 0..<octets {
                valueLength = (valueLength << 8) | Int(buf[i])
                i += 1
            }
        }

        if i + valueLength > len { return nil }
        cursor = i + valueLength
        return (tag, Array(buf[i..<(i + valueLength)]))
    }

    private static func isConstructed(_ tag: UInt32) -> Bool {
        var first = tag
        while first > 0xFF { first >>= 8 }
        return first & 0x20 != 0
    }

    /// Visits every primitive TLV, descending into constructed templates.
    static func walk(_ buf: [UInt8], _ visit: (UInt32, [UInt8]) -> Void) {
        var cursor = 0
        while let (tag, value) = parse(buf, &cursor) {
            if isConstructed(tag) { walk(value, visit) } else { visit(tag, value) }
        }
    }

    /// The first value for `wanted`, searching constructed templates too.
    static func find(_ buf: [UInt8], _ wanted: UInt32) -> [UInt8]? {
        var cursor = 0
        while let (tag, value) = parse(buf, &cursor) {
            if tag == wanted { return value }
            if isConstructed(tag), let found = find(value, wanted) { return found }
        }
        return nil
    }

    /// BCD digits, stopping at an F nibble; other non-digits become "?".
    static func bcd(_ buf: [UInt8]) -> String {
        var out = ""
        for byte in buf {
            let hi = (byte >> 4) & 0x0F, lo = byte & 0x0F
            if hi <= 9 { out += String(hi) } else if hi == 0x0F { break } else { out += "?" }
            if lo <= 9 { out += String(lo) } else if lo == 0x0F { break } else { out += "?" }
        }
        return out
    }

    /// ASCII, trimmed of spaces and NULs at both ends.
    static func ascii(_ buf: [UInt8]) -> String {
        NFCTool.string(Data(buf), .ascii)?.trimmingCharacters(in: CharacterSet(charactersIn: " \u{0}")) ?? ""
    }

    /// PAN and expiry from Track 2 Equivalent Data (57): PAN 'D' YYMM service discretionary.
    static func track2(_ buf: [UInt8]) -> (pan: String?, expiry: String?) {
        let digits = buf.map { String(format: "%X%X", ($0 >> 4) & 0x0F, $0 & 0x0F) }.joined()
        let parts = digits.components(separatedBy: "D")
        guard parts.count >= 2 else { return (nil, nil) }
        let after = Array(parts[1])
        let expiry = after.count >= 4 ? "20\(String(after[0..<2]))-\(String(after[2..<4]))" : nil
        return (parts[0], expiry)
    }

    /// GPO data field (83 <len> <values>) for a PDOL: placeholder terminal values that
    /// Visa / UnionPay / JCB accept, zeros for anything else.
    static func gpoData(_ pdol: [UInt8]) -> Data {
        var values: [UInt8] = []
        var i = 0
        while i < pdol.count {
            var tag = UInt32(pdol[i])
            i += 1
            if tag & 0x1F == 0x1F {
                while i < pdol.count {
                    tag = (tag << 8) | UInt32(pdol[i])
                    let more = pdol[i] & 0x80 != 0
                    i += 1
                    if !more { break }
                }
            }
            if i >= pdol.count { break }
            let length = Int(pdol[i])
            i += 1
            var buf = [UInt8](repeating: 0, count: length)
            switch tag {
            case 0x9F66: if length >= 4 { buf[0..<4] = [0x36, 0xA0, 0x40, 0x00] }  // TTQ: full NFC, CVM + online
            case 0x9F02: if length >= 6 { buf[4] = 0x01; buf[5] = 0x00 }  // Amount authorised: 1.00
            case 0x9F1A, 0x5F2A: if length >= 2 { buf[0] = 0x01; buf[1] = 0x56 }  // Country / currency: CN, CNY
            case 0x9A:  // Transaction date, YYMMDD BCD, today
                let today = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Date())
                let yy = (today.year ?? 0) % 100, mm = today.month ?? 0, dd = today.day ?? 0
                if length >= 3 {
                    buf[0] = UInt8(truncatingIfNeeded: ((yy / 10) << 4) | (yy % 10))
                    buf[1] = UInt8(truncatingIfNeeded: ((mm / 10) << 4) | (mm % 10))
                    buf[2] = UInt8(truncatingIfNeeded: ((dd / 10) << 4) | (dd % 10))
                }
            case 0x9F37:  // Unpredictable number
                let random = arc4random()
                if length >= 4 { withUnsafeBytes(of: random) { buf[0..<4] = ArraySlice($0) } }
            case 0x9F35: if length >= 1 { buf[0] = 0x22 }  // Terminal type
            case 0x9F33: if length >= 3 { buf[0..<3] = [0xE0, 0xA0, 0x00] }  // Terminal capabilities
            case 0x9F40: if length >= 5 { buf[0..<5] = [0x8E, 0x00, 0xB0, 0x50, 0x05] }  // Additional capabilities
            default: break  // 9F03 amount other, 95 TVR, 9C type, unknown: zeros
            }
            values += buf
        }
        return Data([0x83, UInt8(truncatingIfNeeded: values.count)] + values)
    }

    // MARK: Dictionaries

    static func aidName(_ aid: String) -> String? {
        let upper = aid.uppercased()
        return aidTable.first { upper.hasPrefix($0.prefix) }?.name
    }

    static func brand(_ aid: String) -> String? {
        let upper = aid.uppercased()
        return brands.first { upper.hasPrefix($0.prefix) }?.name
    }

    /// Hex (even length, at least 4 digits) as is, uppercased; otherwise a known alias.
    static func resolveAID(_ input: String) -> String? {
        let hexDigits = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        let length = input.utf16.count
        let isHex = input.unicodeScalars.allSatisfy { hexDigits.contains($0) }
        if isHex, length >= 4, length % 2 == 0 { return input.uppercased() }
        return aliases[input.lowercased()]
    }

    private static let brands: [(prefix: String, name: String)] = [
        ("A000000003", "Visa"),
        ("A000000004", "Mastercard"),
        ("A000000025", "American Express"),
        ("A000000065", "JCB"),
        ("A000000152", "Discover"),
        ("A000000277", "Interac"),
        ("A000000333", "UnionPay"),
        ("A000000524", "RuPay"),
        ("A000000658", "Mir"),
        ("A000000672", "TROY"),
        ("A000000042", "Cartes Bancaires"),
        ("A000000121", "Dankort"),
        ("A000000359", "Girocard"),
        ("A000000141", "PagoBANCOMAT"),
    ]

    static let tagNames: [UInt32: String] = [
        0x4F: "Application Identifier (AID)",
        0x50: "Application Label",
        0x57: "Track 2 Equivalent Data",
        0x5A: "Application PAN",
        0x5F20: "Cardholder Name",
        0x5F24: "Application Expiration Date (YYMMDD)",
        0x5F25: "Application Effective Date (YYMMDD)",
        0x5F28: "Issuer Country Code",
        0x5F2A: "Transaction Currency Code",
        0x5F2D: "Language Preference",
        0x5F30: "Service Code",
        0x5F34: "PAN Sequence Number",
        0x61: "Application Template",
        0x6F: "FCI Template",
        0x70: "Record Template",
        0x77: "Response Message Template Format 2",
        0x80: "Response Message Template Format 1",
        0x82: "Application Interchange Profile (AIP)",
        0x84: "DF Name",
        0x87: "Application Priority Indicator",
        0x88: "SFI",
        0x8C: "CDOL1",
        0x8D: "CDOL2",
        0x8E: "CVM List",
        0x8F: "Certification Authority Public Key Index",
        0x94: "Application File Locator (AFL)",
        0x95: "Terminal Verification Results (TVR)",
        0x9A: "Transaction Date",
        0x9C: "Transaction Type",
        0xA5: "FCI Proprietary Template",
        0x9F02: "Amount, Authorised",
        0x9F03: "Amount, Other",
        0x9F07: "Application Usage Control",
        0x9F08: "Application Version Number",
        0x9F0D: "IAC-Default",
        0x9F0E: "IAC-Denial",
        0x9F0F: "IAC-Online",
        0x9F10: "Issuer Application Data",
        0x9F11: "Issuer Code Table Index",
        0x9F12: "Application Preferred Name",
        0x9F1A: "Terminal Country Code",
        0x9F1F: "Track 1 Discretionary Data",
        0x9F20: "Track 2 Discretionary Data",
        0x9F26: "Application Cryptogram",
        0x9F27: "Cryptogram Information Data",
        0x9F33: "Terminal Capabilities",
        0x9F34: "CVM Results",
        0x9F35: "Terminal Type",
        0x9F36: "Application Transaction Counter (ATC)",
        0x9F37: "Unpredictable Number",
        0x9F38: "PDOL",
        0x9F40: "Additional Terminal Capabilities",
        0x9F42: "Application Currency Code",
        0x9F44: "Application Currency Exponent",
        0x9F4D: "Log Entry",
        0x9F4E: "Merchant Name and Location",
        0x9F66: "Terminal Transaction Qualifiers (TTQ)",
        0x9F6B: "Track 2 Data (Mastercard CLESS)",
        0x9F6C: "Card Transaction Qualifiers (CTQ)",
        0xBF0C: "FCI Issuer Discretionary Data",
    ]

    /// AID prefixes and names; the first prefix match wins, so order matters.
    static let aidTable: [(prefix: String, name: String)] = [
        // EMV directories
        ("315041592E5359532E4444463031", "PSE (1PAY.SYS.DDF01, contact)"),
        ("325041592E5359532E4444463031", "PPSE (2PAY.SYS.DDF01, contactless)"),
        // Payment networks
        ("A000000003", "Visa"),
        ("A000000004", "Mastercard"),
        ("A00000002501", "American Express"),
        ("A000000025", "American Express"),
        ("A0000000291010", "LINK (UK)"),
        ("A0000000421010", "Cartes Bancaires"),
        ("A0000000651010", "JCB"),
        ("A000000152", "Discover / Pulse D-PAS"),
        ("A0000001524010", "Discover"),
        ("A0000002771010", "Interac"),
        ("A0000001211010", "Dankort"),
        ("A0000001410001", "PagoBANCOMAT"),
        ("A0000003660001", "Postamat"),
        ("A00000005945430100", "Girocard Electronic Cash"),
        ("A0000003591010", "Girocard EAPS"),
        ("A000000333010101", "UnionPay Debit"),
        ("A000000333010102", "UnionPay Credit"),
        ("A000000333010103", "UnionPay Quasi Credit"),
        ("A000000333010106", "UnionPay Electronic Cash"),
        ("A000000333010108", "UnionPay US Common Debit"),
        ("A000000333", "UnionPay"),
        ("A0000005241010", "RuPay"),
        ("A0000006581010", "Mir Credit"),
        ("A0000006582010", "Mir Debit"),
        ("A0000006723010", "TROY"),
        ("A00000000386980701", "UnionPay-family"),
        // NFC Forum
        ("D2760000850101", "NFC Forum Type 4 NDEF"),
        ("D2760000850100", "NDEF / DESFire Tag Application"),
        // Transit
        ("A000000291", "Calypso transit"),
        ("315449432E494341", "Calypso 1TIC.ICA"),
        ("304554502E494341", "Calypso 0ETP.ICA"),
        ("324D50502E494341", "Calypso 2MPP.ICA"),
        ("334D54522E494341", "Calypso 3MTR.ICA"),
        ("A0000004040125090101", "Navigo (Paris)"),
        ("A000000341000101", "CEPAS (Singapore)"),
        ("A0000002164954534F2D31", "ITSO (UK transit)"),
        ("A000000632010105", "China T-Union"),
        ("A0000005500011", "Virtual Octopus (HK)"),
        ("A00000F21100", "Myki (Melbourne)"),
        ("A0000004520001", "Korean transit"),
        ("D4100000030001", "Korean T-money"),
        ("D4100000140001", "Korean Cashbee"),
        // Passport / ID
        ("A0000002471001", "ICAO eMRTD LDS1 (passport)"),
        ("A0000002472001", "ICAO eMRTD auxiliary"),
        ("A0000002480400", "ISO 18013-5 mDL"),
        ("A00000045645444C2D3031", "Dutch driving licence"),
        // National ID / PKI
        ("A000000308", "US PIV"),
        ("A000000079", "US DoD CAC"),
        ("E80704007F00070302", "German eID nPA"),
        ("A000000167455349474E", "eSign (EU eID signing)"),
        ("A000000177504B43532D3135", "Belgian BelPIC"),
        ("A000000088102201034221", "Norwegian BuyPass"),
        ("D392F000260100000001", "Japan JPKI (My Number)"),
        ("D392100031000101", "Japan My Number applet"),
        // Hardware security keys
        ("A000000527471117", "YubiKey Management"),
        ("A000000527200101", "YubiKey OTP / ChalResp"),
        ("A0000005272101", "YubiKey OATH"),
        ("A0000006472F0001", "FIDO2 / U2F"),
        ("A000000151000000", "YubiKey Security Domain"),
        ("A0000001510000", "GlobalPlatform Card Manager"),
        // Crypto wallets
        ("A000000812010208", "Tangem wallet"),
        // OpenPGP
        ("D27600012401", "OpenPGP Card"),
        // Apple wallet keys
        ("A0000008580101", "Apple Home Key"),
        ("A0000008580102", "Apple Home Key Step-Up"),
        ("A0000008580201", "Apple Access Key"),
    ]

    /// Friendly names accepted by `apdu --select-aid`.
    static let aliases: [String: String] = [
        "ppse": "325041592E5359532E4444463031",
        "pse": "315041592E5359532E4444463031",
        "ndef": "D2760000850101",
        "visa": "A0000000031010",
        "visa-electron": "A0000000032010",
        "visa-debit": "A0000000031010",
        "mastercard": "A0000000041010",
        "maestro": "A0000000043060",
        "amex": "A00000002501",
        "american-express": "A00000002501",
        "jcb": "A0000000651010",
        "discover": "A0000001524010",
        "interac": "A0000002771010",
        "unionpay": "A000000333010101",
        "unionpay-debit": "A000000333010101",
        "unionpay-credit": "A000000333010102",
        "unionpay-quasi": "A000000333010103",
        "cb": "A0000000421010",
        "cartes-bancaires": "A0000000421010",
        "dankort": "A0000001211010",
        "girocard": "A00000005945430100",
        "rupay": "A0000005241010",
        "mir": "A0000006581010",
        "troy": "A0000006723010",
        "yubikey-piv": "A000000308",
        "yubikey-oath": "A0000005272101",
        "yubikey-otp": "A000000527200101",
        "yubikey-mgmt": "A000000527471117",
        "fido2": "A0000006472F0001",
        "u2f": "A0000006472F0001",
        "piv": "A000000308",
        "openpgp": "D27600012401",
        "tangem": "A000000812010208",
        "epassport": "A0000002471001",
        "passport": "A0000002471001",
        "mdl": "A0000002480400",
        "tmoney": "D4100000030001",
        "t-money": "D4100000030001",
        "cashbee": "D4100000140001",
        "cepas": "A000000341000101",
        "navigo": "A0000004040125090101",
        "t-union": "A000000632010105",
        "itso": "A0000002164954534F2D31",
        "orca": "A00000039656434103F213F000000000",
        "presto": "A00000039656434103F2142000000000",
        "myki": "A00000F21100",
        "octopus": "A0000005500011",
    ]
}
