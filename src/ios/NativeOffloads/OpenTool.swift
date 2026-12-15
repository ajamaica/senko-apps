import UIKit

/// `apple-open`: open URLs, URL schemes and Settings pages via UIApplication.
enum OpenTool {
    static let name = "apple-open"

    static let help = """
        apple-open - Open URLs, apps, and system settings

        USAGE:
          apple-open <url>
          apple-open settings[://page]

        ARGUMENTS:
          <url>            URL to open (http, https, tel, mailto, sms, app schemes)
          settings         Open iOS Settings app
          settings://wifi  Open specific settings page

        OPTIONS FOR EVERY COMMAND:
          --help, -h       Print this help and exit with status 0; runs nothing else
          --compact        Print the JSON on one line, not indented with sorted keys
          -q, --quiet      Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          apple-open "https://example.com"
          apple-open "tel:10086"
          apple-open "mailto:user@example.com"
          apple-open settings
          apple-open "maps://?q=coffee"

        """

    private static let settingsPages = [
        "wifi": "App-Prefs:root=WIFI",
        "bluetooth": "App-Prefs:root=Bluetooth",
        "notifications": "App-Prefs:root=NOTIFICATIONS_ID",
        "general": "App-Prefs:root=General",
        "display": "App-Prefs:root=DISPLAY",
        "sounds": "App-Prefs:root=Sounds",
        "battery": "App-Prefs:root=BATTERY_USAGE",
        "privacy": "App-Prefs:root=Privacy",
        "cellular": "App-Prefs:root=MOBILE_DATA_SETTINGS_ID",
    ]

    static func run(_ call: NativeToolCall) -> Int32 {
        if call.wantsHelp { return call.help(help) }
        // The URL sits where a subcommand would.
        guard let argument = call.subcommand else {
            return call.usage("open", "No URL specified. Use --help for usage.")
        }
        let resolved = resolveSettings(argument)
        guard let url = URL(string: resolved) else {
            return call.usage("open", "Invalid URL: \(argument)")
        }

        let opened = OpenedFlag()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { success in
                opened.value = success
                done.signal()
            }
        }
        _ = done.wait(timeout: .now() + 10)

        return call.ok("open", ["url": argument, "resolved_url": resolved, "opened": opened.value])
    }

    /// `settings` → this app's Settings page; `settings://<page>` → an
    /// `App-Prefs:` deep link (these vary by iOS version, so unknown pages pass through).
    private static func resolveSettings(_ input: String) -> String {
        if input == "settings" { return UIApplication.openSettingsURLString }
        let prefix = "settings://"
        guard input.hasPrefix(prefix) else { return input }
        let page = String(input.dropFirst(prefix.count))
        return settingsPages[page.lowercased()] ?? "App-Prefs:root=\(page)"
    }
}

private final class OpenedFlag: @unchecked Sendable {
    var value = false
}
