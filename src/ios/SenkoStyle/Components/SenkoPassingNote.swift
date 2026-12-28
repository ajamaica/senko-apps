import SwiftUI
import UIKit

/// A passing note: a `surface` capsule with a `line` border, a 16 pt ink icon and ink text, over the key window like
/// `SenkoToast`, 48 above the bottom safe area and above the keyboard while it is up. One at a time; a new note replaces
/// the one showing, and stands in its place at once. A note fades in and rises `motion.rise` over `motion.standard`, and
/// leaves by fading over `motion.quick` (neither under Reduce Motion), follows the in-app text size, and is announced to
/// VoiceOver.
enum SenkoPassingNote {
    /// How long a note shows unless the caller says otherwise.
    static let defaultDuration: Duration = .milliseconds(1600)

    /// One shown note, for taking away only that note (`dismiss(_:)`).
    typealias ID = UUID

    /// `duration: nil` holds the note until a new note replaces it or `dismiss(_:)` takes it away (a pull that is
    /// still running, whose outcome note then replaces it). Returns the note's id (nil when called off the main thread,
    /// where the note is shown on the next main-queue turn).
    @discardableResult
    static func show(_ text: String, systemImage: String, duration: Duration? = defaultDuration) -> ID? {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { show(text, systemImage: systemImage, duration: duration) }
            return nil
        }
        return MainActor.assumeIsolated {
            PassingNotePresenter.shared.show(text, systemImage: systemImage, duration: duration)
        }
    }

    /// Takes the note `id` away if it is still the one showing; a note that replaced it stays.
    static func dismiss(_ id: ID) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { dismiss(id) }
            return
        }
        MainActor.assumeIsolated { PassingNotePresenter.shared.dismiss(id) }
    }

    #if DEBUG
    /// The text of the note showing, for tests.
    @MainActor static var currentText: String? { PassingNotePresenter.shared.current?.text }
    /// How many notes are on screen (never more than one), for tests.
    @MainActor static var visibleCount: Int { PassingNotePresenter.shared.current == nil ? 0 : 1 }
    /// Whether the window-hosted note takes touches (it must not: taps reach what is under it), for tests. Nil when no
    /// note is hosted.
    @MainActor static var hostTakesTouches: Bool? { PassingNotePresenter.shared.hostTakesTouches }
    /// The window-hosted note's view, and where its movement has it, for tests. Nil when no note is hosted.
    @MainActor static var hostView: UIView? { PassingNotePresenter.shared.hostView }
    @MainActor static var hostTransform: CGAffineTransform? { hostView?.transform }
    #endif
}

extension SenkoMotion {
    /// How far below its place a passing note starts: `rise`, or nothing under Reduce Motion.
    static func noteRise(reduceMotion: Bool) -> CGFloat { reduceMotion ? 0 : rise }
}

/// The note's capsule, as both forms draw it (internal for its layout tests).
struct PassingNoteView: View {
    let text: String
    let systemImage: String

    var body: some View {
        HStack(spacing: SenkoSpace.s8) {
            Image(systemName: systemImage).font(.system(size: SenkoIconSize.inline, weight: .regular))
                .accessibilityHidden(true)
            Text(text).senkoType(.footnote, emphasis: true)
        }
        .foregroundStyle(SenkoColor.ink)
        .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s10)
        .background(SenkoColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.raised, y: 1)
        .padding(SenkoSpace.s8)
    }
}

/// The in-place form of `SenkoPassingNote`: the same capsule, duration and VoiceOver announcement, drawn where the
/// caller puts it (above a key bar, over an editor's foot) rather than over the key window. It shows while `text` is
/// set, fades in and rises `motion.rise` over `motion.standard`, leaves by fading over `motion.quick` (neither under
/// Reduce Motion; a change of text while it shows lands at once), and sets `text` back to nil after `duration`
/// (`nil` holds it). `restartKey` starts the duration again when the same text is shown again. Touches pass through.
struct SenkoInPlacePassingNote: View {
    @Binding var text: String?
    let systemImage: String
    var duration: Duration? = SenkoPassingNote.defaultDuration
    let identifier: String
    var restartKey: Int = 0
    @Environment(\.senkoReduceMotion) private var reduceMotion

    private struct Showing: Hashable { let text: String?; let restartKey: Int }

    var body: some View {
        ZStack {
            if let text {
                PassingNoteView(text: text, systemImage: systemImage)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(identifier)
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .offset(y: SenkoMotion.noteRise(reduceMotion: reduceMotion))),
                        removal: .opacity))
            }
        }
        .allowsHitTesting(false)
        // Keyed on whether a note is up, so a new text for a note already showing is not animated.
        .animation(SenkoMotion.animation(text == nil ? SenkoMotion.Token.standard.exit : .standard,
                                         reduceMotion: reduceMotion), value: text != nil)
        .task(id: Showing(text: text, restartKey: restartKey)) {
            guard let shown = text else { return }
            UIAccessibility.post(notification: .announcement, argument: shown)
            guard let duration else { return }
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, text == shown else { return }
            text = nil
        }
    }
}

@MainActor private final class PassingNotePresenter {
    static let shared = PassingNotePresenter()

    struct Note { let id = UUID(); let text: String; let systemImage: String }

    private(set) var current: Note?
    private var host: UIHostingController<AnyView>?
    private var dismissal: Task<Void, Never>?

    @discardableResult
    func show(_ text: String, systemImage: String, duration: Duration?) -> UUID {
        let replacing = host != nil
        remove()
        let note = Note(text: text, systemImage: systemImage)
        current = note
        UIAccessibility.post(notification: .announcement, argument: text)

        if let duration {
            dismissal = Task { [weak self] in
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled, self?.current?.id == note.id else { return }
                self?.fadeOut(note.id)
            }
        }

        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }.flatMap { $0.windows }
        let everyWindow = scenes.flatMap { $0.windows }
        guard let window = active.first(where: { $0.isKeyWindow })
            ?? everyWindow.first(where: { $0.isKeyWindow })
            ?? everyWindow.first else { return note.id }

        // Hosted outside the app's view tree, so it takes the in-app text size itself.
        let host = UIHostingController(rootView: AnyView(PassingNoteView(text: text, systemImage: systemImage).appFontScale()))
        host.sizingOptions = [.intrinsicContentSize]
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        // A first note starts clear and below its place. One that takes another's place is there at once: a second
        // rise would read as a bounce.
        if !replacing {
            host.view.alpha = 0
            host.view.transform = CGAffineTransform(
                translationX: 0, y: SenkoMotion.noteRise(reduceMotion: UIAccessibility.isReduceMotionEnabled))
        }
        // Touches pass through, as with the in-place form: the note sits over the composer and bottom controls.
        host.view.isUserInteractionEnabled = false
        window.addSubview(host.view)
        // 48 above the safe area's bottom, and above the keyboard while it is up (the keyboard guide's top is the
        // safe area's bottom when it is down).
        let resting = host.view.bottomAnchor.constraint(equalTo: window.safeAreaLayoutGuide.bottomAnchor,
                                                        constant: -SenkoSpace.s32 - SenkoSpace.s16)
        resting.priority = .defaultHigh
        NSLayoutConstraint.activate([
            host.view.centerXAnchor.constraint(equalTo: window.centerXAnchor),
            resting,
            host.view.bottomAnchor.constraint(lessThanOrEqualTo: window.safeAreaLayoutGuide.bottomAnchor,
                                              constant: -SenkoSpace.s32 - SenkoSpace.s16),
            host.view.bottomAnchor.constraint(lessThanOrEqualTo: window.keyboardLayoutGuide.topAnchor, constant: -SenkoSpace.s16),
            host.view.widthAnchor.constraint(lessThanOrEqualTo: window.widthAnchor, constant: -SenkoSpace.s24),
        ])
        window.layoutIfNeeded()
        self.host = host
        if !replacing {
            SenkoMotion.animate(.standard) {
                host.view.alpha = 1
                host.view.transform = .identity
            }
        }
        return note.id
    }

    #if DEBUG
    var hostTakesTouches: Bool? { host?.view.isUserInteractionEnabled }
    var hostView: UIView? { host?.view }
    #endif

    func dismiss(_ id: UUID) {
        guard current?.id == id else { return }
        dismissal?.cancel(); dismissal = nil
        fadeOut(id)
    }

    private func fadeOut(_ id: UUID) {
        guard let host else { current = nil; return }
        SenkoMotion.animate(SenkoMotion.Token.standard.exit, animations: { host.view.alpha = 0 }, completion: { [weak self] in
            guard self?.current?.id == id else { return }
            self?.remove()
        })
    }

    private func remove() {
        dismissal?.cancel(); dismissal = nil
        if let host {
            host.view.removeFromSuperview()
        }
        host = nil
        current = nil
    }
}
