import Combine
import SwiftUI
import UIKit

// MARK: - Palette

/// Semantic Chat roles use the same paper, ink and outlines as the native suite.
enum ChatColors {
    static let background = SenkoColor.paper
    static let secondaryBg = SenkoColor.surface
    static let inputBg = SenkoColor.surface
    static let userBubble = SenkoColor.raised
    static let toolBg = SenkoColor.surface
    static let primaryText = SenkoColor.ink
    static let secondaryText = SenkoColor.secondary
    static let tertiaryText = SenkoColor.secondary
    static let accent = SenkoColor.ember
    static let inputIconBg = SenkoColor.surface
    static let inputIconBorder = SenkoColor.line
    static let inputBorder = SenkoColor.line
    static let toolBorder = SenkoColor.line
    static let sendButton = SenkoColor.ember
    static let sendButtonDisabled = SenkoColor.ember.opacity(0.35)
}

// MARK: - Resource meter

/// Whole-device CPU load and this app's memory, sampled every 2 s while
/// started (the running-shell meter on the tool cards).
class SystemResourceMonitor: ObservableObject {
    /// Percent busy across all cores since the previous sample.
    @Published var cpuUsage: Double = 0
    /// App memory in bytes: internal + compressed, which tracks Xcode's gauge
    /// more closely than the physical footprint (no IOKit / mmap regions).
    @Published var memUsed: UInt64 = 0
    @Published var memTotal: UInt64 = 0

    private var timer: Timer?
    private var lastTicks: CPUTicks?

    private struct CPUTicks {
        let user, system, idle, nice: UInt32
    }

    func start() {
        // The first sample only primes the tick baseline.
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        sampleCPU()
        sampleMemory()
    }

    private static func readTicks() -> CPUTicks? {
        var load = host_cpu_load_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        let t = load.cpu_ticks
        return CPUTicks(user: t.0, system: t.1, idle: t.2, nice: t.3)
    }

    private func sampleCPU() {
        guard let now = Self.readTicks() else { return }
        if let before = lastTicks {
            // Tick counters wrap; the differences use wrapping subtraction.
            let busy = Double(now.user &- before.user) + Double(now.system &- before.system) + Double(now.nice &- before.nice)
            let total = busy + Double(now.idle &- before.idle)
            if total > 0 { cpuUsage = busy / total * 100 }
        }
        lastTicks = now
    }

    private func sampleMemory() {
        var info = task_vm_info_data_t()
        var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size)
            }
        }
        if status == KERN_SUCCESS { memUsed = UInt64(info.internal) + UInt64(info.compressed) }
        memTotal = ProcessInfo.processInfo.physicalMemory
    }

    var formattedCPU: String { String(format: "CPU %2.0f%%", cpuUsage) }

    func formattedMem(compact: Bool = false) -> String {
        let gigabyte = 1_073_741_824.0
        let used = Double(memUsed) / gigabyte
        guard !compact else { return String(format: "MEM %.1fG", used) }
        return String(format: "MEM %.1f/%.1f GB", used, Double(memTotal) / gigabyte)
    }
}

// MARK: - Loading

/// Three dots pulsing in a staggered wave: the one loading indicator of the
/// session-entry path (entry card, kernel boot), instead of system spinners.
/// Under Reduce Motion the dots hold still at full size.
struct LoadingDotsView: View {
    var dotSize: CGFloat = 10
    var color: Color = SenkoColor.ember
    @State private var pulsing = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: dotSize * 0.7) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(color)
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(pulsing || reduceMotion ? 1.0 : 0.55)
                    .opacity(pulsing || reduceMotion ? 0.95 : 0.3)
                    // One after another while the chat loads; off under Reduce Motion.
                    .animation(SenkoMotion.loop(.wave(order: index), reduceMotion: reduceMotion), value: pulsing)
            }
        }
        .onAppear { pulsing = true }
    }
}

/// Shown while entering a session whose messages haven't loaded: just the
/// dots, centred. Reloads with content on screen never show it.
struct SessionLoadingCard: View {
    var body: some View {
        LoadingDotsView(dotSize: 8)
            .frame(height: 24)
    }
}

/// Covers the chat while the Linux runtime boots, or says why it couldn't.
struct KernelBootOverlay: View {
    let status: KernelStatus

    var body: some View {
        switch status {
        case .booting:
            ZStack {
                ChatColors.background
                    .ignoresSafeArea()
                VStack(spacing: 16) {
                    // The same dots as the loading card that can precede it.
                    LoadingDotsView(dotSize: 9, color: ChatColors.secondaryText)
                        .frame(height: 20)
                    Text("Booting Kernel")
                        .foregroundStyle(SenkoColor.secondary)
                        .senkoType(.body)
                }
            }
            .transition(.opacity)
        case .failed(let reason):
            ZStack {
                ChatColors.background
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .senkoIcon(SenkoIconSize.large)
                        .foregroundStyle(SenkoColor.ember)
                    Text(reason)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ember)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
            }
            .transition(.opacity)
        default:
            EmptyView()
        }
    }
}

// MARK: - Banners

/// The last error, above the transcript, on the Style banner: the warning glyph, the message and a ✕ to dismiss it.
/// Long-press copies it.
@MainActor func chatErrorBanner(message: String, onDismiss: @escaping () -> Void) -> some View {
    SenkoBanner(text: Text(verbatim: message), symbol: "exclamationmark.triangle.fill", lines: .two, severity: .warning) {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .senkoIcon(SenkoIconSize.small)
                .foregroundStyle(SenkoColor.secondary)
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Dismiss error"))
    }
    .contentShape(Rectangle())
    .onLongPressGesture { copyChatError(message) }
    // The long-press, for VoiceOver, Switch Control and Voice Control.
    .accessibilityAction(named: Text("Copy")) { copyChatError(message) }
}

@MainActor private func copyChatError(_ message: String) {
    UIPasteboard.general.string = message
    SenkoHaptics.play(.success)
}

// MARK: - Empty chat

/// A new chat's quiet invitation, in place of an empty transcript. It sits in the middle of the room left
/// between the title and the composer, and takes the largest of three shapes that fits there: mark, title and
/// line; mark and title; the title alone. So it stays with the keyboard up, and goes only where even the
/// title has no room. It ignores touches: the composer stays the only control.
struct ChatEmptyHint: View {
    /// An empty chat that is neither loading nor running a turn.
    let shown: Bool
    /// Where the title ends, in window coordinates.
    let titleBottom: CGFloat
    /// What floats over the bottom of the transcript: the composer and the tool bar.
    let coveredBottom: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The pieces have come in. They arrive once per showing; a change of shape does not replay it.
    @State private var arrived = false
    /// The two texts' heights at the hint's width, measured so the shapes follow the text size.
    @State private var titleHeight: CGFloat = 0
    @State private var lineHeight: CGFloat = 0

    var body: some View {
        GeometryReader { proxy in
            // The chat runs under the bar, so the room starts where the title ends.
            let coveredTop = min(max(0, titleBottom - proxy.frame(in: .global).minY), proxy.size.height)
            let room = max(0, proxy.size.height - coveredTop - coveredBottom)
            let shape = ChatEmptyHintShape.fitting(room: room - 2 * Self.margin, mark: SenkoMarkSize.display.points,
                                                   title: titleHeight, line: lineHeight, spacing: Self.spacing)
            ZStack {
                texts(title: true, line: true).hidden()
                if shown, let shape {
                    VStack(spacing: Self.spacing) {
                        if shape != .title {
                            SenkoMark.image(size: .display)
                                .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                                // The mark turns into place as it comes in.
                                .rotationEffect(.degrees(arrived || reduceMotion ? 0 : -60))
                                .scaleEffect(arrived || reduceMotion ? 1 : 0.8)
                                .modifier(ChatEmptyHintArrival(arrived: arrived, order: 0, rise: 0))
                                .transition(.opacity)
                        }
                        titleText.modifier(ChatEmptyHintArrival(arrived: arrived, order: 1, rise: 10))
                        if shape == .full {
                            lineText.modifier(ChatEmptyHintArrival(arrived: arrived, order: 2, rise: 10))
                                .transition(.opacity)
                        }
                    }
                    .frame(width: Self.textWidth(in: proxy.size.width))
                    // Lifts away as the first message arrives.
                    .transition(.opacity.combined(with: .offset(y: reduceMotion ? 0 : -16)))
                    .task {
                        guard !reduceMotion else { arrived = true; return }
                        // After the screen's own arrival, so the two do not move at once.
                        try? await Task.sleep(nanoseconds: UInt64(SenkoMotion.quick * 1_000_000_000))
                        guard !Task.isCancelled else { return }
                        arrived = true
                    }
                    .onDisappear { arrived = false }
                }
            }
            .frame(width: proxy.size.width, height: room)
            .padding(.top, coveredTop)
            // One shape gives way to the next as the keyboard comes and goes, and the composer growing moves it.
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: shape)
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: coveredBottom)
        }
        .animation(SenkoMotion.animation(.emphasized, reduceMotion: reduceMotion), value: shown)
        .allowsHitTesting(false)
    }

    /// Clear space kept above and below the hint.
    private static let margin: CGFloat = 12
    private static let spacing: CGFloat = 10

    private static func textWidth(in width: CGFloat) -> CGFloat { max(0, min(width, 420) - 64) }

    private var titleText: some View {
        Text("What should Senko do?")
            .senkoType(.title).foregroundStyle(SenkoColor.ink)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var lineText: some View {
        Text(verbatim: ChatLayoutRules.keepingLastWordTogether(AppLocalized("Ask in your own words, or add a photo or file with +.")))
            .senkoType(.body).foregroundStyle(SenkoColor.secondary)
            .multilineTextAlignment(.center)
            // Narrow enough to break into two even lines instead of one line and a stray word.
            .frame(maxWidth: 260)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// The texts laid out unseen at the hint's width, to report their heights.
    private func texts(title: Bool, line: Bool) -> some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                titleText.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleHeight = $0 }
                lineText.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeight = $0 }
            }
            .frame(width: Self.textWidth(in: proxy.size.width))
            .frame(width: proxy.size.width)
        }
        .accessibilityHidden(true)
    }
}

/// The shapes the empty chat hint takes, largest first; the keyboard leaves room for a smaller one.
enum ChatEmptyHintShape: Equatable {
    /// Mark, title and line.
    case full
    /// Mark and title.
    case markAndTitle
    /// The title alone.
    case title

    /// The largest shape whose height fits in `room`, or nil where even the title has none (or before the
    /// texts are measured).
    static func fitting(room: CGFloat, mark: CGFloat, title: CGFloat, line: CGFloat, spacing: CGFloat) -> Self? {
        guard title > 0 else { return nil }
        if line > 0, mark + spacing + title + spacing + line <= room { return .full }
        if mark + spacing + title <= room { return .markAndTitle }
        return title <= room ? .title : nil
    }
}

/// One piece of the empty chat hint coming in: it fades up into place, each piece a beat after the one above.
private struct ChatEmptyHintArrival: ViewModifier {
    let arrived: Bool
    let order: Int
    let rise: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(arrived ? 1 : 0)
            .offset(y: arrived || reduceMotion ? 0 : rise)
            .animation(reduceMotion ? nil : SenkoMotion.ease(SenkoMotion.entrance).delay(Double(order) * 0.08), value: arrived)
    }
}

/// A short-lived note (e.g. images left out of a request), shown as a passing note; the chat's notice clears itself
/// 4 s after it appeared unless a new one replaced it (which then gets its own 4 s).
struct ChatTransientNote: ViewModifier {
    let notice: String?
    let onExpire: (String) -> Void

    /// How long a notice stays before it clears itself.
    @MainActor static var lifetimeMilliseconds: UInt64 = 4000

    func body(content: Content) -> some View {
        let lifetime = Self.lifetimeMilliseconds
        return content
            .task(id: notice) {
                guard let shown = notice else { return }
                SenkoPassingNote.show(shown, systemImage: "info.circle", duration: .milliseconds(lifetime))
                try? await Task.sleep(nanoseconds: lifetime * 1_000_000)
                guard !Task.isCancelled else { return }
                onExpire(shown)
            }
    }
}

// MARK: - Face ID gate

/// The per-session Face ID lock: a material cover with an unlock button,
/// prompting by itself when the chat appears or the app returns. Kept as one
/// opaque view so the chat body's type stays shallow (deeper inline versions
/// overflowed the runtime's type-metadata decoder on iOS 26).
struct SessionLockGateOverlay: View {
    let sessionId: String?

    @ObservedObject private var store = SessionLockStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// An authentication prompt is up (its own window can resign the chat).
    @State private var prompting = false
    /// The last prompt failed or was cancelled: wait for a tap.
    @State private var failed = false

    private var lockedSession: String? {
        guard let sessionId, !sessionId.isEmpty else { return nil }
        return sessionId
    }

    var body: some View {
        Group {
            if let sid = lockedSession, store.isVisuallyLocked(sid) {
                cover
            }
        }
        .onAppear { promptIfNeeded() }
        .onDisappear {
            // "Lock on exit" (a negative idle timeout) relocks as soon as the
            // chat leaves the screen; idle windows keep their unlock.
            if let sid = sessionId, store.isLocked(sid), store.idleTimeoutSeconds < 0 {
                store.clearUnlock(sid)
                failed = false
            }
        }
        .onChange(of: scenePhase) { phase in sceneChanged(phase) }
        .onChange(of: sessionId) { _ in
            failed = false
            prompting = false
            promptIfNeeded()
        }
    }

    private var cover: some View {
        ZStack {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()
                .overlay {
                    SenkoColor.paper.opacity(0.4)
                        .ignoresSafeArea()
                }
            VStack(spacing: 18) {
                Image(systemName: "lock.fill")
                    .senkoIcon(SenkoIconSize.hero, weight: .light)
                    .foregroundStyle(SenkoColor.secondary)
                Text("This session is locked")
                    .senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink)
                Text(failed ? "Authentication failed. Tap to try again." : "Tap to unlock with \(BiometricAuth.biometryDisplayName)")
                    .senkoType(.body)
                    .foregroundStyle(SenkoColor.secondary)
                    .multilineTextAlignment(.center)
                Button(action: prompt) {
                    Label(failed ? AppLocalized("Try again") : AppLocalized("Unlock"), systemImage: "faceid")
                }
                .buttonStyle(.senko(.primary, fullWidth: false))
                .fixedSize()
            }
            .padding(.horizontal, 32)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: prompt)
        .transition(.opacity)
    }

    /// Prompts unless already unlocked, already prompting, or just failed.
    private func promptIfNeeded() {
        guard let sid = lockedSession, store.globalEnabled, BiometricAuth.isAvailable, store.isLocked(sid) else { return }
        store.relockIfIdleExpired(sid)
        guard !store.isCurrentlyUnlocked(sid), !prompting, !failed else { return }
        prompt()
    }

    private func prompt() {
        guard let sid = lockedSession, !prompting else { return }
        prompting = true
        Task { @MainActor in
            let unlocked = await BiometricAuth.authenticate(reason: AppLocalized("Unlock this chat session"))
            prompting = false
            if unlocked {
                store.noteUnlock(sid)
                failed = false
            } else {
                failed = true
            }
        }
    }

    private func sceneChanged(_ phase: ScenePhase) {
        switch phase {
        case .background, .inactive:
            // Backgrounding honours the idle window; only "Lock on exit"
            // drops the unlock here.
            if let sid = sessionId, store.isLocked(sid) {
                if store.idleTimeoutSeconds < 0 { store.clearUnlock(sid) }
                failed = false
            }
        case .active:
            store.evictIdleExpired()
            promptIfNeeded()
        @unknown default:
            break
        }
    }
}

// MARK: - Rich block actions

/// Makes the visible chat the target of rich-card actions while it's on screen.
struct RichBlockActionBinding: ViewModifier {
    let vm: AIChatViewModel
    /// This screen shows the chat's browser.
    let browserOpen: Bool
    let openURL: (URL) -> Void
    let openInBrowser: (URL) -> Bool
    /// This screen's claim on the chat's card link handlers.
    @State private var owner = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear {
                RichBlockActionRouter.register(vm)
                vm.richBlockOpenURL = openURL
                vm.richBlockOpenInBrowser = openInBrowser
                vm.richBlockOpenURLOwner = owner
                // A screen made anew without the browser its predecessor showed: that sheet may never report closing.
                if !browserOpen { vm.resumeFromCheckout() }
            }
            .onDisappear {
                RichBlockActionRouter.unregister(vm)
                // A screen rebuilt over the same chat appears before this one goes: its handlers stay.
                guard vm.richBlockOpenURLOwner == owner else { return }
                vm.richBlockOpenURL = nil
                vm.richBlockOpenInBrowser = nil
                vm.richBlockOpenURLOwner = nil
            }
    }
}

#if DEBUG
/// Debug builds on the simulator only: `-styleTourChat <state>` puts the open chat in a state the style tour cannot
/// reach through the fixture model, so it can be captured. Its words are fixtures, like the gallery's.
/// States: `error`, `waits`, `suspended`, `lock` (and `unlock`, which undoes it and cancels the waits), `interruption`, `note` (a passing note shown every 3 s for a minute,
/// for checking where it sits with the keyboard up and over a sheet).
@MainActor enum ChatTourStates {
    static var requested: String? {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-styleTourChat"), i + 1 < args.count else { return nil }
        return args[i + 1]
        #else
        return nil
        #endif
    }

    static func apply(to vm: AIChatViewModel) async {
        guard let state = requested, let sid = vm.sessionId, !sid.isEmpty else { return }
        try? await Task.sleep(for: .seconds(1))
        switch state {
        case "error":
            vm.errorMessage = "The provider returned an error (429). Too many requests in the last minute; try again shortly."
        case "waits":
            _ = WaitScheduler.shared.create(.wait(seconds: 3_600, note: "Check the ferry times again"), sessionId: sid)
            _ = WaitScheduler.shared.create(.wait(seconds: 7_200, note: "Ask whether the hostel replied"), sessionId: sid)
        case "suspended":
            vm.isSuspended = true
        case "lock":
            SessionLockStore.shared.globalEnabled = true
            SessionLockStore.shared.lock(sid)
        case "unlock":
            SessionLockStore.shared.unlockPermanently(sid)
            SessionLockStore.shared.globalEnabled = false
            _ = WaitScheduler.shared.cancel(sessionId: sid, id: nil)
        case "interruption":
            BackgroundInterruptionTracker.shared.showBanner = true
        case "note":
            for _ in 0..<20 {
                SenkoPassingNote.show("Table copied", systemImage: "checkmark.circle.fill", duration: .milliseconds(2800))
                try? await Task.sleep(for: .seconds(3))
            }
        default: break
        }
    }
}
#endif
