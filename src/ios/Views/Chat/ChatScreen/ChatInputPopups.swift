import SwiftUI
import UIKit

/// Height of the `/` and `@` popups: four rows, then they scroll. 60pt per
/// row covers the tallest one (/thinking with its level picker), plus 8pt of
/// breathing room at the bottom.
enum ComposerPopupMetrics {
    static let rowHeight: CGFloat = 60
    static let visibleRows = 4
    static let height: CGFloat = rowHeight * CGFloat(visibleRows) + 8
}

/// What the composer's popup shows (at most one at a time).
struct ComposerPopupContent {
    struct Slash {
        let commands: [AIChatViewModel.SlashCommand]
        let selected: Int
        let memoryEnabled: Bool
        let thinkingLevel: ThinkingLevel
        let thinkingSupported: Bool
        let thinkingLevels: [ThinkingLevel]
    }

    struct Mention {
        let rows: [FileMentionEntry]
        let selected: Int
        let filter: String
        let scanning: Bool
    }

    var slash: Slash?
    var mention: Mention?
    /// The flags the show / hide spring follows.
    let slashShown: Bool
    let mentionShown: Bool
}

/// The `/` command and `@` file popups over the composer's top edge. One
/// container, one spring, so the two pickers appear and leave alike.
struct ComposerPopupOverlay: View {
    let content: ComposerPopupContent
    let maxContentWidth: CGFloat?
    let onCommand: (AIChatViewModel.SlashCommand) -> Void
    let onSetThinkingLevel: (ThinkingLevel) -> Void
    let onToggleThinking: () -> Void
    let onMention: (FileMentionEntry) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let slash = content.slash {
                SlashCommandList(slash: slash, maxContentWidth: maxContentWidth, onCommand: onCommand,
                                 onSetThinkingLevel: onSetThinkingLevel, onToggleThinking: onToggleThinking)
                    .popupTransition(reduceMotion: reduceMotion)
            } else if let mention = content.mention {
                MentionList(mention: mention, maxContentWidth: maxContentWidth, onMention: onMention)
                    .popupTransition(reduceMotion: reduceMotion)
            }
        }
        // Quick, on either key; a plain fade under Reduce Motion (the transition drops its movement).
        .animation(popupAnimation, value: content.slashShown)
        .animation(popupAnimation, value: content.mentionShown)
    }

    private var popupAnimation: Animation { .senko(.standard) }
}

private extension View {
    /// Flattened first so the card moves as one piece (otherwise the rows
    /// arrive before their background), then slides up and fades (fades only
    /// under Reduce Motion).
    func popupTransition(reduceMotion: Bool) -> some View {
        compositingGroup()
            .transition(reduceMotion ? .opacity
                        : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
    }
}

/// The popups' card: surface, 18pt corners, hairline, the popup shadow, the
/// content column's width. Content brings its own height and scrolling.
private struct ComposerPopupCard<Content: View>: View {
    let maxContentWidth: CGFloat?
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity)
            .background(SenkoColor.surface)
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, x: 0, y: 4)
            .frame(maxWidth: maxContentWidth)
            .padding(.horizontal, 12)
    }
}

/// Ember behind the selected (or pressed) row.
// style: exception (Chat content: the composer's slash and mention popup rows, ember behind the keyboard-selected row)
private struct PopupRowButtonStyle: ButtonStyle {
    let isSelected: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(isSelected || configuration.isPressed ? SenkoColor.ember : Color.clear)
    }
}

// MARK: - Slash commands

private struct SlashCommandList: View {
    let slash: ComposerPopupContent.Slash
    let maxContentWidth: CGFloat?
    let onCommand: (AIChatViewModel.SlashCommand) -> Void
    let onSetThinkingLevel: (ThinkingLevel) -> Void
    let onToggleThinking: () -> Void

    var body: some View {
        ComposerPopupCard(maxContentWidth: maxContentWidth) {
            ScrollView {
                VStack(spacing: 0) {
                    let commands = slash.commands
                    ForEach(Array(commands.enumerated()), id: \.element.id) { index, command in
                        let selected = index == slash.selected
                        // A hairline before the first installed skill.
                        if command.isSkill && index > 0 && !commands[index - 1].isSkill {
                            Divider()
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                        }
                        if command.id == "thinking" {
                            let supported = slash.thinkingSupported
                            SlashCommandRow(command: command, isSelected: selected, memoryEnabled: slash.memoryEnabled,
                                            thinkingLevel: slash.thinkingLevel, thinkingSupported: supported,
                                            availableLevels: slash.thinkingLevels,
                                            onSetThinkingLevel: supported ? onSetThinkingLevel : nil,
                                            onToggleThinking: supported ? onToggleThinking : nil)
                        } else {
                            Button { onCommand(command) } label: {
                                SlashCommandRow(command: command, isSelected: selected, memoryEnabled: slash.memoryEnabled)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PopupRowButtonStyle(isSelected: selected))
                        }
                    }
                }
            }
            .scrollIndicators(.visible)
            .frame(height: ComposerPopupMetrics.height)
        }
    }
}

/// One command: glyph, "/name" and its description on single lines. The
/// memory row shows whether memory is on; /thinking carries a level picker
/// and toggles thinking when its label is tapped.
private struct SlashCommandRow: View {
    let command: AIChatViewModel.SlashCommand
    let isSelected: Bool
    let memoryEnabled: Bool
    // Only the /thinking row passes the rest.
    var thinkingLevel: ThinkingLevel = .off
    var thinkingSupported: Bool = true
    var availableLevels: [ThinkingLevel] = ThinkingLevel.allCases
    var onSetThinkingLevel: ((ThinkingLevel) -> Void)?
    var onToggleThinking: (() -> Void)?

    private var isThinking: Bool { command.id == "thinking" }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                SenkoRowGlyph(width: .control) {
                    if isThinking {
                        SenkoMark.image(size: .inline)
                    } else {
                        Image(systemName: command.icon).senkoIcon(SenkoIconSize.small, weight: .medium)
                    }
                }
                .foregroundStyle(glyphColor)
                titles
                Spacer()
            }
            .contentShape(Rectangle())
            .allowsHitTesting(isThinking)
            .onTapGesture { onToggleThinking?() }
            if command.id == "memory" { memoryStatus }
            if isThinking && thinkingSupported { levelPicker }
        }
        .padding(.horizontal, 12)
        // 8, not the system font's 10: Manrope's taller lines keep the 56 row as before.
        .padding(.vertical, SenkoSpace.s8)
        .frame(minHeight: 56)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 1) {
            let active = isThinking && thinkingLevel.isEnabled && thinkingSupported
            let titleColor: Color = isSelected ? SenkoColor.onEmber : (active ? SenkoColor.ember : SenkoColor.ink)
            let subtitle = isThinking && !thinkingSupported ? AppLocalized("Not supported by current model") : command.subtitle
            let subtitleColor: Color = isSelected ? SenkoColor.onEmber.opacity(0.85) : SenkoColor.secondary
            // One line each, so long skill names can't grow the row.
            Text("/\(command.title.lowercased())")
                .senkoType(.body, emphasis: true)
                .foregroundStyle(titleColor)
                .lineLimit(1)
                .truncationMode(.tail)
            Text(subtitle)
                .senkoType(.footnote)
                .foregroundStyle(subtitleColor)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var glyphColor: Color {
        guard isThinking else { return isSelected ? SenkoColor.onEmber.opacity(0.8) : SenkoColor.secondary }
        if !thinkingSupported { return SenkoColor.secondary }
        return isSelected ? SenkoColor.onEmber : (thinkingLevel.isEnabled ? SenkoColor.ember : SenkoColor.secondary)
    }

    /// A status glyph, labelled in words for VoiceOver.
    private var memoryStatus: some View {
        let onColor: Color = isSelected ? SenkoColor.onEmber : SenkoColor.ember
        let offColor: Color = isSelected ? SenkoColor.onEmber.opacity(0.6) : SenkoColor.secondary
        return Image(systemName: memoryEnabled ? "checkmark.circle.fill" : "slash.circle")
            .senkoIcon(SenkoIconSize.inline)
            .foregroundStyle(memoryEnabled ? onColor : offColor)
            .accessibilityLabel(Text(memoryEnabled ? AppLocalized("Memory on") : AppLocalized("Memory off")))
    }

    /// Segments for the model's levels. A level above what the model offers
    /// highlights its top level in the warning colour with an up arrow (clamped).
    private var levelPicker: some View {
        let top = availableLevels.last
        let clamped = thinkingLevel.isEnabled && top != nil && thinkingLevel > (top ?? thinkingLevel)
        return HStack(spacing: 0) {
            ForEach(availableLevels, id: \.self) { level in
                let exact = thinkingLevel == level
                let clampedHere = clamped && level == top
                let lit = exact || clampedHere
                HStack(spacing: 1) {
                    Text(level.displayName)
                        .senkoType(.micro)
                    if clampedHere {
                        Image(systemName: "arrow.up")
                            .senkoIcon(SenkoIconSize.small, weight: .bold)
                    }
                }
                .foregroundStyle(lit ? SenkoColor.onEmber : SenkoColor.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(lit ? (clampedHere ? SenkoColor.warning : SenkoColor.ember) : Color.clear)
                .contentShape(Rectangle())
                .onTapGesture { onSetThinkingLevel?(lit ? .off : level) }
                .id(level)
            }
        }
        .background(SenkoColor.raised)
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
    }
}

// MARK: - File mentions

private struct MentionList: View {
    let mention: ComposerPopupContent.Mention
    let maxContentWidth: CGFloat?
    let onMention: (FileMentionEntry) -> Void

    var body: some View {
        #if DEBUG
        let preview = mention.rows.prefix(6).map(\.basename).joined(separator: ",")
        let _ = print("[MentionRender] mentionMenu body filter=\"\(mention.filter)\" rows.count=\(mention.rows.count) first6=[\(preview)]")
        #endif
        ComposerPopupCard(maxContentWidth: maxContentWidth) {
            VStack(spacing: 0) {
                if mention.rows.isEmpty {
                    placeholder
                } else {
                    rows
                    if mention.scanning {
                        HStack(spacing: SenkoSpace.s6) {
                            SenkoSpinner(.small)
                            Text("Scanning more locations…")
                                .foregroundStyle(SenkoColor.secondary)
                                .senkoType(.micro)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                }
            }
        }
    }

    /// Kept at the full popup height so the card doesn't jump when results come and go.
    private var placeholder: some View {
        VStack {
            HStack(spacing: 8) {
                if mention.scanning { SenkoSpinner(.small) }
                Text(mention.scanning ? AppLocalized("Scanning files…") : AppLocalized("No matching files"))
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            Spacer(minLength: 0)
        }
        .frame(height: ComposerPopupMetrics.height)
    }

    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(mention.rows.enumerated()), id: \.offset) { index, entry in
                        let selected = index == mention.selected
                        Button { onMention(entry) } label: {
                            MentionRow(entry: entry, isSelected: selected, query: mention.filter)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PopupRowButtonStyle(isSelected: selected))
                        .id(index)
                    }
                }
                // A new query rebuilds the stack, so no row keeps a stale body.
                .id(mention.filter)
            }
            .scrollIndicators(.visible)
            .frame(height: ComposerPopupMetrics.height)
            .onChange(of: mention.selected) { index in
                guard index >= 0, index < mention.rows.count else { return }
                withSenkoAnimation(.quick) { proxy.scrollTo(index, anchor: .center) }
            }
        }
    }
}

private struct MentionRow: View {
    let entry: FileMentionEntry
    let isSelected: Bool
    let query: String

    var body: some View {
        HStack(spacing: 10) {
            SenkoRowGlyph(symbol, size: SenkoIconSize.small, weight: .medium, width: .control)
                .foregroundStyle(ink(SenkoColor.secondary))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.basename)
                    .lineLimit(1)
                    .foregroundStyle(ink(SenkoColor.ink))
                    .senkoType(.footnote, emphasis: true)
                Text(entry.displayPath)
                    .truncationMode(.middle)
                    .lineLimit(1)
                    .foregroundStyle(ink(SenkoColor.secondary, selected: 0.75))
                    .senkoType(.micro)
            }
            Spacer()
            // Where the file lives: a mount's own name, else its scope.
            Text(entry.mountName ?? entry.scope.displayLabel)
                .foregroundStyle(ink(SenkoColor.secondary, selected: 0.9))
                .senkoType(.micro)
                .padding(.vertical, SenkoSpace.s2)
                .padding(.horizontal, SenkoSpace.s6)
                .background(Capsule().fill(isSelected ? SenkoColor.onEmber.opacity(0.2) : SenkoColor.raised))
        }
        .padding(.horizontal, 12)
        // 6, not the system font's 8: Manrope's taller lines keep the row height, so as many rows show as before.
        .padding(.vertical, SenkoSpace.s6)
    }

    private var symbol: String {
        if entry.isDirectory { return "folder" }
        // Exhaustive on purpose: a new scope has to choose its symbol here.
        return switch entry.scope {
        case .mount: "externaldrive"
        case .memory: "brain.head.profile"
        case .skills: "puzzlepiece.extension"
        case .shared: "folder.badge.person.crop"
        case .attachments: "paperclip"
        case .workspace: "doc.text"
        }
    }

    /// On-ember on the selected row (at `selected` opacity), the given colour otherwise.
    private func ink(_ resting: Color, selected opacity: Double = 1) -> Color {
        isSelected ? SenkoColor.onEmber.opacity(opacity) : resting
    }
}
