import Foundation

/// Receives the parser's actions, in byte order.
protocol TerminalParserHandler: AnyObject {
    /// One decoded Unicode scalar to print.
    func printScalar(_ scalar: Unicode.Scalar)
    /// One C0 control (0x00–0x1F except ESC).
    func executeControl(_ control: UInt8)
    /// A complete CSI sequence. `marker` is the single prefix (`<=>?`) or
    /// intermediate (0x20–0x2F) byte, whichever came first.
    func controlSequence(_ parameters: [Int], marker: UInt8?, final: UInt8)
    /// An ESC sequence; any intermediate byte has been dropped.
    func escape(_ final: UInt8)
    /// An OSC string, terminated by BEL or ST.
    func operatingSystemCommand(_ command: Int, payload: String)
}

/// Byte-stream parser for the VT/xterm subset Senko supports.
///
/// State persists between `parse` calls, so UTF-8 and escape sequences may be
/// split across chunks anywhere.
struct TerminalParser {
    /// Numeric parameters saturate here instead of overflowing.
    static let maxParameterValue = 65_535
    /// Parameters beyond this count are dropped.
    static let maxParameterCount = 32
    /// OSC payload bytes beyond this are dropped (the string still terminates normally).
    static let maxPayloadBytes = 4096

    private enum State {
        case ground
        case escape
        case escapeIntermediate
        case csi
        case oscCommand
        case oscPayload
    }

    private var state: State = .ground

    // UTF-8 decoding (ground only).
    private var utf8Bytes: [UInt8] = []
    private var utf8Expected = 0

    // CSI.
    private var parameters: [Int] = []
    private var current: Int?
    private var marker: UInt8?

    // OSC.
    private var oscCommand = 0
    private var oscPayload: [UInt8] = []

    mutating func parse<Handler: TerminalParserHandler>(_ bytes: some Sequence<UInt8>, into handler: Handler) {
        for byte in bytes {
            consume(byte, handler)
        }
    }

    private mutating func consume<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        if utf8Expected > 0 {
            if byte & 0xC0 == 0x80 {
                utf8Bytes.append(byte)
                if utf8Bytes.count == utf8Expected { finishUTF8(handler) }
                return
            }
            // Not a continuation: drop the partial sequence, then handle the byte.
            resetUTF8()
        }

        switch state {
        case .ground: ground(byte, handler)
        case .escape: escape(byte, handler)
        case .escapeIntermediate: escapeIntermediate(byte, handler)
        case .csi: csi(byte, handler)
        case .oscCommand: oscCommandByte(byte, handler)
        case .oscPayload: oscPayloadByte(byte, handler)
        }
    }

    // MARK: Ground

    private mutating func ground<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case 0x1B:
            state = .escape
        case 0x00...0x1F:
            handler.executeControl(byte)
        case 0x20...0x7E:
            handler.printScalar(Unicode.Scalar(byte))
        case 0xC0...0xDF:
            startUTF8(byte, length: 2)
        case 0xE0...0xEF:
            startUTF8(byte, length: 3)
        case 0xF0...0xF7:
            startUTF8(byte, length: 4)
        default:
            // DEL, stray continuation bytes and invalid lead bytes.
            break
        }
    }

    private mutating func startUTF8(_ lead: UInt8, length: Int) {
        utf8Bytes = [lead]
        utf8Expected = length
    }

    private mutating func resetUTF8() {
        utf8Bytes.removeAll(keepingCapacity: true)
        utf8Expected = 0
    }

    private mutating func finishUTF8<Handler: TerminalParserHandler>(_ handler: Handler) {
        defer { resetUTF8() }
        let leadMask: UInt8
        let minimum: UInt32
        switch utf8Expected {
        case 2: leadMask = 0x1F; minimum = 0x80
        case 3: leadMask = 0x0F; minimum = 0x800
        default: leadMask = 0x07; minimum = 0x10000
        }
        var value = UInt32(utf8Bytes[0] & leadMask)
        for byte in utf8Bytes.dropFirst() {
            value = value << 6 | UInt32(byte & 0x3F)
        }
        // Overlong encodings, surrogates and values past U+10FFFF are dropped.
        guard value >= minimum, let scalar = Unicode.Scalar(value) else { return }
        handler.printScalar(scalar)
    }

    // MARK: Escape

    private mutating func escape<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case UInt8(ascii: "["):
            parameters.removeAll(keepingCapacity: true)
            current = nil
            marker = nil
            state = .csi
        case UInt8(ascii: "]"):
            oscCommand = 0
            oscPayload.removeAll(keepingCapacity: true)
            state = .oscCommand
        case 0x1B:
            break
        case 0x20...0x2F:
            state = .escapeIntermediate
        case 0x30...0x7E:
            state = .ground
            handler.escape(byte)
        default:
            state = .ground
        }
    }

    private mutating func escapeIntermediate<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case 0x20...0x2F:
            break
        case 0x30...0x7E:
            // The intermediate is not passed on: `ESC ( 0` arrives as `0`.
            state = .ground
            handler.escape(byte)
        case 0x1B:
            state = .escape
        default:
            state = .ground
        }
    }

    // MARK: CSI

    private mutating func csi<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case 0x30...0x39:
            let digit = Int(byte - 0x30)
            current = min(Self.maxParameterValue, (current ?? 0) * 10 + digit)
        case UInt8(ascii: ";"):
            closeParameter(current ?? 0)
            current = nil
        case 0x3C...0x3F:
            if marker == nil { marker = byte }
        case 0x20...0x2F:
            if let value = current { closeParameter(value) }
            current = nil
            if marker == nil { marker = byte }
        case 0x40...0x7E:
            if let value = current { closeParameter(value) }
            current = nil
            state = .ground
            handler.controlSequence(parameters, marker: marker, final: byte)
        case 0x1B:
            state = .escape
        default:
            // `:`, C0 controls, DEL and bytes ≥ 0x80 abort the sequence.
            state = .ground
        }
    }

    private mutating func closeParameter(_ value: Int) {
        guard parameters.count < Self.maxParameterCount else { return }
        parameters.append(value)
    }

    // MARK: OSC

    private mutating func oscCommandByte<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case 0x30...0x39:
            oscCommand = min(Self.maxParameterValue, oscCommand * 10 + Int(byte - 0x30))
        case UInt8(ascii: ";"):
            state = .oscPayload
        case 0x07:
            state = .ground
            dispatchOSC(handler)
        case 0x1B:
            state = .escape
            dispatchOSC(handler)
        default:
            state = .ground
        }
    }

    private mutating func oscPayloadByte<Handler: TerminalParserHandler>(_ byte: UInt8, _ handler: Handler) {
        switch byte {
        case 0x07:
            state = .ground
            dispatchOSC(handler)
        case 0x1B:
            // Start of ST; the following `\` is an ignored ESC dispatch.
            state = .escape
            dispatchOSC(handler)
        case 0x20...0x7E, 0x80...0xFF:
            if oscPayload.count < Self.maxPayloadBytes { oscPayload.append(byte) }
        default:
            break
        }
    }

    private mutating func dispatchOSC<Handler: TerminalParserHandler>(_ handler: Handler) {
        let payload = String(decoding: oscPayload, as: UTF8.self)
        oscPayload.removeAll(keepingCapacity: true)
        handler.operatingSystemCommand(oscCommand, payload: payload)
    }
}
