import SwiftUI
import UIKit

// iPhone Duo's side rail: the helpers a screen uses to put its close and top icons there. Moved from
// WindowMetrics.swift and SuiteControls.swift with their names unchanged.

extension EnvironmentValues {
    /// True for views laid out in iPhone Duo's side rail by `sideRailActions`, so a bar button can draw itself as the
    /// rail's icon circle instead of a bare glyph or a wide pill.
    @Entry var isInSideRail = false
}

extension View {
    /// Shows `actions` in iPhone Duo's outer-display side rail, under the clock (and under a Live Activity pill when one
    /// shows), while `isActive`.
    ///
    /// The system moves only the last trailing bar item into the rail (and none from some sheets), so a screen with
    /// Close and More would keep one of them in the bar. Screens hide those bar items while the rail shows and pass
    /// them here instead. `topInset` moves the actions down the rail, below items the system keeps at the top of it
    /// (an editor whose own bar item sits in the rail's first slot).
    func sideRailActions<Actions: View>(_ isActive: Bool, topInset: CGFloat = 0, @ViewBuilder actions: () -> Actions) -> some View {
        modifier(SideRailActions(isActive: isActive, topInset: topInset, actions: actions()))
    }
}

private struct SideRailActions<Actions: View>: ViewModifier {
    let isActive: Bool
    var topInset: CGFloat = 0
    let actions: Actions
    /// Where the system puts its own first rail item, kept in step with the rail's status items
    /// (see `WindowMetrics.sideRailSlot`).
    @State private var slot: CGRect?
    @Environment(\.layoutDirection) private var direction

    func body(content: Content) -> some View {
        content.overlay {
            if isActive, let window = WindowMetrics.keyWindow {
                // The rail is hardware, on the physical right in both directions, and the slot and frames below are
                // physical: placed in a left-to-right island (offsets mirror otherwise), the actions keep the reading
                // direction.
                GeometryReader { proxy in
                    // In window coordinates, so a sheet's offset doesn't move the column off the rail.
                    let frame = proxy.frame(in: .global)
                    let width = window.safeAreaInsets.right
                    let slot = slot ?? WindowMetrics.sideRailSlot(window)
                    // A cover or sheet that is closing already reports its end frame, below the window, while it is
                    // still sliding down: placed from that frame the actions would come in from above the rail and
                    // land on the screen underneath's own item as the slide ends. They leave with the tap instead.
                    let isLeaving = !frame.intersects(window.bounds)
                    // Centred on the system's item slot, which sits right of the rail's middle, under the clock.
                    VStack(spacing: 12) { actions }
                        .environment(\.layoutDirection, direction)
                        .environment(\.isInSideRail, true)
                        .frame(width: width)
                        .offset(x: slot.midX - width / 2 - frame.minX, y: slot.minY + topInset - frame.minY)
                        .opacity(isLeaving ? 0 : 1)
                        .allowsHitTesting(!isLeaving)
                }
                .keepsLeftToRight()
                .ignoresSafeArea()
                .background { SideRailSlotReader { slot = $0 } }
            }
        }
    }
}

extension WindowMetrics {
    /// The system's 48pt bar-item width, which its rail slot is laid out for.
    private static let sideRailItemExtent: CGFloat = 48

    /// Window frame of the slot where iPhone Duo's side rail puts its first bar item: under the clock and signal (and
    /// further down while a Live Activity pill, such as music, a recording or a timer, sits at the top of the rail),
    /// centred under them rather than in the middle of the rail.
    @MainActor static func sideRailSlot(_ window: UIWindow) -> CGRect {
        let bounds = window.bounds
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *), window.safeAreaInsets.right > 0 {
            let insets = window.edgeInsets(for: .bar(onEdge: UIRectEdge.right, extent: sideRailItemExtent))
            let slot = bounds.inset(by: insets)
            if insets.top > 0, slot.width > 0 { return CGRect(x: slot.minX, y: slot.minY, width: slot.width, height: sideRailItemExtent) }
        }
        #endif
        // Measured on the Duo simulator without a Live Activity: 24pt in from the right edge, 174pt down.
        return CGRect(x: bounds.width - 24 - sideRailItemExtent, y: 174, width: sideRailItemExtent, height: sideRailItemExtent)
    }
}

/// Reports `WindowMetrics.sideRailSlot` whenever it changes. A marker pinned to the rail's bar layout guide makes UIKit
/// lay this view out again when a Live Activity pill comes or goes, which no SwiftUI geometry change reports.
private struct SideRailSlotReader: UIViewRepresentable {
    let onChange: (CGRect) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) { view.onChange = onChange }

    final class ReaderView: UIView {
        var onChange: ((CGRect) -> Void)?
        private var reported: CGRect?
        private var marker: UIView?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isAccessibilityElement = false
        }

        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pinMarker()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func pinMarker() {
            #if !targetEnvironment(macCatalyst)
            guard marker == nil, let window, #available(iOS 27.1, *) else { return }
            guard window.safeAreaInsets.right > 0 else { return }
            let marker = UIView()
            marker.isHidden = true
            marker.translatesAutoresizingMaskIntoConstraints = false
            addSubview(marker)
            let guide = layoutGuide(for: .bar(onEdge: UIRectEdge.right, extent: 48))
            NSLayoutConstraint.activate([
                marker.topAnchor.constraint(equalTo: guide.topAnchor),
                marker.leadingAnchor.constraint(equalTo: leadingAnchor),
                marker.widthAnchor.constraint(equalToConstant: 0),
                marker.heightAnchor.constraint(equalToConstant: 0),
            ])
            self.marker = marker
            #endif
        }

        private func report() {
            guard let window else { return }
            let slot = WindowMetrics.sideRailSlot(window)
            guard slot != reported else { return }
            reported = slot
            // Not during this layout pass: the overlay reads it on the next one.
            DispatchQueue.main.async { [onChange] in onChange?(slot) }
        }
    }
}

extension View {
    /// An icon in iPhone Duo's side rail, drawn like the bar item the system moves there (the editors' ✕): a 48 pt
    /// glass circle with an ink glyph, dimmed while its button is disabled. Every rail circle uses it, so the
    /// system's and Senko's own match in size and colour.
    func sideRailCircle() -> some View {
        font(.system(size: SenkoIconSize.rail, weight: .medium))
            .foregroundStyle(SideRailInk())
            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
            .glassEffect(.regular, in: Circle())
            .contentShape(Circle())
    }
}

/// Resolved where the glyph is drawn: `sideRailCircle` is applied outside the button that is disabled.
private struct SideRailInk: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        SenkoColor.ink.opacity(environment.isEnabled ? 1 : SenkoOpacity.disabled)
    }
}

/// Draws a `Label`'s icon in the rail circle (`sideRailCircle`), for bar items moved into the Duo side rail (a rich
/// card's full-screen action). Moved unchanged from the chat cards.
struct SideRailCircleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.icon.sideRailCircle()
    }
}

/// A sheet's ✕: the shared circle in the bar, or in iPhone Duo's outer-display side rail when it shows
/// (see `sideRailActions`). Kept in its own modifier so the rail tracking state stays out of the sheet.
private struct SenkoSheetCloseButton: ViewModifier {
    let label: LocalizedStringKey
    let usesRail: Bool
    var accessibilityID: String? = nil
    let action: () -> Void
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if !(usesRail && sideRail) { button }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(usesRail && sideRail) { button }
            .tracksSideRail($sideRail)
    }

    @ViewBuilder private var button: some View {
        let close = Button(action: action) { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel(label)
            #if targetEnvironment(macCatalyst)
            .keyboardShortcut(.escape, modifiers: [])
            #endif
        if let accessibilityID { close.accessibilityIdentifier(accessibilityID) } else { close }
    }
}

extension View {
    /// Adds the standard ✕ that dismisses a sheet. `label` keeps existing accessibility names (for example "Done").
    /// Pass `usesRail: false` for a sheet shorter than the window: the rail slot sits above it there.
    /// `accessibilityID` gives the ✕ a test id (the same in the bar and the rail).
    func senkoSheetClose(_ label: LocalizedStringKey = "Close", usesRail: Bool = true, accessibilityID: String? = nil,
                         action: @escaping () -> Void) -> some View {
        modifier(SenkoSheetCloseButton(label: label, usesRail: usesRail, accessibilityID: accessibilityID, action: action))
    }
}
