import SwiftUI
import UIKit

/// Drafts already added to Calendar, so a reopened chat shows "Added ✓" instead of offering a duplicate.
/// `UserDefaults`: `[sha256(body): ["a": lastUsed, "id"?: eventId]]`, ≤ 500 drafts (LRU), like `ChecklistTickStore`.
/// Contract: src/shared/blocks/agenda/README.md ("Card").
final class AgendaAddedStore: @unchecked Sendable {
    struct Record: Equatable { let id: String? }

    static let shared = AgendaAddedStore()
    static let maxBlocks = 500
    static let defaultsKey = "senko.agenda.added.v1"

    private let defaults: UserDefaults
    private let key: String
    private let now: () -> Date
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard, key: String = defaultsKey, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.key = key
        self.now = now
    }

    private func load() -> [String: [String: Any]] {
        (defaults.dictionary(forKey: key) as? [String: [String: Any]]) ?? [:]
    }

    /// nil when this draft was never added.
    func added(forBody body: String) -> Record? {
        lock.lock(); defer { lock.unlock() }
        var blocks = load()
        let k = ChecklistTickStore.blockKey(body)
        guard var entry = blocks[k] else { return nil }
        entry["a"] = now().timeIntervalSince1970  // reading counts as use
        blocks[k] = entry
        defaults.set(blocks, forKey: key)
        return Record(id: entry["id"] as? String)
    }

    func setAdded(id: String?, forBody body: String) {
        lock.lock(); defer { lock.unlock() }
        var blocks = load()
        let k = ChecklistTickStore.blockKey(body)
        var entry: [String: Any] = ["a": now().timeIntervalSince1970]
        if let id { entry["id"] = id }
        blocks[k] = entry
        if blocks.count > Self.maxBlocks {
            let oldest = blocks.filter { $0.key != k }
                .sorted { (($0.value["a"] as? Double) ?? 0) < (($1.value["a"] as? Double) ?? 0) }
                .prefix(blocks.count - Self.maxBlocks)
                .map(\.key)
            for old in oldest { blocks[old] = nil }
        }
        defaults.set(blocks, forKey: key)
    }
}

/// Agenda card state that outlives re-created card views (owned by the attachment).
/// "Added" is also persisted per block body, so it survives reopening the chat.
@MainActor
final class AgendaCardModel: ObservableObject {
    @Published private(set) var added: Bool
    @Published private(set) var addedId: String?
    private let body: String
    private let store: AgendaAddedStore
    private var inFlight = false

    init(body: String, store: AgendaAddedStore = .shared) {
        self.body = body
        self.store = store
        let record = store.added(forBody: body)
        added = record != nil
        addedId = record?.id
    }

    /// Runs `apple-calendar create` with arguments built from the displayed event.
    /// Success → added (and the returned id, when the output has one). No-op once added or while running.
    func add(_ event: AgendaEvent, timeZone: TimeZone = .current,
             run: (String, [String]) async -> (output: String, exitCode: Int)?) async {
        guard !added, !inFlight else { return }
        inFlight = true
        defer { inFlight = false }
        guard let result = await run("apple-calendar", AgendaBlock.createArgs(for: event, timeZone: timeZone)) else { return }
        added = true
        addedId = AgendaBlock.createdEventId(fromOutput: result.output)
        store.setAdded(id: addedId, forBody: body)
    }
}

/// Display strings for agenda cards. Contract: src/shared/blocks/agenda/README.md ("Card").
enum AgendaFormat {
    static func heading(_ block: AgendaBlock, now: Date = Date(), calendar: Calendar = .current) -> String {
        if let title = block.title { return title }
        if block.draft { return AppLocalized("New event") }
        let days = block.events.map { calendar.startOfDay(for: $0.start) }
        guard let first = days.min(), let last = days.max() else { return AppLocalized("Calendar") }
        func label(_ day: Date) -> String {
            if calendar.isDate(day, inSameDayAs: now) { return AppLocalized("Today") }
            if let next = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
               calendar.isDate(day, inSameDayAs: next) { return AppLocalized("Tomorrow") }
            return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return first == last ? label(first) : "\(label(first)) – \(label(last))"
    }

    static func spansDays(_ block: AgendaBlock, calendar: Calendar = .current) -> Bool {
        Set(block.events.map { calendar.startOfDay(for: $0.start) }).count > 1
    }

    static func days(_ block: AgendaBlock, calendar: Calendar = .current) -> [Date] {
        Array(Set(block.events.map { calendar.startOfDay(for: $0.start) })).sorted()
    }

    static func timeText(_ event: AgendaEvent, showDay: Bool) -> String {
        let core: String
        if event.allDay {
            core = AppLocalized("All day")
        } else if let end = event.end, end > event.start {
            core = "\(event.start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
        } else {
            core = event.start.formatted(date: .omitted, time: .shortened)
        }
        return showDay ? "\(event.start.formatted(.dateTime.weekday(.abbreviated).day())) \(core)" : core
    }
}

/// Card-local links (they write nothing, so they are not card actions).
@MainActor
enum AgendaCalendarLink {
    static func open(_ event: AgendaEvent) {
        UIApplication.shared.open(AgendaBlock.calshowURL(for: event.start))
    }

    static func color(_ hex: String?) -> Color {
        guard let hex, let value = UInt32(hex.dropFirst(), radix: 16) else { return SenkoColor.ember }
        // style: exception (Markdown and code: the event's own calendar colour is rich-card data)
        return Color(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                     blue: Double(value & 0xFF) / 255)
    }
}

final class AgendaAttachment: HostedCardAttachment {
    static let headerHeight: CGFloat = 34, rowHeight: CGFloat = 44, moreHeight: CGFloat = 28
    /// The draft's button row holds the 48 Style buttons.
    static let bottomPadding: CGFloat = 8, draftHeight: CGFloat = 186
    static let draftInfoHeight: CGFloat = 70, draftButtonHeight: CGFloat = 48, statusHeight: CGFloat = 24

    let block: AgendaBlock
    let body: String
    private var model: AgendaCardModel?

    static func cardHeight(for block: AgendaBlock) -> CGFloat {
        if block.draft { return draftHeight }
        let rows = min(max(block.events.count, 1), AgendaBlock.inlineEvents)
        return headerHeight + CGFloat(rows) * rowHeight
            + (block.events.count > AgendaBlock.inlineEvents ? moreHeight : 0) + bottomPadding
    }

    init(block: AgendaBlock, body: String) {
        self.block = block
        self.body = body
        super.init(language: AgendaBlockRenderer.language, cardHeight: Self.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let model = self.model ?? AgendaCardModel(body: body)
        self.model = model
        let actions = cardActions()
        let block = self.block
        return AnyView(AgendaCardView(block: block, model: model, actions: actions) { [weak container] in
            container?.presentFullScreen(AgendaFullScreenView(block: block))
        })
    }
}

enum AgendaBlockRenderer: RichBlockRenderer {
    static let language = AgendaBlock.language
    static let maxBytes = AgendaBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        AgendaBlock.parse(body).map { AgendaAttachment(block: $0, body: body) }
    }
}

struct AgendaCardView: View {
    let block: AgendaBlock
    @ObservedObject var model: AgendaCardModel
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if block.draft, let event = block.events.first {
                draftBody(event)
            } else {
                listBody
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar").foregroundStyle(SenkoColor.secondary)
            Text(AgendaFormat.heading(block)).senkoType(.body, emphasis: true).lineLimit(1)
            Spacer()
            if !block.draft && !block.events.isEmpty {
                Button(action: onOpen) {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small)
                }
                .buttonStyle(.plain)
                .foregroundStyle(SenkoColor.secondary)
                .accessibilityLabel(Text("Show all events"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: AgendaAttachment.headerHeight)
    }

    @ViewBuilder private var listBody: some View {
        if block.events.isEmpty {
            Text("No events").senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .padding(.horizontal, 12)
                .frame(height: AgendaAttachment.rowHeight)
        } else {
            let showDay = AgendaFormat.spansDays(block)
            ForEach(Array(block.events.prefix(AgendaBlock.inlineEvents).enumerated()), id: \.offset) { _, event in
                AgendaEventRow(event: event, showDay: showDay)
                    .frame(height: AgendaAttachment.rowHeight)
            }
            if block.events.count > AgendaBlock.inlineEvents {
                Button(action: onOpen) {
                    Text("\(block.events.count - AgendaBlock.inlineEvents) more")
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .frame(height: AgendaAttachment.moreHeight)
            }
        }
    }

    private func draftBody(_ event: AgendaEvent) -> some View {
        let place = [event.location, event.calendar].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title).senkoType(.headline).lineLimit(1)
                Label(AgendaFormat.timeText(event, showDay: true), systemImage: "clock")
                    .senkoType(.body).lineLimit(1)
                if !place.isEmpty {
                    Label(place, systemImage: event.location != nil ? "mappin.and.ellipse" : "calendar")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .frame(height: AgendaAttachment.draftInfoHeight, alignment: .topLeading)
            HStack(spacing: 8) { addControl(event) }
                .frame(height: AgendaAttachment.draftButtonHeight)
            CardErrorLine(text: actions.lastError)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: AgendaAttachment.statusHeight, alignment: .topLeading)
        }
        .padding(.horizontal, 12)
    }

    @ViewBuilder private func addControl(_ event: AgendaEvent) -> some View {
        if model.added {
            Text("Added ✓").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.success)
            Spacer()
            Button { AgendaCalendarLink.open(event) } label: { Label("Open in Calendar", systemImage: "calendar") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        } else if actions.needsEnable {
            Button { actions.enable() } label: { Label(AppLocalized("Enable actions"), systemImage: "bolt.fill") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .accessibilityHint(AppLocalized("Lets this card run commands."))
            Spacer()
        } else {
            Button {
                Task { await model.add(event) { await actions.run($0, $1) } }
            } label: {
                Label("Add to Calendar", systemImage: "calendar.badge.plus")
            }
            .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
            .senkoLoading(actions.busy)
            Spacer()
        }
    }
}

/// One saved event; tapping opens it in Calendar.
struct AgendaEventRow: View {
    let event: AgendaEvent
    let showDay: Bool

    var body: some View {
        Button { AgendaCalendarLink.open(event) } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: SenkoRadius.xs)
                    .fill(AgendaCalendarLink.color(event.color))
                    .frame(width: 4, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).senkoType(.body).foregroundStyle(SenkoColor.ink).lineLimit(1)
                    Text([AgendaFormat.timeText(event, showDay: showDay), event.location].compactMap { $0 }.joined(separator: " · "))
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Open in Calendar"))
    }
}

struct AgendaFullScreenView: View {
    let block: AgendaBlock

    var body: some View {
        NavigationStack {
            List {
                ForEach(AgendaFormat.days(block), id: \.self) { day in
                    Section(day.formatted(date: .complete, time: .omitted)) {
                        ForEach(Array(block.events.enumerated()).filter { Calendar.current.isDate($0.element.start, inSameDayAs: day) },
                                id: \.offset) { _, event in
                            AgendaEventRow(event: event, showDay: false)
                                .listRowInsets(EdgeInsets())
                                .frame(minHeight: AgendaAttachment.rowHeight)
                        }
                    }
                }
            }
            .navigationTitle(AgendaFormat.heading(block))
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar()
        }
    }
}
