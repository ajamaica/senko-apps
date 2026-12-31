import SwiftUI
import UIKit
import XCTest
@testable import Senko

/// The Style 1.0 components: metrics at default and largest text size, the old names, and right-to-left order.
@MainActor
final class StyleComponentTests: XCTestCase {
    /// The size `view` asks for, hosted in a controller, with `width` offered (nil = as wide as it wants).
    private func fit<V: View>(_ view: V, width: CGFloat? = nil, size: DynamicTypeSize? = nil) -> CGSize {
        let root = view.environment(\.dynamicTypeSize, size ?? .large)
        let controller = UIHostingController(rootView: root)
        let target = CGSize(width: width ?? UIView.layoutFittingExpandedSize.width, height: UIView.layoutFittingExpandedSize.height)
        return controller.sizeThatFits(in: target)
    }

    /// The frame of the anchor `key` carries, with `view` hosted in a window.
    private func frame<V: View, K: PreferenceKey>(of key: K.Type, in view: V, width: CGFloat = 320) -> CGRect where K.Value == Anchor<CGRect>? {
        var result: CGRect = .zero
        let probe = view.frame(width: width)
            .overlayPreferenceValue(key) { anchor in
                GeometryReader { proxy in
                    Color.clear.onAppear { if let anchor { result = proxy[anchor] } }
                }
            }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 400))
        let controller = UIHostingController(rootView: probe)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return result
    }

    /// Whether anything in `view` draws the press pattern.
    private func drawsPress<V: View>(_ view: V) -> Bool { isSet(SenkoPressAppliedKey.self, by: view) }

    /// Whether anything in `view` sets the flag `key`.
    private func isSet<V: View, K: PreferenceKey>(_ key: K.Type, by view: V) -> Bool where K.Value == Bool {
        var applied = false
        let probe = view.frame(width: 320).onPreferenceChange(key) { applied = $0 }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let controller = UIHostingController(rootView: probe)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return applied
    }

    func testPressPatternIsOnEveryButtonTheSpecNames() {
        func button() -> some View { Button {} label: { Label("Save", systemImage: "checkmark") } }
        XCTAssertTrue(drawsPress(button().buttonStyle(.senko(.primary))), "primary")
        XCTAssertTrue(drawsPress(button().buttonStyle(.senko(.secondary))), "secondary")
        XCTAssertTrue(drawsPress(button().buttonStyle(.senko(.destructive))), "destructive")
        XCTAssertTrue(drawsPress(SenkoCircleButton("plus", label: "Add") {}), "circle")
        XCTAssertTrue(drawsPress(SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) {}), "filled circle")
        XCTAssertTrue(drawsPress(SenkoCloseButton {}), "close")
        XCTAssertTrue(drawsPress(SenkoChip("Add an event", systemImage: "calendar", isSelected: false) {}), "icon chip")
        XCTAssertTrue(drawsPress(SenkoChip(value: "20%", isSelected: false) {}), "value chip")
        XCTAssertTrue(drawsPress(SenkoChip(status: Text(verbatim: "Ready"), systemImage: "checkmark") {}), "status chip")
        XCTAssertTrue(drawsPress(button().buttonStyle(SenkoChipButtonStyle())), "chip button style")
        XCTAssertTrue(drawsPress(button().buttonStyle(SenkoEntryButtonStyle())), "entry")
    }

    func testPressPatternIsNotOnIconButtonsOrRows() {
        XCTAssertFalse(drawsPress(SenkoIconButton("star", label: "Favourite") {}), "icon button")
        XCTAssertFalse(drawsPress(SenkoChoiceRow("Save", isSelected: true) {}), "choice row")
    }

    /// Half of a joined control is a bare glyph on a shared surface, and a circle in the side rail is the rail's glass:
    /// neither presses. Only a circle that draws its own surface does.
    func testPressPatternIsOnlyOnACircleThatDrawsItsOwnSurface() {
        func circle() -> some View { SenkoCircleButton("plus", label: "Add") {} }
        func close() -> some View { SenkoCloseButton {} }
        XCTAssertTrue(drawsPress(circle()), "circle")
        XCTAssertTrue(drawsPress(close()), "close")
        XCTAssertFalse(drawsPress(circle().environment(\.isInJoinedControl, true)), "circle, joined")
        XCTAssertFalse(drawsPress(close().environment(\.isInJoinedControl, true)), "close, joined")
        XCTAssertFalse(drawsPress(circle().environment(\.isInSideRail, true)), "circle, side rail")
        XCTAssertFalse(drawsPress(close().environment(\.isInSideRail, true)), "close, side rail")
    }

    /// The ✕ of a sheet's bar is a circle built by hand, and presses as the circle button does.
    func testSheetClosePresses() {
        XCTAssertTrue(drawsPress(NavigationStack { Color.clear.senkoSheetClose(usesRail: false) {} }))
    }

    private final class PressModel: ObservableObject {
        @Published var isPressed = true
        /// The animation each update of the control's own content ran with; nil where it lands at once.
        var animations: [Animation?] = []
    }

    /// A control that turns wider in the same update as its press ends, as a button whose tap changes its label does.
    private struct PressProbe: View {
        @ObservedObject var model: PressModel
        var body: some View {
            SenkoColor.ink.frame(width: model.isPressed ? 60 : 160, height: 40)
                .transaction { model.animations.append($0.animation) }
                .senkoPress(model.isPressed)
        }
    }

    /// The press animates its own scale and fade; a change of the control's size in the same update lands at once.
    func testPressDoesNotAnimateTheControlsOwnSize() throws {
        let model = PressModel()
        _ = try hostInScene(PressProbe(model: model), size: CGSize(width: 200, height: 60))
        model.animations = []
        model.isPressed = false
        poll { !model.animations.isEmpty }
        XCTAssertFalse(model.animations.isEmpty, "the content was updated")
        XCTAssertEqual(model.animations.compactMap { $0 }, [], "the content's own animations")
    }

    /// The press style stands in for `.plain`, so at rest, enabled or disabled, it draws what `.plain` drew.
    func testPressButtonStyleDrawsAsPlainAtRest() throws {
        func render<S: ButtonStyle>(_ style: S, enabled: Bool) throws -> Data {
            try render(Button {} label: { SenkoColor.ink.frame(width: 20, height: 20) }.buttonStyle(style), enabled: enabled)
        }
        func render<V: View>(_ view: V, enabled: Bool) throws -> Data {
            let renderer = ImageRenderer(content: view.disabled(!enabled).environment(\.colorScheme, .light))
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        for enabled in [true, false] {
            let plain = Button {} label: { SenkoColor.ink.frame(width: 20, height: 20) }.buttonStyle(.plain)
            XCTAssertEqual(try render(SenkoPressButtonStyle(), enabled: enabled), try render(plain, enabled: enabled),
                           "enabled \(enabled)")
        }
    }

    /// Hosted unit tests don't start XCUITest's accessibility automation; without it SwiftUI exposes no accessibility
    /// nodes (the same private API and pattern as CodeLayoutTests and SlidesHosting; tests only). Restored at teardown.
    private func exposeAccessibility() throws {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let handle = dlopen(root + "/usr/lib/libAccessibility.dylib", RTLD_LOCAL),
              let get = dlsym(handle, "_AXSAutomationEnabled"), let set = dlsym(handle, "_AXSSetAutomationEnabled") else {
            throw XCTSkip("accessibility automation symbols are not available")
        }
        let enabled = unsafeBitCast(get, to: (@convention(c) () -> Int32).self)
        let enable = unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)
        let previous = enabled()
        enable(1)
        addTeardownBlock { enable(previous); dlclose(handle) }
    }

    /// Every accessibility label under `view`.
    private func labels(in view: UIView) -> [String] {
        elements(in: view) { ($0 as? NSObject)?.accessibilityLabel }
    }

    /// The accessibility identifiers in the hosted view's tree.
    private func identifiers(in view: UIView) -> [String] {
        // SwiftUI's accessibility nodes answer `accessibilityIdentifier` without declaring the protocol.
        elements(in: view) { object in
            guard let element = object as? NSObject, element.responds(to: Selector(("accessibilityIdentifier"))) else { return nil }
            return element.value(forKey: "accessibilityIdentifier") as? String
        }
    }

    private func elements(in view: UIView, _ pick: (Any) -> String?) -> [String] {
        var found: [String] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: Any) {
            if let element = object as? NSObject {
                guard seen.insert(ObjectIdentifier(element)).inserted else { return }
            }
            if let value = pick(object), !value.isEmpty { found.append(value) }
            if let view = object as? UIView {
                for sub in view.subviews { walk(sub) }
                for element in view.accessibilityElements ?? [] { walk(element) }
            } else if let element = object as? NSObject {
                for index in 0..<element.accessibilityElementCount() where element.accessibilityElementCount() != NSNotFound {
                    if let child = element.accessibilityElement(at: index) { walk(child) }
                }
            }
        }
        walk(view)
        return found
    }

    // MARK: Office app shell

    /// The line form at Duo folded's width, a long name and a save error: the name truncates, the error stays whole.
    func testEditorTitleLineTruncatesTheNameBeforeTheState() {
        let name = String(repeating: "Trip budget ", count: 5)
        let state = "Couldn't save"
        func title() -> SenkoEditorTitle { SenkoEditorTitle(title: name, state: state, stateIsError: true, form: .line) {} }
        XCTAssertEqual(name.count, 60)
        XCTAssertEqual(fit(title(), width: 380).height, 44, accuracy: 0.5)
        XCTAssertEqual(fit(title(), width: 380, size: .accessibility5).height, 44, accuracy: 0.5)
        let ideal = fit(Text(verbatim: state).senkoType(.caption))
        let drawn = frame(of: SenkoEditorTitleStateKey.self, in: title(), width: 380)
        XCTAssertGreaterThan(drawn.width, 0)
        XCTAssertGreaterThanOrEqual(drawn.width, ideal.width - 0.5, "the state keeps its whole width")
        XCTAssertLessThanOrEqual(drawn.maxX, 380.5)
        XCTAssertGreaterThan(fit(Text(verbatim: name).senkoType(.headline)).width, 380, "so the name had to truncate")
    }

    func testEditorTitleBarHeight() {
        let title = SenkoEditorTitle(title: "Budget", state: "Saved", form: .bar) {}
        XCTAssertEqual(fit(title, width: 380).height, 48, accuracy: 0.5)
        XCTAssertEqual(fit(title, width: 380, size: .accessibility5).height, 48, accuracy: 0.5)
    }

    /// In the bar and line forms the title is a button that says it opens the Document menu.
    func testEditorTitleMenuFormsReadAsButtons() throws {
        try exposeAccessibility()
        for form in [SenkoEditorTitle.Form.bar, .line] {
            let window = host(SenkoEditorTitle(title: "Budget", state: "Saved", form: form) {}, width: 380)
            let buttons = nodes(in: window).filter { $0.accessibilityTraits.contains(.button) }
            XCTAssertEqual(buttons.map { $0.accessibilityHint ?? "" }, [AppLocalized("Document menu")], "\(form)")
        }
    }

    /// Five items at Duo folded's width: 52 tall, each at least 44 × 44, the action last wherever it is listed.
    func testToolDockMetricsAndActionLast() throws {
        try exposeAccessibility()
        func item(_ id: String, action: Bool = false, selected: Bool = false) -> SenkoToolDock.Item {
            .init(title: "Format", symbol: "textformat", id: id, selected: selected, isAction: action) {}
        }
        let dock = SenkoToolDock(items: [item("fn", action: true), item("a", selected: true), item("b"), item("c"), item("d")])
        XCTAssertEqual(fit(dock, width: 380).height, 52, accuracy: 0.5)
        let window = host(dock, width: 380)
        let buttons = nodes(in: window).filter { $0.accessibilityTraits.contains(.button) }
            .sorted { $0.accessibilityFrame.minX < $1.accessibilityFrame.minX }
        XCTAssertEqual(buttons.map { $0.value(forKey: "accessibilityIdentifier") as? String ?? "" }, ["a", "b", "c", "d", "fn"])
        for button in buttons {
            XCTAssertGreaterThanOrEqual(button.accessibilityFrame.width, 44)
            XCTAssertGreaterThanOrEqual(button.accessibilityFrame.height, 44)
        }
        XCTAssertEqual(buttons.first?.accessibilityTraits.contains(.selected), true)
    }

    /// Holding an item shows its rows; VoiceOver has them as actions. An item with no rows has none of them.
    func testToolDockHoldMenu() throws {
        var ran = 0
        let rows = [ShellMenuRow(id: "rename", title: "Rename", symbol: "pencil") { ran += 1 }]
        let dock = SenkoToolDock(items: [.init(title: "Format", symbol: "textformat", id: "a") {},
                                         .init(title: "Play", symbol: "play", id: "fn", isAction: true, menu: rows) {}])
        XCTAssertEqual(fit(dock, width: 380).height, 52, accuracy: 0.5)
        let buttons = nodes(in: host(dock, width: 380)).filter { $0.accessibilityTraits.contains(.button) }
        func actions(_ id: String) -> [UIAccessibilityCustomAction] {
            buttons.first { $0.value(forKey: "accessibilityIdentifier") as? String == id }?.accessibilityCustomActions ?? []
        }
        XCTAssertFalse(actions("a").contains { $0.name == AppLocalized("Rename") })
        let rename = try XCTUnwrap(actions("fn").first { $0.name == AppLocalized("Rename") })
        XCTAssertEqual(rename.actionHandler?(rename), true)
        XCTAssertEqual(ran, 1)
    }

    func testActionTileHeight() {
        func tile() -> some View { SenkoActionTile("Share", symbol: "square.and.arrow.up") {} }
        XCTAssertGreaterThanOrEqual(fit(tile(), width: 380).height, 62)
        XCTAssertGreaterThanOrEqual(fit(tile(), width: 80, size: .accessibility5).height, 62)
    }

    private func host<V: View>(_ view: V, width: CGFloat) -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 200))
        window.rootViewController = UIHostingController(rootView: view.frame(width: width))
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return window
    }

    /// Every accessibility element under `view`.
    private func nodes(in view: UIView) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: Any) {
            guard let element = object as? NSObject, seen.insert(ObjectIdentifier(element)).inserted else { return }
            if element.isAccessibilityElement { found.append(element) }
            if let view = element as? UIView {
                view.subviews.forEach(walk)
                (view.accessibilityElements ?? []).forEach(walk)
            } else if element.accessibilityElementCount() != NSNotFound {
                for index in 0..<element.accessibilityElementCount() {
                    if let child = element.accessibilityElement(at: index) { walk(child) }
                }
            }
        }
        walk(view)
        return found
    }

    func testActionButtonHeights() {
        let regular = fit(Button { } label: { Label("Save", systemImage: "checkmark") }.buttonStyle(.senko(.primary, size: .regular)))
        XCTAssertEqual(regular.height, 48, accuracy: 0.5)
        let compact = fit(Button { } label: { Label("Save", systemImage: "checkmark") }.buttonStyle(.senko(.secondary, size: .compact)))
        XCTAssertEqual(compact.height, 48, accuracy: 0.5, "compact keeps a 48 hit frame")
        XCTAssertEqual(SenkoActionButtonStyle.Size.compact.drawnHeight, 40)
        let drawn = frame(of: SenkoActionDrawnKey.self, in: Button { } label: { Label("Save", systemImage: "checkmark") }
            .buttonStyle(.senko(.secondary, size: .compact)))
        XCTAssertEqual(drawn.height, 40, accuracy: 0.5, "the capsule is drawn 40 tall")
        XCTAssertLessThan(drawn.height, compact.height, "inside the 48 hit frame")
        let drawnRegular = frame(of: SenkoActionDrawnKey.self, in: Button { } label: { Label("Save", systemImage: "checkmark") }
            .buttonStyle(.senko(.primary)))
        XCTAssertEqual(drawnRegular.height, 48, accuracy: 0.5)
        XCTAssertEqual(SenkoActionButtonStyle.Size.compact.hitHeight, 48)
        XCTAssertEqual(SenkoActionButtonStyle.Size.regular.drawnHeight, 48)
    }

    func testActionButtonGrowsAtLargestTextSize() {
        func button() -> some View {
            Button { } label: { Label("Delete project", systemImage: "trash") }.buttonStyle(.senko(.destructive))
        }
        let normal = fit(button())
        let large = fit(button(), size: .accessibility5)
        XCTAssertGreaterThanOrEqual(large.height, 48)
        XCTAssertGreaterThan(large.width, normal.width, "the label scales instead of truncating")

        // The chip draws 48 and, at the largest size in a narrow row, wraps its title and grows instead of cutting it.
        func chip() -> some View { SenkoChip("Show every shared file", systemImage: "folder", isSelected: true) { } }
        XCTAssertEqual(fit(chip()).height, 48, accuracy: 0.5)
        let narrow = fit(chip(), width: 200, size: .accessibility5)
        XCTAssertLessThanOrEqual(narrow.width, 200.5)
        XCTAssertGreaterThan(narrow.height, 48, "the chip grows to hold its wrapped title")
    }

    func testCompactShortcutMatchesExploreAndStillWraps() {
        let regular = SenkoChip("Add an event", systemImage: "calendar", isSelected: false) {}
        let chip = regular.compactIcon()
        let explore = SenkoCircleButton("plus", label: "Explore tasks", ember: true) {}
        XCTAssertEqual(fit(chip).height, fit(explore).height, accuracy: 0.5)
        XCTAssertEqual(frame(of: SenkoChipDrawnKey.self, in: chip).height, SenkoControl.Circle.diameter, accuracy: 0.5)
        XCTAssertEqual(frame(of: SenkoChipDrawnKey.self, in: regular).height, SenkoControl.hitArea, accuracy: 0.5)
        XCTAssertLessThan(fit(chip).width, fit(regular).width)
        XCTAssertGreaterThan(fit(chip, width: 160, size: .accessibility5).height, SenkoControl.hitArea)
        let ltr = frame(of: SenkoChipIconKey.self, in: chip.environment(\.layoutDirection, .leftToRight))
        let rtl = frame(of: SenkoChipIconKey.self, in: chip.environment(\.layoutDirection, .rightToLeft))
        XCTAssertLessThan(ltr.midX, rtl.midX)
    }

    func testTallActionsKeepTheirCornersClearOfTheLabel() throws {
        let action = Button {} label: { Color.clear.frame(width: 140, height: 120) }
            .buttonStyle(.senko(.primary))
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: action)
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.cgImage)
        // At the label inset a full capsule would still be transparent this close to the top.
        let fill = try XCTUnwrap(pixel(image, x: image.width / 2, y: 8))
        XCTAssertTrue(close(try XCTUnwrap(pixel(image, x: 20, y: 8)), fill))
        XCTAssertFalse(close(try XCTUnwrap(pixel(image, x: 1, y: 1)), fill))
    }

    func testExploreUsesAnEmberGlyphInTheStandardCircle() throws {
        func render(ember: Bool) throws -> Data {
            let renderer = ImageRenderer(content: SenkoCircleButton("plus", label: "Explore tasks", ember: ember) {}
                .environment(\.colorScheme, .light))
            renderer.scale = 2
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(ember: true), try render(ember: false))
    }

    func testNavigationTitleUsesTheHeadlineAtEachTextSize() {
        let title = Text(verbatim: "Choose model")
        let label = SenkoNavigationTitle(title: title)
        for size in [DynamicTypeSize.large, .accessibility3] {
            let expected = fit(title.senkoType(.headline), size: size)
            let actual = fit(label, size: size)
            XCTAssertEqual(actual.width, expected.width, accuracy: 0.5)
            XCTAssertEqual(actual.height, expected.height, accuracy: 0.5)
            XCTAssertEqual(fit(label, width: 100, size: size).height, expected.height, accuracy: 0.5)
        }
    }

    func testNavigationPickerAndAppTitles() throws {
        let picker = Text("Senko").modifier(SenkoNavigationPicker())
        XCTAssertGreaterThanOrEqual(fit(picker).height, SenkoControl.hitArea)
        XCTAssertGreaterThanOrEqual(fit(picker).width, SenkoControl.hitArea)
        XCTAssertTrue(SenkoPreviewTitle(local: "Studio").local)
        XCTAssertFalse(SenkoPreviewTitle(host: "studio.example").local)
        func render(_ app: SenkoEditorTitle.App) throws -> Data {
            let title = SenkoEditorTitle(app: app, title: "Launch", state: "Saved") {}
            XCTAssertGreaterThanOrEqual(fit(title, width: 240).height, SenkoControl.hitArea)
            return try XCTUnwrap(ImageRenderer(content: title.frame(width: 240)).uiImage?.pngData())
        }
        let apps: [SenkoEditorTitle.App] = [.docs, .sheets, .slides, .photos, .videos, .code]
        XCTAssertEqual(try Set(apps.map(render)).count, apps.count)
    }

    func testCircleButtonMetrics() {
        let size = fit(SenkoCircleButton("plus", label: "Add") { })
        XCTAssertEqual(size.width, 48, accuracy: 0.5)
        XCTAssertEqual(size.height, 48, accuracy: 0.5)
        let close = fit(SenkoCloseButton { })
        XCTAssertEqual(close.height, 48, accuracy: 0.5)
    }

    /// Two halves a hit area wide and a hairline, one circle tall inside the 48 target; the same at the largest text
    /// and right to left, and a circle tall when the bar draws the surface.
    func testJoinedControlMetrics() {
        func control(ownsSurface: Bool = true) -> some View {
            SenkoJoinedControl("macwindow.on.rectangle", label: "Open in new window", ownsSurface: ownsSurface, action: {}) {
                Button {} label: { SenkoCircleLabel(symbol: "xmark") }
            }
        }
        let width = SenkoControl.hitArea * 2 + SenkoBorder.hairline
        let size = fit(control())
        XCTAssertEqual(size.width, width, accuracy: 0.5)
        XCTAssertEqual(size.height, SenkoControl.hitArea, accuracy: 0.5)
        XCTAssertEqual(fit(control(), size: .accessibility5), size)
        XCTAssertEqual(fit(control().environment(\.layoutDirection, .rightToLeft)), size)
        let bare = fit(control(ownsSurface: false))
        XCTAssertEqual(bare.width, width, accuracy: 0.5)
        XCTAssertEqual(bare.height, SenkoControl.Circle.diameter, accuracy: 0.5)
        // A Done joins as Close: the same size as a Close.
        let done = SenkoJoinedControl("macwindow.on.rectangle", label: "Open in new window", action: {}) {
            Button {} label: { SenkoJoinedClose { Image(systemName: "checkmark") } }
        }
        XCTAssertEqual(fit(done), size)
    }

    /// The filled form (Videos' Play) keeps the 48 target with its 40 disc; the progress ring draws differently from the
    /// plain disc, and a disabled filled disc differs from an enabled one.
    @MainActor func testFilledCircleButton() throws {
        let filled = fit(SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) { })
        XCTAssertEqual(filled.width, 48, accuracy: 0.5)
        XCTAssertEqual(filled.height, 48, accuracy: 0.5)
        func render(_ view: some View) throws -> Data {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        let play = try render(SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) { })
        XCTAssertNotEqual(play, try render(SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true) { }.disabled(true)))
        XCTAssertNotEqual(play, try render(SenkoCircleButton("play.fill", spoken: Text(verbatim: "Play"), filled: true, progress: 0.5) { }))
        XCTAssertNotEqual(play, try render(SenkoCircleButton("play.fill", label: "Play") { }))
    }

    /// `senkoMono`: the role's size and weight in the system's fixed-width face (Code's paths and branch names in
    /// chrome), scaling with the text size; `when: false` is the role's Manrope.
    @MainActor func testMonoTypeKeepsTheRoleSizeInAFixedWidthFace() {
        let mono = SenkoType.footnote.uiFont(monospaced: true, sizeCategory: .large)
        XCTAssertEqual(mono.pointSize, SenkoType.footnote.size, accuracy: 0.01)
        XCTAssertTrue(mono.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        XCTAssertGreaterThan(SenkoType.footnote.uiFont(monospaced: true, sizeCategory: .accessibilityLarge).pointSize, mono.pointSize)
        XCTAssertFalse(SenkoType.footnote.uiFont(sizeCategory: .large).fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        let wide = fit(Text(verbatim: "iiiiii").senkoMono(.body).fixedSize())
        let narrow = fit(Text(verbatim: "iiiiii").senkoMono(.body, when: false).fixedSize())
        XCTAssertGreaterThan(wide.width, narrow.width)
    }

    /// SenkoChip's status form (Code's language-server chip): 30 to touch, so it never grows the status line, with the capsule
    /// drawn 24 in the middle of it, off the line's hairlines; the icon alone is narrower than icon and label.
    @MainActor func testChipStatusFormIsThirtyTall() {
        let full = fit(SenkoChip(status: Text(verbatim: "Python · Mac"), systemImage: "server.rack") { }.fixedSize())
        let icon = fit(SenkoChip(status: Text(verbatim: "Python · Mac"), systemImage: "server.rack", showsLabel: false) { }.fixedSize())
        XCTAssertEqual(SenkoChip.statusHeight, 30)
        XCTAssertEqual(full.height, 30, accuracy: 0.5)
        XCTAssertLessThan(icon.width, full.width)
        for label in [true, false] {
            let chip = SenkoChip(status: Text(verbatim: "Python · Mac"), systemImage: "server.rack", showsLabel: label) { }
            let line = frame(of: SenkoChipDrawnKey.self, in: SenkoStageBar(.status) { chip }.frame(maxHeight: .infinity, alignment: .top))
            XCTAssertEqual(line.height, 24, accuracy: 0.5, "the capsule")
            XCTAssertEqual(fit(SenkoStageBar(.status) { chip }, width: 320).height, 30, accuracy: 0.5, "the line")
        }
    }

    /// `senkoCard(accent:)` draws the border in ember instead of `line`, at the same size.
    @MainActor func testCardAccentChangesOnlyTheBorder() throws {
        func card(_ accent: Bool) -> some View {
            Color.clear.frame(width: 60, height: 40).senkoCard(accent: accent).environment(\.colorScheme, .light)
        }
        func render(_ view: some View) throws -> Data {
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(card(true)), try render(card(false)))
        XCTAssertEqual(fit(card(true)), fit(card(false)))
    }

    /// The asset-image chip lays its glyph in the same 18 box as the system-symbol chip: the same height.
    @MainActor func testChipAssetImageFormMatchesTheSymbolForm() {
        let asset = fit(SenkoChip("Regex", image: "code.regex", isSelected: false) { }.fixedSize())
        let symbol = fit(SenkoChip("Regex", systemImage: "textformat", isSelected: false) { }.fixedSize())
        XCTAssertGreaterThanOrEqual(asset.height, 48)
        XCTAssertEqual(asset.height, symbol.height, accuracy: 0.5)
    }

    /// The badge's glyph sits before the label on the same line: wider, not taller.
    @MainActor func testBadgeGlyphWidensWithoutGrowing() {
        let plain = fit(SenkoBadge("2 to push", tone: .neutral).fixedSize())
        let glyph = fit(SenkoBadge("2 to push", tone: .neutral, systemImage: "arrow.up").fixedSize())
        XCTAssertEqual(glyph.width, plain.width + SenkoIconSize.small + SenkoSpace.s4, accuracy: 2)
        XCTAssertEqual(glyph.height, plain.height, accuracy: 0.5)
    }

    /// The search field's field form is the same 48 well around the caller's input; the built-in form's magnifier is
    /// the only difference in width use.
    @MainActor func testSearchFieldFieldFormKeepsTheWell() {
        let form = fit(SenkoSearchField(focused: true) { Text(verbatim: "query") }, width: 320)
        XCTAssertGreaterThanOrEqual(form.height, SenkoControl.Field.height)
        let glyph = fit(SenkoSearchField(focused: false, systemImage: "magnifyingglass") { Text(verbatim: "query") }, width: 320)
        XCTAssertEqual(form.height, glyph.height, accuracy: 0.5)
    }

    func testChipAndIconButtonHitArea() {
        XCTAssertGreaterThanOrEqual(fit(SenkoChip("Filter", systemImage: "line.3.horizontal.decrease", isSelected: false) { }).height, 48)
        XCTAssertGreaterThanOrEqual(fit(SenkoChip("Filter", systemImage: "line.3.horizontal.decrease", isSelected: true) { }).height, 48)
        XCTAssertGreaterThanOrEqual(fit(SenkoIconButton("star", label: "Favourite") { }).height, 48)
        XCTAssertGreaterThanOrEqual(fit(SenkoIconButton("star", label: "Favourite", isSelected: true) { }).height, 48)
    }

    func testFillSlotIconButtonTakesItsSlotAndTheGlyphFormKeepsTheTarget() {
        let slot = fit(SenkoIconButton("chevron.backward", label: "Back", fillSlot: true) { }.frame(width: 120), width: 120)
        XCTAssertEqual(slot.width, 120, accuracy: 0.5)
        XCTAssertEqual(slot.height, 48, accuracy: 0.5)
        let plain = fit(SenkoIconButton("chevron.backward", label: "Back") { })
        XCTAssertEqual(plain.width, 48, accuracy: 0.5)
        let glyph = fit(SenkoIconButton(label: Text("3 open tabs")) { } glyph: { Text(verbatim: "3") })
        XCTAssertEqual(glyph.width, 48, accuracy: 0.5)
        XCTAssertEqual(glyph.height, 48, accuracy: 0.5)
    }

    func testDenseCompactButtonIsNarrowerAndKeepsItsHeight() {
        func button(dense: Bool) -> some View {
            Button { } label: { Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, dense: dense))
        }
        let normal = fit(button(dense: false))
        let dense = fit(button(dense: true))
        XCTAssertEqual(dense.height, 48, accuracy: 0.5, "dense keeps the 48 hit frame")
        XCTAssertGreaterThanOrEqual(normal.width - dense.width, 2 * (SenkoControl.Action.paddingHorizontal - SenkoSpace.s12),
                                    "12 side padding and a 6 icon gap")
        // Three equal shares on the Duo outer display's card width hold whole English labels.
        let row = HStack(spacing: SenkoSpace.s6) {
            ForEach(["Call", "Directions", "Website"], id: \.self) { title in
                Button { } label: { Label(title, systemImage: "phone.fill").lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(.senko(.secondary, size: .compact, dense: true))
            }
        }
        XCTAssertEqual(fit(row, width: 306).height, 48, accuracy: 0.5)
    }

    func testValueChipDrawsFortyInTheTouchAreaAndReadsSelected() throws {
        let chip = SenkoChip(value: "20%", isSelected: true) { }
        XCTAssertEqual(fit(chip).height, 48, accuracy: 0.5)
        let drawn = frame(of: SenkoChipDrawnKey.self, in: chip, width: 120)
        XCTAssertEqual(drawn.height, 40, accuracy: 0.5, "the capsule is drawn 40 tall")
        XCTAssertGreaterThan(fit(SenkoChip(value: "20%", isSelected: false) { }, size: .accessibility5).height, 48,
                             "the value grows at the largest text size")
        // Five tip values fit one Duo outer card row at the default size, so all five stay visible.
        let row = HStack(spacing: SenkoSpace.s6) {
            ForEach(["10%", "15%", "18%", "20%", "25%"], id: \.self) { SenkoChip(value: $0, isSelected: $0 == "18%") { } }
        }
        XCTAssertLessThanOrEqual(fit(row).width, 306)
    }

    func testVerbatimBadgeShowsItsTextAsWritten() {
        let badge = SenkoBadge(verbatim: "Q4 2:31", tone: .ember)
        let size = fit(badge)
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertEqual(size.height, fit(SenkoBadge("Done", tone: .success)).height, accuracy: 0.5, "same height as the keyed form")
    }

    /// The filled count form: at least 18 square for one digit, wider (not taller) for two.
    func testCountBadgeIsAtLeastEighteenSquare() {
        let one = fit(SenkoBadge(count: 3))
        XCTAssertGreaterThanOrEqual(one.width, SenkoBadge.countMinSide - 0.5)
        XCTAssertGreaterThanOrEqual(one.height, SenkoBadge.countMinSide - 0.5)
        let two = fit(SenkoBadge(count: 12))
        XCTAssertGreaterThan(two.width, one.width, "two digits widen the capsule")
        XCTAssertEqual(two.height, one.height, accuracy: 0.5)
    }

    func testCountBadgeUsesTheRollingCount() {
        XCTAssertTrue(isSet(SenkoRollingCountKey.self, by: SenkoBadge(count: 3)))
        XCTAssertFalse(isSet(SenkoRollingCountKey.self, by: SenkoBadge(verbatim: "3", tone: .error)))
    }

    private func browserPool() -> BrowserTabPool {
        let pool = BrowserTabPool()
        _ = pool.newTab(forAgent: false)
        addTeardownBlock { @MainActor in for tab in pool.tabs { _ = pool.closeTab(id: tab.id) } }
        return pool
    }

    func testBrowserTabCountUsesTheRollingCount() {
        XCTAssertTrue(isSet(SenkoRollingCountKey.self, by: BrowserSheetView(pool: browserPool())))
    }

    /// The button is named by the number of tabs, with no separate value, as tabs open and close.
    func testBrowserTabCountIsSpokenAsTabsOpenAndClose() throws {
        try exposeAccessibility()
        let pool = browserPool()
        let window = host(BrowserSheetView(pool: pool), width: 380)
        func expect(_ count: Int, line: UInt = #line) throws {
            spin(0.5)
            let button = try XCTUnwrap(nodes(in: window).first {
                $0.value(forKey: "accessibilityIdentifier") as? String == "browser.tabs"
            }, line: line)
            XCTAssertEqual(button.accessibilityLabel, AppLocalized("\(count) open tabs"), line: line)
            XCTAssertEqual(button.accessibilityValue ?? "", "", line: line)
        }
        try expect(1)
        _ = pool.newTab(forAgent: false)
        let opened = try XCTUnwrap(pool.tabs.last?.id)
        try expect(2)
        _ = pool.closeTab(id: opened)
        try expect(1)
    }

    /// At rest the rolling count is drawn as a plain number in the box: same size, same pixels.
    func testBrowserTabsGlyphRestsAsAPlainNumber() throws {
        func plain(_ count: Int) -> some View {
            Text(count, format: .number)
                .senkoType(.micro, emphasis: true).monospacedDigit().lineLimit(1)
                .dynamicTypeSize(.large)
                .frame(width: SenkoIconSize.control, height: SenkoIconSize.control)
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xs).stroke(lineWidth: SenkoBorder.strong))
        }
        func png(_ view: some View) throws -> Data {
            // Padded so that the half of the stroke outside the box is compared too.
            let renderer = ImageRenderer(content: view.foregroundStyle(SenkoColor.ink).padding(SenkoSpace.s8))
            renderer.scale = 3
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        for count in [1, 3, 10, 88] {
            let glyph = BrowserTabsGlyph(count: count)
            XCTAssertEqual(fit(glyph), fit(plain(count)), "\(count)")
            XCTAssertEqual(fit(glyph, size: .accessibility5), fit(plain(count), size: .accessibility5), "\(count)")
            XCTAssertEqual(try png(glyph), try png(plain(count)), "\(count)")
        }
        XCTAssertNotEqual(try png(plain(1)), try png(plain(3)), "the comparison sees the digit")
    }

    private struct BadgeProbe: View {
        @ObservedObject var model: CountModel
        var body: some View { SenkoBadge(count: model.value) }
    }

    /// Changes that interrupt a roll still end on the last number, with the capsule wide enough for it.
    func testCountBadgeShowsItsNumberAfterAChange() throws {
        try exposeAccessibility()
        let model = CountModel()
        model.value = 9
        let controller = host(BadgeProbe(model: model))
        let offered = UIView.layoutFittingExpandedSize
        let nine = controller.sizeThatFits(in: offered).width
        model.value = 10
        spin(SenkoMotion.standard / 2)
        model.value = 100
        spin(0.5)
        controller.view.layoutIfNeeded()
        XCTAssertTrue(waitForLabel("100", in: controller.view).contains("100"))
        XCTAssertGreaterThan(controller.sizeThatFits(in: offered).width, nine)
    }

    /// The number that left is not read along with the one that arrived.
    func testCountBadgeReadsOnlyTheCurrentNumber() throws {
        try exposeAccessibility()
        let model = CountModel()
        model.value = 9
        let controller = host(BadgeProbe(model: model))
        model.value = 10
        _ = waitForLabel("10", in: controller.view)
        spin(0.5)
        XCTAssertEqual(labels(in: controller.view), ["10"])
    }

    /// A settled count takes the room its plain text would: rolling adds none.
    func testSettledCountBadgeIsTheSizeOfItsPlainText() {
        for size in [DynamicTypeSize.large, .accessibility5] {
            for count in [3, 10, 100] {
                let plain = Text(count, format: .number).senkoType(.micro, emphasis: true).monospacedDigit().lineLimit(1)
                    .padding(.horizontal, SenkoSpace.s4)
                    .frame(minWidth: SenkoBadge.countMinSide, minHeight: SenkoBadge.countMinSide)
                let expected = fit(plain, size: size), badge = fit(SenkoBadge(count: count), size: size)
                XCTAssertEqual(badge.width, expected.width, accuracy: 0.5, "\(count) at \(size)")
                XCTAssertEqual(badge.height, expected.height, accuracy: 0.5, "\(count) at \(size)")
            }
        }
    }

    /// At the largest text size the count grows, and the badge stays on its host's top-trailing corner.
    func testCountBadgeStaysOnItsHostsCornerAtTheLargestTextSize() {
        let host = Color.clear.frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
            .overlay(alignment: .topTrailing) {
                SenkoBadge(count: 12).anchorPreference(key: BadgeFrameKey.self, value: .bounds) { $0 }
            }
            .environment(\.dynamicTypeSize, .accessibility5)
        let badge = frame(of: BadgeFrameKey.self, in: host, width: SenkoControl.hitArea)
        XCTAssertGreaterThan(badge.height, fit(SenkoBadge(count: 12)).height, "the count grows with the text size")
        XCTAssertEqual(badge.maxX, SenkoControl.hitArea, accuracy: 0.5, "anchored to the host's trailing edge")
        XCTAssertEqual(badge.minY, 0, accuracy: 0.5, "anchored to the host's top edge")
    }

    /// The borderless card keeps the card's size: the border is drawn inside it, so dropping it changes nothing else.
    func testBorderlessCardKeepsTheCardsSize() {
        let text = Text(verbatim: "Card").padding(SenkoSpace.s16)
        XCTAssertEqual(fit(text.senkoCard(large: true, border: false)), fit(text.senkoCard(large: true)))
    }

    /// `border: false` really drops the border: the card's edge is drawn in its fill, not in `line`.
    func testBorderlessCardDrawsNoBorder() throws {
        func edge(border: Bool) throws -> UIColor {
            let card = Color.clear.frame(width: 120, height: 80).senkoCard(large: true, border: border)
                .padding(SenkoSpace.s8).background(SenkoColor.paper).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: card)
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            // Halfway down the card's leading edge, on the stroke (inside the frame, 8 in from the image's edge).
            return try XCTUnwrap(pixel(image, x: 8, y: image.height / 2))
        }
        let line = UIColor(SenkoColor.line).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        let fill = UIColor(SenkoColor.surface).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(close(try edge(border: true), line), "the bordered card's edge is the line colour")
        XCTAssertTrue(close(try edge(border: false), fill), "the borderless card's edge is its fill, no stroke")
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> UIColor? {
        var data = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
        return UIColor(red: CGFloat(data[0]) / 255, green: CGFloat(data[1]) / 255, blue: CGFloat(data[2]) / 255, alpha: 1)
    }

    private func close(_ a: UIColor, _ b: UIColor, tolerance: CGFloat = 0.04) -> Bool {
        var (r1, g1, b1, a1, r2, g2, b2, a2) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return abs(r1 - r2) < tolerance && abs(g1 - g2) < tolerance && abs(b1 - b2) < tolerance
    }

    /// A label that wraps keeps 8 clear above and below inside the capsule ("Find your plan" at the largest size).
    func testWrappedActionLabelIsPaddedInsideTheCapsule() {
        let title = "Find the plan that suits you"
        let width: CGFloat = 160
        let button = Button {} label: { Label(title, systemImage: "arrow.forward") }
            .buttonStyle(.senko(.primary, arrangement: .forward))
            .frame(width: width)
        let text = Label(title, systemImage: "arrow.forward").labelStyle(.titleOnly)
            .senkoType(.body, emphasis: true)
            .frame(width: width - SenkoControl.Action.paddingHorizontal * 2 - SenkoIconSize.control - SenkoSpace.s8)
        let drawn = fit(button, width: width, size: .accessibility5).height
        let lines = fit(text, width: width, size: .accessibility5).height
        XCTAssertGreaterThan(lines, SenkoControl.Action.height, "the label wraps past one line")
        XCTAssertGreaterThanOrEqual(drawn + 1, lines + SenkoControl.Action.paddingVertical * 2,
                                    "padded above and below, so no descender leaves the capsule")
        XCTAssertEqual(fit(Button {} label: { Text(verbatim: "Go") }.buttonStyle(.senko(.primary))).height,
                       SenkoControl.hitArea, accuracy: 0.5, "one line keeps the 48 height")
    }

    /// `uiFont(plain:)`: headline's plain form is the regular face at the same size; a role with no plain form ignores it.
    func testUIFontPlainIsHeadlinesRegularForm() {
        let medium = SenkoType.headline.uiFont(sizeCategory: .large)
        let plain = SenkoType.headline.uiFont(plain: true, sizeCategory: .large)
        XCTAssertEqual(plain.pointSize, medium.pointSize, accuracy: 0.01)
        XCTAssertNotEqual(plain.fontName, medium.fontName, "plain is another face")
        XCTAssertEqual(plain.fontName, SenkoType.body.uiFont(sizeCategory: .large).fontName, "the regular face, as body's")
        XCTAssertEqual(SenkoType.title.uiFont(plain: true, sizeCategory: .large).fontName,
                       SenkoType.title.uiFont(sizeCategory: .large).fontName, "title has no plain form")
        XCTAssertEqual(SenkoType.body.uiFont(emphasis: true, plain: true, sizeCategory: .large).fontName,
                       SenkoType.body.uiFont(emphasis: true, sizeCategory: .large).fontName, "body's emphasis stays medium")
    }

    /// `monospacedDigits` gives every figure one width: "1111" draws as wide as "8888", which it does not without it.
    func testBadgeMonospacedDigitsGivesFiguresOneWidth() {
        let ones = fit(SenkoBadge("1111", tone: .ember, monospacedDigits: true)).width
        let eights = fit(SenkoBadge("8888", tone: .ember, monospacedDigits: true)).width
        XCTAssertEqual(ones, eights, accuracy: 0.5, "tabular figures")
        XCTAssertNotEqual(fit(SenkoBadge("1111", tone: .ember)).width, fit(SenkoBadge("8888", tone: .ember)).width,
                          "without it the figures are proportional")
    }

    /// The icon button's tone colours its glyph: ember draws differently from ink.
    @MainActor func testIconButtonToneColoursTheGlyph() throws {
        func render(_ tone: SenkoIconTone) throws -> Data {
            let renderer = ImageRenderer(content: SenkoIconButton("arrow.uturn.backward", label: "Undo", tone: tone) {}
                .environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(.ember), try render(.ink))
        XCTAssertNotEqual(try render(.error), try render(.muted))
        XCTAssertEqual(fit(SenkoIconButton("xmark", label: "Close", tone: .muted) {}), fit(SenkoIconButton("xmark", label: "Close") {}))
    }

    /// Selected draws a different look: the filled glyph on a `raised` circle.
    @MainActor func testSelectedIconButtonDrawsTheFilledGlyphOnARaisedCircle() throws {
        func render(isSelected: Bool) throws -> CGImage {
            let renderer = ImageRenderer(content: SenkoIconButton("heart", label: "Like", isSelected: isSelected) {}
                .environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.cgImage)
        }
        let selected = try render(isSelected: true)
        XCTAssertNotEqual(UIImage(cgImage: selected).pngData(), UIImage(cgImage: try render(isSelected: false)).pngData())
        // Just inside the circle's leading edge, clear of the glyph.
        let edge = Int((SenkoControl.hitArea - SenkoControl.Circle.diameter) / 2) + 2
        let raised = UIColor(SenkoColor.raised).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(close(try XCTUnwrap(pixel(selected, x: edge, y: selected.height / 2)), raised))
    }

    /// Both symbol forms keep the outline and filled glyphs stacked, selected or not; a drawn glyph has no pair.
    @MainActor func testIconButtonSymbolFormsUseTheGlyphSwap() {
        func swaps(_ view: some View) -> Bool { isSet(SenkoGlyphSwapKey.self, by: view) }
        for isSelected in [false, true] {
            XCTAssertTrue(swaps(SenkoIconButton("heart", label: "Like", isSelected: isSelected) {}), "label \(isSelected)")
            XCTAssertTrue(swaps(SenkoIconButton("heart", spoken: Text(verbatim: "Like"), isSelected: isSelected) {}),
                          "spoken \(isSelected)")
        }
        XCTAssertFalse(swaps(SenkoIconButton(label: Text(verbatim: "3 open tabs")) {} glyph: { Text(verbatim: "3") }), "glyph")
    }

    private final class SelectionModel: ObservableObject { @Published var isSelected = false }

    private struct SelectionProbe: View {
        @ObservedObject var model: SelectionModel
        var body: some View { SenkoIconButton("heart", label: "Like", isSelected: model.isSelected) {} }
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Hosts `view` in a window of the app's scene, so its animations run on a real render loop, and returns a
    /// closure that captures what is on screen.
    private func capture<V: View>(hosting view: V, size: CGSize) throws -> () -> Data {
        let controller = try hostInScene(view, size: size)
        return {
            UIGraphicsImageRenderer(size: size).pngData { _ in
                controller.view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true)
            }
        }
    }

    /// `view` in a window of the app's scene, where its animations and transitions run to their end.
    private func hostInScene<V: View>(_ view: V, size: CGSize) throws -> UIViewController {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        addTeardownBlock { @MainActor in window.isHidden = true }
        let controller = UIHostingController(rootView: view.ignoresSafeArea())
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        spin(SenkoMotion.standard)
        return controller
    }

    /// A selection cleared while its swap is still running leaves the button as if it had never been selected.
    @MainActor func testIconButtonSelectionChangedTwiceEndsInTheLastState() throws {
        let size = CGSize(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
        let selected = SelectionModel()
        selected.isSelected = true
        let selectedShot = try capture(hosting: SelectionProbe(model: selected), size: size)()
        let model = SelectionModel()
        let shot = try capture(hosting: SelectionProbe(model: model), size: size)
        let never = shot()
        // Two blank captures would compare equal too.
        XCTAssertNotEqual(selectedShot, never)

        model.isSelected = true
        spin(SenkoMotion.quick / 2)
        model.isSelected = false
        spin(SenkoMotion.emphasized + SenkoMotion.quick)
        XCTAssertEqual(shot(), never)
    }

    private struct ChoiceProbe: View {
        @ObservedObject var model: SelectionModel
        var body: some View { SenkoChoiceRow("Save", isSelected: model.isSelected) {} }
    }

    /// The check's room is reserved, so choosing a row never rewraps its title. This one takes two lines at this
    /// width, and would take a third if the check took its room only when chosen.
    func testChoiceRowKeepsItsSizeWhenSelected() {
        func row(_ isSelected: Bool) -> some View {
            SenkoChoiceRow("Ask before running a command that changes your files", isSelected: isSelected) {}
        }
        XCTAssertEqual(fit(row(true), width: 240), fit(row(false), width: 240))
    }

    func testChoiceRowSelectedDrawsAnEmberCheckAtTheEnd() throws {
        let ember = UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        func hasEmberAtTheEnd(isSelected: Bool) throws -> Bool {
            let renderer = ImageRenderer(content: SenkoChoiceRow("Save", isSelected: isSelected) {}
                .frame(width: 240).environment(\.colorScheme, .light))
            renderer.scale = 2
            let image = try XCTUnwrap(renderer.cgImage)
            return (image.width - 80..<image.width).contains { x in
                (0..<image.height).contains { y in pixel(image, x: x, y: y).map { close($0, ember) } ?? false }
            }
        }
        XCTAssertTrue(try hasEmberAtTheEnd(isSelected: true))
        XCTAssertFalse(try hasEmberAtTheEnd(isSelected: false))
    }

    /// A choice cleared while its check is still drawing leaves the row as if it had never been chosen.
    @MainActor func testChoiceRowSelectionChangedTwiceEndsUnchecked() throws {
        let size = CGSize(width: 240, height: SenkoControl.hitArea)
        let selected = SelectionModel()
        selected.isSelected = true
        let selectedShot = try capture(hosting: ChoiceProbe(model: selected), size: size)()
        let model = SelectionModel()
        let shot = try capture(hosting: ChoiceProbe(model: model), size: size)
        let never = shot()
        // Two blank captures would compare equal too.
        XCTAssertNotEqual(selectedShot, never)

        model.isSelected = true
        // The check waits `quick`, then draws for `standard`: this is halfway along the stroke.
        spin(SenkoMotion.quick + SenkoMotion.standard / 2)
        model.isSelected = false
        // Longer than the whole arrival, so a draw that carried on would show.
        spin(SenkoMotion.emphasized + SenkoMotion.quick)
        XCTAssertEqual(shot(), never)
    }

    func testChoiceRowIsOneElementReadAsSelected() throws {
        try exposeAccessibility()
        let elements = nodes(in: host(SenkoChoiceRow("Save", isSelected: true) {}, width: 320))
        XCTAssertEqual(elements.map { $0.accessibilityLabel ?? "" }, ["Save"])
        XCTAssertEqual(elements.first?.accessibilityTraits.contains(.selected), true)
    }

    /// The chip button style: a 48 touch height, and with `fillsWidth` the whole width it is offered.
    func testChipButtonStyleHitHeightAndFill() {
        let filled = fit(Button {} label: { Text(verbatim: "Left") }.buttonStyle(SenkoChipButtonStyle(fillsWidth: true)), width: 200)
        let own = fit(Button {} label: { Text(verbatim: "Left") }.buttonStyle(SenkoChipButtonStyle()), width: 200)
        XCTAssertGreaterThanOrEqual(filled.height, SenkoControl.hitArea)
        XCTAssertEqual(filled.width, 200, accuracy: 0.5)
        XCTAssertLessThan(own.width, 200)
    }

    /// The panel header keeps the tabs beside the actions while they fit, and stacks the actions above them when not.
    func testPanelHeaderStacksWhenTheTabsDoNotFitBeside() {
        func header() -> some View {
            SenkoPanelHeader {
                Picker(selection: .constant(0)) {
                    Text(verbatim: "Formatvorlagen").tag(0); Text(verbatim: "Absatz").tag(1); Text(verbatim: "Einfügen").tag(2)
                } label: { Text(verbatim: "Tab") }
                .pickerStyle(.segmented)
            } actions: {
                SenkoIconButton("arrow.uturn.backward", label: "Undo", tone: .ember) {}
                SenkoIconButton("arrow.uturn.forward", label: "Redo", tone: .ember) {}
                SenkoCloseButton {}
            }
        }
        let wide = fit(header(), width: 700).height
        let narrow = fit(header(), width: 300).height
        XCTAssertGreaterThan(narrow, wide + SenkoSpace.s16, "narrow: the actions get a row of their own")
    }

    /// Tabs that leave the actions room and one gap stay beside them.
    func testPanelHeaderKeepsOneGapBeforeTheActions() {
        func height(width: CGFloat) -> CGFloat {
            fit(SenkoPanelHeader { Color.clear.frame(width: 200, height: 20) } actions: { Color.clear.frame(width: 44, height: 44) },
                width: width).height
        }
        XCTAssertEqual(height(width: 200 + SenkoSpace.s12 + 44), 44, accuracy: 0.5)
        XCTAssertGreaterThan(height(width: 200 + SenkoSpace.s12 + 43), 44, "narrower: the actions get a row of their own")
    }

    /// The editor title row is one button at least as tall as its title, the state in error colour when saving failed.
    @MainActor func testEditorTitleShowsTheErrorState() throws {
        func render(_ error: Bool) throws -> Data {
            let renderer = ImageRenderer(content: SenkoEditorTitle(title: "Budget", state: "Saved", stateIsError: error) {}
                .frame(width: 280).environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(true), try render(false))
        XCTAssertGreaterThanOrEqual(fit(SenkoEditorTitle(title: "Budget", state: "Saved") {}, width: 280).height,
                                    SenkoType.title.uiFont().lineHeight.rounded(.down))
    }

    /// At the accessibility sizes the title row stacks the state under the name (taller than one line of each).
    func testEditorTitleStacksAtAccessibilitySizes() {
        let stacked = fit(SenkoEditorTitle(title: "Budget", state: "Saved") {}, width: 600, size: .accessibility2).height
        let name = SenkoType.title.uiFont(sizeCategory: .accessibilityLarge).lineHeight
        let state = SenkoType.footnote.uiFont(sizeCategory: .accessibilityLarge).lineHeight
        XCTAssertGreaterThanOrEqual(stacked, (name + state).rounded(.down), "the state goes under the name")
    }

    /// Ask Senko's pill on an editor's tab row: at least 44 tall at the default size, one line, as wide as its label.
    func testAskPillKeepsItsHeight() {
        let size = fit(SenkoAskPill {}, width: 600)
        XCTAssertGreaterThanOrEqual(size.height, 44)
        XCTAssertLessThan(size.width, 300, "the pill hugs its label")
    }

    /// Open, the pill is filled with ember; closed, it has the tint. It takes the same room either way.
    func testAskPillShowsItsPanelOpen() throws {
        func fill(on: Bool) throws -> UIColor {
            let renderer = ImageRenderer(content: SenkoAskPill(on: on) {}.background(SenkoColor.paper).environment(\.colorScheme, .light))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.cgImage)
            return try XCTUnwrap(pixel(image, x: image.width / 2, y: 4))
        }
        let ember = UIColor(SenkoColor.ember).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        XCTAssertTrue(close(try fill(on: true), ember))
        XCTAssertFalse(close(try fill(on: false), ember))
        XCTAssertEqual(fit(SenkoAskPill(on: true) {}, width: 600), fit(SenkoAskPill {}, width: 600))
    }

    /// A section header's View all is small text with a chevron, at the 48 touch height, the header no taller than that
    /// plus its 8 above and 4 below.
    func testSectionHeaderKeepsTheTouchHeight() {
        let height = fit(SenkoSectionHeader(title: "On the web") {}, width: 360).height
        XCTAssertGreaterThanOrEqual(height, SenkoControl.hitArea + SenkoSpace.s8 + SenkoSpace.s4)
        XCTAssertLessThanOrEqual(height, SenkoControl.hitArea + SenkoSpace.s8 + SenkoSpace.s4 + 1)
    }

    /// Without View all the header is the name alone: its line with 8 above and 4 below, no 48 target and no button.
    func testSectionHeaderWithoutViewAllIsTheNameAlone() throws {
        try exposeAccessibility()
        let height = fit(SenkoSectionHeader(title: "View"), width: 360).height
        let name = fit(Text("View").senkoType(.caption, emphasis: true)).height
        XCTAssertEqual(height, name + SenkoSpace.s8 + SenkoSpace.s4, accuracy: 1)
        XCTAssertLessThan(height, SenkoControl.hitArea)
        let window = host(SenkoSectionHeader(title: "View"), width: 360)
        XCTAssertEqual(nodes(in: window).filter { $0.accessibilityTraits.contains(.button) }.count, 0)
        XCTAssertEqual(nodes(in: window).filter { $0.accessibilityTraits.contains(.header) }.count, 1)
    }

    /// A format sheet's tool row is at least the 48 touch height, and grows past it when its two-line label needs more
    /// (large text), rather than clip it.
    func testToolRowKeepsTheTouchHeight() {
        let short = fit(SenkoToolRow("Merge Cells", symbol: "rectangle.compress.vertical") {}, width: 360).height
        XCTAssertGreaterThanOrEqual(short, SenkoControl.hitArea)
        let wrapped = fit(SenkoToolRow("Auto-fit Column Width to the widest cell", symbol: "arrow.left.and.right") {},
                          width: 200, size: .accessibility3).height
        XCTAssertGreaterThan(wrapped, SenkoControl.hitArea)
    }

    /// The find bar: the field, the count and the two steps at the 48 touch height.
    func testFindBarKeepsTheTouchHeight() {
        struct Bar: View {
            @State var query = "warm"
            @FocusState var focused: Bool
            var body: some View {
                SenkoFindBar(query: $query, placeholder: "Find", count: "2 of 5", focus: $focused,
                             ids: .init(field: "f", count: "c", previous: "p", next: "n"),
                             onSubmit: {}, onPrevious: {}, onNext: {}) { EmptyView() } below: { EmptyView() }
            }
        }
        XCTAssertGreaterThanOrEqual(fit(Bar(), width: 360).height, SenkoControl.hitArea)
    }

    /// A disabled Settings row draws dimmed (Run now greys out until the automation can run).
    @MainActor func testDisabledSettingsRowDims() throws {
        func render(_ enabled: Bool) throws -> Data {
            let row = SenkoSettingsRowLabel(title: "Run now", symbol: "play", color: SenkoColor.ember)
                .frame(width: 320).disabled(!enabled).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: row)
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(true), try render(false))
    }

    /// A rail icon whose button is disabled draws dimmed (the editor's Save until there is something to save).
    @MainActor func testDisabledSideRailCircleDims() throws {
        func render(_ enabled: Bool) throws -> Data {
            let circle = Button {} label: { Image(systemName: "checkmark") }
                .disabled(!enabled).sideRailCircle().environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: circle)
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(true), try render(false))
    }

    /// At the accessibility sizes the Settings row's glyph sits above its title, so the title has the row's full width;
    /// below them it sits beside.
    func testSettingsRowPutsTheGlyphAboveAtAccessibilitySizes() {
        func frames(_ size: DynamicTypeSize) -> (glyph: CGRect, title: CGRect) {
            let row = SenkoSettingsRowLabel(title: "New automation", symbol: "plus").environment(\.dynamicTypeSize, size)
            return (frame(of: SenkoSettingsRowGlyphKey.self, in: row), frame(of: SenkoSettingsRowTitleKey.self, in: row))
        }
        let large = frames(.large)
        XCTAssertLessThan(large.glyph.maxX, large.title.minX, "beside at the default size")
        let largest = frames(.accessibility5)
        XCTAssertLessThanOrEqual(largest.glyph.maxY, largest.title.minY + 0.5, "above at the largest size")
        XCTAssertEqual(largest.title.minX, largest.glyph.minX, accuracy: 0.5, "the title starts at the row's leading edge")
        XCTAssertTrue(SenkoSettingsRowLabel.stacksGlyph(at: .accessibility1))
        XCTAssertFalse(SenkoSettingsRowLabel.stacksGlyph(at: .xxxLarge))
    }

    /// The in-place passing note shows while its text is set, under its identifier, and clears it after its duration;
    /// with no duration it holds.
    func testInPlacePassingNoteClearsAfterItsDuration() throws {
        final class Box { var text: String? }
        let box = Box()
        box.text = "Pasted as one line"
        let binding = Binding(get: { box.text }, set: { box.text = $0 })
        try exposeAccessibility()
        let hosted = Date()
        let controller = host(SenkoInPlacePassingNote(text: binding, systemImage: "doc.on.clipboard",
                                                      duration: .seconds(2), identifier: "note"))
        XCTAssertTrue(waitForLabel("Pasted as one line", in: controller.view).contains { $0.contains("Pasted as one line") },
                      "shown and read while its text is set")
        XCTAssertTrue(identifiers(in: controller.view).contains("note"), "the note carries its identifier")
        XCTAssertNotNil(box.text)
        let deadline = hosted.addingTimeInterval(10)
        while box.text != nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNil(box.text, "cleared after the duration")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(hosted), 1.9, "and not before it")

        let held = Box()
        held.text = "Held"
        _ = host(SenkoInPlacePassingNote(text: Binding(get: { held.text }, set: { held.text = $0 }), systemImage: "bell",
                                         duration: nil, identifier: "held"))
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        XCTAssertEqual(held.text, "Held", "no duration holds the note")
        XCTAssertEqual(SenkoPassingNote.defaultDuration, .milliseconds(1600))
    }

    /// The Style button styles the old forwarders pointed at (primary, compact secondary, the stretched chip) draw a
    /// disabled button dimmed: each reads the button's own enabled state.
    @MainActor func testStyleButtonStylesDimADisabledButton() throws {
        func render<S: ButtonStyle>(_ style: S, enabled: Bool) throws -> Data {
            let button = Button {} label: { Label("Clone", systemImage: "arrow.down.circle") }
                .buttonStyle(style).disabled(!enabled).frame(width: 240).environment(\.colorScheme, .light)
            let renderer = ImageRenderer(content: button)
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(.senko(.primary), enabled: true), try render(.senko(.primary), enabled: false))
        XCTAssertNotEqual(try render(.senko(.secondary, size: .compact), enabled: true), try render(.senko(.secondary, size: .compact), enabled: false))
        XCTAssertNotEqual(try render(SenkoChipButtonStyle(fillsWidth: true), enabled: true), try render(SenkoChipButtonStyle(fillsWidth: true), enabled: false))
    }

    func testSliderRowTouchHeight() {
        @State var value = 0.5
        let size = fit(SenkoSliderRow("Opacity", value: $value, in: 0...1, format: { "\(Int($0 * 100))%" }), width: 320)
        XCTAssertGreaterThanOrEqual(size.height, 48)
        XCTAssertEqual(SenkoControl.Slider.touchHeight, 48)
        let touch = frame(of: SenkoSliderTouchKey.self, in: SenkoSliderRow("Opacity", value: $value, in: 0...1, format: { "\(Int($0 * 100))%" }))
        XCTAssertGreaterThanOrEqual(touch.height, 48, "the slider control itself is a 48 touch target")
    }

    /// Slides' ember tools: `emberLabel` draws a secondary button's label in ember, the same size; other kinds ignore it.
    @MainActor func testEmberLabelColoursTheSecondaryLabelOnly() throws {
        func render(_ kind: SenkoActionButtonStyle.Kind, ember: Bool) throws -> Data {
            let renderer = ImageRenderer(content: Button {} label: { Label("Split", systemImage: "rectangle.split.2x1") }
                .buttonStyle(.senko(kind, emberLabel: ember)).frame(width: 200).environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(.secondary, ember: true), try render(.secondary, ember: false))
        XCTAssertEqual(try render(.primary, ember: true), try render(.primary, ember: false), "a primary label is onEmber either way")
        let plain = Button {} label: { Label("Split", systemImage: "rectangle.split.2x1") }.buttonStyle(.senko(.secondary))
        let ember = Button {} label: { Label("Split", systemImage: "rectangle.split.2x1") }.buttonStyle(.senko(.secondary, emberLabel: true))
        XCTAssertEqual(fit(ember), fit(plain))
    }

    /// Slides' Accent chips: `emberSelected` fills the selected value chip with ember's tone; unselected looks the same.
    @MainActor func testEmberSelectedValueChip() throws {
        func render(selected: Bool, ember: Bool) throws -> Data {
            let renderer = ImageRenderer(content: SenkoChip(value: "Accent 1", isSelected: selected) {}.emberSelected(ember)
                .environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(selected: true, ember: true), try render(selected: true, ember: false))
        XCTAssertEqual(try render(selected: false, ember: true), try render(selected: false, ember: false))
    }

    /// Code's find and search options: `emberSelected()` on the symbol and asset forms draws the selected chip in ember
    /// (fill and label) at the same size; unselected looks the same.
    @MainActor func testEmberSelectedIconAndAssetChips() throws {
        func render(_ chip: SenkoChip) throws -> Data {
            let renderer = ImageRenderer(content: chip.fixedSize().environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        for selected in [true, false] {
            let symbol = SenkoChip("Match case", systemImage: "textformat", isSelected: selected) {}
            let asset = SenkoChip("Regex", image: "code.regex", isSelected: selected) {}
            if selected {
                XCTAssertNotEqual(try render(symbol.emberSelected()), try render(symbol))
                XCTAssertNotEqual(try render(asset.emberSelected()), try render(asset))
            } else {
                XCTAssertEqual(try render(symbol.emberSelected()), try render(symbol))
                XCTAssertEqual(try render(asset.emberSelected()), try render(asset))
            }
            XCTAssertEqual(fit(symbol.emberSelected()), fit(symbol))
        }
        XCTAssertNotEqual(try render(SenkoChip("Match case", systemImage: "textformat", isSelected: true) {}.emberSelected()),
                          try render(SenkoChip("Match case", systemImage: "textformat", isSelected: true) {}.emberSelected(false)))
    }

    /// `toneFilled` (Photos' Looks open) draws a secondary button differently at the same size; other kinds ignore it.
    @MainActor func testToneFilledSecondary() throws {
        func button(_ kind: SenkoActionButtonStyle.Kind, _ filled: Bool) -> some View {
            Button {} label: { Label("Looks", systemImage: "camera.filters") }
                .buttonStyle(.senko(kind, size: .compact, fullWidth: false, emberLabel: true, toneFilled: filled)).fixedSize()
        }
        func render(_ view: some View) throws -> Data {
            let renderer = ImageRenderer(content: view.environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(button(.secondary, true)), try render(button(.secondary, false)))
        XCTAssertEqual(fit(button(.secondary, true)), fit(button(.secondary, false)))
        XCTAssertFalse(SenkoActionButtonStyle(.primary, toneFilled: true).toneFilled)
    }

    /// `bodyLabel` keeps a compact button's label at the regular size's role: wider than the caption label, still 48 tall.
    func testBodyLabelKeepsTheCompactLabelAtBodySize() {
        func button(_ body: Bool) -> some View {
            Button {} label: { Label("Media", systemImage: "plus") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false, bodyLabel: body)).fixedSize()
        }
        XCTAssertGreaterThan(fit(button(true)).width, fit(button(false)).width)
        XCTAssertEqual(fit(button(true)).height, 48, accuracy: 0.5)
        XCTAssertEqual(SenkoActionButtonStyle(.secondary, size: .compact, bodyLabel: true).labelRole, .body)
        XCTAssertEqual(SenkoActionButtonStyle(.secondary, size: .regular, bodyLabel: true).labelRole, .body)
        XCTAssertEqual(SenkoActionButtonStyle(.secondary, size: .compact).labelRole, .caption)
    }

    /// The row draws the typed-value field in the value text's place, at least 44 × 32 (so the name line is at least
    /// 32 tall); `fillFrom` keeps the row's size (its track is a system slider's background, which `ImageRenderer` does
    /// not draw: the Videos captures show it).
    @MainActor func testSliderRowValueFieldAndFillFrom() throws {
        @State var value = 0.75
        func row() -> SenkoSliderRow { SenkoSliderRow("Pan", value: $value, in: 0...1, format: { "\(Int($0 * 100))%" }) }
        XCTAssertEqual(SenkoSliderRow.Metrics.valueFieldMinWidth, 44)
        XCTAssertEqual(SenkoSliderRow.Metrics.valueFieldMinHeight, 32)
        let field = row().withValueField(text: .constant("0"), id: "pan.value")
        XCTAssertGreaterThanOrEqual(fit(field, width: 320).height,
                                    SenkoSliderRow.Metrics.valueFieldMinHeight + SenkoControl.Slider.touchHeight - 0.5)
        XCTAssertGreaterThanOrEqual(fit(field, width: 320).height, fit(row(), width: 320).height)
        XCTAssertEqual(fit(row().fillingFrom(0.5), width: 320), fit(row(), width: 320))
    }

    /// The popover menu: rows at least 44 tall (the system menu's), the menu at least 220 wide with 6 above and below.
    @MainActor func testPopoverMenuRowsAndWidth() {
        let row = SenkoPopoverMenuRow(Text(verbatim: "Copy"), symbol: "doc.on.doc") {}
        XCTAssertEqual(SenkoPopoverMenuMetrics.rowMinHeight, 44)
        XCTAssertGreaterThanOrEqual(fit(row, width: 240).height, SenkoPopoverMenuMetrics.rowMinHeight - 0.5)
        let menu = SenkoPopoverMenu { SenkoPopoverMenuRow(Text(verbatim: "Cut"), symbol: "scissors") {} }
        let size = fit(menu)
        XCTAssertGreaterThanOrEqual(size.width, SenkoPopoverMenuMetrics.minWidth - 0.5)
        XCTAssertGreaterThanOrEqual(size.height, SenkoPopoverMenuMetrics.rowMinHeight + SenkoSpace.s6 * 2 - 0.5)
    }

    /// The bare slider row draws only the track (no name row) and keeps the 48 touch height.
    func testBareSliderRowHasNoNameRow() {
        @State var value = 0.5
        let full = fit(SenkoSliderRow("Zoom", value: $value, in: 0...1, format: { "\(Int($0 * 100))%" }), width: 200)
        let bare = fit(SenkoSliderRow("Zoom", value: $value, in: 0...1, format: { "\(Int($0 * 100))%" }).hidingLabel(), width: 200)
        XCTAssertLessThan(bare.height, full.height)
        XCTAssertGreaterThanOrEqual(bare.height, SenkoControl.Slider.touchHeight)
    }

    /// The centred slider row (Photos' straighten) keeps the touch height and is one element read with its value.
    func testCentredSliderRowReadsItsValue() throws {
        @State var value = -12.5
        let row = SenkoSliderRow("Straighten", value: $value, in: -45...45, origin: 0, adjustStep: 1,
                                 format: { String(format: "%.1f°", $0) })
        XCTAssertGreaterThanOrEqual(frame(of: SenkoSliderTouchKey.self, in: row).height, SenkoControl.Slider.touchHeight)
        let controller = host(row.frame(width: 320))
        try exposeAccessibility()
        var found: [String] = []
        for _ in 0..<20 {
            controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            found = labels(in: controller.view).filter { $0 == "Straighten" }
            if !found.isEmpty { break }
        }
        XCTAssertEqual(found.count, 1, "the centred row is one element named by its title")
    }

    /// The inline field (no label) is the well alone, shorter than the labelled field by the label line.
    func testInlineFieldHasNoVisibleLabel() {
        let labelled = fit(SenkoField("Layer name") { Text("Layer 1") }, width: 320)
        let inline = fit(SenkoField("Layer name", showsLabel: false) { Text("Layer 1") }, width: 320)
        XCTAssertLessThan(inline.height, labelled.height)
        XCTAssertGreaterThanOrEqual(inline.height, SenkoControl.Field.height)
    }

    /// Photos' adjust ruler: 48 tall as a ruler and as the slim row (the review's ruling: as Android); the finger's position maps to the value with the
    /// travel inset 8 from each end; the dial readout shrinks to 60% at most.
    func testAdjustRulerMetricsAndReadoutFloor() {
        let ruler = SenkoAdjustRuler(value: 0, range: -100...100, origin: 0, form: .ruler, label: Text("Exposure"),
                                     valueText: "0", nudge: 1, onSet: { _ in }, onDrag: { _ in }, onEnd: {}, onStep: { _ in })
        XCTAssertEqual(fit(ruler, width: 300).height, SenkoAdjustRuler.rulerHeight)
        XCTAssertEqual(SenkoAdjustRuler.rulerHeight, 48)
        let slim = SenkoAdjustRuler(value: 0, range: -100...100, origin: nil, form: .slim, label: Text("Exposure"),
                                    valueText: "0", nudge: 1, onSet: { _ in }, onDrag: { _ in }, onEnd: {}, onStep: { _ in })
        XCTAssertEqual(fit(slim, width: 300).height, 48)
        XCTAssertEqual(SenkoAdjustRuler.value(at: 8, width: 216, range: -100...100), -100)
        XCTAssertEqual(SenkoAdjustRuler.value(at: 108, width: 216, range: -100...100), 0)
        XCTAssertEqual(SenkoAdjustRuler.value(at: 208, width: 216, range: -100...100), 100)
        XCTAssertEqual(SenkoAdjustRuler.position(0, width: 216, range: -100...100), 108)
        XCTAssertEqual(SenkoAdjustDialReadout.minScale, 0.6)
        let readout = fit(SenkoAdjustDialReadout(text: "\u{2212}100", color: SenkoColor.ink).frame(width: 44), width: 44)
        XCTAssertLessThanOrEqual(readout.height, SenkoType.micro.uiFont(emphasis: true, sizeCategory: .large).lineHeight + 1,
                                 "a long value stays on one line")
    }

    func testFieldMetrics() {
        XCTAssertEqual(SenkoField<EmptyView>.wellMinHeight, SenkoControl.Field.height)
        XCTAssertEqual(SenkoControl.Field.height, 48)
        let size = fit(SenkoField("Name") { Text("Senko") }, width: 320)
        XCTAssertGreaterThanOrEqual(size.height, SenkoControl.Field.height + SenkoControl.Field.labelGap)
        @State var text = ""
        XCTAssertGreaterThanOrEqual(fit(SenkoSearchField(text: $text, prompt: "Search"), width: 320).height, 48)
    }

    @MainActor func testDisabledFieldDims() throws {
        func render(_ enabled: Bool) throws -> Data {
            let view = SenkoField("Name") { Text("Senko") }.frame(width: 320).disabled(!enabled)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(true), try render(false))
    }

    func testFieldAnnouncesItsLabel() throws {
        @State var text = ""
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 400))
        let controller = UIHostingController(rootView: SenkoField("Project name") { TextField("", text: $text) }.frame(width: 320))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        try exposeAccessibility()
        var found: [String] = []
        for _ in 0..<20 {
            controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            found = labels(in: controller.view).filter { $0 == "Project name" }
            if !found.isEmpty { break }
        }
        XCTAssertEqual(found.count, 1, "the wrapped field is announced by the label, once")
    }

    /// `fieldSpeaks`: the field inside keeps its own spoken name (Code's commit message reads its placeholder, as before
    /// it moved into the Style field); the shown label is not announced instead.
    func testFieldSpeaksKeepsTheInnerFieldsName() throws {
        @State var text = ""
        let controller = host(SenkoField("Message", fieldSpeaks: true) {
            TextField("What this commit does", text: $text)
        }.frame(width: 320))
        try exposeAccessibility()
        let found = waitForLabel("What this commit does", in: controller.view)
        XCTAssertTrue(found.contains("What this commit does"), "the field keeps its own name: \(found)")
        XCTAssertFalse(found.contains("Message"), "the shown label does not replace it: \(found)")
    }

    func testFittedSheetIsAsTallAsItsBarItsBodyAndItsFooter() {
        var fit = SenkoSheetFit()
        XCTAssertNil(fit.height, "nothing measured yet: the sheet keeps the full height")
        fit.reach = 766; fit.region = 710; fit.body = 300.2; fit.footer = 72
        // 56 of bar, the body and the footer, rounded up to a whole point; the bottom inset is the system's to add.
        XCTAssertEqual(fit.height, 429)
        // The sheet at that height measures the same again: the height does not feed itself.
        fit.reach = 429; fit.region = 373
        XCTAssertEqual(fit.height, 429)
        XCTAssertEqual(SenkoSheetFit.detent(height: fit.height, sideRail: false), .height(429))
        XCTAssertEqual(SenkoSheetFit.detent(height: fit.height, sideRail: true), .large, "the rail stands over a shorter sheet")
        XCTAssertEqual(SenkoSheetFit.detent(height: nil, sideRail: false), .large)
    }

    /// `reveal`: changing the id scrolls the sheet's body so that view sits at the top (Code's server sheet start card).
    func testSheetScaffoldRevealScrollsToTheView() throws {
        final class Reveal: ObservableObject { @Published var id: String? }
        struct Probe: View {
            @ObservedObject var reveal: Reveal
            var body: some View {
                SenkoSheetScaffold(title: "Sheet", close: nil, reveal: reveal.id) {
                    ForEach(0..<30, id: \.self) { i in Text(verbatim: "Row \(i)").frame(height: 44).id("row.\(i)") }
                } footer: { EmptyView() }
            }
        }
        let reveal = Reveal()
        // A window in the app's scene: the sheet's scroll position updates only on a scene's render loop.
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 500)
        addTeardownBlock { @MainActor in window.isHidden = true }
        let controller = UIHostingController(rootView: Probe(reveal: reveal))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        func scrollViews(in view: UIView) -> [UIScrollView] {
            ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
        }
        let scrolls = scrollViews(in: controller.view)
        XCTAssertFalse(scrolls.isEmpty)
        let start = scrolls.map(\.contentOffset.y)
        reveal.id = "row.29"
        func moved() -> Bool { zip(scrolls, start).contains { $0.contentOffset.y > $1 + 100 } }
        for _ in 0..<40 where !moved() {
            controller.view.layoutIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(moved(), "the body scrolled to the revealed row: \(scrolls.map(\.contentOffset.y)) from \(start)")
    }

    private final class CountModel: ObservableObject { @Published var value = 0 }

    private struct CountProbe: View {
        @ObservedObject var model: CountModel
        var body: some View { SenkoRollingCount(model.value) }
    }

    /// A number that gains digits is not clipped to the width it had before.
    func testRollingCountMakesRoomForAWiderNumberAtTheLargestTextSize() {
        let model = CountModel()
        model.value = 9
        let controller = host(CountProbe(model: model).environment(\.dynamicTypeSize, .accessibility5))
        let offered = UIView.layoutFittingExpandedSize
        let nine = controller.sizeThatFits(in: offered).width
        model.value = 100
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        controller.view.layoutIfNeeded()
        let alone = fit(Text(100, format: .number).monospacedDigit(), size: .accessibility5).width
        XCTAssertGreaterThan(alone, nine)
        XCTAssertGreaterThanOrEqual(controller.sizeThatFits(in: offered).width, alone - 0.5)
    }

    /// Several changes in one frame end on the last one, read as one value.
    func testRollingCountEndsOnTheLastOfSeveralChangesInOneFrame() throws {
        try exposeAccessibility()
        let model = CountModel()
        let controller = host(CountProbe(model: model))
        model.value = 1
        model.value = 2
        model.value = 3
        _ = waitForLabel("3", in: controller.view)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))   // past the roll
        XCTAssertEqual(labels(in: controller.view), ["3"])
    }

    private final class RevealModel: ObservableObject {
        @Published var isOpen = false
        /// The height the reveal was last laid out at.
        var height: CGFloat = -1
    }

    private struct RevealProbe: View {
        @ObservedObject var model: RevealModel
        var body: some View {
            SenkoReveal(isOpen: model.isOpen) {
                Text("First detail")
                Text("Second detail")
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.height = $0 }
        }
    }

    /// Closed it takes no height; open it is as tall as its content, and a close at once after reverses it.
    func testRevealTakesItsContentsNaturalHeightOnlyWhileOpen() {
        let natural = fit(VStack(spacing: 0) { Text("First detail"); Text("Second detail") }, width: 320).height
        let model = RevealModel()
        let controller = host(RevealProbe(model: model))
        func settledHeight() -> CGFloat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.6))
            controller.view.layoutIfNeeded()
            return model.height
        }
        XCTAssertEqual(settledHeight(), 0, accuracy: 0.5)
        model.isOpen = true
        XCTAssertEqual(settledHeight(), natural, accuracy: 0.5)
        model.isOpen = false
        XCTAssertEqual(settledHeight(), 0, accuracy: 0.5)
        model.isOpen = true
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        model.isOpen = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        model.isOpen = true
        XCTAssertEqual(settledHeight(), natural, accuracy: 0.5)
    }

    func testClosedRevealIsNotReadByAccessibility() throws {
        try exposeAccessibility()
        let model = RevealModel()
        model.isOpen = true
        let controller = host(RevealProbe(model: model))
        XCTAssertTrue(waitForLabel("First detail", in: controller.view).contains("First detail"))
        model.isOpen = false
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(labels(in: controller.view), [])
    }

    /// The open chevron is a "v" in both directions: its arms spread across the top and meet at the bottom.
    func testOpenDisclosureChevronPointsDownInBothDirections() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let ink = try inkRows(SenkoDisclosureChevron(isOpen: true).environment(\.layoutDirection, direction))
            let top = try XCTUnwrap(ink.first), bottom = try XCTUnwrap(ink.last)
            XCTAssertGreaterThan(top.count, 1)
            XCTAssertGreaterThan(top.upperBound - top.lowerBound, 2 * (bottom.upperBound - bottom.lowerBound), "\(direction)")
        }
    }

    /// Closed, it points the way the language reads.
    func testClosedDisclosureChevronPointsForward() throws {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let ink = try inkRows(SenkoDisclosureChevron(isOpen: false).environment(\.layoutDirection, direction))
            // The apex is the middle row: further right than the arm's end in left-to-right, further left otherwise.
            let middle = ink[ink.count / 2], top = try XCTUnwrap(ink.first)
            if direction == .leftToRight {
                XCTAssertGreaterThan(middle.upperBound, top.upperBound)
            } else {
                XCTAssertLessThan(middle.lowerBound, top.lowerBound)
            }
        }
    }

    /// Its glyph is the control size unless the row asks for another token.
    func testDisclosureChevronSizeDefaultsToControlAndIsHonoured() {
        func drawn(_ size: CGFloat) -> CGSize { fit(Image(systemName: "chevron.right").senkoIcon(size)) }
        XCTAssertEqual(fit(SenkoDisclosureChevron(isOpen: false)), drawn(SenkoIconSize.control))
        XCTAssertEqual(fit(SenkoDisclosureChevron(isOpen: false, size: SenkoIconSize.small)), drawn(SenkoIconSize.small))
        XCTAssertNotEqual(drawn(SenkoIconSize.small), drawn(SenkoIconSize.control))
    }

    /// The drawn pixels of `view`, as the leftmost…rightmost ink of each row that has any, top to bottom.
    private func inkRows(_ view: some View) throws -> [ClosedRange<Int>] {
        let side = 40
        let controller = host(view.frame(width: CGFloat(side), height: CGFloat(side)).background(Color.white)
            .ignoresSafeArea(), size: CGSize(width: side, height: side))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            controller.view.drawHierarchy(in: CGRect(x: 0, y: 0, width: side, height: side), afterScreenUpdates: true)
        }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = try XCTUnwrap(CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                              bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(try XCTUnwrap(image.cgImage), in: CGRect(x: 0, y: 0, width: side, height: side))
        return (0..<side).compactMap { row in
            let columns = (0..<side).filter { pixels[(row * side + $0) * 4 + 1] < 200 }
            return columns.first.map { $0...columns[columns.count - 1] }
        }
    }

    /// `view` hosted in a key window of `size`, laid out and given a moment to settle.
    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 320, height: 400)) -> UIHostingController<V> {
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        // Nothing else holds a window that has no scene: keep it until the test ends.
        addTeardownBlock { @MainActor in window.isHidden = true }
        let controller = UIHostingController(rootView: view)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        return controller
    }

    /// Every accessibility label under the hosted view, polled until one contains `wanted` (or 5 s pass).
    private func waitForLabel(_ wanted: String, in view: UIView) -> [String] {
        var found: [String] = []
        for _ in 0..<20 {
            view.setNeedsLayout(); view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            found = labels(in: view)
            if found.contains(where: { $0.contains(wanted) }) { break }
        }
        return found
    }

    /// The spinner's element frame (its nominal square) stays put while the arc turns: VoiceOver's cursor and the
    /// recorded accessibility trees do not move with the rotation.
    func testSpinnerFrameIsTheSameAtTwoMomentsOfItsTurn() throws {
        XCTAssertEqual(fit(SenkoSpinner()).width, SenkoControl.Spinner.regular, accuracy: 0.5, "the nominal size: no caller grows")
        XCTAssertEqual(fit(SenkoSpinner(.small)).height, SenkoControl.Spinner.small, accuracy: 0.5)
        try exposeAccessibility()
        let controller = host(SenkoSpinner().padding(40))
        func spinnerFrame() -> CGRect? {
            var result: CGRect?
            var seen = Set<ObjectIdentifier>()
            func walk(_ object: Any) {
                guard result == nil, let element = object as? NSObject,
                      seen.insert(ObjectIdentifier(element)).inserted else { return }
                if element.accessibilityLabel == "In progress" { result = element.accessibilityFrame; return }
                if let view = object as? UIView {
                    for sub in view.subviews { walk(sub) }
                    for child in view.accessibilityElements ?? [] { walk(child) }
                }
                let count = element.accessibilityElementCount()
                if count != NSNotFound { for index in 0..<count { if let child = element.accessibilityElement(at: index) { walk(child) } } }
            }
            controller.view.setNeedsLayout(); controller.view.layoutIfNeeded()
            walk(controller.view as Any)
            return result
        }
        _ = waitForLabel("In progress", in: controller.view)
        let first = try XCTUnwrap(spinnerFrame(), "the spinner is one element")
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))   // about a third of a turn later
        let second = try XCTUnwrap(spinnerFrame())
        // Equal but for float noise in the accessibility frame's conversion (thousandths of a point).
        XCTAssertEqual(first.minX, second.minX, accuracy: 0.05, "the frame does not follow the turning arc")
        XCTAssertEqual(first.minY, second.minY, accuracy: 0.05, "the frame does not follow the turning arc")
        XCTAssertEqual(first.width, second.width, accuracy: 0.05)
        XCTAssertEqual(first.height, second.height, accuracy: 0.05)
        XCTAssertEqual(first.width, SenkoControl.Spinner.regular, accuracy: 0.5)
    }

    func testActionButtonLoadingDrawsSpinner() throws {
        func button(loading: Bool) -> some View {
            Button { } label: { Label("Save", systemImage: "checkmark") }
                .buttonStyle(.senko(.primary)).senkoLoading(loading)
                .frame(width: 320, height: 120)
        }
        let idle = host(button(loading: false), size: CGSize(width: 320, height: 120))
        let busy = host(button(loading: true), size: CGSize(width: 320, height: 120))
        XCTAssertEqual(fit(button(loading: true)).height, fit(button(loading: false)).height, accuracy: 0.5,
                       "loading keeps the button's size")
        try exposeAccessibility()
        let found = waitForLabel("In progress", in: busy.view)
        XCTAssertTrue(found.contains { $0.contains("In progress") }, "the spinner is drawn: \(found)")
        XCTAssertFalse(waitForLabel("In progress", in: idle.view).contains { $0.contains("In progress") }, "no spinner while idle")
    }

    /// Every accessibility element under `view`.
    private func elements(in view: UIView) -> [NSObject] {
        var found: [NSObject] = []
        var seen = Set<ObjectIdentifier>()
        func walk(_ object: NSObject) {
            guard seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(object) }
            if let view = object as? UIView { view.subviews.forEach(walk) }
            for child in object.accessibilityElements ?? [] { if let c = child as? NSObject { walk(c) } }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                for index in 0..<count { if let c = object.accessibilityElement(at: index) as? NSObject { walk(c) } }
            }
        }
        walk(view)
        return found
    }

    /// VoiceOver's activate (the same action as a tap) runs an idle button and not a loading one, which reads dimmed.
    func testActionButtonLoadingIgnoresActivation() throws {
        final class Count { var value = 0 }
        try exposeAccessibility()
        func activate(loading: Bool) throws -> (presses: Int, traits: UIAccessibilityTraits) {
            let count = Count()
            let controller = host(Button { count.value += 1 } label: { Label("Save", systemImage: "checkmark") }
                .buttonStyle(.senko(.primary)).senkoLoading(loading).frame(width: 320, height: 120),
                                  size: CGSize(width: 320, height: 120))
            _ = waitForLabel("Save", in: controller.view)
            let element = try XCTUnwrap(elements(in: controller.view).first { ($0.accessibilityLabel ?? "").contains("Save") },
                                        "the button stays in the accessibility tree (loading: \(loading))")
            _ = element.accessibilityActivate()
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            return (count.value, element.accessibilityTraits)
        }
        let idle = try activate(loading: false)
        XCTAssertEqual(idle.presses, 1, "an idle button runs its action")
        XCTAssertFalse(idle.traits.contains(.notEnabled))
        let busy = try activate(loading: true)
        XCTAssertEqual(busy.presses, 0, "a loading button does not")
        XCTAssertTrue(busy.traits.contains(.notEnabled), "a loading button reads dimmed")
    }

    func testFieldErrorLine() throws {
        XCTAssertEqual(SenkoField<EmptyView>.edge(focused: false, hasError: true), SenkoColor.error)
        XCTAssertEqual(SenkoField<EmptyView>.edge(focused: true, hasError: true), SenkoColor.error, "the error wins over focus")
        XCTAssertEqual(SenkoField<EmptyView>.edge(focused: true, hasError: false), SenkoColor.ember)
        XCTAssertEqual(SenkoField<EmptyView>.edge(focused: false, hasError: false), SenkoColor.line)
        let plain = fit(SenkoField("Name") { Text("Senko") }, width: 320)
        let withHelp = fit(SenkoField("Name", help: "Shown on the cover") { Text("Senko") }, width: 320)
        XCTAssertGreaterThan(withHelp.height, plain.height, "the help line takes room below the well")
        @State var text = ""
        let controller = host(SenkoField("Project name", error: "A name is required") { TextField("", text: $text) }
            .frame(width: 320))
        try exposeAccessibility()
        let found = waitForLabel("A name is required", in: controller.view)
        XCTAssertTrue(found.contains { $0.contains("A name is required") }, "the error text is announced: \(found)")
    }

    func testSectionEmptyFitsNarrowWidth() {
        let size = fit(SenkoSectionEmpty("Nothing here yet", systemImage: "tray",
                                         message: "Things you add will show up in this section."), width: 280)
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertTrue(size.height.isFinite)
        XCTAssertLessThanOrEqual(size.width, 280.5)
        let withAction = fit(SenkoSectionEmpty("Nothing here yet", message: "Add one.") {
            Button { } label: { Label("Add", systemImage: "plus") }.buttonStyle(.senko(.secondary, size: .compact))
        }, width: 280)
        XCTAssertGreaterThan(withAction.height, fit(SenkoSectionEmpty("Nothing here yet", message: "Add one."), width: 280).height,
                             "the action slot takes room only when given")
    }

    /// A title and its message: two texts, the message on its own line, read as one element "title, message".
    func testBannerTitleAndMessageAreSeparateTextsReadInOrder() throws {
        func banner(_ message: Text?) -> some View {
            SenkoBanner(text: Text(verbatim: "Sync paused"), message: message, symbol: "exclamationmark.triangle.fill",
                        lines: .wrap, severity: .warning) { EmptyView() }
        }
        let titleOnly = fit(banner(nil), width: 360)
        let withMessage = fit(banner(Text(verbatim: "Turn on iCloud")), width: 360)
        XCTAssertGreaterThan(withMessage.height, titleOnly.height + 10, "the message starts its own line")

        try exposeAccessibility()
        let controller = host(banner(Text(verbatim: "Turn on iCloud")).frame(width: 360), size: CGSize(width: 360, height: 200))
        let found = waitForLabel("Sync paused", in: controller.view)
        let element = try XCTUnwrap(found.first { $0.contains("Sync paused") })
        let title = try XCTUnwrap(element.range(of: "Sync paused")), message = try XCTUnwrap(element.range(of: "Turn on iCloud"))
        XCTAssertLessThan(title.lowerBound, message.lowerBound, "the title is read before the message")
        XCTAssertFalse(found.contains("Turn on iCloud"), "the message is not a separate element")
    }

    func testWrapBannerKeepsActionsBesideWhileTheTextFitsWrapped() {
        func banner(_ lines: SenkoBannerLines) -> some View {
            SenkoBanner(text: Text(verbatim: "Background task interrupted. Enable enhanced background"),
                        symbol: "exclamationmark.triangle.fill", lines: lines) {
                Button { } label: { Label("Later", systemImage: "clock") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            }
        }
        // Wide enough for the text to keep half the banner beside the action: `.wrap` lays out like `.two`.
        XCTAssertEqual(fit(banner(.wrap), width: 560).height, fit(banner(.two), width: 560).height, accuracy: 1,
                       "the action stays beside the wrapped text")
        // Beside the action the text would get less than half: the action moves under it.
        XCTAssertGreaterThan(fit(banner(.wrap), width: 250).height, fit(banner(.two), width: 250).height + 20,
                             "the action moves under the text")
    }

    /// A labelled action ending the row under the text: the bottom inset matches the 12 leading inset (an icon
    /// button's row keeps the 6), so a capsule never meets the card's bottom edge.
    func testWrapBannerBottomInsetUnderALabelledActionMatchesTheLeadingInset() {
        func banner(_ edge: SenkoBannerActionEdge) -> some View {
            SenkoBanner(text: Text(verbatim: "Background task interrupted. Enable enhanced background"),
                        symbol: "exclamationmark.triangle.fill", lines: .wrap, actionEdge: edge) {
                Button { } label: { Label("Later", systemImage: "clock") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            }
        }
        let icon = fit(banner(.icon), width: 250).height
        let control = fit(banner(.control), width: 250).height
        XCTAssertGreaterThanOrEqual(control - icon, SenkoSpace.s12 - SenkoSpace.s6 - 0.5,
                                    "the bottom inset under the action row is the leading inset")
    }

    /// Two actions under a one-line text: beside while the text keeps half the banner, then one row under it, then
    /// stacked only when that row does not fit.
    func testWrapBannerPutsTwoActionsInOneRowUnderTheTextBeforeStacking() {
        func banner() -> some View {
            SenkoBanner(text: Text(verbatim: "Sync paused"), symbol: "exclamationmark.triangle.fill", lines: .wrap) {
                Button { } label: { Label("Later", systemImage: "clock") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                Button { } label: { Label("Turn on", systemImage: "icloud") }
                    .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
            }
        }
        let beside = fit(banner(), width: 640).height
        let oneRow = fit(banner(), width: 300).height
        let stacked = fit(banner(), width: 160).height
        XCTAssertGreaterThan(oneRow, beside + 10, "under the text, not beside it")
        XCTAssertLessThan(oneRow, beside + SenkoControl.hitArea, "the two actions share one row")
        XCTAssertGreaterThan(stacked, oneRow + SenkoControl.hitArea - 8, "a row too wide for the banner stacks")
    }

    /// A value near 0 keeps the track's round end: the bar's top-leading corner stays empty (a capsule of the fill's own
    /// width drew a square-edged tick there).
    @MainActor func testProgressBarSliverFollowsTheRoundEnd() throws {
        let renderer = ImageRenderer(content: SenkoProgressBar(value: 0.001).frame(width: 300).environment(\.colorScheme, .light))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.cgImage)
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let alphaInfo = image.alphaInfo
        let alphaIndex = (alphaInfo == .premultipliedFirst || alphaInfo == .first) ? 0 : 3
        XCTAssertEqual(data[alphaIndex], 0, "the top-leading corner is outside the round end")
    }

    /// The indeterminate bar: the token's 4 pt, or a shorter parent's height (the 2 pt strip), read as in progress.
    func testIndeterminateProgressBarTakesAShorterParentAndReadsInProgress() throws {
        XCTAssertEqual(fit(SenkoProgressBar(), width: 300).height, SenkoControl.progressBarHeight, accuracy: 0.5)
        XCTAssertEqual(fit(SenkoProgressBar().frame(height: SenkoSpace.s2), width: 300).height, SenkoSpace.s2, accuracy: 0.5)
        XCTAssertEqual(fit(SenkoProgressBar(value: 0.5), width: 300).height, SenkoControl.progressBarHeight, accuracy: 0.5)
        try exposeAccessibility()
        let controller = host(SenkoProgressBar().frame(width: 300), size: CGSize(width: 320, height: 100))
        let found = waitForLabel("In progress", in: controller.view)
        XCTAssertTrue(found.contains("In progress"), "announced as progress with no measure: \(found)")
    }

    /// The in-card size: a fixed-height rich card's action hugs its label (12 / 6 on tokens, no minimum height or hit
    /// frame) and keeps the card's type role; the other sizes keep their metrics.
    func testInCardActionSize() {
        let inCard = SenkoActionButtonStyle.Size.inCard
        XCTAssertEqual(inCard.drawnHeight, 0)
        XCTAssertEqual(inCard.hitHeight, 0)
        XCTAssertEqual(inCard.padding.horizontal, SenkoSpace.s12)
        XCTAssertEqual(inCard.padding.vertical, SenkoSpace.s6)
        XCTAssertFalse(SenkoActionButtonStyle(.secondary, size: .inCard).appliesLabelRole)
        XCTAssertTrue(SenkoActionButtonStyle(.secondary, size: .compact).appliesLabelRole)
        XCTAssertEqual(SenkoActionButtonStyle.Size.regular.padding.horizontal, 20)
        XCTAssertEqual(SenkoActionButtonStyle.Size.compact.padding.vertical, 8)
    }

    /// The tool row button style: a destructive role draws its label in error on the same tile; disabled dims it.
    @MainActor func testToolRowStyleDestructiveAndDisabled() throws {
        func render(role: ButtonRole?, enabled: Bool = true) throws -> Data {
            let renderer = ImageRenderer(content: Button(role: role) {} label: { Label("Remove point", systemImage: "minus.circle") }
                .buttonStyle(.senkoTool).disabled(!enabled).frame(width: 240).environment(\.colorScheme, .light))
            renderer.scale = 1
            return try XCTUnwrap(renderer.uiImage?.pngData())
        }
        XCTAssertNotEqual(try render(role: .destructive), try render(role: nil))
        XCTAssertNotEqual(try render(role: nil, enabled: false), try render(role: nil))
    }

    /// Fit text: a role's font at a fitted scale or capped to a line height, never under the fit floor (9).
    func testFitTextScalesAndStopsAtTheFloor() {
        let micro = UIFont.systemFont(ofSize: 11)
        XCTAssertEqual(SenkoType.fitFloor, 9)
        XCTAssertEqual(SenkoFitText.font(micro, scale: 0.85).pointSize, 11 * 0.85, accuracy: 0.0001)
        XCTAssertEqual(SenkoFitText.font(micro, scale: 1).pointSize, 11)
        XCTAssertEqual(SenkoFitText.font(micro, scale: 0.5).pointSize, 9)
        let large = UIFont.systemFont(ofSize: 30)
        XCTAssertEqual(SenkoFitText.font(large, lineHeightAtMost: 100).pointSize, 30)
        let capped = SenkoFitText.font(large, lineHeightAtMost: 29)
        XCTAssertEqual(capped.pointSize, floor(30 * 29 / large.lineHeight * 10) / 10, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(capped.lineHeight, 29 + 0.5)
        XCTAssertEqual(SenkoFitText.font(large, lineHeightAtMost: 2).pointSize, 9)
    }

    /// The banner draws text, title, detail and action labels in `body` emphasis and a message in `body`: 15, as
    /// Android's `labelLarge` (it was the system footnote on iOS).
    func testBannerTextIsTheBodyRoleAsAndroidsLabelLarge() {
        XCTAssertEqual(SenkoBannerRules.textType, .body)
        XCTAssertEqual(SenkoBannerRules.textType.size, 15)
        XCTAssertTrue(SenkoBannerRules.textType.hasEmphasis, "the text and actions use the medium form")
        // At the largest size a title and its message still fit a phone-wide banner beside a labelled action.
        let banner = SenkoBanner(text: Text(verbatim: "Hintergrundaufgabe unterbrochen"),
                                 message: Text(verbatim: "Erweiterte Hintergrundausführung aktivieren"),
                                 symbol: "exclamationmark.triangle.fill", lines: .wrap, actionEdge: .control) {
            Button { } label: { Label("Später", systemImage: "clock") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        }
        let size = fit(banner, width: 360, size: .accessibility5)
        XCTAssertLessThanOrEqual(size.width, 360.5, "the banner keeps to its width at AX5")
        XCTAssertTrue(size.height.isFinite)
    }

    /// Every banner form moves its actions under the text when beside it the text would keep less than its share
    /// (a third; half for `.wrap`), and stacks them when one row under it does not fit either.
    func testBannerArrangementRule() {
        func arrangement(_ lines: SenkoBannerLines, _ content: CGFloat, actions: CGFloat, bar: CGFloat = 0) -> SenkoBannerArrangement {
            SenkoBannerRules.arrangement(lines: lines, contentWidth: content, glyphWidth: 20, barWidth: bar,
                                         actionsWidth: actions, hasActions: true)
        }
        // 20 glyph + 10 + share + 20 + actions.
        XCTAssertEqual(arrangement(.one, 300, actions: 150), .beside)   // 20 + 10 + 100 + 20 + 150 = 300
        XCTAssertEqual(arrangement(.one, 300, actions: 151), .under)
        XCTAssertEqual(arrangement(.two, 300, actions: 151), .under)
        XCTAssertEqual(arrangement(.wrap, 300, actions: 100), .beside)  // 20 + 10 + 150 + 20 + 100 = 300
        XCTAssertEqual(arrangement(.wrap, 300, actions: 101), .under)
        XCTAssertEqual(arrangement(.one, 300, actions: 290), .under)    // 10 + 290 = 300 under the text
        XCTAssertEqual(arrangement(.one, 300, actions: 291), .stacked)
        XCTAssertEqual(arrangement(.one, 300, actions: 76, bar: 64), .beside)  // 20 + 10 + 100 + 20 + 74 + 76 = 300
        XCTAssertEqual(arrangement(.one, 300, actions: 77, bar: 64), .under, "the bar counts beside the text")
        XCTAssertEqual(SenkoBannerRules.arrangement(lines: .one, contentWidth: 10, glyphWidth: 20, barWidth: 0,
                                                    actionsWidth: 0, hasActions: false), .beside, "no actions: nothing moves")
    }

    /// A one-line banner with labelled actions at the largest text size and long labels keeps to its width: the
    /// actions move under the text (then stack) instead of running past the edge, as they do at 640.
    func testOneLineBannerWithLongLabelsMovesItsActionsUnderAtTheLargestSize() {
        func banner() -> some View {
            SenkoBanner(text: Text(verbatim: "Sprachaufnahme 0:42"), symbol: "mic", actionEdge: .control) {
                Button { } label: { Label("Остановить и сохранить", systemImage: "stop.circle") }
                    .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                Button { } label: { Label("Отклонить", systemImage: "trash") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            }
        }
        let wide = fit(banner(), width: 900)
        let phone = fit(banner(), width: 390)
        let largest = fit(banner(), width: 390, size: .accessibility5)
        XCTAssertLessThanOrEqual(phone.width, 390.5, "the banner keeps to the phone's width")
        XCTAssertGreaterThan(phone.height, wide.height + 20, "on a phone the actions sit under the text")
        XCTAssertLessThanOrEqual(largest.width, 390.5, "at AX5 the banner keeps to its width")
        XCTAssertGreaterThan(largest.height, phone.height + SenkoControl.hitArea - 8, "at AX5 the long actions stack")
    }

    /// Actions under the text: the card keeps the leading inset above the text too (it sat about 1 pt from the top
    /// edge); beside them the old insets stay (none over one line, 6 over several).
    func testBannerTopInsetIsTheLeadingInsetWhenTheActionsSitUnderTheText() {
        for inset in [SenkoSpace.s12, SenkoSpace.s14] {
            XCTAssertEqual(SenkoBannerRules.topInset(.under, multiline: false, leadingInset: inset), inset)
            XCTAssertEqual(SenkoBannerRules.topInset(.stacked, multiline: false, leadingInset: inset), inset)
            XCTAssertEqual(SenkoBannerRules.topInset(.under, multiline: true, leadingInset: inset), inset)
            XCTAssertEqual(SenkoBannerRules.topInset(.beside, multiline: false, leadingInset: inset), SenkoSpace.s0)
            XCTAssertEqual(SenkoBannerRules.topInset(.beside, multiline: true, leadingInset: inset), SenkoSpace.s6)
        }
        // Rendered: the voice-over notice at a phone's width, default size, actions under the text. Its height is the
        // top inset, the text's line, the row gap, the action row and the bottom inset: both insets the leading 12.
        let action = Button { } label: { Label("Stop and save", systemImage: "record.circle") }
            .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
        let banner = SenkoBanner(text: Text(verbatim: "Voice-over · 42 s"), symbol: "mic.fill") {
            action
            Button { } label: { Label("Discard", systemImage: "trash") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        }
        let line = fit(Text(verbatim: "Voice-over · 42 s").senkoType(SenkoBannerRules.textType, emphasis: true)).height
        let row = fit(action).height
        // The banner's own outer bottom margin (8) when it is not floating.
        let height = fit(banner, width: 300).height - SenkoSpace.s8
        XCTAssertGreaterThan(height, row + line, "at 300 the actions sit under the text")
        XCTAssertGreaterThanOrEqual(height + 0.5, SenkoSpace.s12 + line + SenkoBannerRules.rowGap + row + SenkoSpace.s12,
                                    "12 above the text as below the action row")
    }

    /// The trailing edge comes from the last action: a labelled one gets the leading inset, an icon button's square
    /// target the small one, as when the caller named the edge.
    func testBannerReadsItsActionEdgeFromTheLastAction() {
        func labelled(_ edge: SenkoBannerActionEdge?) -> some View {
            SenkoBanner(text: Text(verbatim: "Background task interrupted. Enable enhanced background"),
                        symbol: "exclamationmark.triangle.fill", lines: .wrap, actionEdge: edge) {
                Button { } label: { Label("Later", systemImage: "clock") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
            }
        }
        func icon(_ edge: SenkoBannerActionEdge?) -> some View {
            SenkoBanner(text: Text(verbatim: "Background task interrupted. Enable enhanced background"),
                        symbol: "exclamationmark.triangle.fill", lines: .wrap, actionEdge: edge) {
                Button { } label: { Label("Later", systemImage: "clock") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                SenkoIconButton("xmark", label: "Dismiss") { }
            }
        }
        XCTAssertEqual(fit(labelled(nil), width: 250).height, fit(labelled(.control), width: 250).height, accuracy: 0.5)
        XCTAssertGreaterThan(fit(labelled(nil), width: 250).height, fit(labelled(.icon), width: 250).height + 4,
                             "a labelled last action is read as the control edge")
        XCTAssertEqual(fit(icon(nil), width: 250).height, fit(icon(.icon), width: 250).height, accuracy: 0.5,
                       "an icon button's square target is read as the icon edge")
    }

    /// At the accessibility text sizes a labelled action goes under the text at any width, as the per-caller switches
    /// it replaces did; an icon-only dismiss may stay beside.
    func testBannerPutsLabelledActionsUnderTheTextAtAccessibilitySizesOnWideWindows() {
        let labelled = SenkoBanner(text: Text(verbatim: "Updated by Senko"), symbol: nil) {
            Button { } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        }
        let icon = SenkoBanner(text: Text(verbatim: "Updated by Senko"), symbol: nil) {
            SenkoIconButton("xmark", label: "Dismiss") { }
        }
        let text = fit(Text(verbatim: "Updated by Senko").senkoType(SenkoBannerRules.textType, emphasis: true),
                       size: .accessibility3).height
        let action = fit(Button { } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
            .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false)), size: .accessibility3).height
        XCTAssertGreaterThan(fit(labelled, width: 900, size: .accessibility3).height, text + action,
                             "under the text on a wide window")
        XCTAssertLessThan(fit(labelled, width: 900).height, text + action, "beside it at the default size")
        XCTAssertLessThan(fit(icon, width: 900, size: .accessibility3).height, text + SenkoControl.hitArea,
                          "an icon-only dismiss stays beside")
        XCTAssertEqual(SenkoBannerRules.arrangement(lines: .one, contentWidth: 900, glyphWidth: 20, barWidth: 0,
                                                    actionsWidth: 80, hasActions: true, besideAllowed: false), .under)
        XCTAssertEqual(SenkoBannerRules.arrangement(lines: .one, contentWidth: 100, glyphWidth: 20, barWidth: 0,
                                                    actionsWidth: 95, hasActions: true, besideAllowed: false), .stacked)
    }

    /// History's Select all in select mode, in a List row of the sidebar's header width: one line at its own width in
    /// the 48 hit height, not the list row's label look (an 80 × 164 capsule with only its icon drawn).
    func testHistorySelectAllKeepsOneLineInAListRow() throws {
        try exposeAccessibility()
        let list = List {
            HStack {
                Text(verbatim: "1 selected").senkoType(.micro)
                Spacer()
                SenkoHome.selectAllAction(allSelected: false, accessibilitySize: false) { }
            }
        }
        .listStyle(.plain)
        let controller = host(list.frame(width: 272, height: 300), size: CGSize(width: 272, height: 300))
        _ = waitForLabel("Select all", in: controller.view)
        let element = try XCTUnwrap(elements(in: controller.view).first { $0.accessibilityLabel == "Select all" },
                                    "the control is one element")
        let frame = element.accessibilityFrame
        XCTAssertLessThanOrEqual(frame.height, SenkoControl.hitArea + 0.5, "one line: \(frame)")
        XCTAssertGreaterThan(frame.width, frame.height * 2, "icon and title side by side: \(frame)")
    }

    /// `wideActions`: the three full-size actions of Code's empty library keep one row on the Duo's inner display
    /// (they no longer fit the 472 column with the Style sizes), and still wrap on a phone.
    func testEmptyStateWideActionsKeepOneRowOnAWideWindow() throws {
        XCTAssertEqual(SenkoEmptyState<EmptyView>.actionsWidth(page: 951), (951 - 48 + 472) / 2, accuracy: 0.01)
        XCTAssertEqual(SenkoEmptyState<EmptyView>.actionsWidth(page: 390), 390 - 48, accuracy: 0.01)
        @ViewBuilder func actions() -> some View {
            Button { } label: { Label("New project", systemImage: "plus") }.buttonStyle(.senko(.primary))
            Button { } label: { Label("Clone from URL", systemImage: "arrow.down.circle") }.buttonStyle(.senko(.secondary))
            Button { } label: { Label("Open folder", systemImage: "folder") }.buttonStyle(.senko(.secondary))
        }
        func state(_ wide: Bool) -> some View {
            SenkoEmptyState(title: "No projects yet", message: "Start a new project.", symbol: "folder", wideActions: wide) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: SenkoSpace.s8) { actions() }
                    VStack(alignment: .leading, spacing: SenkoSpace.s8) { actions() }
                }
            }
        }
        try exposeAccessibility()
        func frames(_ view: some View, width: CGFloat) -> [CGRect] {
            let controller = host(view.frame(width: width, height: 600), size: CGSize(width: width, height: 600))
            _ = waitForLabel("Open folder", in: controller.view)
            let found = elements(in: controller.view)
            return ["New project", "Clone from URL", "Open folder"].compactMap { name in
                found.first { $0.accessibilityLabel == name }?.accessibilityFrame
            }
        }
        let wide = frames(state(true), width: 951)
        XCTAssertEqual(wide.count, 3)
        XCTAssertEqual(Set(wide.map { Int($0.midY.rounded()) }).count, 1, "one row on the wide display: \(wide)")
        let column = frames(state(false), width: 951)
        XCTAssertEqual(Set(column.map { Int($0.midY.rounded()) }).count, 3, "the 472 column alone stacks them: \(column)")
        let phone = frames(state(true), width: 390)
        XCTAssertEqual(Set(phone.map { Int($0.midY.rounded()) }).count, 3, "a phone still wraps: \(phone)")
    }

    /// The gallery's wrapped forward label at its own width (4 hit areas): the title wraps whole inside the capsule,
    /// never squeezed to an ellipsis. Rendered to STYLE_SHOTS for the capture.
    func testForwardLabelWrapsWholeAtTheGalleryWidth() throws {
        let title = "Find the plan that suits the way you work"
        let width = SenkoControl.hitArea * 4
        let button = Button {} label: { Label(title, systemImage: "arrow.forward") }
            .buttonStyle(.senko(.primary, arrangement: .forward))
            .frame(maxWidth: width)
        let oneLine = fit(Text(verbatim: "Find").senkoType(.body, emphasis: true)).height
        // As the gallery lays it out: a leading column of a page's width, the button capped at 4 hit areas.
        let state = VStack(alignment: .leading) { button }.frame(width: SenkoControl.hitArea * 12, alignment: .leading)
            .environment(\.colorScheme, .light)
        XCTAssertGreaterThanOrEqual(fit(state, width: SenkoControl.hitArea * 12).height,
                                    oneLine * 3 + SenkoControl.Action.paddingVertical * 2 - 1, "the title wraps whole over several lines")
        if let folder = ProcessInfo.processInfo.environment["STYLE_SHOTS"] {
            let shot = ImageRenderer(content: state.padding(SenkoSpace.s16).background(SenkoColor.paper))
            shot.scale = 3
            try shot.uiImage?.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("style-gallery-wrapped-label.png"))
        }
    }

    /// The fit rule's named degrees, and the Style and screen constants built on them.
    func testFitScalesAreTheNamedDegrees() {
        XCTAssertEqual(SenkoFitScale.allCases.map(\.factor), [0.85, 0.8, 0.7, 0.6])
        XCTAssertEqual(SenkoAdjustDialReadout.minScale, SenkoFitScale.most.factor)
        XCTAssertEqual(SenkoToolRowStyle.labelMinScale, SenkoFitScale.slight.factor)
        XCTAssertEqual(SlideRibbon.captionScale, 0.85, accuracy: 0.0001)
        XCTAssertEqual(EditorChipRow.minScale, 0.7, accuracy: 0.0001)
        // A label that fits its room is drawn at full size whatever its degree.
        let plain = fit(Text(verbatim: "Crop").senkoType(.micro).lineLimit(1).fixedSize())
        let fitted = fit(Text(verbatim: "Crop").senkoType(.micro).lineLimit(1).senkoFit(.most).fixedSize())
        XCTAssertEqual(plain.width, fitted.width, accuracy: 0.5)
    }

    /// The mark and the row glyph column take named sizes only: the icon tokens and the named Style sizes.
    func testMarkSizesAndGlyphColumnsAreNamedSizes() {
        XCTAssertEqual(SenkoMarkSize.small.points, SenkoIconSize.small)
        XCTAssertEqual(SenkoMarkSize.inline.points, SenkoIconSize.inline)
        XCTAssertEqual(SenkoMarkSize.control.points, SenkoIconSize.control)
        XCTAssertEqual(SenkoMarkSize.large.points, SenkoIconSize.large)
        XCTAssertEqual(SenkoMarkSize.display.points, SenkoIconSize.display)
        XCTAssertEqual(SenkoMarkSize.hero.points, SenkoIconSize.hero)
        XCTAssertEqual(SenkoMarkSize.mode.points, 20)
        XCTAssertEqual(SenkoMarkSize.emptyState.points, 35)
        XCTAssertEqual(SenkoMarkSize.lockup.points, 56)
        // A scaled mark starts at its named size and grows with the text, never past its cap.
        XCTAssertEqual(fit(SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: .display)).width, 24, accuracy: 0.5)
        XCTAssertGreaterThan(fit(SenkoMark.scaledImage(base: .small, relativeTo: .body), size: .accessibility3).width, 14.5)
        XCTAssertEqual(fit(SenkoMark.scaledImage(base: .large, relativeTo: .body, upTo: .display), size: .accessibility5).width,
                       SenkoMarkSize.display.points, accuracy: 0.5)
        XCTAssertEqual(fit(SenkoMark.image(size: .emptyState)).width, 35, accuracy: 0.5)

        XCTAssertEqual(SenkoGlyphColumn.settings.points, 28)
        XCTAssertEqual(SenkoGlyphColumn.circle.points, SenkoControl.Circle.diameter)
        XCTAssertEqual(SenkoGlyphColumn.large.points, SenkoIconSize.large)
        XCTAssertEqual(fit(SenkoRowGlyph("star")).width, 28, accuracy: 0.5, "the Settings column by default")
        let square = fit(SenkoRowGlyph("plus", width: .circle, square: true))
        XCTAssertEqual(square.width, 40, accuracy: 0.5)
        XCTAssertEqual(square.height, 40, accuracy: 0.5)
    }

    func testPassingNoteReplacesPrevious() {
        SenkoPassingNote.show("First", systemImage: "checkmark")
        SenkoPassingNote.show("Second", systemImage: "checkmark", duration: .milliseconds(50))
        XCTAssertEqual(SenkoPassingNote.currentText, "Second")
        XCTAssertEqual(SenkoPassingNote.visibleCount, 1)
    }

    /// The window-hosted note sits over the composer and bottom controls: taps under it must reach them.
    func testWindowHostedPassingNoteLetsTouchesThrough() throws {
        let id = SenkoPassingNote.show("Copied", systemImage: "checkmark", duration: nil)
        defer { if let id { SenkoPassingNote.dismiss(id) } }
        XCTAssertEqual(try XCTUnwrap(SenkoPassingNote.hostTakesTouches, "the note is hosted in the key window"), false)
    }

    func testPassingNoteHeldUntilReplacedOrDismissed() throws {
        SenkoPassingNote.show("Pulling", systemImage: "icloud.and.arrow.up", duration: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(2.0))
        XCTAssertEqual(SenkoPassingNote.currentText, "Pulling", "a held note outlives the default duration")
        SenkoPassingNote.show("Pulled", systemImage: "icloud.and.arrow.up", duration: .milliseconds(4000))
        XCTAssertEqual(SenkoPassingNote.currentText, "Pulled")
        XCTAssertEqual(SenkoPassingNote.visibleCount, 1)
        let held = SenkoPassingNote.show("Held again", systemImage: "icloud.and.arrow.up", duration: nil)
        SenkoPassingNote.dismiss(try XCTUnwrap(held))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertNil(SenkoPassingNote.currentText, "dismiss takes a held note away")
    }

    /// Leaves no note on screen, so that the next one shown arrives as a first note rather than taking the place of
    /// one an earlier test left up or leaving.
    private func clearPassingNote() {
        if let id = SenkoPassingNote.show("Clearing", systemImage: "checkmark", duration: nil) {
            SenkoPassingNote.dismiss(id)
        }
        let deadline = Date().addingTimeInterval(10)
        while SenkoPassingNote.hostView != nil, Date() < deadline { spin(0.05) }
    }

    func testPassingNoteEndsAtRestAfterAppearing() throws {
        clearPassingNote()
        let id = try XCTUnwrap(SenkoPassingNote.show("Copied", systemImage: "checkmark", duration: nil))
        defer { SenkoPassingNote.dismiss(id) }
        let view = try XCTUnwrap(SenkoPassingNote.hostView)
        XCTAssertNotNil(view.layer.animation(forKey: "transform"), "it rises into place")
        XCTAssertNotNil(view.layer.animation(forKey: "opacity"), "and fades in")
        let rising = try XCTUnwrap(view.layer.animation(forKey: "transform") as? CABasicAnimation)
        let start = try XCTUnwrap(rising.fromValue as? NSValue).caTransform3DValue
        XCTAssertEqual(start.m42, SenkoMotion.rise, "from below its place")
        spin(0.5)
        XCTAssertEqual(SenkoPassingNote.hostTransform, .identity)
        XCTAssertEqual(view.alpha, 1)
    }

    func testPassingNoteLeavesOverTheQuickExit() throws {
        clearPassingNote()
        let id = try XCTUnwrap(SenkoPassingNote.show("Copied", systemImage: "checkmark", duration: nil))
        defer { SenkoPassingNote.dismiss(id) }
        let view = try XCTUnwrap(SenkoPassingNote.hostView)
        let arriving = try XCTUnwrap(view.layer.animation(forKey: "opacity")).duration
        XCTAssertEqual(arriving, SenkoMotion.standard, accuracy: 0.001)
        let deadline = Date().addingTimeInterval(10)
        while !(view.layer.animationKeys() ?? []).isEmpty, Date() < deadline { spin(0.05) }
        XCTAssertEqual(view.layer.animationKeys() ?? [], [], "arrived")

        SenkoPassingNote.dismiss(id)
        let leaving = try XCTUnwrap(view.layer.animation(forKey: "opacity")).duration
        XCTAssertEqual(leaving, SenkoMotion.quick, accuracy: 0.001)
        XCTAssertLessThan(leaving, arriving, "it leaves faster than it arrived")
    }

    /// A note that takes another's place is there at once: a second rise would read as a bounce.
    func testAReplacingPassingNoteStandsAtRestAtOnce() throws {
        SenkoPassingNote.show("Pulling", systemImage: "icloud.and.arrow.down", duration: nil)
        let first = try XCTUnwrap(SenkoPassingNote.hostView)
        let id = try XCTUnwrap(SenkoPassingNote.show("Pulled", systemImage: "checkmark", duration: nil))
        defer { SenkoPassingNote.dismiss(id) }
        let second = try XCTUnwrap(SenkoPassingNote.hostView)
        XCTAssertNil(first.superview, "the replaced note goes without an exit")
        XCTAssertEqual(second.layer.animationKeys() ?? [], [])
        XCTAssertEqual(second.transform, .identity)
        XCTAssertEqual(second.alpha, 1)
    }

    /// Taken away while it is still rising, by the caller, by its time or by a replacement, a note leaves nothing on
    /// screen and does not come back.
    func testPassingNoteTakenAwayWhileAppearingLeavesNothingBehind() throws {
        let dismissed = try XCTUnwrap(SenkoPassingNote.show("Dismissed", systemImage: "checkmark", duration: nil))
        let first = try XCTUnwrap(SenkoPassingNote.hostView)
        SenkoPassingNote.dismiss(dismissed)
        spin(0.6)
        XCTAssertNil(SenkoPassingNote.currentText)
        XCTAssertNil(SenkoPassingNote.hostView)
        XCTAssertNil(first.superview)

        SenkoPassingNote.show("Timed", systemImage: "checkmark", duration: .milliseconds(20))
        let timed = try XCTUnwrap(SenkoPassingNote.hostView)
        spin(0.6)
        XCTAssertEqual(SenkoPassingNote.visibleCount, 0)
        XCTAssertNil(timed.superview)

        SenkoPassingNote.show("Replaced", systemImage: "checkmark", duration: nil)
        let replaced = try XCTUnwrap(SenkoPassingNote.hostView)
        let last = try XCTUnwrap(SenkoPassingNote.show("Last", systemImage: "checkmark", duration: nil))
        SenkoPassingNote.dismiss(last)
        spin(0.6)
        XCTAssertEqual(SenkoPassingNote.visibleCount, 0)
        XCTAssertNil(replaced.superview)
        XCTAssertNil(SenkoPassingNote.hostView)
    }

    private final class NoteModel: ObservableObject { @Published var text: String? }

    private struct NoteProbe: View {
        @ObservedObject var model: NoteModel
        var body: some View {
            SenkoInPlacePassingNote(text: $model.text, systemImage: "checkmark", duration: nil,
                                    identifier: "leaving-note")
        }
    }

    /// The note is cleared once it has arrived, and looked for once after it has had time to leave: reading the
    /// accessibility tree while it is still moving can leave it on screen in a newly started process.
    func testInPlacePassingNoteGoesWhenItsTextIsCleared() throws {
        try exposeAccessibility()
        let model = NoteModel()
        let controller = try hostInScene(NoteProbe(model: model), size: CGSize(width: 320, height: 400))
        func isShown() -> Bool { identifiers(in: controller.view).contains("leaving-note") }
        model.text = "Copied"
        let deadline = Date().addingTimeInterval(10)
        while !isShown(), Date() < deadline { spin(0.05) }
        XCTAssertTrue(isShown(), "shown")
        spin(SenkoMotion.entrance)
        model.text = nil
        spin(1)
        XCTAssertFalse(isShown(), "gone")
    }

    /// The UIKit twin of a role measures at the size the app draws at: the in-app text size moves it as it moves the
    /// SwiftUI form.
    func testUIFontFollowsTheInAppTextSize() {
        let saved = SenkoType.appSizeCategory
        defer { SenkoType.appSizeCategory = saved }
        let large = SenkoType.body.uiFont(sizeCategory: .large).pointSize
        let bigger = SenkoType.body.uiFont(sizeCategory: .extraExtraLarge).pointSize
        XCTAssertGreaterThan(bigger, large)
        SenkoType.appSizeCategory = { .extraExtraLarge }
        XCTAssertEqual(SenkoType.body.uiFont().pointSize, bigger, accuracy: 0.01, "the app's size, not the system's")
        XCTAssertEqual(SenkoType.micro.uiFont(monospacedDigits: true).pointSize,
                       SenkoType.micro.uiFont(monospacedDigits: true, sizeCategory: .extraExtraLarge).pointSize, accuracy: 0.01)
    }

    func testUnrelatedNoteSurvivesTheSyncNoteClearing() throws {
        let sync = try XCTUnwrap(SenkoPassingNote.show("Pulling", systemImage: "icloud.and.arrow.down", duration: nil))
        let copied = try XCTUnwrap(SenkoPassingNote.show("Table copied", systemImage: "checkmark.circle.fill", duration: nil))
        SenkoPassingNote.dismiss(sync)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertEqual(SenkoPassingNote.currentText, "Table copied", "clearing the sync note leaves a newer note alone")
        SenkoPassingNote.dismiss(copied)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        XCTAssertNil(SenkoPassingNote.currentText)
    }

    // MARK: Confirm in place

    private final class ConfirmModel: ObservableObject {
        @Published var count = 0
        var presses = 0
        /// The size the button's capsule was last drawn at.
        var drawn = CGSize.zero
    }

    private struct ConfirmProbe: View {
        @ObservedObject var model: ConfirmModel
        var word: LocalizedStringResource = "Copied"
        var duration: TimeInterval = 30
        var loading = false
        var body: some View {
            Button { model.presses += 1 } label: { Label("Copy", systemImage: "doc.on.doc") }
                .buttonStyle(.senko(.secondary, size: .compact))
                .senkoLoading(loading)
                .senkoConfirms(word, count: model.count)
                .environment(\.senkoConfirmationDuration, duration)
                .overlayPreferenceValue(SenkoActionDrawnKey.self) { anchor in
                    GeometryReader { proxy in
                        Color.clear.onChange(of: anchor.map { proxy[$0].size }, initial: true) { _, size in
                            if let size { model.drawn = size }
                        }
                    }
                }
        }
    }

    private struct ConfirmIconProbe: View {
        @ObservedObject var model: ConfirmModel
        var isSelected = false
        var duration: TimeInterval = 30
        var body: some View {
            SenkoIconButton("heart", label: "Copy", isSelected: isSelected) {}
                .senkoConfirms("Copied", count: model.count)
                .environment(\.senkoConfirmationDuration, duration)
        }
    }

    /// Runs the run loop in short steps until `done` or `limit` seconds pass, so a state that only shows briefly is seen.
    private func poll(_ limit: TimeInterval = 5, until done: () -> Bool) {
        let end = Date().addingTimeInterval(limit)
        while !done() && Date() < end { spin(0.02) }
    }

    func testConfirmedActionButtonShowsTheWordAndReturns() throws {
        try exposeAccessibility()
        let model = ConfirmModel()
        let controller = host(ConfirmProbe(model: model, duration: 1))
        XCTAssertEqual(waitForLabel("Copy", in: controller.view), ["Copy"], "only the caller's label is read while idle")
        model.count += 1
        var found: [String] = []
        poll { found = labels(in: controller.view); return found.contains("Copied") }
        XCTAssertEqual(found, ["Copied"])
        poll(15) { found = labels(in: controller.view); return found == ["Copy"] }
        XCTAssertEqual(found, ["Copy"])
    }

    /// The button draws, and announces, the one string `SenkoConfirmation.resolve` returns: the app's own lookup, in the
    /// app's language. The announcement cannot be observed here, so the drawn word is checked against that function.
    func testConfirmationWordIsTheSameResolvedStringItDraws() throws {
        try exposeAccessibility()
        let german = try XCTUnwrap(Bundle.main.path(forResource: "de", ofType: "lproj").flatMap(Bundle.init(path:)))
        let saved = Bundle.main.languageBundle
        Bundle.main.languageBundle = german
        addTeardownBlock { Bundle.main.languageBundle = saved }
        let resolved = SenkoConfirmation.resolve("Copied")
        XCTAssertEqual(resolved, "Kopiert")
        let model = ConfirmModel()
        let controller = host(ConfirmProbe(model: model))
        model.count += 1
        XCTAssertEqual(waitForLabel(resolved, in: controller.view), [resolved])
    }

    func testConfirmedActionButtonKeepsOneWidth() throws {
        try exposeAccessibility()
        for size in [DynamicTypeSize.large, .accessibility5] {
            func longest() -> some View {
                Button {} label: { Label("Kopiert in die Zwischenablage", systemImage: "checkmark") }
                    .buttonStyle(.senko(.secondary, size: .compact))
            }
            let expected = fit(longest(), width: 320, size: size)
            let model = ConfirmModel()
            let probe = ConfirmProbe(model: model, word: "Kopiert in die Zwischenablage")
            let controller = host(probe.environment(\.dynamicTypeSize, size))
            XCTAssertEqual(fit(probe, width: 320, size: size), expected, "idle, \(size)")
            let idle = model.drawn
            let offered = CGSize(width: 320, height: UIView.layoutFittingExpandedSize.height)
            XCTAssertEqual(idle.width, expected.width, accuracy: 0.5, "idle, \(size)")
            // The window's controller counts its safe area, so it is compared with itself.
            let idleHosted = controller.sizeThatFits(in: offered)
            model.count += 1
            XCTAssertTrue(waitForLabel("Kopiert", in: controller.view).contains("Kopiert in die Zwischenablage"), "\(size)")
            XCTAssertEqual(model.drawn, idle, "confirmed, \(size)")
            XCTAssertEqual(controller.sizeThatFits(in: offered), idleHosted, "confirmed, \(size)")
        }
    }

    /// A second rise while the word shows leaves the first confirmation's end where it was.
    func testASecondConfirmationWhileShowingDoesNotRestart() throws {
        try exposeAccessibility()
        let duration: TimeInterval = 3
        let model = ConfirmModel()
        let controller = host(ConfirmProbe(model: model, duration: duration))
        _ = waitForLabel("Copy", in: controller.view)
        let firstRise = Date()
        model.count += 1
        var found: [String] = []
        poll { found = labels(in: controller.view); return found == ["Copied"] }
        XCTAssertEqual(found, ["Copied"])
        // The first confirmation ends at most `duration` from here.
        spin(2)
        let secondRise = Date()
        model.count += 1
        spin(0.02)
        // A host slow enough to end the first confirmation before the second rise would rightly start another.
        try XCTSkipIf(Date().timeIntervalSince(firstRise) >= duration, "the host is too slow to raise the count twice in time")
        poll(15) { found = labels(in: controller.view); return found == ["Copy"] }
        XCTAssertEqual(found, ["Copy"])
        // A restarted confirmation could not end before `duration` after the second rise. The first one's end is 2 s
        // before that, which leaves a slow host 1.5 s to show it.
        XCTAssertLessThan(Date().timeIntervalSince(secondRise), duration - 0.5)
    }

    func testConfirmedActionButtonStillRunsItsAction() throws {
        try exposeAccessibility()
        let model = ConfirmModel()
        let controller = host(ConfirmProbe(model: model))
        _ = waitForLabel("Copy", in: controller.view)
        model.count += 1
        _ = waitForLabel("Copied", in: controller.view)
        for _ in 0..<2 {
            let element = try XCTUnwrap(elements(in: controller.view).first { $0.accessibilityLabel == "Copied" })
            XCTAssertFalse(element.accessibilityTraits.contains(.notEnabled))
            _ = element.accessibilityActivate()
            spin(0.3)
        }
        XCTAssertEqual(model.presses, 2)
    }

    func testConfirmedIconButtonSwapsToACheckAndKeepsItsLabel() throws {
        try exposeAccessibility()
        let model = ConfirmModel()
        let controller = host(ConfirmIconProbe(model: model))
        XCTAssertEqual(waitForLabel("Copy", in: controller.view), ["Copy"])
        let side = CGSize(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
        let drawnModel = ConfirmModel()
        let shot = try capture(hosting: ConfirmIconProbe(model: drawnModel), size: side)
        let idle = shot()
        model.count += 1
        drawnModel.count += 1
        spin(SenkoMotion.emphasized + SenkoMotion.quick)
        XCTAssertNotEqual(shot(), idle)
        XCTAssertEqual(labels(in: controller.view), ["Copy"])
    }

    /// The check gives way to the glyph of the current selection.
    func testConfirmedSelectedIconButtonReturnsToItsSelectedGlyph() throws {
        let side = CGSize(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
        // One that stays confirmed shows that the check is drawn over the selection at all.
        let held = ConfirmModel()
        let heldShot = try capture(hosting: ConfirmIconProbe(model: held, isSelected: true), size: side)
        let heldSelected = heldShot()
        held.count += 1
        spin(SenkoMotion.emphasized + SenkoMotion.quick)
        XCTAssertNotEqual(heldShot(), heldSelected, "the check is drawn")

        let model = ConfirmModel()
        let shot = try capture(hosting: ConfirmIconProbe(model: model, isSelected: true, duration: 0.3), size: side)
        let selected = shot()
        model.count += 1
        spin(0.3 + 2 * SenkoMotion.emphasized)
        XCTAssertEqual(shot(), selected)
    }

    func testLoadingWinsOverConfirmed() throws {
        try exposeAccessibility()
        let model = ConfirmModel()
        let controller = host(ConfirmProbe(model: model, loading: true))
        model.count += 1
        let found = waitForLabel("In progress", in: controller.view)
        XCTAssertTrue(found.contains { $0.contains("In progress") }, "the spinner is drawn: \(found)")
        XCTAssertFalse(found.contains { $0.contains("Copied") }, "\(found)")
    }

    func testRightToLeftMirrorsLabelOrder() {
        func iconMidX(_ direction: LayoutDirection) -> CGFloat {
            var frame: CGRect = .zero
            let chip = SenkoChip("Filter", systemImage: "line.3.horizontal.decrease", isSelected: false) { }
                .frame(width: 200)
                .overlayPreferenceValue(SenkoChipIconKey.self) { anchor in
                    GeometryReader { proxy in
                        Color.clear.onAppear { if let anchor { frame = proxy[anchor] } }
                    }
                }
                .environment(\.layoutDirection, direction)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
            let controller = UIHostingController(rootView: chip)
            window.rootViewController = controller
            window.makeKeyAndVisible()
            controller.view.layoutIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            return frame.midX
        }
        let ltr = iconMidX(.leftToRight), rtl = iconMidX(.rightToLeft)
        XCTAssertLessThan(ltr, 100, "icon leads on the left in English")
        XCTAssertGreaterThan(rtl, 100, "icon leads on the right in Arabic")
    }
}

private struct BadgeFrameKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = value ?? nextValue() }
}
