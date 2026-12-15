import CoreGraphics
import UIKit
import XCTest

/// Phase 6 Task 7 Step 1: the chat composer's pixels before and after its visual pieces moved into
/// `ChatComposerParts.swift`. The baselines are in the repo, next to this file, in `Baselines/ChatComposer/`,
/// one set per device model, screen scale and OS major version (`<model>-<scale>x-iOS<major>-<state>.png`), as
/// pixels differ between them. With `SENKO_COMPOSER_BASELINE=record` in the runner's environment
/// (`TEST_RUNNER_SENKO_COMPOSER_BASELINE=record` through xcodebuild), it writes this configuration's four crops
/// there (commit them); otherwise it compares against them. A configuration with no baseline skips, saying
/// which; a mismatch fails. Runs on the iPhone simulator, in English and light mode. The crops are the
/// composer's frame only.
final class ChatComposerBaselineUITests: XCTestCase {
    /// At most this share of the pixels may differ (the caret's blink, anti-aliasing).
    static let tolerance = 0.005
    /// Per channel, out of 255.
    static let channelTolerance = 8

    /// `Baselines/ChatComposer/` beside this file in the checkout (the simulator reads and writes host paths).
    private var directory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Baselines/ChatComposer")
    }

    /// The configuration a baseline is for: the device model, its screen scale and the OS major version,
    /// such as `iPhone18,1-3x-iOS27`.
    static var configuration: String {
        let environment = ProcessInfo.processInfo.environment
        var model = environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        if model.isEmpty {
            var info = utsname()
            uname(&info)
            model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        let scale = Int(XCUIScreen.main.screenshot().image.scale.rounded())
        let major = UIDevice.current.systemVersion.split(separator: ".").first.map(String.init) ?? "0"
        return "\(model)-\(scale)x-iOS\(major)"
    }

    private func baseline(_ name: String) -> URL {
        directory.appendingPathComponent("\(Self.configuration)-\(name).png")
    }

    private var recording: Bool { ProcessInfo.processInfo.environment["SENKO_COMPOSER_BASELINE"] == "record" }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testTheChatComposerLooksAsBefore() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else { throw XCTSkip("The baseline is the iPhone's.") }
        if !recording, !FileManager.default.fileExists(atPath: baseline("empty").path) {
            throw XCTSkip("No chat composer baseline for \(Self.configuration) in \(directory.path). Record one on this "
                          + "configuration with TEST_RUNNER_SENKO_COMPOSER_BASELINE=record (on a chat known to look right) "
                          + "and commit it.")
        }
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(en)", "-AppleLocale", "en_US", "-launchScreen", "3",
                                "-permissionWelcomeCompletedV2", "YES", "-AppleInterfaceStyle", "Light"]
        addUIInterruptionMonitor(withDescription: "Permissions") { alert in
            for title in ["Allow Paste", "Allow", "OK"] where alert.buttons[title].exists {
                alert.buttons[title].tap()
                return true
            }
            return false
        }
        app.launch()
        let start = app.buttons["Start task"]
        XCTAssertTrue(start.waitForExistence(timeout: 30))
        start.tap()
        let field = app.textViews.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let attach = app.buttons["chat.composer.attach"]
        XCTAssertTrue(attach.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["chat.composer.mic"].exists)
        XCTAssertTrue(app.buttons["chat.composer.send"].exists)

        // 1. A new chat, empty.
        try check("empty", app)

        // 2. "Hello" typed (the keyboard up).
        field.tap()
        field.typeText("Hello")
        try check("typed", app)

        // 3. One photo attached, pasted through the composer's own Paste.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5))
        UIPasteboard.general.image = Self.testImage()
        field.press(forDuration: 1.0)
        let paste = app.menuItems["Paste"]
        XCTAssertTrue(paste.waitForExistence(timeout: 5), app.debugDescription)
        paste.tap()
        let allow = app.buttons["Allow Paste"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        // The chip's thumbnail loads off the main thread: wait until the test image's blue is drawn.
        XCTAssertTrue(waitFor(timeout: 10) { (try? Self.count(Self.testBlue, in: self.crop(app))) ?? 0 > 2_000 },
                      "the photo's thumbnail shows")
        try check("photo", app)

        // 4. Voice mode (Switch to text input visible), the photo still attached.
        app.buttons["chat.composer.mic"].tap()
        XCTAssertTrue(app.buttons["Switch to text input"].waitForExistence(timeout: 10))
        try check("voice", app)
    }

    // MARK: Capture and compare

    /// Turns the run loop until `condition` holds or `timeout` passes; true when it held.
    @MainActor
    private func waitFor(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// The band the composer is searched in: from the + button's leading edge to the trailing circle's, 12 pt
    /// outside each (the row's padding), down to 10 pt below the row, and up to 260 pt above that.
    @MainActor
    private func band(_ app: XCUIApplication) -> CGRect {
        let attach = app.buttons["chat.composer.attach"].frame
        let trailing = [app.buttons["chat.composer.send"], app.buttons["chat.composer.stop"], app.buttons["chat.composer.mic"]]
            .filter { $0.exists }.map { $0.frame.maxX }.max() ?? attach.maxX
        let bottom = attach.maxY + 10
        return CGRect(x: attach.minX - 12, y: bottom - 260, width: trailing + 12 - (attach.minX - 12), height: 260)
    }

    /// The composer's frame only: the band's bottom part, from the surface's top edge. The edge is where, in the
    /// column 6 pt inside the trailing side (clear of every control), the pixels first leave the flat page colour
    /// at the band's top; 2 pt above it keeps the rim.
    @MainActor
    private func crop(_ app: XCUIApplication) throws -> CGImage {
        let shot = app.screenshot().image
        let cg = try XCTUnwrap(shot.cgImage)
        let scale = CGFloat(cg.width) / shot.size.width
        let rect = band(app)
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        let whole = try XCTUnwrap(cg.cropping(to: pixels))
        let top = Self.surfaceTop(whole, column: whole.width - Int(6 * scale), margin: Int(2 * scale))
        return try XCTUnwrap(whole.cropping(to: CGRect(x: 0, y: top, width: whole.width, height: whole.height - top)))
    }

    /// The first row (from the top) where `column` differs from its top pixel by 2 or more in a channel, less
    /// `margin`; 0 when it never does.
    static func surfaceTop(_ image: CGImage, column: Int, margin: Int) -> Int {
        let pixels = rgba(image)
        let x = max(0, min(image.width - 1, column))
        func color(_ y: Int) -> [Int] { (0..<3).map { Int(pixels[(y * image.width + x) * 4 + $0]) } }
        let page = color(0)
        for y in 1..<image.height where zip(color(y), page).contains(where: { abs($0 - $1) >= 2 }) {
            return max(0, y - margin)
        }
        return 0
    }

    /// The test image's blue band.
    static let testBlue: (Int, Int, Int) = (51, 128, 204)

    /// How many pixels of `image` are within 24 per channel of `color`.
    static func count(_ color: (Int, Int, Int), in image: CGImage) -> Int {
        let pixels = rgba(image)
        var found = 0
        for pixel in stride(from: 0, to: pixels.count, by: 4)
        where abs(Int(pixels[pixel]) - color.0) <= 24 && abs(Int(pixels[pixel + 1]) - color.1) <= 24 && abs(Int(pixels[pixel + 2]) - color.2) <= 24 {
            found += 1
        }
        return found
    }

    @MainActor
    private func check(_ name: String, _ app: XCUIApplication) throws {
        // Settled: two crops a quarter second apart match (a panel finishing its entrance, a thumbnail landing).
        var image = try crop(app)
        let settled = waitFor(timeout: 10) {
            guard let next = try? crop(app) else { return false }
            defer { image = next }
            return next.width == image.width && next.height == image.height && Self.compare(image, next).0 <= Self.tolerance / 2
        }
        XCTAssertTrue(settled, "\(name): the composer settles within 10 s")
        let url = baseline(name)
        let png = try XCTUnwrap(UIImage(cgImage: image).pngData())
        attach(png, "\(name)-after")
        // SENKO_COMPOSER_AFTER_DIR (host path): also keep the crops as files, for the report.
        if let after = ProcessInfo.processInfo.environment["SENKO_COMPOSER_AFTER_DIR"] {
            try? png.write(to: URL(fileURLWithPath: after).appendingPathComponent("\(name).png"))
        }
        if recording {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try png.write(to: url)
            return
        }
        let baseline = try XCTUnwrap(UIImage(contentsOfFile: url.path)?.cgImage, "no baseline \(url.path)")
        guard baseline.width == image.width, baseline.height == image.height else {
            attach(try Data(contentsOf: url), "\(name)-before")
            XCTFail("\(name): the composer is \(image.width)×\(image.height) px, it was \(baseline.width)×\(baseline.height)")
            return
        }
        let (share, diff) = Self.compare(baseline, image)
        if share > Self.tolerance {
            attach(try Data(contentsOf: url), "\(name)-before")
            if let diff, let data = UIImage(cgImage: diff).pngData() { attach(data, "\(name)-diff") }
            XCTFail("\(name): \(String(format: "%.3f", share * 100))% of the composer's pixels differ (at most \(Self.tolerance * 100)%)")
        }
    }

    @MainActor
    private func attach(_ png: Data, _ name: String) {
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static func rgba(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    /// The share of pixels where some channel differs by more than `channelTolerance`, and a diff image
    /// (differing pixels red over a faded copy of the new one).
    static func compare(_ a: CGImage, _ b: CGImage) -> (Double, CGImage?) {
        let left = rgba(a), right = rgba(b)
        var out = [UInt8](repeating: 0, count: left.count)
        var differing = 0
        for pixel in stride(from: 0, to: left.count, by: 4) {
            var differs = false
            for channel in 0..<3 where abs(Int(left[pixel + channel]) - Int(right[pixel + channel])) > channelTolerance {
                differs = true
            }
            if differs {
                differing += 1
                out[pixel] = 255; out[pixel + 1] = 0; out[pixel + 2] = 0; out[pixel + 3] = 255
            } else {
                for channel in 0..<3 { out[pixel + channel] = UInt8(155 + Int(right[pixel + channel]) * 100 / 255) }
                out[pixel + 3] = 255
            }
        }
        let context = CGContext(data: &out, width: a.width, height: a.height, bitsPerComponent: 8, bytesPerRow: a.width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return (Double(differing) / Double(max(1, a.width * a.height)), context?.makeImage())
    }

    /// A 300 × 200 picture with flat bands, so its thumbnail is the same on every run.
    static func testImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200), format: format).image { context in
            UIColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            UIColor(red: 0.95, green: 0.6, blue: 0.2, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 100, width: 300, height: 100))
        }
    }
}
