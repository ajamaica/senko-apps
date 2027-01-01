import Foundation
import ImageIO
import UniformTypeIdentifiers
import WidgetKit

struct SenkoHomeTask: Identifiable {
    let id: String
    let category: String
    let title: String
    let icon: String
    let prompt: String
    let hint: String
    static let all: [Self] = [
        .init(id: "flappy", category: String(localized: "Games"), title: String(localized: "Build a Flappy-style game"), icon: "gamecontroller", prompt: "Build a playable Flappy Bird-style HTML game with original visuals, tap and keyboard controls, score, and restart. Save it in this chat workspace and open it in Senko's browser.", hint: String(localized: "Play in Senko’s browser")),
        .init(id: "chess", category: String(localized: "Games"), title: String(localized: "Build chess"), icon: "gamecontroller", prompt: "Build a playable local two-player chess game in HTML with legal moves, turn indicators, check and checkmate detection, promotion, and restart. Save it in this chat workspace and open it in Senko's browser.", hint: String(localized: "Play in Senko’s browser")),
        .init(id: "event", category: String(localized: "Calendar"), title: String(localized: "Add an event"), icon: "calendar", prompt: "Add an event to my calendar. Ask me for the title, date, time, and time zone before creating it.", hint: String(localized: "Calendar access")),
        .init(id: "contacts", category: String(localized: "Contacts"), title: String(localized: "Find a contact"), icon: "person.crop.circle", prompt: "Find a contact on my phone. Ask who I am looking for before searching.", hint: String(localized: "Contacts access")),
        .init(id: "agenda", category: String(localized: "Calendar"), title: String(localized: "Check my schedule"), icon: "calendar", prompt: "Show my upcoming calendar events for today.", hint: String(localized: "Calendar access")),
        .init(id: "reminder", category: String(localized: "Reminders"), title: String(localized: "Set a reminder"), icon: "bell", prompt: "Schedule a reminder notification. Ask me what to remember and when.", hint: String(localized: "Notification access")),
        .init(id: "location", category: String(localized: "Places"), title: String(localized: "Find my location"), icon: "location", prompt: "Find my current location and explain where I am.", hint: String(localized: "Location access")),
        .init(id: "weather", category: String(localized: "Places"), title: String(localized: "Check the weather"), icon: "cloud.sun", prompt: "Check the weather at my location.", hint: String(localized: "Location access or a city")),
        .init(id: "research", category: String(localized: "Research"), title: String(localized: "Research a topic"), icon: "magnifyingglass", prompt: "Help me research a topic on the web. Ask what I want to learn, then include source links.", hint: String(localized: "Internet required")),
        .init(id: "web", category: String(localized: "Research"), title: String(localized: "Summarize a link"), icon: "globe", prompt: "Ask me for a web link, then summarize the page and include its source.", hint: String(localized: "Internet required")),
        .init(id: "files", category: String(localized: "Files"), title: String(localized: "Organize files"), icon: "folder", prompt: "Help organize files I share with you. Ask me to attach them, propose names and folders, and confirm before changing anything.", hint: String(localized: "Attach files in chat")),
        .init(id: "document", category: String(localized: "Files"), title: String(localized: "Summarize a document"), icon: "doc.text", prompt: "Ask me to attach a document, then summarize it and highlight important dates and actions.", hint: String(localized: "Attach a document in chat")),
        .init(id: "compare", category: String(localized: "Files"), title: String(localized: "Compare two files"), icon: "doc.on.doc", prompt: "Ask me to attach two text files, then explain the differences.", hint: String(localized: "Attach two files in chat")),
        .init(id: "csv", category: String(localized: "Files"), title: String(localized: "Check a spreadsheet"), icon: "tablecells", prompt: "Ask me to attach a CSV, then check for missing values and duplicate rows. Do not modify the original.", hint: String(localized: "Attach a CSV in chat")),
        .init(id: "rewrite", category: String(localized: "Text"), title: String(localized: "Rewrite a message"), icon: "pencil", prompt: "Ask me for a message and the tone I want, then prepare a revised draft.", hint: String(localized: "Paste text in chat")),
        .init(id: "translate", category: String(localized: "Text"), title: String(localized: "Translate text"), icon: "character.bubble", prompt: "Ask me for the text and target language, then translate it.", hint: String(localized: "Paste text in chat")),
        .init(id: "clipboard", category: String(localized: "Clipboard"), title: String(localized: "Summarize copied text"), icon: "doc.on.clipboard", prompt: "Read the text on my clipboard and summarize it.", hint: String(localized: "Clipboard access")),
        .init(id: "alarm", category: String(localized: "Alarms"), title: String(localized: "Set an alarm"), icon: "alarm", prompt: "Help me set an alarm. Ask me for the time and days first.", hint: String(localized: "Alarm access")),
        .init(id: "device", category: String(localized: "Device"), title: String(localized: "Check my device"), icon: "iphone", prompt: "Check available device information, including battery and storage if supported.", hint: String(localized: "Device tools")),
        .init(id: "json", category: String(localized: "Developer tools"), title: String(localized: "Validate JSON"), icon: "curlybraces", prompt: "Ask me to share JSON, validate it, and explain any errors.", hint: String(localized: "Paste text or attach a file")),
        .init(id: "workflow", category: String(localized: "Automations"), title: String(localized: "Create a workflow"), icon: "arrow.triangle.branch", prompt: "Help me create a repeatable workflow using the tools available on this device. Ask me for the steps and explain what can be automated before making changes.", hint: String(localized: "Available device tools")),
        .init(id: "home", category: String(localized: "Smart home"), title: String(localized: "Control my lights"), icon: "lightbulb", prompt: "Use HomeKit to show available lights. Ask which lights to change and how before changing them.", hint: String(localized: "Requires an Apple Home")),
        .init(id: "scene", category: String(localized: "Smart home"), title: String(localized: "Run a home scene"), icon: "house", prompt: "Use HomeKit to list my scenes, then ask which one to run before activating it.", hint: String(localized: "Requires an Apple Home")),
    ]
    /// The person's own tasks first, then the built-in ones. Use this to resolve a pinned or routed ID.
    static var available: [Self] { SenkoCustomTasks.load().map(\.task) + all }
    /// What Home shows before the person pins anything. The widget and the Watch use the same.
    static let defaultPins = "event,contacts"
    static func pinned(_ value: String) -> [Self] {
        let tasks = available
        var seen = Set<String>()
        return value.split(separator: ",").compactMap { id in
            guard seen.insert(String(id)).inserted else { return nil }
            return tasks.first { $0.id == id }
        }.prefix(4).map { $0 }
    }
}

/// A task the person wrote themselves. Kept on this device only, in the app group so the widget, quick actions and
/// Watch can show a pinned one. Starting it opens an editable draft, like the built-in tasks.
struct SenkoCustomTask: Codable, Identifiable, Equatable {
    static let idPrefix = "custom-"
    static let titleLimit = 60
    static let promptLimit = 2000
    /// Line icons offered in the editor. Plain SF Symbols, so the widget and Watch can draw them too.
    static let icons = ["text.bubble", "star", "heart", "bolt", "book", "cart", "fork.knife", "figure.walk",
                        "airplane", "music.note", "paintbrush", "briefcase", "graduationcap", "leaf", "pawprint", "wrench.and.screwdriver"]
    /// Spoken names for the editor's icon choices.
    static func iconName(_ symbol: String) -> String {
        switch symbol {
        case "star": String(localized: "Star")
        case "heart": String(localized: "Heart")
        case "bolt": String(localized: "Energy")
        case "book": String(localized: "Book")
        case "cart": String(localized: "Shopping")
        case "fork.knife": String(localized: "Food")
        case "figure.walk": String(localized: "Walking")
        case "airplane": String(localized: "Travel")
        case "music.note": String(localized: "Music")
        case "paintbrush": String(localized: "Art")
        case "briefcase": String(localized: "Work")
        case "graduationcap": String(localized: "Study")
        case "leaf": String(localized: "Nature")
        case "pawprint": String(localized: "Pets")
        case "wrench.and.screwdriver": String(localized: "Tools")
        default: String(localized: "Message")
        }
    }

    var id: String
    var title: String
    var prompt: String
    var icon: String

    init(id: String = Self.idPrefix + UUID().uuidString.lowercased(), title: String, prompt: String, icon: String) {
        self.id = id
        self.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.titleLimit))
        self.prompt = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.promptLimit))
        self.icon = Self.icons.contains(icon) ? icon : Self.icons[0]
    }

    var task: SenkoHomeTask {
        .init(id: id, category: String(localized: "My tasks"), title: title, icon: icon, prompt: prompt,
              hint: String(localized: "Your task"))
    }
}

enum SenkoCustomTasks {
    static let key = "customHomeTasksV1"
    static let limit = 50
    static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.usesenko.app") }

    static func load(from defaults: UserDefaults? = defaults) -> [SenkoCustomTask] {
        decode(defaults?.data(forKey: key))
    }
    static func decode(_ data: Data?) -> [SenkoCustomTask] {
        guard let data, let tasks = try? JSONDecoder().decode([SenkoCustomTask].self, from: data) else { return [] }
        return tasks.filter { $0.id.hasPrefix(SenkoCustomTask.idPrefix) && !$0.title.isEmpty && !$0.prompt.isEmpty }
    }
    /// Adds the task, or replaces the one with the same ID. Returns false when the list is full.
    @discardableResult
    static func save(_ task: SenkoCustomTask, in defaults: UserDefaults? = defaults) -> Bool {
        var tasks = load(from: defaults)
        if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = task }
        else if tasks.count < limit { tasks.insert(task, at: 0) }
        else { return false }
        store(tasks, in: defaults)
        return true
    }
    static func delete(_ id: String, in defaults: UserDefaults? = defaults) {
        store(load(from: defaults).filter { $0.id != id }, in: defaults)
    }
    private static func store(_ tasks: [SenkoCustomTask], in defaults: UserDefaults?) {
        defaults?.set(try? JSONEncoder().encode(tasks), forKey: key)
        WidgetCenter.shared.reloadTimelines(ofKind: SenkoWidgetStore.kind)
    }
}


/// Only public task IDs cross into the extension here; `SenkoWidgetSessionStore` adds titles of
/// unlocked chats for the widget's conversation picker. Chat content and credentials stay in the app.
enum SenkoWidgetStore {
    static let kind = "SenkoTasks"
    static let defaults = UserDefaults(suiteName: "group.com.usesenko.app")
    static var pins: String { defaults?.string(forKey: "widgetHomeTaskPinsV1") ?? SenkoHomeTask.defaultPins }
    static func sync(_ pins: String) {
        guard defaults?.string(forKey: "widgetHomeTaskPinsV1") != pins || defaults?.integer(forKey: "widgetVisualVersion") != 2 else { return }
        defaults?.set(2, forKey: "widgetVisualVersion")
        defaults?.set(pins, forKey: "widgetHomeTaskPinsV1")
        WidgetCenter.shared.reloadTimelines(ofKind: kind)
    }
}

/// Small, non-executable projection shared with the widget extension.
struct SenkoArtifactWidgetItem: Codable, Identifiable {
    let id: String
    let title: String
    var link: URL { URL(string: "senko://artifacts?id=\(id)")! }
}

enum SenkoArtifactWidgetStore {
    static let kind = "SenkoArtifacts"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.usesenko.app") }
    static var items: [SenkoArtifactWidgetItem] {
        defaults?.data(forKey: "artifactWidgetItemsV1").flatMap { try? JSONDecoder().decode([SenkoArtifactWidgetItem].self, from: $0) } ?? []
    }
    /// Writes the widget's items, and draws the widget again when they changed.
    static func sync(_ items: [SenkoArtifactWidgetItem]) {
        guard let data = try? JSONEncoder().encode(items), defaults?.data(forKey: "artifactWidgetItemsV1") != data else { return }
        defaults?.set(data, forKey: "artifactWidgetItemsV1")
        reload()
    }
    /// Draws the widget again: its items changed, or one of their previews did.
    static func reload() { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    static func previewFile(_ id: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.usesenko.app")?
            .appendingPathComponent("ArtifactPreviews", isDirectory: true).appendingPathComponent(id + ".jpg")
    }

    /// A preview's width in pixels, at most. WidgetKit will not draw a widget that holds an image much larger than the
    /// widget (it keeps the widget's last picture), and a page's snapshot is the screen's size, so a preview is kept,
    /// and read, as the top of the page at this width.
    static let previewSide = 600

    /// The preview a widget draws for `id`; nil while the creation has none.
    static func previewImage(_ id: String) -> CGImage? { previewFile(id).flatMap(previewImage(at:)) }

    /// A preview file of any size, as a widget may draw it.
    static func previewImage(at file: URL) -> CGImage? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(fitted)
    }

    /// A page's snapshot (an encoded image) as the preview file keeps it.
    static func previewData(_ snapshot: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(snapshot as CFData, nil), let image = fitted(source) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The top of the page: `previewSide` pixels wide at most, and no taller than it is wide.
    private static func fitted(_ source: CGImageSource) -> CGImage? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { return nil }
        // ImageIO bounds the longer side, so a tall page gets the bound that leaves its width at `previewSide`
        // (four widths at most: the rest of a longer page is cut off below anyway).
        let longest = height > width ? min((previewSide * height + width - 1) / width, previewSide * 4) : previewSide
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        guard let scaled = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return scaled.height > scaled.width ? scaled.cropping(to: CGRect(x: 0, y: 0, width: scaled.width, height: scaled.width)) : scaled
    }
}
