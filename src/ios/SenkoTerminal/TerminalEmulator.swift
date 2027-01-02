import Combine
import Foundation
import SenkoTerminal

/// One terminal screen's state: guest output goes in, and the primary and alternate screens,
/// the modes and the title are read back. The state machine is the shared core's
/// (`senko_terminal.h`); this is its owner on the app's side.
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

    let core: TerminalCore
    let primaryBuffer: TerminalBuffer
    let alternateBuffer: TerminalBuffer
    var activeBuffer: TerminalBuffer { isAlternateActive ? alternateBuffer : primaryBuffer }

    /// The screen in use, as it is now.
    private var state: StState { core.state() }
    private func has(_ flag: UInt32) -> Bool { state.flags & flag != 0 }

    var cols: Int { Int(state.cols) }
    var rows: Int { Int(state.rows) }
    var isAlternateActive: Bool { has(ST_ALTERNATE_ACTIVE) }

    // Modes. Global, not per screen.
    var applicationCursorKeys: Bool { has(ST_APPLICATION_CURSOR_KEYS) }
    var autoWrap: Bool { has(ST_AUTO_WRAP) }
    var originMode: Bool { has(ST_ORIGIN_MODE) }
    var cursorVisible: Bool { has(ST_CURSOR_VISIBLE) }
    var bracketedPaste: Bool { has(ST_BRACKETED_PASTE) }
    var applicationKeypad: Bool { has(ST_APPLICATION_KEYPAD) }
    var cursorShape: CursorShape { CursorShape(core: state.cursor_shape) }

    /// Lines the user has scrolled back in the renderer, clamped to
    /// 0…scrollback count. Only affects cursor visibility.
    var scrollOffset: Int {
        // Clamped on read too: scrollback can be cleared on the screen itself.
        get { min(storedScrollOffset, Int(state.scrollback)) }
        set { storedScrollOffset = min(max(newValue, 0), Int(state.scrollback)) }
    }
    private var storedScrollOffset = 0
    /// The core's `view_epoch` and `title_version` as last seen.
    private var viewEpoch: UInt64 = 0
    private var titleVersion: UInt64 = 0

    var onResponse: ((Data) -> Void)?
    /// Output from a source the app must not take orders from (a Code project's run): host markers
    /// (`OSC 1337;SenkoOpenURL=`) open nothing. Off for every other terminal, which behaves as before.
    var ignoresHostMarkers = false

    init(cols: Int = 80, rows: Int = 24) {
        core = TerminalCore(cols: max(cols, 1), rows: max(rows, 1), scrollback: Self.scrollbackLimit)
        primaryBuffer = TerminalBuffer(core: core, screen: ST_PRIMARY, maxScrollback: Self.scrollbackLimit)
        alternateBuffer = TerminalBuffer(core: core, screen: ST_ALTERNATE, maxScrollback: 0)
    }

    // MARK: Input

    func feed(_ data: Data) {
        let generation = core.state(ST_PRIMARY).generation
        data.withUnsafeBytes { bytes in
            _ = st_feed(core.pointer, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count)
        }
        // The program cleared the scrollback (`CSI 3 J`): there is nothing to be scrolled back in.
        if core.state(ST_PRIMARY).generation != generation { storedScrollOffset = 0 }
        collect()
        version &+= 1
    }

    func resize(cols requestedCols: Int, rows requestedRows: Int) {
        guard requestedCols > 0, requestedRows > 0 else { return }
        let newCols = min(requestedCols, Self.maxColumns)
        let newRows = min(requestedRows, Self.maxRows)
        let state = state
        guard newCols != Int(state.cols) || newRows != Int(state.rows) else { return }
        st_resize(core.pointer, UInt32(newCols), UInt32(newRows))
        storedScrollOffset = min(storedScrollOffset, Int(state.scrollback))
        collect()
        version &+= 1
    }

    /// Takes what the core has for the host after a change: the title, replies and markers.
    private func collect() {
        let state = state
        // Back to the live screen: the alternate screen was entered, or the terminal was reset.
        if state.view_epoch != viewEpoch {
            viewEpoch = state.view_epoch
            storedScrollOffset = 0
        }
        if state.title_version != titleVersion {
            titleVersion = state.title_version
            title = core.title
        }
        if state.flags & ST_HAS_RESPONSES != 0 {
            while let reply = core.takeResponse() { onResponse?(reply) }
        }
        if state.flags & ST_HAS_NOTES != 0 {
            while let note = core.takeNote() { hostMarker(note) }
        }
    }

    /// The scope this terminal's records are limited in (`SenkoOpenURLBroker.offerRecord`).
    let recordScope = "terminal:" + UUID().uuidString

    /// The payload of an `OSC 1337` the program printed: `SenkoOpenURL=<url>` from the guest's
    /// `senko-open` script. Any guest process can print one, so what it asks for is checked here.
    func hostMarker(_ payload: String) {
        let key = "SenkoOpenURL="
        guard !ignoresHostMarkers, payload.hasPrefix(key), let url = SenkoOpenRecord.acceptedURL(String(payload.dropFirst(key.count))) else { return }
        Task { @MainActor in
            SenkoOpenURLBroker.shared.offerRecord(url, scope: self.recordScope)
        }
    }
}

extension CursorShape {
    /// `StState.cursor_shape`.
    init(core value: UInt32) {
        switch value {
        case ST_CURSOR_UNDERLINE: self = .underline
        case ST_CURSOR_BAR: self = .bar
        default: self = .block
        }
    }
}
