import SwiftUI
import UIKit

/// Checklist tick state that outlives re-created card views (owned by the attachment).
/// Contract: src/shared/blocks/checklist/README.md ("Ticking").
@MainActor
final class ChecklistCardModel: ObservableObject {
    let block: ChecklistBlock
    let body: String
    private let store: ChecklistTickStoring
    @Published private(set) var done: [Bool]
    @Published private(set) var pending: Set<Int> = []

    init(block: ChecklistBlock, body: String, store: ChecklistTickStoring) {
        self.block = block
        self.body = body
        self.store = store
        let overrides = store.overrides(forBody: body)
        done = block.items.indices.map { overrides[$0] ?? block.items[$0].done }
    }

    var doneCount: Int { done.filter { $0 }.count }

    /// Local items flip and persist at once. Reminders-backed items run
    /// `apple-reminders complete --id <id> [--undo]`, show progress, and revert on failure.
    func toggle(_ index: Int, run: (String, [String]) async -> (output: String, exitCode: Int)?) async {
        guard done.indices.contains(index), !pending.contains(index) else { return }
        let value = !done[index]
        done[index] = value
        guard block.isRemote(index), let id = block.items[index].id else {
            store.set(value, index: index, body: body)
            return
        }
        pending.insert(index)
        var args = ["complete", "--id", id]
        if !value { args.append("--undo") }
        let ok = await run("apple-reminders", args) != nil
        pending.remove(index)
        if ok {
            store.set(value, index: index, body: body)
        } else {
            done[index] = !value
        }
    }
}

enum ChecklistFormat {
    /// Due text for a row; date-only dues carry no time.
    static func dueText(_ item: ChecklistItem) -> String? {
        item.due?.formatted(date: .abbreviated, time: item.dueDateOnly ? .omitted : .shortened)
    }

    static func heading(_ block: ChecklistBlock) -> String {
        block.title ?? block.list
            ?? (block.source == ChecklistBlock.remindersSource ? AppLocalized("Reminders") : AppLocalized("Checklist"))
    }
}

final class ChecklistAttachment: HostedCardAttachment {
    static let headerHeight: CGFloat = 34, rowHeight: CGFloat = 40, moreHeight: CGFloat = 28
    /// The status row holds the 48 Style Enable actions button.
    static let statusHeight: CGFloat = 48, bottomPadding: CGFloat = 8

    let block: ChecklistBlock
    let body: String
    private var model: ChecklistCardModel?

    static func cardHeight(for block: ChecklistBlock) -> CGFloat {
        headerHeight + CGFloat(min(block.items.count, ChecklistBlock.inlineItems)) * rowHeight
            + (block.items.count > ChecklistBlock.inlineItems ? moreHeight : 0)
            + (block.isRemindersBacked ? statusHeight : 0) + bottomPadding
    }

    init(block: ChecklistBlock, body: String) {
        self.block = block
        self.body = body
        super.init(language: ChecklistBlockRenderer.language, cardHeight: Self.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let model = self.model ?? ChecklistCardModel(block: block, body: body, store: ChecklistTickStore.shared)
        self.model = model
        let actions = cardActions()
        return AnyView(ChecklistCardView(model: model, actions: actions) { [weak container] in
            container?.presentFullScreen(ChecklistFullScreenView(model: model, actions: actions))
        })
    }
}

enum ChecklistBlockRenderer: RichBlockRenderer {
    static let language = ChecklistBlock.language
    static let maxBytes = ChecklistBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ChecklistBlock.parse(body).map { ChecklistAttachment(block: $0, body: body) }
    }
}

struct ChecklistCardView: View {
    @ObservedObject var model: ChecklistCardModel
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").foregroundStyle(SenkoColor.secondary)
                Text(ChecklistFormat.heading(model.block)).senkoType(.body, emphasis: true).lineLimit(1)
                Spacer()
                Text(verbatim: "\(model.doneCount)/\(model.done.count)")
                    .senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                Button(action: onOpen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small)
                }
                .buttonStyle(.plain)
                .foregroundStyle(SenkoColor.secondary)
                .accessibilityLabel(Text("Show all items"))
            }
            .padding(.horizontal, 12)
            .frame(height: ChecklistAttachment.headerHeight)
            ForEach(0..<min(model.block.items.count, ChecklistBlock.inlineItems), id: \.self) { i in
                ChecklistRow(model: model, actions: actions, index: i)
                    .frame(height: ChecklistAttachment.rowHeight)
            }
            if model.block.items.count > ChecklistBlock.inlineItems {
                Button(action: onOpen) {
                    Text("\(model.block.items.count - ChecklistBlock.inlineItems) more")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: ChecklistAttachment.moreHeight)
            }
            if model.block.isRemindersBacked {
                ChecklistStatusRow(actions: actions)
                    .frame(height: ChecklistAttachment.statusHeight)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

/// "Enable actions" for history cards, else the last error (reminders-backed cards only).
struct ChecklistStatusRow: View {
    @ObservedObject var actions: RichCardActions

    var body: some View {
        HStack {
            if actions.needsEnable {
                Button { actions.enable() } label: { Label(AppLocalized("Enable actions"), systemImage: "bolt.fill") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .accessibilityHint(AppLocalized("Lets this card run commands."))
            } else {
                CardErrorLine(text: actions.lastError)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
    }
}

struct ChecklistRow: View {
    @ObservedObject var model: ChecklistCardModel
    @ObservedObject var actions: RichCardActions
    let index: Int

    var body: some View {
        let item = model.block.items[index]
        let done = model.done[index]
        let remote = model.block.isRemote(index)
        Button {
            Task { await model.toggle(index) { await actions.run($0, $1) } }
        } label: {
            HStack(spacing: 10) {
                if model.pending.contains(index) {
                    SenkoRowGlyph(width: .large, square: true) { SenkoSpinner(.small) }
                } else {
                    SenkoRowGlyph(done ? "checkmark.circle.fill" : "circle", width: .large, square: true)
                        .foregroundStyle(done ? SenkoColor.ember : SenkoColor.secondary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).senkoType(.body).strikethrough(done)
                        .foregroundStyle(done ? SenkoColor.secondary : SenkoColor.ink).lineLimit(1)
                    if let due = ChecklistFormat.dueText(item) {
                        Text(due)
                            .senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(remote && (actions.needsEnable || actions.busy || model.pending.contains(index)))
        .accessibilityAddTraits(done ? .isSelected : [])
    }
}

struct ChecklistFullScreenView: View {
    @ObservedObject var model: ChecklistCardModel
    @ObservedObject var actions: RichCardActions

    var body: some View {
        NavigationStack {
            RichCardDetailList {
                // How far along the list is, where the bar's bare count used to be.
                Section {
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                        Text(AppLocalized("\(model.doneCount) of \(model.done.count)")).senkoType(.title, emphasis: true).monospacedDigit()
                        SenkoProgressBar(value: model.done.isEmpty ? 0 : Double(model.doneCount) / Double(model.done.count))
                    }
                    .padding(.vertical, SenkoSpace.s8)
                    .accessibilityElement(children: .combine)
                }
                ForEach(model.block.items.indices, id: \.self) { i in
                    ChecklistRow(model: model, actions: actions, index: i)
                        .listRowInsets(EdgeInsets())
                        .frame(minHeight: 44)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.block.isRemindersBacked {
                    ChecklistStatusRow(actions: actions).frame(minHeight: SenkoControl.hitArea).background(.bar)
                }
            }
            .senkoNavigationTitle(Text(ChecklistFormat.heading(model.block)))
            .richCardDetailBar()
        }
    }
}
