import SwiftUI
import WidgetKit

struct SenkoTasksEntry: TimelineEntry {
    let date: Date
    let tasks: [SenkoHomeTask]
    var session: SenkoWidgetSessionItem? = nil
    var running = false
}

private struct SenkoTasksProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SenkoTasksEntry {
        .init(date: .now, tasks: SenkoHomeTask.pinned(SenkoHomeTask.defaultPins))
    }
    func snapshot(for configuration: SenkoWidgetConfigurationIntent, in context: Context) async -> SenkoTasksEntry {
        entry(for: configuration)
    }
    func timeline(for configuration: SenkoWidgetConfigurationIntent, in context: Context) async -> Timeline<SenkoTasksEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .never)
    }
    /// Re-reads the conversation so renames show and deleted or newly locked chats drop out.
    private func entry(for configuration: SenkoWidgetConfigurationIntent) -> SenkoTasksEntry {
        let session = configuration.session.flatMap { picked in SenkoWidgetSessionStore.sessions.first { $0.id == picked.id } }
        let picked = configuration.tasks.flatMap { $0.isEmpty ? nil : $0.map(\.id).joined(separator: ",") }
        return .init(date: .now, tasks: SenkoHomeTask.pinned(picked ?? SenkoWidgetStore.pins), session: session,
                     running: session.map { SenkoWidgetSessionStore.running.contains($0.id) } ?? false)
    }
}

struct SenkoTasksWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: SenkoWidgetStore.kind, intent: SenkoWidgetConfigurationIntent.self, provider: SenkoTasksProvider()) { entry in
            SenkoWidgetFamilyReader { SenkoTasksWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("Senko")
        .description("Start a chat, speak a request, follow a conversation, or open your Home shortcuts.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SenkoTasksWidgetView: View {
    let entry: SenkoTasksEntry
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme
    private var palette: SenkoWidgetPalette { .init(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SenkoWidgetHeader(title: "senko", wordmark: true)
                .accessibilityElement(children: .combine).accessibilityLabel("Senko")
            switch family {
            case .systemSmall:
                Spacer(minLength: 8)
                VStack(spacing: 6) {
                    if let session = entry.session {
                        sessionCard(session)
                    } else {
                        action("New chat", icon: "square.and.pencil", route: .newChat, primary: true)
                        action("Speak", icon: "mic", route: .voiceChat)
                    }
                }
            case .systemMedium:
                HStack(alignment: .top, spacing: 14) {
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        action("New chat", icon: "square.and.pencil", route: .newChat, primary: true)
                        action("Speak", icon: "mic", route: .voiceChat)
                    }.frame(maxWidth: .infinity)
                    SenkoWidgetRule(color: palette.rule, vertical: true)
                    VStack(alignment: .leading, spacing: 4) {
                        if let session = entry.session { sessionCard(session) }
                        taskList(limit: entry.session == nil ? 4 : 2)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .padding(.top, 10)
            default:
                HStack(spacing: 8) {
                    action("New chat", icon: "square.and.pencil", route: .newChat, primary: true)
                    action("Speak", icon: "mic", route: .voiceChat)
                }
                .padding(.top, 14)
                if let session = entry.session { sessionCard(session).padding(.top, 8) }
                SenkoWidgetRule(color: palette.rule).padding(.top, 14)
                taskList(limit: entry.session == nil ? 5 : 4)
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(palette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(palette.paper, for: .widget)
        .widgetURL(URL(string: entry.session.map { "senko://sessions/\($0.id)" } ?? "senko://action/new_chat"))
    }

    /// One action leads: New chat is filled, Speak is tinted.
    private func action(_ title: LocalizedStringKey, icon: String, route: SenkoWidgetRoute, primary: Bool = false) -> some View {
        Button(intent: OpenSenkoWidgetIntent(route)) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(.footnote, weight: .semibold)).frame(width: 18)
                    .foregroundStyle(primary ? palette.onEmber : palette.ember)
                Text(title).font(.system(.subheadline, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? palette.onEmber : palette.ink)
            .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
            .padding(.horizontal, 12)
            .background(primary ? palette.ember : palette.wash,
                        in: RoundedRectangle(cornerRadius: SenkoWidgetMetrics.corner, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(route == .voiceChat ? "Start a voice chat" : title)
    }

    /// Opens the configured conversation; while it is working, a Stop button
    /// cancels the run in place without leaving the Home Screen.
    private func sessionCard(_ session: SenkoWidgetSessionItem) -> some View {
        HStack(spacing: 8) {
            Button(intent: OpenSenkoWidgetIntent(.session(session.id))) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                        .font(.system(.subheadline, weight: .semibold))
                        .lineLimit(family == .systemSmall ? 2 : 1)
                        // The chat's title reads in its own direction (the app's readsInOwnDirection).
                        .writingDirection(strategy: .contentBased)
                        .multilineTextAlignment(strategy: .writingDirectionBased)
                    Text(entry.running ? "Working…" : "Continue")
                        .font(.system(.caption, weight: .medium)).foregroundStyle(entry.running ? palette.ember : palette.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.running ? "Open \(session.title), working" : "Open \(session.title)")
            if entry.running {
                Button(intent: StopSenkoWidgetTaskIntent(sessionID: session.id)) {
                    Image(systemName: "stop.fill")
                        .font(.caption)
                        .foregroundStyle(palette.onEmber)
                        .frame(width: 30, height: 30)
                        .background(palette.ember, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop task in \(session.title)")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(palette.wash, in: RoundedRectangle(cornerRadius: SenkoWidgetMetrics.corner, style: .continuous))
    }

    private func taskList(limit: Int) -> some View {
        let large = family == .systemLarge
        return VStack(alignment: .leading, spacing: 0) {
            if entry.tasks.isEmpty {
                Text("Pin tasks in Senko Home")
                    .font(.footnote).foregroundStyle(palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, large ? 12 : 4)
            }
            ForEach(Array(entry.tasks.prefix(limit).enumerated()), id: \.element.id) { index, task in
                if large, index > 0 { SenkoWidgetRule(color: palette.rule) }
                Button(intent: OpenSenkoWidgetIntent(.task(task.id))) {
                    HStack(spacing: large ? 12 : 8) {
                        Image(systemName: task.icon).font(.system(large ? .subheadline : .caption, weight: .medium))
                            .foregroundStyle(palette.ember).frame(width: large ? 22 : 16)
                        Text(task.title).font(.system(large ? .subheadline : .footnote, weight: .medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: large ? 40 : 24, maxHeight: large ? 44 : 28, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Draft: \(task.title)")
            }
        }
    }
}

private struct SenkoLockScreenProvider: TimelineProvider {
    func placeholder(in context: Context) -> SenkoTasksEntry { .init(date: .now, tasks: []) }
    func getSnapshot(in context: Context, completion: @escaping (SenkoTasksEntry) -> Void) { completion(placeholder(in: context)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SenkoTasksEntry>) -> Void) {
        completion(Timeline(entries: [placeholder(in: context)], policy: .never))
    }
}

/// Separate gallery choices let people pick voice or typing without configuration.
struct SenkoLockScreenWidget: Widget {
    let voice: Bool
    init() { voice = false }
    init(voice: Bool) { self.voice = voice }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: voice ? "SenkoVoiceShortcut" : "SenkoChatShortcut", provider: SenkoLockScreenProvider()) { _ in
            SenkoLockScreenView(voice: voice)
        }
        .configurationDisplayName(voice ? "Speak to Senko" : "New chat")
        .description(voice ? "Open Senko to speak a request." : "Open a fresh Senko conversation.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

private struct SenkoLockScreenView: View {
    let voice: Bool
    @Environment(\.widgetFamily) private var family
    private var symbol: String { voice ? "mic" : "square.and.pencil" }
    private var title: String { voice ? "Speak to Senko" : "New chat" }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: symbol).font(.title2)
                }
            case .accessoryInline:
                Label(title, systemImage: symbol)
            default:
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.title2)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Senko").font(.headline)
                        Text(voice ? "Speak a request" : "Start a chat").font(.caption)
                    }
                }
            }
        }
        .containerBackground(.clear, for: .widget)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .widgetURL(voice ? SenkoWidgetLinkKey.voiceChatURL() : URL(string: "senko://action/new_chat"))
    }
}

struct SenkoArtifactsEntry: TimelineEntry {
    let date: Date
    let items: [SenkoArtifactWidgetItem]
}

private struct SenkoArtifactsProvider: TimelineProvider {
    func placeholder(in context: Context) -> SenkoArtifactsEntry {
        .init(date: .now, items: [.init(id: "sample", title: "Chess"), .init(id: "sample2", title: "Flappy Bird")])
    }
    func getSnapshot(in context: Context, completion: @escaping (SenkoArtifactsEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : .init(date: .now, items: SenkoArtifactWidgetStore.items))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<SenkoArtifactsEntry>) -> Void) {
        completion(Timeline(entries: [.init(date: .now, items: SenkoArtifactWidgetStore.items)], policy: .never))
    }
}

struct SenkoArtifactsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SenkoArtifactWidgetStore.kind, provider: SenkoArtifactsProvider()) { entry in
            SenkoWidgetFamilyReader { SenkoArtifactsWidgetView(entry: entry, family: $0) }
        }
        .configurationDisplayName("Artifacts")
        .description("Open your pinned Senko creations.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SenkoArtifactsWidgetView: View {
    let entry: SenkoArtifactsEntry
    let family: WidgetFamily
    @Environment(\.colorScheme) private var scheme
    private var palette: SenkoWidgetPalette { .init(scheme) }
    private var count: Int { family == .systemSmall ? 1 : family == .systemMedium ? 2 : 4 }
    private var items: [SenkoArtifactWidgetItem] { Array(entry.items.prefix(count)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SenkoWidgetHeader(title: "Artifacts")
            if items.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Spacer(minLength: 0)
                    Image(systemName: "pin").font(.title3).foregroundStyle(palette.ember).widgetAccentable().accessibilityHidden(true)
                    Text("Pin creations in Senko to see them here.").font(.footnote).foregroundStyle(palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        tile(items[0])
                        if items.count > 1 { tile(items[1]) }
                    }
                    if items.count > 2 {
                        HStack(spacing: 10) {
                            tile(items[2])
                            if items.count > 3 { tile(items[3]) }
                            else { Color.clear }
                        }
                    }
                }
            }
        }
        .foregroundStyle(palette.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .containerBackground(palette.paper, for: .widget)
        .widgetURL(family == .systemSmall ? items.first?.link ?? URL(string: "senko://artifacts") : URL(string: "senko://artifacts"))
    }
    private func tile(_ item: SenkoArtifactWidgetItem) -> some View {
        Link(destination: item.link) {
            VStack(alignment: .leading, spacing: 6) {
                GeometryReader { proxy in
                    if let file = SenkoArtifactWidgetStore.previewFile(item.id), let image = UIImage(contentsOfFile: file.path) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top).clipped()
                    } else {
                        ZStack {
                            palette.wash
                            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.title3).foregroundStyle(palette.ember)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: SenkoWidgetMetrics.corner, style: .continuous))
                // A light preview would otherwise run into the paper.
                .overlay(RoundedRectangle(cornerRadius: SenkoWidgetMetrics.corner, style: .continuous)
                    .strokeBorder(palette.rule, lineWidth: SenkoWidgetMetrics.hairline))
                Text(item.title).font(.system(.caption, weight: .medium)).foregroundStyle(palette.ink).lineLimit(1)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityLabel("Open \(item.title)")
    }
}
