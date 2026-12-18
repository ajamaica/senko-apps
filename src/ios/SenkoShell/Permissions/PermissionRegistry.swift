import Foundation

extension OffloadPermissionManager {
    /// The rows the app uses: today's, plus Code's while `CodeFeature` is on.
    static let allCommands: [OffloadCommandInfo] = commands(code: CodeFeature.isEnabled)

    /// Every row, with Code's (`code`, right after Images) or without it, exactly today's list (pure, for tests).
    static func commands(code: Bool) -> [OffloadCommandInfo] {
        func device(_ name: String, _ label: String, _ category: OffloadCommandCategory = .privacy, visible: Bool = true) -> OffloadCommandInfo {
            OffloadCommandInfo(name: name, displayLabel: label,
                description: "", category: category, showInSettings: visible,
                descriptionTemplate: "Access device data and services for %@.")
        }
        func project(_ name: String, _ label: String) -> OffloadCommandInfo {
            OffloadCommandInfo(name: name, displayLabel: label,
                description: "", category: .privacy, showInSettings: true, defaultLevel: .askOnce, checkedAtDispatch: true,
                descriptionTemplate: "Create and edit %@ with this tool.")
        }
        // Build machines: on ("Allow", the default) the tool itself asks on a sheet for every change and every command
        // (`MachinesOffloadBridge`), so there is no "allow for this chat"; "Don't allow" turns the tool off.
        let machines = OffloadCommandInfo(name: "senko-machines", displayLabel: "Build machines",
            description: "", category: .privacy, showInSettings: true,
            descriptionTemplate: "Set up build machines and run commands on them. Senko asks before each one.")
        // Website scripts: a script Senko runs on a web page from a chat outside the Browser's own
        // (`BrowserTabPool.scriptPermission`). The Browser's chat asks on a card before every script whatever this says.
        let scripts = OffloadCommandInfo(name: BrowserActionGuard.scriptPermission, displayLabel: "Website scripts",
            description: "", category: .privacy, showInSettings: true, checkedAtDispatch: true,
            descriptionTemplate: "Run scripts on web pages from your chats. In the Browser, Senko asks before each one.")
        return [
            device("apple-healthkit", "Health"),
            device("apple-calendar", "Calendar"),
            device("apple-reminders", "Reminders"),
            device("apple-contacts", "Contacts"),
            device("apple-photos", "Photos"),
            device("apple-location", "Location"),
            device("apple-homekit", "Home"),
            device("apple-clipboard", "Clipboard"),
            project("senko-docs", "Documents"),
            project("senko-sheets", "Sheets"),
            project("senko-slides", "Slides"),
            project("senko-videos", "Videos"),
            project("senko-images", "Images"),
        ] + (code ? [project("senko-code", "Code (app name)"), machines] : []) + [
            scripts,
            device("apple-sensors", "Sensors"),
            device("apple-speak", "Text to Speech", .media, visible: false),
            device("apple-speech", "Speech", .media, visible: false),
            device("apple-player", "Music", .media, visible: false),
            device("apple-media", "Media", .media, visible: false),
            device("apple-device", "Device", .system, visible: false),
            device("apple-notification", "Notifications", .system, visible: false),
            device("apple-alarm", "Alarms", .system, visible: false),
            device("apple-open", "Open", .system, visible: false),
            device("apple-maps", "Map", .system, visible: false),
            device("apple-weather", "Weather", .system, visible: false),
            device("apple-nlp", "Text", .system, visible: false),
            device("apple-vision", "Images", .system, visible: false)
        ]
    }
}
