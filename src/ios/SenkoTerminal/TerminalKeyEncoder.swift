import UIKit

/// Key → byte encodings sent to the guest TTY (xterm conventions).
enum TerminalKeyEncoder {
    struct Modifiers: OptionSet {
        let rawValue: UInt8
        static let shift = Modifiers(rawValue: 1)
        static let alt = Modifiers(rawValue: 2)
        static let control = Modifiers(rawValue: 4)

        init(rawValue: UInt8) { self.rawValue = rawValue }

        init(_ flags: UIKeyModifierFlags) {
            var out: Modifiers = []
            if flags.contains(.shift) { out.insert(.shift) }
            if flags.contains(.alternate) { out.insert(.alt) }
            if flags.contains(.control) { out.insert(.control) }
            self = out
        }
    }

    static let escape: [UInt8] = [0x1B]
    static let tab: [UInt8] = [0x09]
    /// Return, from the keyboard and the accessory bar alike.
    static let carriageReturn: [UInt8] = [0x0D]
    static let backspace: [UInt8] = [0x7F]
    static let endOfInput: [UInt8] = [0x04]
    static let suspend: [UInt8] = [0x1A]
    static let interrupt: [UInt8] = [0x03]

    /// `ESC [ x`, or `ESC O x` in application cursor mode. With modifiers it is
    /// `ESC [ 1 ; m x` (m = 1 + Shift 1 + Alt 2 + Ctrl 4) whatever the mode.
    static func arrow(_ direction: ArrowDirection, modifiers: Modifiers = [], applicationCursorKeys: Bool) -> [UInt8] {
        let final: UInt8
        switch direction {
        case .up: final = UInt8(ascii: "A")
        case .down: final = UInt8(ascii: "B")
        case .right: final = UInt8(ascii: "C")
        case .left: final = UInt8(ascii: "D")
        }
        if !modifiers.isEmpty {
            return [0x1B, UInt8(ascii: "["), UInt8(ascii: "1"), UInt8(ascii: ";"), UInt8(ascii: "1") + modifiers.rawValue, final]
        }
        return [0x1B, applicationCursorKeys ? UInt8(ascii: "O") : UInt8(ascii: "["), final]
    }

    /// Bytes for a hardware key that is not text, or nil to let text input handle it.
    static func special(_ key: UIKeyboardHIDUsage, modifiers: Modifiers, applicationCursorKeys: Bool) -> [UInt8]? {
        switch key {
        case .keyboardUpArrow: return arrow(.up, modifiers: modifiers, applicationCursorKeys: applicationCursorKeys)
        case .keyboardDownArrow: return arrow(.down, modifiers: modifiers, applicationCursorKeys: applicationCursorKeys)
        case .keyboardRightArrow: return arrow(.right, modifiers: modifiers, applicationCursorKeys: applicationCursorKeys)
        case .keyboardLeftArrow: return arrow(.left, modifiers: modifiers, applicationCursorKeys: applicationCursorKeys)
        default: break
        }
        // Shift+Tab and the other modified forms are not mapped.
        guard modifiers.isEmpty else { return nil }
        switch key {
        case .keyboardEscape: return escape
        case .keyboardTab: return tab
        case .keyboardHome: return csi("H")
        case .keyboardEnd: return csi("F")
        case .keyboardPageUp: return csi("5~")
        case .keyboardPageDown: return csi("6~")
        case .keyboardDeleteForward: return csi("3~")
        case .keyboardF1: return ss3("P")
        case .keyboardF2: return ss3("Q")
        case .keyboardF3: return ss3("R")
        case .keyboardF4: return ss3("S")
        case .keyboardF5: return csi("15~")
        case .keyboardF6: return csi("17~")
        case .keyboardF7: return csi("18~")
        case .keyboardF8: return csi("19~")
        case .keyboardF9: return csi("20~")
        case .keyboardF10: return csi("21~")
        case .keyboardF11: return csi("23~")
        case .keyboardF12: return csi("24~")
        default: return nil
        }
    }

    /// Bytes for text the keyboard committed. The keyboard's Return arrives
    /// as a newline in that text; raw-mode programs read LF as "new line" and
    /// only CR as "submit", so every LF goes out as CR.
    static func committedText(_ text: String) -> [UInt8] {
        text.utf8.map { $0 == 0x0A ? 0x0D : $0 }
    }

    /// Ctrl + an ASCII letter (either case) → 0x01…0x1A.
    static func control(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x41...0x5A: UInt8(scalar.value - 0x40)
        case 0x61...0x7A: UInt8(scalar.value - 0x60)
        default: nil
        }
    }

    /// Characters that Alt (Option) sends as `ESC` + the character.
    static let altCharacters: [String] = (Array("abcdefghijklmnopqrstuvwxyz0123456789") + Array("-=[]\\;',./`")).map(String.init)

    private static func csi(_ tail: String) -> [UInt8] { [0x1B, UInt8(ascii: "[")] + Array(tail.utf8) }
    private static func ss3(_ tail: String) -> [UInt8] { [0x1B, UInt8(ascii: "O")] + Array(tail.utf8) }
}
