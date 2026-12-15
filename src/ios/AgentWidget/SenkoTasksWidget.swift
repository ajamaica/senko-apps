import SwiftUI
import WidgetKit

private struct SenkoTasksEntry: TimelineEntry {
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
            SenkoTasksWidgetView(entry: entry)
        }
        .configurationDisplayName("Senko")
        .description("Start a chat, speak a request, follow a conversation, or open your Home shortcuts.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct SenkoTasksWidgetView: View {
    let entry: SenkoTasksEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private let ember = Color(red: 0.70, green: 0.25, blue: 0.10)
    private var paper: Color { scheme == .dark ? Color(red: 0.13, green: 0.12, blue: 0.10) : Color(red: 0.97, green: 0.95, blue: 0.91) }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 20 : 12) {
            HStack(spacing: 8) {
                Image("SenkoMark").resizable().scaledToFit().frame(width: 26, height: 26).widgetAccentable()
                Text("senko").font(.system(.title3, design: .rounded, weight: .bold))
                Spacer(minLength: 0)
            }.accessibilityElement(children: .combine).accessibilityLabel("Senko")
            if family == .systemSmall {
                Spacer(minLength: 0)
                if let session = entry.session {
                    sessionCard(session)
                } else {
                    action("New chat", icon: "square.and.pencil", route: .newChat)
                    action("Speak", icon: "mic", route: .voiceChat)
                }
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 8) {
                        action("New chat", icon: "square.and.pencil", route: .newChat)
                        action("Speak", icon: "mic", route: .voiceChat)
                    }.frame(maxWidth: .infinity)
                    if family == .systemMedium {
                        VStack(alignment: .leading, spacing: 6) {
                            if let session = entry.session { sessionCard(session) }
                            taskList(limit: entry.session == nil ? 4 : 2)
                        }.frame(maxWidth: .infinity)
                    }
                }
                if family == .systemLarge {
                    if let session = entry.session { sessionCard(session) }
                    taskList(limit: 4)
                }
            }
        }
        .foregroundStyle(.primary)
        .containerBackground(paper, for: .widget)
        .widgetURL(URL(string: entry.session.map { "senko://sessions/\($0.id)" } ?? "senko://action/new_chat"))
    }

    private func action(_ title: String, icon: String, route: SenkoWidgetRoute) -> some View {
        Button(intent: OpenSenkoWidgetIntent(route)) {
            Label(title, systemImage: icon)
                .font(.system(.subheadline, weight: .semibold))
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .padding(.horizontal, 10)
                .background(ember.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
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
                        .font(.caption).foregroundStyle(.secondary)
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
                        .frame(width: 30, height: 30)
                        .background(ember.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Stop task in \(session.title)")
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(ember.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }

    private func taskList(limit: Int) -> some View {
        VStack(alignment: .leading, spacing: family == .systemLarge ? 10 : 3) {
            if entry.tasks.isEmpty {
                Text("Pin tasks in Senko Home")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity)
            }
            ForEach(entry.tasks.prefix(limit)) { task in
                Button(intent: OpenSenkoWidgetIntent(.task(task.id))) {
                    Label(task.title, systemImage: task.icon)
                        .font(.system(family == .systemLarge ? .body : .caption, weight: .medium))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: family == .systemLarge ? 38 : 23, alignment: .leading)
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

private struct SenkoArtifactsEntry: TimelineEntry {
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
            SenkoArtifactsWidgetView(entry: entry)
        }
        .configurationDisplayName("Artifacts")
        .description("Open your pinned Senko creations.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct SenkoArtifactsWidgetView: View {
    let entry: SenkoArtifactsEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var scheme
    private var ember: Color { scheme == .dark ? Color(red: 1, green: 0.67, blue: 0.49) : Color(red: 0.70, green: 0.25, blue: 0.10) }
    private var count: Int { family == .systemSmall ? 1 : family == .systemMedium ? 2 : 4 }
    private var items: [SenkoArtifactWidgetItem] { Array(entry.items.prefix(count)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image("SenkoMark").resizable().scaledToFit().frame(width: 26, height: 26).widgetAccentable()
                Text("Artifacts").font(.system(.headline, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
            }
            if items.isEmpty {
                Text("Pin creations in Senko to see them here.").font(.subheadline).foregroundStyle(.secondary).frame(maxHeight: .infinity)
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
        .containerBackground(scheme == .dark ? Color(red: 0.13, green: 0.12, blue: 0.10) : Color(red: 0.97, green: 0.95, blue: 0.91), for: .widget)
        .widgetURL(family == .systemSmall ? items.first?.link ?? URL(string: "senko://artifacts") : URL(string: "senko://artifacts"))
    }
    private func tile(_ item: SenkoArtifactWidgetItem) -> some View {
        Link(destination: item.link) {
            VStack(alignment: .leading, spacing: 5) {
                GeometryReader { proxy in
                    if let file = SenkoArtifactWidgetStore.previewFile(item.id), let image = UIImage(contentsOfFile: file.path) {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top).clipped()
                    } else {
                        ZStack {
                            ember.opacity(0.10)
                            Image(systemName: "chevron.left.forwardslash.chevron.right").font(.title2).foregroundStyle(ember)
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 12))
                Text(item.title).font(.system(.caption, weight: .medium)).lineLimit(1)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.accessibilityLabel("Open \(item.title)")
    }
}
