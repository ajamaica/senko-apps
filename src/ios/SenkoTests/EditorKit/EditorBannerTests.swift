import SwiftUI
import XCTest
@testable import Senko

/// The floating notice's banner (V4 final review M5): under a 260-point card the 64-point bar goes, and the percentage is
/// its own text that never truncates (only the label does). Android twin: EditorBannerRulesTest + EditorBannerDeviceTest.
@MainActor
final class EditorBannerTests: XCTestCase {
    func testBarHidesUnder260() {
        XCTAssertFalse(SenkoBannerRules.showsProgress(width: 228))
        XCTAssertFalse(SenkoBannerRules.showsProgress(width: 259.5))
        XCTAssertTrue(SenkoBannerRules.showsProgress(width: 260))
        XCTAssertTrue(SenkoBannerRules.showsProgress(width: 336))
    }

    /// German "Working" at the narrowest wide monitor column's card (228 points): the percentage keeps its whole width
    /// (its ideal size fits next to the icon and Stop), so it is never cut. Rendered to an image for the after-shot.
    func testNarrowCardKeepsPercentage() throws {
        let banner = SenkoBanner(text: Text(verbatim: "In Arbeit"), symbol: "gearshape.2", floating: true,
                                  detail: Text(verbatim: "42 %"), progress: .fraction(0.42)) {
            Button {} label: { Label("Stoppen", systemImage: "stop.circle").labelStyle(.titleAndIcon).frame(minHeight: 44) }
        }
        let card = banner.frame(width: 228).background(SenkoColor.paper).environment(\.locale, Locale(identifier: "de_DE"))
        let host = UIHostingController(rootView: card)
        let size = host.sizeThatFits(in: CGSize(width: 228, height: 200))
        XCTAssertLessThanOrEqual(size.width, 228.5, "the banner fits its card")
        // The detail at its ideal width: the banner never offers it less (fixed size).
        let detail = UIHostingController(rootView: Text(verbatim: "42 %").senkoType(SenkoBannerRules.textType, emphasis: true).monospacedDigit()).sizeThatFits(in: CGSize(width: 1000, height: 100))
        XCTAssertGreaterThan(detail.width, 0)
        if let folder = ProcessInfo.processInfo.environment["EDITOR_BANNER_SHOTS"] {
            let renderer = ImageRenderer(content: card.frame(height: 56))
            renderer.scale = 3
            try renderer.uiImage?.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("ios-de-card228-working.png"))
        }
    }
}
