import SwiftUI
import UIKit

/// Live reads the composer's gestures make when they fire: these go back to
/// the chat's current state rather than to the values of the last render.
struct ComposerLiveState {
    let hasSelection: () -> Bool
    let swipeAllowed: () -> Bool
    let voiceActive: () -> Bool
    let hasText: () -> Bool
    let canSend: () -> Bool
    let canEnqueue: () -> Bool
    let composerHeight: () -> CGFloat
}

/// The composer at the bottom of the chat: a "waiting for other tasks" strip
/// when suspended, then the box (attachments, field, buttons) with swipe-up
/// to send, over a fade so the transcript doesn't show through below it.
struct ChatComposerBar: View {
    let suspended: Bool
    let attachments: AnyView?
    let field: AnyView
    let leading: AnyView
    let trailing: AnyView
    let maxContentWidth: CGFloat?
    let speech: SpeechRecognitionManager
    let live: ComposerLiveState
    /// The swipe hint advertises queueing (busy and nothing sendable).
    let hintEnqueues: Bool
    @Binding var inputFocused: Bool
    @Binding var swipeProgress: CGFloat
    @Binding var swipeLocation: CGPoint
    @Binding var swipeAnchor: CGFloat?
    let onRecognizedText: (String) -> Void
    /// Every global-frame change of the box (its height is the transcript's bottom inset).
    let onGeometry: (CGRect) -> Void
    let onSend: () -> Void
    let onEnqueue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if suspended { suspendedStrip }
            ChatComposerBox(attachments: attachments, field: field, leading: leading, trailing: trailing)
                // style: exception (Chat content: the composer's tap area)
                .contentShape(RoundedRectangle(cornerRadius: 20))
                .onTapGesture { if !live.voiceActive() { inputFocused = true } }
                .onReceive(speech.$recognizedText) { onRecognizedText($0) }
                .modifier(ComposerSurface())
                .frame(maxWidth: maxContentWidth)
                .padding(.vertical, 8)
                .padding(.horizontal, 12)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onGeometry($0) }
                // A named view, so the overlay doesn't deepen this generic
                // chain (deep chains here have overflowed the runtime's
                // type-metadata decoder).
                .overlay(alignment: .topLeading) {
                    SwipeToSendHint(progress: swipeProgress, armFraction: SwipeToSend.armFraction,
                                    location: swipeLocation, isEnqueue: hintEnqueues)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 20, coordinateSpace: .local)
                        .onChanged(dragChanged)
                        .onEnded(dragEnded)
                )
        }
        .background(
            LinearGradient(stops: [.init(color: ChatColors.background.opacity(0), location: 0),
                                   .init(color: ChatColors.background, location: 0.8)],
                           startPoint: .top, endPoint: .bottom)
        )
    }

    /// The chat waits its turn behind other tasks: a Style banner with the running bar. The sentence takes as many
    /// lines as it needs beside the bar (two at the default size), so it shows whole at every text size.
    private var suspendedStrip: some View {
        SenkoBanner(text: Text("Waiting for other tasks to complete..."), symbol: "hourglass", progress: .running,
                    lines: .all) {
            EmptyView()
        }
        .padding(.top, SenkoSpace.s8)
    }

    private var context: SwipeToSend.Context {
        SwipeToSend.Context(hasSelection: live.hasSelection(), swipeAllowed: live.swipeAllowed(),
                            voiceActive: live.voiceActive(), hasText: live.hasText())
    }

    private func dragChanged(_ value: DragGesture.Value) {
        let update = SwipeToSend.changed(context, translation: value.translation, location: value.location,
                                         progress: swipeProgress, anchor: swipeAnchor)
        switch update.anchor {
        case .keep: break
        case .clear: swipeAnchor = nil
        case .set(let start): swipeAnchor = start
        }
        if update.haptic { SenkoHaptics.play(.thresholdCrossed) }
        if let progress = update.progress { swipeProgress = progress }
        if let location = update.location { swipeLocation = location }
    }

    private func dragEnded(_ value: DragGesture.Value) {
        // Each gesture measures from its own hand-off point.
        let anchor = swipeAnchor
        swipeAnchor = nil
        let release = SwipeToSend.ended(context, translation: value.translation, location: value.location, anchor: anchor,
                                        inputFocused: inputFocused, composerHeight: live.composerHeight())
        switch release {
        case .ignore:
            if swipeProgress != 0 { swipeProgress = 0 }
        case .reset:
            swipeProgress = 0
        case .sendIfArmed:
            // Queue first while busy, as the button and return key do.
            if swipeProgress >= SwipeToSend.armFraction {
                // The swipe already ticked when it armed; the send it triggers stays quiet.
                SenkoHaptics.silenced {
                    if live.canEnqueue() { onEnqueue() } else if live.canSend() { onSend() }
                }
            }
            withSenkoAnimation(.standard) { swipeProgress = 0 }
        case .focus:
            inputFocused = true
            swipeProgress = 0
        case .unfocus:
            inputFocused = false
            swipeProgress = 0
        }
    }
}

/// The resizable composer's grab handle (expanded windows). Dragging up
/// grows it; a double tap jumps between the default and the cap.
struct ComposerResizeHandle: View {
    let onDrag: (CGFloat) -> Void
    let onDragEnd: (CGFloat) -> Void
    let onDoubleTap: () -> Void

    var body: some View {
        Capsule()
            .fill(ChatColors.secondaryText.opacity(0.35))
            .frame(width: 36, height: 5)
            .padding(.top, 4)
            .contentShape(Rectangle().inset(by: -12))
            // The double tap goes first, or the drag (2pt) claims the touches.
            .onTapGesture(count: 2, perform: onDoubleTap)
            .gesture(
                // Resizing moves this handle. Measure in screen coordinates so its
                // changing position cannot feed back into the drag translation.
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { onDrag($0.translation.height) }
                    .onEnded { onDragEnd($0.translation.height) }
            )
            .accessibilityLabel(AppLocalized("Resize input box"))
            .accessibilityHint(AppLocalized("Drag to resize, double tap to toggle"))
    }
}

/// The text field with its padding: pinned to the resized height when there
/// is one, otherwise its own height (the two are exclusive — `fixedSize`
/// asks for exactly the height a resize overrides).
struct ComposerFieldFrame: View {
    let field: PastableTextView
    let fixedHeight: CGFloat?
    let topPadding: CGFloat
    let resizable: Bool
    let handle: () -> ComposerResizeHandle

    var body: some View {
        Group {
            if let fixedHeight {
                field.frame(height: fixedHeight)
            } else {
                field.fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, topPadding)
        .padding(.bottom, 10)
        .overlay(alignment: .top) {
            if resizable { handle() }
        }
    }
}

/// Attachment chips, three per row, scrolling past 160pt.
struct ComposerAttachmentStrip: View {
    let attachments: [InputAttachment]
    let loadingVideoCount: Int
    @Binding var gridHeight: CGFloat
    let onRemove: (InputAttachment) -> Void
    let onMove: (UUID, UUID) -> Void

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            InputAttachmentGridView(attachments: attachments, loadingVideoCount: loadingVideoCount,
                                    onRemove: onRemove, onMove: onMove)
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: AttachmentGridHeightKey.self, value: geometry.size.height)
                })
        }
        .frame(height: min(gridHeight, 160))
        .onPreferenceChange(AttachmentGridHeightKey.self) { gridHeight = $0 }
        .padding(.top, 8)
    }
}
