import SwiftUI
import UIKit

// The chat composer's visual pieces, shared by the chat (`AIChatView.inputBar`) and the editors' Ask Senko
// panel (`EditorChatComposer`), so the two look and behave alike. Only the look lives
// here: the chat keeps its behavior (swipe-to-send, slash and mention menus, height tracking, paste
// folding, voice correction) where it was.

// MARK: - Metrics

/// The composer's spacing and sizes, shared by the chat's `ChatComposerBox` and the Ask Senko panel's `EditorChatComposer`
/// so the two can't drift (Task 7 fix round 2, N4). The values are the chat's own.
enum ComposerMetrics {
    /// The + / mic / send circles.
    static let circle: CGFloat = 48
    /// Between the stack's parts: the tiles, the field and the button row.
    static let stackSpacing: CGFloat = 5
    /// Between the row's items (+ and edit-exit; mic and send).
    static let rowSpacing: CGFloat = 12
    /// The row's horizontal padding.
    static let rowInset: CGFloat = 12
    /// Under the row.
    static let rowBottom: CGFloat = 10
}

// MARK: - Surface

/// Outlined paper surface shared with the Ask Senko panel. Paint the fill inside the rounded
/// shape: a rectangular background followed by clipping flashes square corners in
/// the native text-selection/edit-menu snapshot (T-popup-white-patch).
struct ComposerSurface: ViewModifier {
    #if DEBUG
    /// Test probe: the surfaces drawn since the last reset, one per view the modifier is applied to
    /// (each application's own identity, so re-renders of one surface count once).
    @MainActor static var applied: Set<UUID> = []
    @MainActor static var applications: Int { applied.count }
    @State private var probe = UUID()
    #endif

    // style: exception (Chat content: the composer and its attachment tiles)
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    func body(content: Content) -> some View {
        #if DEBUG
        let _ = Self.applied.insert(probe)
        #endif
        content
            .background(shape.fill(ChatColors.inputBg))
            .clipShape(shape)
            // style: exception (Chat content: the composer and its attachment tiles)
            .overlay(shape.strokeBorder(ChatColors.inputBorder, lineWidth: 1).allowsHitTesting(false))
    }
}

// MARK: - Circles

extension View {
    /// An accessibility identifier when there is one; none (as before) otherwise.
    @ViewBuilder
    func composerIdentifier(_ id: String?) -> some View {
        if let id { accessibilityIdentifier(id) } else { self }
    }
}

/// The 48-pt circle the chat uses for + (and the Ask Senko panel). Same fill, border and glyph size as the chat's.
// style: exception (Chat content: the composer and its attachment tiles)
struct ComposerCircleButton: View {
    let systemImage: String
    let label: Text
    var id: String?
    var isEnabled: Bool
    let action: () -> Void

    init(systemImage: String, label: Text, id: String? = nil, isEnabled: Bool = true, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.id = id
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Self.circle(systemImage: systemImage)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .composerIdentifier(id)
        .disabled(!isEnabled)
    }

    /// For a Menu label (the Ask Senko panel's Photo / File menu): the circle without a Button.
    static func circle(systemImage: String) -> some View {
        Image(systemName: systemImage)
            // style: exception (Chat content: the composer and its attachment tiles)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(ChatColors.secondaryText)
            .frame(width: ComposerMetrics.circle, height: ComposerMetrics.circle)
            .background(ChatColors.inputIconBg, in: Circle())
            // style: exception (Chat content: the composer and its attachment tiles)
            .overlay(Circle().stroke(ChatColors.inputIconBorder, lineWidth: 1))
            .contentShape(Circle())
    }
}

// MARK: - Mic (touch-release activation)

/// The chat's mic button, which triggers on touch-release (finger lift) to avoid accidental activation.
/// Fires on touch-up inside the circle; flips to the keyboard glyph in voice mode. Press highlight is
/// provided via GestureState.
// style: exception (Chat content: the composer and its attachment tiles)
struct ComposerMicButton: View {
    /// True while inline voice mode is active — the button flips to a keyboard glyph that switches back
    /// to text input.
    let isVoiceActive: Bool
    @Binding var inputFocused: Bool
    var isEnabled: Bool
    var voiceLabel: Text
    var keyboardLabel: Text
    var id: String?
    /// Opens the voice-input (VAD) panel, or leaves it.
    let onTap: () -> Void
    /// Press feedback for the custom-gesture button.
    @State private var micPressed = false

    private static let diameter: CGFloat = ComposerMetrics.circle

    init(isVoiceActive: Bool, inputFocused: Binding<Bool>, isEnabled: Bool = true,
         voiceLabel: Text = Text("Voice input", comment: "Mic button opens voice panel"),
         keyboardLabel: Text = Text("Switch to text input", comment: "Mic button exits voice mode"),
         id: String? = nil, onTap: @escaping () -> Void) {
        self.isVoiceActive = isVoiceActive
        _inputFocused = inputFocused
        self.isEnabled = isEnabled
        self.voiceLabel = voiceLabel
        self.keyboardLabel = keyboardLabel
        self.id = id
        self.onTap = onTap
    }

    var body: some View {
        // Not a Button: only a touch that starts and ends on the circle, nearly still, counts.
        let disc = Circle()
        let glyphSize: CGFloat = isVoiceActive ? 15 : 18
        return Image(systemName: isVoiceActive ? "keyboard" : "mic")
            .foregroundStyle(ChatColors.secondaryText)
            // style: exception (Chat content: the composer and its attachment tiles)
            .font(.system(size: glyphSize, weight: .medium))
            .frame(width: Self.diameter, height: Self.diameter)
            .background(ChatColors.inputIconBg)
            .clipShape(disc)
            // style: exception (Chat content: the composer and its attachment tiles)
            .overlay(disc.stroke(ChatColors.inputIconBorder, lineWidth: 1))
            .scaleEffect(micPressed ? 0.9 : 1)
            .contentShape(disc)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { micPressed = Self.isOnCircle($0.location) }
                    .onEnded(touchEnded)
            )
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(isVoiceActive ? keyboardLabel : voiceLabel)
            .composerIdentifier(id)
            .disabled(!isEnabled)
            .opacity(isEnabled ? 1 : 0.4)
    }

    private func touchEnded(_ touch: DragGesture.Value) {
        micPressed = false
        let travelled = hypot(touch.translation.width, touch.translation.height)
        guard Self.isOnCircle(touch.startLocation), Self.isOnCircle(touch.location), travelled < 10 else { return }
        inputFocused = false
        onTap()
    }

    /// A point in the button's own coordinates lies on the circle (its edge included).
    private static func isOnCircle(_ point: CGPoint) -> Bool {
        let radius = diameter / 2
        return hypot(point.x - radius, point.y - radius) <= radius
    }
}

// MARK: - Send / Enqueue / Stop

/// Send / Enqueue / Stop, drawn exactly as the chat's send button. ⌘Return on send and enqueue.
///
/// [T-ios-voiceover-labels] All three states are icon-only, and two of them (send / enqueue) use the
/// SAME glyph, so without explicit labels VoiceOver reads "arrow up circle fill" for both and a blind
/// user cannot tell what pressing it will do. Each branch therefore names its own action; the
/// destructive one also carries a hint.
// style: exception (Chat content: the composer and its attachment tiles)
struct ComposerSendButton: View {
    enum State: Equatable { case send(enabled: Bool), enqueue, stop }

    struct Labels {
        var send: Text
        var enqueue: Text
        var stop: Text
        var stopHint: Text?
        var enqueueHint: Text? = nil
    }

    /// The chat's strings and hints.
    static var chatLabels: Labels {
        Labels(send: Text("Send", comment: "VoiceOver label for the send button"),
               enqueue: Text("Add to queue", comment: "VoiceOver label for the send button while a reply is generating"),
               stop: Text("Stop generating", comment: "VoiceOver label for the stop button"),
               stopHint: Text("Stops the reply that is being generated", comment: "VoiceOver hint for the stop button"),
               enqueueHint: Text("Queues this message to send after the current reply finishes", comment: "VoiceOver hint for the queue button"))
    }

    let state: State
    var labels: Labels
    var sendID: String?
    var stopID: String?
    /// The stop circle's colour: red (the chat, Docs, Sheets); Slides passes ember (S4, additive).
    let stopTint: Color
    let onSend: () -> Void
    let onStop: () -> Void

    init(state: State, labels: Labels = chatLabels, sendID: String? = nil, stopID: String? = nil, stopTint: Color = SenkoColor.error,
         onSend: @escaping () -> Void, onStop: @escaping () -> Void) {
        self.state = state
        self.labels = labels
        self.sendID = sendID
        self.stopID = stopID
        self.stopTint = stopTint
        self.onSend = onSend
        self.onStop = onStop
    }

    var body: some View {
        switch state {
        case .enqueue:
            Button { onSend() } label: {
                sendCircle(enabled: true)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(labels.enqueue)
            .modifier(OptionalHint(hint: labels.enqueueHint))
            .composerIdentifier(sendID)
        case .stop:
            Button { onStop() } label: {
                Image(systemName: "stop.fill")
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(SenkoColor.onError)
                    .frame(width: ComposerMetrics.circle, height: ComposerMetrics.circle)
                    .background(stopTint, in: Circle())
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(labels.stop)
            .modifier(OptionalHint(hint: labels.stopHint))
            .composerIdentifier(stopID)
        case .send(let enabled):
            Button { onSend() } label: {
                sendCircle(enabled: enabled)
            }
            .disabled(!enabled)
            .keyboardShortcut(.return, modifiers: .command)
            .accessibilityLabel(labels.send)
            .composerIdentifier(sendID)
        }
    }

    private func sendCircle(enabled: Bool) -> some View {
        Image(systemName: "arrow.up")
            // style: exception (Chat content: the composer and its attachment tiles)
            .font(.system(size: 22, weight: .medium))
            .foregroundStyle(ChatColors.background)
            .frame(width: ComposerMetrics.circle, height: ComposerMetrics.circle)
            .background(enabled ? ChatColors.sendButton : ChatColors.sendButtonDisabled, in: Circle())
            .contentShape(Rectangle())
    }

    private struct OptionalHint: ViewModifier {
        let hint: Text?
        func body(content: Content) -> some View {
            if let hint { content.accessibilityHint(hint) } else { content }
        }
    }
}

// MARK: - Attachment tile

/// One 64-pt tile: a thumbnail, or a file icon over its name; the remove badge; an optional note line.
struct ComposerAttachmentTile: View {
    enum Content {
        case image(UIImage?, isVideo: Bool)
        case file(name: String, systemImage: String)
    }

    let content: Content
    var note: String?
    var removeLabel: Text?
    var id: String?
    var removeID: String?
    var onTap: (() -> Void)?
    /// What VoiceOver calls the tile (with an `id`): its name. A file tile says its name anyway.
    var label: Text?
    let onRemove: () -> Void

    /// `removeLabel` nil leaves the badge as the chat has always drawn it (no label of its own). With an
    /// `id`, the 64-pt square is one element (`label`, and `note` as its value) beside the remove badge.
    init(content: Content, note: String? = nil, removeLabel: Text?, id: String? = nil, removeID: String? = nil,
         label: Text? = nil, onTap: (() -> Void)? = nil, onRemove: @escaping () -> Void) {
        self.content = content
        self.note = note
        self.removeLabel = removeLabel
        self.id = id
        self.removeID = removeID
        self.label = label
        self.onTap = onTap
        self.onRemove = onRemove
    }

    var body: some View {
        if let note {
            VStack(spacing: 2) {
                tile
                Text(note)
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .font(.system(size: 9))
                    .foregroundStyle(ChatColors.secondaryText)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .frame(width: 64)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)   // the tile's value says it
            }
        } else {
            tile
        }
    }

    private var tile: some View {
        Group {
            switch content {
            case .image(let image?, let isVideo): thumbnail(image, isVideo: isVideo)
            case .image(nil, _): fileTile(name: "", systemImage: "photo")
            case .file(let name, let systemImage): fileTile(name: name, systemImage: systemImage)
            }
        }
        .modifier(ComposerTileTap(onTap: onTap))
    }

    /// The square as one element when the tile has an id (the Ask Senko panel); untouched otherwise (the chat).
    private func squareAccessibility(_ square: some View) -> some View {
        square.modifier(ComposerTileSquareAccessibility(id: id, label: label, note: note))
    }

    private func removeButton(size: CGFloat, shadow: Double) -> some View {
        Button {
            onRemove()
        } label: {
            Image(systemName: "xmark.circle.fill")
                // style: exception (Chat content: the composer and its attachment tiles)
                .font(.system(size: size))
                // style: exception (Chat content: the composer and its attachment tiles)
                .foregroundStyle(.white)
                // style: exception (Chat content: the composer and its attachment tiles)
                .shadow(color: .black.opacity(shadow), radius: 2)
        }
        .offset(x: 4, y: -4)
        .modifier(ComposerTileRemoveAccessibility(label: removeLabel, id: removeID))
    }

    /// Every tile is the same rounded square.
    private static let tileSide: CGFloat = 64
    // style: exception (Chat content: the composer and its attachment tiles)
    private static var tileShape: RoundedRectangle { RoundedRectangle(cornerRadius: 8) }

    /// Thumbnail tile for images and videos.
    private func thumbnail(_ uiImage: UIImage, isVideo: Bool) -> some View {
        ZStack(alignment: .topTrailing) {
            squareAccessibility(ZStack(alignment: .bottomLeading) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: Self.tileSide, height: Self.tileSide)
                    .clipShape(Self.tileShape)
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .overlay(Self.tileShape.stroke(Color.gray.opacity(0.4), lineWidth: 0.5))
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .shadow(color: Color.black.opacity(0.08), radius: 2, y: 1)
                if isVideo {
                    Image(systemName: "play.fill")
                        // style: exception (Chat content: the composer and its attachment tiles)
                        .font(.system(size: 10))
                        // style: exception (Chat content: the composer and its attachment tiles)
                        .foregroundStyle(.white)
                        .padding(4)
                        // style: exception (Chat content: the composer and its attachment tiles)
                        .background(.black.opacity(0.5))
                        .clipShape(Circle())
                        .padding(4)
                }
            })

            removeButton(size: 18, shadow: 0.5)
        }
        .fixedSize()
    }

    /// Non-image attachment: icon on top, filename on bottom, same size as image thumbnails.
    private func fileTile(name: String, systemImage: String) -> some View {
        ZStack(alignment: .topTrailing) {
            squareAccessibility(VStack(spacing: 2) {
                Image(systemName: systemImage)
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .font(.system(size: 20))
                    .foregroundStyle(ChatColors.secondaryText)
                    .frame(maxHeight: .infinity, alignment: .bottom)

                Text(name)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(ChatColors.primaryText)
                    // style: exception (Chat content: the composer and its attachment tiles)
                    .font(.system(size: 9))
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .frame(width: Self.tileSide, height: Self.tileSide)
            .background(ChatColors.secondaryBg)
            .clipShape(Self.tileShape)
            // style: exception (Chat content: the composer and its attachment tiles)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.4), lineWidth: 0.5)))

            removeButton(size: 16, shadow: 0.4)
        }
        .fixedSize()
    }
}

/// The tile's tap, when it has one (outside the tile: its nested `Content` would shadow the modifier's).
private struct ComposerTileTap: ViewModifier {
    let onTap: (() -> Void)?
    func body(content: Content) -> some View {
        if let onTap { content.onTapGesture { onTap() } } else { content }
    }
}

/// A tile's square as one element: its id, its name and its note.
private struct ComposerTileSquareAccessibility: ViewModifier {
    let id: String?
    let label: Text?
    let note: String?
    func body(content: Content) -> some View {
        if let id {
            content
                .accessibilityElement(children: .combine)
                .modifier(ComposerTileLabel(label: label))
                .accessibilityValue(note.map { Text($0) } ?? Text(verbatim: ""))
                .accessibilityIdentifier(id)
        } else {
            content
        }
    }
}

private struct ComposerTileLabel: ViewModifier {
    let label: Text?
    func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label) } else { content }
    }
}

/// The remove badge's label and id, when given.
private struct ComposerTileRemoveAccessibility: ViewModifier {
    let label: Text?
    let id: String?
    func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label).composerIdentifier(id) } else { content.composerIdentifier(id) }
    }
}

// MARK: - The composer's stack

/// The composer's stack: [tiles] / field / bottom row (leading · Spacer · trailing), with the chat's
/// spacing (5) and row padding (12 horizontal, 10 bottom). The field brings its own padding. The slots
/// are AnyView on purpose: the chat's inputBar must stay shallow for SwiftUI's type-metadata decoder
/// (crash 2026-04-17).
struct ChatComposerBox: View {
    let attachments: AnyView?
    let field: AnyView
    let leading: AnyView
    let trailing: AnyView

    init(attachments: AnyView?, field: AnyView, leading: AnyView, trailing: AnyView) {
        self.attachments = attachments
        self.field = field
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: ComposerMetrics.stackSpacing) {
            if let attachments { attachments }
            field
            HStack(spacing: ComposerMetrics.rowSpacing) {
                leading
                Spacer()
                trailing
            }
            .padding(.horizontal, ComposerMetrics.rowInset)
            .padding(.bottom, ComposerMetrics.rowBottom)
        }
    }
}
