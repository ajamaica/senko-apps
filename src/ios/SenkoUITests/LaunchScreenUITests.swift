import XCTest

/// Where the app opens for each Launch Session setting (Auto, Last Session,
/// New Chat, Home), recorded before the ContentView PR CV5a rewrite and
/// compared after it. The `--uitest-history` fixtures make "History test
/// Gamma" the newest chat, updated moments ago.
@MainActor
final class LaunchScreenUITests: XCTestCase {
    private func launch(_ setting: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "\(setting)",
                                "-permissionWelcomeCompletedV2", "YES", "-cloudSync.v2.enabled", "NO", "--uitest-history",
                                // terminate() between launches counts as a foreground crash; two of
                                // those would trip crash-loop recovery and skip the setting.
                                "-crashLoop_triggered", "NO"]
        app.launch()
        return app
    }

    /// What is on screen once launch has settled: home's history button, a
    /// navigation back button (a pushed chat), the navigation bars, and the
    /// first text input's placeholder.
    private func screen(_ app: XCUIApplication) -> String {
        _ = app.buttons["Open history"].waitForExistence(timeout: 30)
        sleep(4)
        let home = app.buttons["Open history"]
        let back = app.backButton
        let bars = app.navigationBars.allElementsBoundByIndex.filter { $0.exists }.map { $0.identifier }
        let input = app.textViews.firstMatch.exists ? (app.textViews.firstMatch.placeholderValue ?? "?") : "none"
        return "home=\(home.exists && home.isHittable) back=\(back.exists && back.isHittable) bars=\(bars) input=\(input)"
    }

    func testEachLaunchSetting() throws {
        var lines: [String] = []
        for setting in [0, 1, 2, 3, 7] {
            let app = launch(setting)
            lines.append("launchScreen=\(setting): \(screen(app))")
            app.terminate()
        }
        XCTAssertEqual(lines.joined(separator: "\n"), Self.golden)
    }

    static let golden = """
        launchScreen=0: home=true back=false bars=[] input=none
        launchScreen=1: home=false back=true bars=["_TtGC7SwiftUI32NavigationStackHosting"] input=
        launchScreen=2: home=false back=true bars=["_TtGC7SwiftUI32NavigationStackHosting"] input=
        launchScreen=3: home=true back=false bars=[] input=none
        launchScreen=7: home=true back=false bars=[] input=none
        """
}
