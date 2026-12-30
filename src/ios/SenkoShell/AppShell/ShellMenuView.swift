import SwiftUI

/// An app shell's menu, opened from the editor's title: a sheet on phone and folded, a popover on wide. Every row and
/// tile closes the menu and runs once it has gone, so an action can present its own sheet; Zoom and Info work in place.
/// The name field renames on Return and when the menu closes. `dismiss` must take this view away.
// style: exception (Style composition: the app shells' menu (senko-style.md), only Style components)
struct ShellMenuView: View {
    let document: ShellDocument
    let menu: ShellMenu
    let ids: ShellIDs
    let isPopover: Bool
    let dismiss: () -> Void

    @State private var name: String
    /// The name the document has, as far as this menu knows: a second commit of the same text renames nothing.
    @State private var current: String
    /// Delete was chosen: closing must not rename the document being deleted.
    @State private var deleting = false
    /// The chosen action, run when the menu has gone.
    @State private var pending: (() -> Void)?
    @State private var choosingExport = false
    @State private var showingInfo = false
    @State private var readInfo = ShellInfoLines()
    @FocusState private var editingName: Bool

    init(document: ShellDocument, menu: ShellMenu, ids: ShellIDs, isPopover: Bool, dismiss: @escaping () -> Void) {
        self.document = document; self.menu = menu; self.ids = ids; self.isPopover = isPopover; self.dismiss = dismiss
        _name = State(initialValue: document.name)
        _current = State(initialValue: document.name)
    }

    var body: some View {
        container
            .onChange(of: document.name) { _, new in name = new; current = new }
            .onChange(of: menu.renamesRefused) { name = document.name; current = document.name }
            .onDisappear {
                if !deleting { commitName() }
                let action = pending
                pending = nil
                action?()
            }
    }

    @ViewBuilder private var container: some View {
        if isPopover {
            // The popover takes its content's height, and scrolls when the window has less.
            ScrollView {
                SenkoPopoverMenu {
                    sections
                        .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s6)
                        .frame(width: ShellMetrics.menuWidth)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .fixedSize(horizontal: true, vertical: false)
            .background(SenkoColor.surface)
        } else {
            SenkoSheetScaffold(title: document.app.menuNoun, closeID: "\(ids.menu).close", close: dismiss) {
                sections
            } footer: {
                EmptyView()
            }
        }
    }

    private var sections: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) {
            ForEach(menu.sections, id: \.self) { kind in
                switch kind {
                case .name: nameSection
                case .actions: tiles
                case .view: viewSection
                case .app: appSection
                case .document: documentSection
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Name

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            HStack(spacing: SenkoSpace.s6) {
                HStack(spacing: SenkoSpace.s4) {
                    Image(systemName: document.app.symbol).senkoIcon(SenkoIconSize.small)
                        .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                    Text(document.app.name)
                }
                Text(verbatim: document.state)
                    .foregroundStyle(document.stateIsError ? SenkoColor.error : SenkoColor.secondary)
            }
            .senkoType(.caption)
            .foregroundStyle(SenkoColor.secondary)
            .accessibilityElement(children: .combine)
            SenkoField("Name", focused: editingName, showsLabel: false) {
                TextField("Name", text: $name)
                    .focused($editingName)
                    .submitLabel(.done)
                    .onSubmit(commitName)
                    .accessibilityIdentifier("\(ids.menu).name")
            }
        }
    }

    private func commitName() {
        guard let accepted = ShellMenu.acceptedName(name, current: current) else {
            name = current
            return
        }
        name = accepted
        current = accepted
        menu.rename(accepted)
    }

    /// Commits a typed name, then closes the menu to run `action`.
    private func run(_ action: @escaping () -> Void) {
        commitName()
        close(then: action)
    }

    private func close(then action: @escaping () -> Void) {
        pending = action
        dismiss()
    }

    // MARK: Actions

    private var tiles: some View {
        HStack(spacing: SenkoSpace.s8) {
            ForEach(menu.tiles, id: \.self) { tile in
                switch tile {
                case .share:
                    SenkoActionTile("Share", symbol: "square.and.arrow.up", id: "\(ids.menu).share") {
                        if let share = menu.share { run(share) }
                    }
                    .accessibilityHint(shareNote)
                    .disabled(menu.tilesOff.contains(.share))
                case .export: exportTile.disabled(menu.tilesOff.contains(.export))
                case .print:
                    SenkoActionTile("Print", symbol: "printer", id: "\(ids.menu).print") {
                        if let print = menu.print { run(print) }
                    }
                    .disabled(menu.tilesOff.contains(.print))
                case .copy:
                    SenkoActionTile("Copy", symbol: "plus.square.on.square", id: "\(ids.menu).copy") {
                        if let copy = menu.copy { run(copy) }
                    }
                    .disabled(menu.tilesOff.contains(.copy))
                }
            }
        }
    }

    /// Why Share is off; nothing while it is on.
    private var shareNote: Text {
        guard menu.tilesOff.contains(.share), let note = menu.exportNote else { return Text(verbatim: "") }
        return Text(note)
    }

    /// One format exports at once; several are chosen from a menu at the tile.
    private var exportTile: some View {
        SenkoActionTile("Export", symbol: "arrow.down.doc", id: "\(ids.menu).export") {
            if menu.export.count == 1 { run(menu.export[0].action) } else { choosingExport = true }
        }
        .popover(isPresented: $choosingExport) {
            SenkoPopoverMenu {
                if let note = menu.exportNote {
                    Text(note).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
                        .accessibilityIdentifier("\(ids.menu).export.note")
                }
                ForEach(menu.export) { row in
                    SenkoPopoverMenuRow(Text(row.title), symbol: row.symbol, tone: row.destructive ? .error : .ink) {
                        choosingExport = false
                        run(row.action)
                    }
                    .disabled(!row.enabled)
                    .accessibilityIdentifier(row.id)
                }
            }
        }
    }

    // MARK: Sections

    private var viewSection: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            SenkoSectionHeader(title: "View")
            if let zoom = menu.zoom { zoomRow(zoom) }
            ForEach(menu.view) { row in menuRow(row) }
            if let find = menu.find {
                menuRow(ShellMenuRow(id: "\(ids.menu).find", title: "Find",
                                     symbol: "magnifyingglass", action: find))
            }
        }
    }

    @ViewBuilder private var appSection: some View {
        if let section = menu.appSection {
            VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                SenkoSectionHeader(title: section.title)
                ForEach(section.rows) { row in menuRow(row) }
            }
        }
    }

    private var documentSection: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            SenkoSectionHeader(title: document.app.menuNoun)
            if let info = menu.info { infoRows(info) }
            ForEach(menu.projectRows) { row in menuRow(row) }
            if let preferences = menu.preferences {
                menuRow(ShellMenuRow(id: "\(ids.menu).preferences", title: "Preferences", symbol: "gearshape",
                                     action: preferences))
            }
            if let about = menu.about {
                menuRow(ShellMenuRow(id: "\(ids.menu).about", title: "About", symbol: "questionmark.circle",
                                     action: about))
            }
            if let delete = menu.delete {
                menuRow(ShellMenuRow(id: "\(ids.menu).delete", title: "Delete", symbol: "trash", destructive: true, enabled: menu.canDelete,
                                     action: { deleting = true; close(then: delete) }), closesFirst: false)
            }
        }
    }

    // MARK: Rows

    /// A row of the menu. `closesFirst` false is for a row whose action closes the menu itself (Delete).
    private func menuRow(_ row: ShellMenuRow, closesFirst: Bool = true) -> some View {
        Button(role: row.destructive ? .destructive : nil) {
            if closesFirst { run(row.action) } else { row.action() }
        } label: {
            HStack(spacing: SenkoSpace.s8) {
                SenkoSettingsRowLabel(title: row.title, symbol: row.symbol,
                                      color: row.destructive ? SenkoColor.error : SenkoColor.ink)
                Spacer(minLength: SenkoSpace.s0)
                if let value = row.value {
                    Text(verbatim: value).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
                if row.isOn == true {
                    Image(systemName: "checkmark").senkoIcon(SenkoIconSize.control)
                        .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!row.enabled)
        .accessibilityAddTraits(row.isOn == true ? .isSelected : [])
        .accessibilityIdentifier(row.id)
    }

    private func zoomRow(_ zoom: ShellZoom) -> some View {
        HStack(spacing: SenkoSpace.s4) {
            SenkoSettingsRowLabel(title: "Zoom", symbol: "plus.magnifyingglass")
            Spacer(minLength: SenkoSpace.s0)
            SenkoIconButton("minus", label: "Zoom Out", action: zoom.zoomOut)
                .disabled(!zoom.canZoomOut)
                .accessibilityIdentifier("\(ids.menu).zoomOut")
            Text(Double(zoom.percent) / 100, format: .percent)
                .senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.ink)
            SenkoIconButton("plus", label: "Zoom In", action: zoom.zoomIn)
                .disabled(!zoom.canZoomIn)
                .accessibilityIdentifier("\(ids.menu).zoomIn")
        }
    }

    /// Read only while the row is open. A closing row keeps what it had, so it has something to close over.
    private func infoLines(_ info: () -> [(label: LocalizedStringKey, value: String)]) -> [(label: LocalizedStringKey, value: String)] {
        if showingInfo { readInfo.lines = info() }
        return readInfo.lines
    }

    /// Info opens in place: the row, then each label over its value.
    private func infoRows(_ info: () -> [(label: LocalizedStringKey, value: String)]) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s0) {
            Button { showingInfo.toggle() } label: {
                HStack(spacing: SenkoSpace.s8) {
                    SenkoSettingsRowLabel(title: "Info", symbol: "info.circle")
                    Spacer(minLength: SenkoSpace.s0)
                    SenkoDisclosureChevron(isOpen: showingInfo, size: SenkoIconSize.small)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showingInfo ? AppLocalized("Expanded") : AppLocalized("Collapsed"))
            .accessibilityIdentifier("\(ids.menu).info")
            SenkoReveal(isOpen: showingInfo) {
                VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                    ForEach(Array(infoLines(info).enumerated()), id: \.offset) { _, line in
                        VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                            Text(line.label).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            Text(verbatim: line.value).senkoType(.body).foregroundStyle(SenkoColor.ink)
                        }
                        .padding(.vertical, SenkoSpace.s4)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

/// A plain box, not observed: filling it while the view is built must not build the view again.
private final class ShellInfoLines {
    var lines: [(label: LocalizedStringKey, value: String)] = []
}
