import Combine
import Foundation

/// The terminal state machine behind one terminal screen: feeds guest output
/// through the parser into a primary and an alternate `TerminalBuffer`.
///
/// Main thread only. `version` changes once per `feed` and once per effective
/// resize; the renderer redraws on it. Replies to device queries (DSR, DA)
/// go to `onResponse`, which the host sends back as terminal input.
final class TerminalEmulator: ObservableObject {
    static let scrollbackLimit = 2000
    /// Grid size limits. A resize past them is clamped, so a bad layout
    /// value cannot allocate an unbounded grid (and scrollback of that width).
    static let maxColumns = 1024
    static let maxRows = 512

    @Published private(set) var version: UInt64 = 0
    @Published private(set) var title = ""

    private(set) var cols: Int
    private(set) var rows: Int

    private(set) var primaryBuffer: TerminalBuffer
    private(set) var alternateBuffer: TerminalBuffer
    private(set) var isAlternateActive = false
    var activeBuffer: TerminalBuffer { isAlternateActive ? alternateBuffer : primaryBuffer }

    // Modes. Global, not per buffer.
    private(set) var applicationCursorKeys = false
    private(set) var autoWrap = true
    private(set) var originMode = false
    private(set) var cursorVisible = true
    private(set) var bracketedPaste = false
    private(set) var applicationKeypad = false
    private(set) var cursorShape: CursorShape = .block

    /// Lines the user has scrolled back in the renderer, clamped to
    /// 0…scrollback count. Only affects cursor visibility.
    var scrollOffset: Int {
        // Clamped on read too: scrollback can be cleared or trimmed directly
        // on the buffer without going through this property.
        get { min(storedScrollOffset, activeBuffer.scrollback.count) }
        set { storedScrollOffset = min(max(newValue, 0), activeBuffer.scrollback.count) }
    }
    private var storedScrollOffset = 0

    var onResponse: ((Data) -> Void)?
    /// Output from a source the app must not take orders from (a Code project's run): host markers
    /// (`OSC 1337;SenkoOpenURL=`) open nothing. Off for every other terminal, which behaves as before.
    var ignoresHostMarkers = false

    private var style = TerminalStyle.plain
    private var parser = TerminalParser()

    init(cols: Int = 80, rows: Int = 24) {
        let cols = min(max(cols, 1), Self.maxColumns)
        let rows = min(max(rows, 1), Self.maxRows)
        self.cols = cols
        self.rows = rows
        primaryBuffer = TerminalBuffer(cols: cols, rows: rows, maxScrollback: Self.scrollbackLimit)
        alternateBuffer = TerminalBuffer(cols: cols, rows: rows, maxScrollback: 0)
    }

    // MARK: Input

    func feed(_ data: Data) {
        parser.parse(data, into: self)
        version &+= 1
    }

    func resize(cols requestedCols: Int, rows requestedRows: Int) {
        guard requestedCols > 0, requestedRows > 0 else { return }
        let newCols = min(requestedCols, Self.maxColumns)
        let newRows = min(requestedRows, Self.maxRows)
        guard newCols != cols || newRows != rows else { return }
        cols = newCols
        rows = newRows
        primaryBuffer.resize(cols: newCols, rows: newRows)
        alternateBuffer.resize(cols: newCols, rows: newRows)
        scrollOffset = storedScrollOffset
        version &+= 1
    }

    private func reply(_ text: String) {
        onResponse?(Data(text.utf8))
    }

    // MARK: Printing

    func printScalar(_ scalar: Unicode.Scalar) {
        let buffer = activeBuffer
        let width = cols >= 2 ? TerminalCharacterWidth.of(scalar) : 1

        if buffer.wrapPending {
            if autoWrap {
                buffer.cursorCol = 0
                buffer.index()
            }
            buffer.wrapPending = false
        }
        if width == 2 && buffer.cursorCol == cols - 1 {
            if autoWrap {
                buffer.cursorCol = 0
                buffer.index()
            } else {
                buffer.cursorCol = cols - 2
            }
        }

        let row = buffer.cursorRow
        let col = buffer.cursorCol
        buffer.grid[row][col] = TerminalCell(character: Character(scalar), style: style, width: UInt8(width))
        if width == 2 {
            buffer.grid[row][col + 1] = TerminalCell(style: style, width: 1, isWideTrailer: true)
        }

        let next = col + width
        if next > cols - 1 {
            buffer.cursorCol = cols - 1
            buffer.wrapPending = true
        } else {
            buffer.cursorCol = next
        }
    }

    // MARK: C0

    func executeControl(_ byte: UInt8) {
        let buffer = activeBuffer
        switch byte {
        case 0x08:
            buffer.moveCursor(row: buffer.cursorRow, col: buffer.cursorCol - 1)
        case 0x09:
            tabForward(1)
        case 0x0A, 0x0B, 0x0C:
            buffer.index()
        case 0x0D:
            buffer.moveCursor(row: buffer.cursorRow, col: 0)
        default:
            break
        }
    }

    private func tabForward(_ count: Int) {
        let buffer = activeBuffer
        var col = buffer.cursorCol
        for _ in 0..<min(count, cols) {
            col = (col / 8 + 1) * 8
            if col >= cols - 1 { break }
        }
        buffer.moveCursor(row: buffer.cursorRow, col: col)
    }

    // MARK: Cursor save / restore

    private func saveCursor(in buffer: TerminalBuffer) {
        buffer.savedCursor = .init(row: buffer.cursorRow, col: buffer.cursorCol, style: style)
    }

    private func restoreCursor(in buffer: TerminalBuffer) {
        let saved = buffer.savedCursor ?? .init(row: 0, col: 0, style: .plain)
        buffer.moveCursor(row: saved.row, col: saved.col)
        style = saved.style
    }

    // MARK: ESC

    func escape(_ final: UInt8) {
        let buffer = activeBuffer
        switch final {
        case UInt8(ascii: "7"): saveCursor(in: buffer)
        case UInt8(ascii: "8"): restoreCursor(in: buffer)
        case UInt8(ascii: "D"): buffer.index()
        case UInt8(ascii: "M"): buffer.reverseIndex()
        case UInt8(ascii: "E"):
            buffer.moveCursor(row: buffer.cursorRow, col: 0)
            buffer.index()
        case UInt8(ascii: "c"): fullReset()
        case UInt8(ascii: "="): applicationKeypad = true
        case UInt8(ascii: ">"): applicationKeypad = false
        default: break
        }
    }

    private func fullReset() {
        style = .plain
        applicationCursorKeys = false
        autoWrap = true
        cursorVisible = true
        bracketedPaste = false
        applicationKeypad = false
        originMode = false
        cursorShape = .block
        primaryBuffer = TerminalBuffer(cols: cols, rows: rows, maxScrollback: Self.scrollbackLimit)
        alternateBuffer = TerminalBuffer(cols: cols, rows: rows, maxScrollback: 0)
        isAlternateActive = false
        storedScrollOffset = 0
    }

    // MARK: CSI

    func controlSequence(_ params: [Int], marker: UInt8?, final: UInt8) {
        switch marker {
        case UInt8(ascii: "?"):
            // Only set and reset act on DEC modes; queries such as DECRQM
            // (`CSI ? Pm $ p`) are ignored.
            if final == UInt8(ascii: "h") { setModes(params, on: true) }
            if final == UInt8(ascii: "l") { setModes(params, on: false) }
        case UInt8(ascii: ">"):
            if final == UInt8(ascii: "c") { reply("\u{1B}[>0;0;0c") }
        case UInt8(ascii: " "):
            if final == UInt8(ascii: "q") { setCursorShape(params.first ?? 0) }
        case .some(0x20...0x2F):
            break
        default:
            // No prefix, or `<` / `=`, which are not distinguished.
            plainControlSequence(params, final: final)
        }
    }

    private func plainControlSequence(_ params: [Int], final: UInt8) {
        let buffer = activeBuffer
        /// A count: missing or 0 means 1.
        func count(_ i: Int) -> Int { max(1, i < params.count ? params[i] : 1) }
        func value(_ i: Int, _ fallback: Int) -> Int { i < params.count ? params[i] : fallback }

        switch final {
        case UInt8(ascii: "A"):
            cursorUp(count(0))
        case UInt8(ascii: "B"):
            cursorDown(count(0))
        case UInt8(ascii: "C"):
            buffer.moveCursor(row: buffer.cursorRow, col: buffer.cursorCol + count(0))
        case UInt8(ascii: "D"):
            buffer.moveCursor(row: buffer.cursorRow, col: buffer.cursorCol - count(0))
        case UInt8(ascii: "E"):
            cursorDown(count(0))
            buffer.moveCursor(row: buffer.cursorRow, col: 0)
        case UInt8(ascii: "F"):
            cursorUp(count(0))
            buffer.moveCursor(row: buffer.cursorRow, col: 0)
        case UInt8(ascii: "G"):
            buffer.moveCursor(row: buffer.cursorRow, col: count(0) - 1)
        case UInt8(ascii: "H"), UInt8(ascii: "f"):
            let origin = originMode ? buffer.scrollTop : 0
            buffer.moveCursor(row: origin + count(0) - 1, col: count(1) - 1)
        case UInt8(ascii: "d"):
            buffer.moveCursor(row: count(0) - 1, col: buffer.cursorCol)
        case UInt8(ascii: "J"):
            eraseInDisplay(value(0, 0))
        case UInt8(ascii: "K"):
            eraseInLine(value(0, 0))
        case UInt8(ascii: "X"):
            buffer.erase(row: buffer.cursorRow, from: buffer.cursorCol, to: buffer.cursorCol + count(0))
            buffer.wrapPending = false
        case UInt8(ascii: "@"):
            buffer.insertCells(count(0))
            buffer.wrapPending = false
        case UInt8(ascii: "P"):
            buffer.deleteCells(count(0))
            buffer.wrapPending = false
        case UInt8(ascii: "L"):
            buffer.insertLines(count(0))
            buffer.wrapPending = false
        case UInt8(ascii: "M"):
            buffer.deleteLines(count(0))
            buffer.wrapPending = false
        case UInt8(ascii: "S"):
            buffer.scrollUp(count(0))
        case UInt8(ascii: "T"):
            buffer.scrollDown(count(0))
        case UInt8(ascii: "r"):
            setScrollRegion(params)
        case UInt8(ascii: "m"):
            applySGR(params)
        case UInt8(ascii: "n"):
            deviceStatus(value(0, 0))
        case UInt8(ascii: "c"):
            if value(0, 0) == 0 { reply("\u{1B}[?62;22c") }
        case UInt8(ascii: "s"):
            saveCursor(in: buffer)
        case UInt8(ascii: "u"):
            restoreCursor(in: buffer)
        case UInt8(ascii: "I"):
            tabForward(count(0))
        default:
            break
        }
    }

    /// CUU never ends above the top margin, even from above the region.
    private func cursorUp(_ n: Int) {
        let buffer = activeBuffer
        buffer.moveCursor(row: max(buffer.scrollTop, buffer.cursorRow - n), col: buffer.cursorCol)
    }

    /// CUD never ends below the bottom margin, even from below the region.
    private func cursorDown(_ n: Int) {
        let buffer = activeBuffer
        buffer.moveCursor(row: min(buffer.scrollBottom, buffer.cursorRow + n), col: buffer.cursorCol)
    }

    private func eraseInDisplay(_ mode: Int) {
        let buffer = activeBuffer
        let row = buffer.cursorRow
        switch mode {
        case 0:
            buffer.erase(row: row, from: buffer.cursorCol, to: cols)
            buffer.eraseRows((row + 1)..<rows)
        case 1:
            buffer.eraseRows(0..<row)
            buffer.erase(row: row, from: 0, to: buffer.cursorCol + 1)
        case 2:
            buffer.clearScreen()
        case 3:
            buffer.clearScreen()
            buffer.clearScrollback()
            scrollOffset = storedScrollOffset
        default:
            return
        }
        buffer.wrapPending = false
    }

    private func eraseInLine(_ mode: Int) {
        let buffer = activeBuffer
        let row = buffer.cursorRow
        switch mode {
        case 0: buffer.erase(row: row, from: buffer.cursorCol, to: cols)
        case 1: buffer.erase(row: row, from: 0, to: buffer.cursorCol + 1)
        case 2: buffer.erase(row: row, from: 0, to: cols)
        default: return
        }
        buffer.wrapPending = false
    }

    /// DECSTBM. A bottom of 0 is invalid; the region changes only when
    /// top < bottom, but the cursor is always homed.
    private func setScrollRegion(_ params: [Int]) {
        let buffer = activeBuffer
        let top = min(max(1, params.first ?? 1), rows)
        let bottom = params.count > 1 ? params[1] : rows
        if bottom > 0 {
            let clampedBottom = min(bottom, rows)
            if top < clampedBottom {
                buffer.setScrollRegion(top: top - 1, bottom: clampedBottom - 1)
            }
        }
        homeCursor()
    }

    private func homeCursor() {
        let buffer = activeBuffer
        buffer.moveCursor(row: originMode ? buffer.scrollTop : 0, col: 0)
    }

    private func deviceStatus(_ request: Int) {
        let buffer = activeBuffer
        switch request {
        case 5: reply("\u{1B}[0n")
        case 6: reply("\u{1B}[\(buffer.cursorRow + 1);\(buffer.cursorCol + 1)R")
        default: break
        }
    }

    private func setCursorShape(_ value: Int) {
        switch value {
        case 0, 1, 2: cursorShape = .block
        case 3, 4: cursorShape = .underline
        case 5, 6: cursorShape = .bar
        default: break
        }
    }

    // MARK: DEC private modes

    private func setModes(_ modes: [Int], on: Bool) {
        for mode in modes {
            switch mode {
            case 1: applicationCursorKeys = on
            case 6:
                originMode = on
                homeCursor()
            case 7: autoWrap = on
            case 25: cursorVisible = on
            case 47, 1047:
                on ? enterAlternate() : leaveAlternate()
            case 1048:
                on ? saveCursor(in: activeBuffer) : restoreCursor(in: activeBuffer)
            case 1049:
                if on {
                    saveCursor(in: primaryBuffer)
                    enterAlternate()
                    alternateBuffer.clearScreen()
                } else {
                    leaveAlternate()
                    restoreCursor(in: primaryBuffer)
                }
            case 2004: bracketedPaste = on
            default: break
            }
        }
    }

    private func enterAlternate() {
        guard !isAlternateActive else { return }
        alternateBuffer.resize(cols: cols, rows: rows)
        alternateBuffer.moveCursor(row: 0, col: 0)
        isAlternateActive = true
        storedScrollOffset = 0
    }

    private func leaveAlternate() {
        guard isAlternateActive else { return }
        isAlternateActive = false
        scrollOffset = storedScrollOffset
    }

    // MARK: SGR

    private func applySGR(_ params: [Int]) {
        let codes = params.isEmpty ? [0] : params
        var i = 0
        while i < codes.count {
            let code = codes[i]
            switch code {
            case 0: style = .plain
            case 1: style.attributes.insert(.bold)
            case 2: style.attributes.insert(.dim)
            case 3: style.attributes.insert(.italic)
            case 4, 21: style.attributes.insert(.underline)
            case 5: style.attributes.insert(.blink)
            case 7: style.attributes.insert(.inverse)
            case 8: style.attributes.insert(.hidden)
            case 9: style.attributes.insert(.strikethrough)
            case 22: style.attributes.subtract([.bold, .dim])
            case 23: style.attributes.remove(.italic)
            case 24: style.attributes.remove(.underline)
            case 25: style.attributes.remove(.blink)
            case 27: style.attributes.remove(.inverse)
            case 28: style.attributes.remove(.hidden)
            case 29: style.attributes.remove(.strikethrough)
            case 30...37: style.foreground = .indexed(UInt8(code - 30))
            case 39: style.foreground = .default
            case 40...47: style.background = .indexed(UInt8(code - 40))
            case 49: style.background = .default
            case 90...97: style.foreground = .indexed(UInt8(code - 90 + 8))
            case 100...107: style.background = .indexed(UInt8(code - 100 + 8))
            case 38, 48:
                let (color, consumed) = extendedColor(codes, at: i)
                if let color {
                    if code == 38 { style.foreground = color } else { style.background = color }
                }
                i += consumed
                continue
            default:
                break
            }
            i += 1
        }
    }

    /// Reads `38;5;n` / `38;2;r;g;b` (or 48) starting at `start`. Returns the
    /// color, if complete, and how many codes were consumed. An incomplete
    /// `5` / `2` form consumes just the pair; an unknown kind consumes only
    /// the 38 / 48.
    private func extendedColor(_ codes: [Int], at start: Int) -> (TerminalColor?, Int) {
        guard start + 1 < codes.count else { return (nil, 1) }
        func channel(_ v: Int) -> UInt8 { UInt8(min(255, max(0, v))) }
        switch codes[start + 1] {
        case 5:
            guard start + 2 < codes.count else { return (nil, 2) }
            return (.indexed(channel(codes[start + 2])), 3)
        case 2:
            guard start + 4 < codes.count else { return (nil, 2) }
            return (.rgb(channel(codes[start + 2]), channel(codes[start + 3]), channel(codes[start + 4])), 5)
        default:
            return (nil, 1)
        }
    }

    // MARK: OSC

    func operatingSystemCommand(_ command: Int, payload: String) {
        switch command {
        case 0, 2:
            title = payload
        case 1337:
            guard !ignoresHostMarkers else { return }
            offerOpenURL(payload)
        default:
            break
        }
    }

    /// The scope this terminal's records are limited in (`SenkoOpenURLBroker.offerRecord`).
    let recordScope = "terminal:" + UUID().uuidString

    /// `OSC 1337 ; SenkoOpenURL=<url>` from the guest's `senko-open` script.
    private func offerOpenURL(_ payload: String) {
        let key = "SenkoOpenURL="
        guard payload.hasPrefix(key), let url = SenkoOpenRecord.acceptedURL(String(payload.dropFirst(key.count))) else { return }
        Task { @MainActor in
            SenkoOpenURLBroker.shared.offerRecord(url, scope: self.recordScope)
        }
    }
}

extension TerminalEmulator: TerminalParserHandler {}
