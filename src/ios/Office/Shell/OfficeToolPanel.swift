import SwiftUI

/// The Office app shell's tool panel (docs/design/senko-style.md, "Office app shell"): one sheet or side panel for all
/// of an editor's tool groups. The header switches group without closing and has Close, no Undo, Redo or Ask Senko; the
/// editor draws the selected group under it. Setting the selection to nil closes: the presenter takes the panel away.
/// A group that is not `enabled` can be looked at, with its body disabled.
struct OfficeToolPanel<Content: View>: View {
    let groups: [OfficeToolGroup]
    @Binding var selection: String?
    private let content: (String) -> Content

    init(groups: [OfficeToolGroup], selection: Binding<String?>, @ViewBuilder body: @escaping (String) -> Content) {
        self.groups = groups
        _selection = selection
        content = body
    }

    var body: some View {
        VStack(spacing: 0) {
            SenkoPanelHeader {
                OfficeToolTabs(groups: groups, selection: $selection)
            } actions: {
                SenkoCloseButton { selection = nil }
                    .accessibilityIdentifier("office.panel.close")
            }
            .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
            if let group = groups.first(where: { $0.id == selection }) {
                content(group.id)
                    .disabled(!group.enabled)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

/// The panel's group names as the system segmented control, each whole: the segments are as wide as their
/// names ("Formatvorlagen" beside three shorter ones), and when even those don't fit the row scrolls.
private struct OfficeToolTabs: View {
    let groups: [OfficeToolGroup]
    @Binding var selection: String?
    /// The control's width with its segments as wide as their names, once it is known.
    @State private var fitted: CGFloat?
    @State private var room: CGFloat = 0

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal) {
                picker
                    .background { OfficeSegmentsByName(groups: groups, width: $fitted) }
                    .frame(width: fitted.map { max($0, room) })
                    .id(Self.row)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .onChange(of: [fitted, room], initial: true) { reveal(scroll) }
            .onChange(of: selection) { reveal(scroll) }
        }
    }

    private static let row = "groups"

    private var picker: some View {
        Picker("Tools", selection: $selection) {
            ForEach(groups) { group in
                Text(group.title).tag(Optional(group.id))
            }
        }
        .pickerStyle(.segmented)
    }

    /// Scrolls to the open group: the first at the row's start, the last at its end.
    private func reveal(_ scroll: ScrollViewProxy) {
        guard groups.count > 1, let index = groups.firstIndex(where: { $0.id == selection }) else { return }
        scroll.scrollTo(Self.row, anchor: UnitPoint(x: CGFloat(index) / CGFloat(groups.count - 1), y: 0.5))
    }
}

/// Behind a segmented `Picker`: makes its segments as wide as their names, which SwiftUI has no setting for, and reports
/// the width they need. Without the control (another drawing in some system version) the names stay whole at one width.
private struct OfficeSegmentsByName: UIViewRepresentable {
    let groups: [OfficeToolGroup]
    @Binding var width: CGFloat?

    func makeUIView(context: Context) -> Finder { Finder() }

    func updateUIView(_ view: Finder, context: Context) {
        view.found = { needed in if width != needed { width = needed } }
        view.setNeedsLayout()
    }

    final class Finder: UIView {
        var found: (CGFloat) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // After this layout pass: the control has its names by then, and the state may change.
            Task { [weak self] in self?.fit() }
        }

        private func fit() {
            guard window != nil, let control = nearestControl() else { return }
            if !control.apportionsSegmentWidthsByContent {
                control.apportionsSegmentWidthsByContent = true
                control.setNeedsLayout()
                control.layoutIfNeeded()
            }
            found(control.intrinsicContentSize.width.rounded(.up))
        }

        /// The picker's control beside this view, looked for no further out than the row that scrolls: another segmented
        /// control on the screen is not this one.
        private func nearestControl() -> UISegmentedControl? {
            var view: UIView? = self
            while let current = view {
                if let control = Self.control(in: current) { return control }
                if current is UIScrollView { return nil }
                view = current.superview
            }
            return nil
        }

        private static func control(in view: UIView) -> UISegmentedControl? {
            (view as? UISegmentedControl) ?? view.subviews.lazy.compactMap(control).first
        }
    }
}
