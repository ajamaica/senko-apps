import XCTest
@testable import Senko

#if DEBUG
/// The debug Style gallery shows every token group and every component with an iOS entry.
final class StyleGalleryTests: XCTestCase {
    func testGalleryListsEveryToken() throws {
        let file = try SlidesSharedCases.json("shared/style/tokens.json")
        guard case .object(let colours) = file["color"], case .object(let types) = file["type"] else {
            return XCTFail("token groups missing")
        }
        XCTAssertEqual(StyleGalleryView.colourNames.count, Set(StyleGalleryView.colourNames).count)
        XCTAssertEqual(Set(StyleGalleryView.colourNames), Set(colours.keys))
        XCTAssertEqual(StyleGalleryView.typeRoles.count, Set(StyleGalleryView.typeRoles).count)
        XCTAssertEqual(Set(StyleGalleryView.typeRoles), Set(types.keys))
        // The expected order is the spec; the gallery renders one section per case of this same list.
        XCTAssertEqual(StyleGalleryView.componentNames, [
            "SenkoActionButton", "SenkoCircleButton", "SenkoCloseButton", "SenkoJoinedControl", "SenkoIconButton",
            "SenkoChip",
            "SenkoModeControl", "SenkoSegmented", "SenkoMenu", "SenkoSliderRow", "SenkoField", "SenkoSearchField",
            "SenkoSheetScaffold", "SenkoAdjustRuler", "senkoQuickEditBar", "SenkoDialog", "SenkoEmptyState", "SenkoSectionEmpty", "SenkoSectionHeader",
            "SenkoSpinner", "SenkoProgressBar", "SenkoBanner", "SenkoPassingNote", "SenkoBadge", "senkoCard",
            "SenkoChoiceRow", "SenkoRowGlyph", "SenkoMark", "SenkoEditorTitle", "SenkoActionTile", "SenkoToolDock", "SenkoToolStrip", "SenkoStageBar", "SenkoAskPill", "SenkoPanelHeader", "SenkoFindBar",
            "SenkoToolRow", "SenkoSettingsRow", "SideRail",
        ])
        XCTAssertEqual(StyleGalleryView.Component.allCases.map(\.rawValue), StyleGalleryView.componentNames)
    }

    /// The Office app shell's states, each drawn by one section.
    func testGalleryListsTheShellStates() {
        XCTAssertEqual(StyleGalleryView.shellStateNames,
                       ["editor-title-bar", "editor-title-line", "action-tile", "tool-dock",
                        "office-shell-phone", "office-shell-folded", "office-shell-wide"])
    }

    /// The Studio app shell's component and shell states, each found by its identifier in the gallery itself.
    @MainActor
    func testGalleryShowsTheStudioStates() async throws {
        XCTAssertEqual(StyleGalleryView.studioStateNames,
                       ["style-strip-fits", "style-strip-scrolls", "style-strip-action", "style-strip-column", "style-strip-rail",
                        "style-stagebar-bar", "style-stagebar-status", "style-panel-command", "style-panel-list",
                        "style-studio-compact-tools", "style-studio-compact-modes", "style-studio-folded-tools",
                        "style-studio-folded-modes", "style-studio-wide-tools", "style-studio-wide-modes"])
        let hosting = SlidesHosting()
        try await hosting.waitForScene()
        let window = hosting.host(StyleGalleryView(), width: 380, safeArea: false)
        for name in StyleGalleryView.studioStateNames {
            XCTAssertGreaterThan(hosting.element(name, in: window)?.accessibilityFrame.height ?? 0, 0, name)
        }
        await hosting.tearDown()
    }

    func testEveryColourAndRoleResolves() {
        for name in StyleGalleryView.colourNames { XCTAssertNotNil(StyleGalleryView.swatches[name], name) }
        for name in StyleGalleryView.typeRoles { XCTAssertNotNil(StyleGalleryView.roles[name], name) }
        XCTAssertEqual(Set(StyleGalleryView.swatches.keys), Set(StyleGalleryView.colourNames))
        XCTAssertEqual(Set(StyleGalleryView.roles.keys), Set(StyleGalleryView.typeRoles))
    }

    func testGalleryListsEveryNumberToken() throws {
        let file = try SlidesSharedCases.json("shared/style/tokens.json")
        func keys(_ group: String) throws -> Set<String> {
            guard case .object(let object) = file[group] else { throw XCTSkip("no \(group) group") }
            return Set(object.keys)
        }
        XCTAssertEqual(Set(StyleGalleryView.spaceNames), try keys("space"))
        // `settingsGroup` is an Android-only radius.
        XCTAssertEqual(Set(StyleGalleryView.radiusNames), try keys("radius").subtracting(["settingsGroup"]))
        XCTAssertEqual(Set(StyleGalleryView.borderNames), try keys("border"))
        XCTAssertEqual(Set(StyleGalleryView.iconNames), try keys("icon"))
        XCTAssertTrue(StyleGalleryView.iconNames.contains("rail"))
        for list in [StyleGalleryView.spaceNames, StyleGalleryView.radiusNames, StyleGalleryView.borderNames,
                     StyleGalleryView.iconNames, StyleGalleryView.controlNames, StyleGalleryView.motionNames] {
            XCTAssertEqual(list.count, Set(list).count)
        }
    }

    func testGalleryListsControlAndMotion() throws {
        let file = try SlidesSharedCases.json("shared/style/tokens.json")
        // Every control metric with an iOS value, by its path under `control`.
        var control: Set<String> = []
        func walk(_ prefix: String, _ value: DeckValue) {
            guard case .object(let fields) = value else { control.insert(prefix); return }
            if fields["ios"] != nil { control.insert(prefix); return }
            if fields["android"] != nil { return }   // Android-only
            for (k, v) in fields { walk(prefix.isEmpty ? k : "\(prefix).\(k)", v) }
        }
        walk("", file["control"])
        XCTAssertEqual(Set(StyleGalleryView.controlNames), control)
        guard case .object(let motion) = file["motion"] else { return XCTFail("no motion group") }
        // A row is a token or one value of a token group, written `press.scale`.
        XCTAssertEqual(Set(StyleGalleryView.motionNames.map { $0.split(separator: ".").first.map(String.init) ?? $0 }),
                       Set(motion.keys))
        for name in ["press.scale", "swap.scale", "rise", "stagger", "drag.resistance", "loop"] {
            XCTAssertTrue(StyleGalleryView.motionNames.contains(name), name)
        }
        // The token sections render one per case of this same list; Control and Motion follow the icon sizes.
        XCTAssertEqual(StyleGalleryView.tokenSectionNames,
                       ["colours", "type", "space", "radius", "icons", "control", "motion"])
        XCTAssertEqual(StyleGalleryView.TokenSection.allCases.map(\.rawValue), StyleGalleryView.tokenSectionNames)
    }

    func testGalleryListsEveryMicroAnimation() {
        // The gallery renders one row per case of this same list.
        XCTAssertEqual(StyleGalleryView.microAnimationNames, [
            "Press", "Icon toggle", "Check mark draws", "Confirm in place", "Glyph replace", "Count rolls", "Disclosure opens", "Row leaves",
            "Staggered entrance", "Settle",
        ])
    }
}
#endif
