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
                Picker("Tools", selection: $selection) {
                    ForEach(groups) { group in
                        Text(group.title).tag(Optional(group.id))
                    }
                }
                .pickerStyle(.segmented)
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
