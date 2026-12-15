import SwiftUI

/// The confirmation sheet for `senko-config` writes, mounted at the app root.
/// Each row can be switched off; Apply becomes Reject All when every row is off.
struct ConfigConfirmSheet: View {
    @ObservedObject var gate: ConfigConfirmationGate

    var body: some View {
        Group {
            if let change = gate.pending {
                ConfigConfirmContent(change: change, gate: gate).id(change.id)
            }
        }
        .interactiveDismissDisabled()
        .presentationDetents([.fraction(0.75)])
    }
}

private struct ConfigConfirmContent: View {
    let change: PendingConfigChange
    let gate: ConfigConfirmationGate
    @State private var items: [PendingConfigItem]

    init(change: PendingConfigChange, gate: ConfigConfirmationGate) {
        self.change = change
        self.gate = gate
        _items = State(initialValue: change.items)
    }

    private var anyApproved: Bool { items.contains(where: \.isApproved) }

    var body: some View {
        NavigationStack {
            List {
                if let caption = change.caption, !caption.isEmpty {
                    Section {
                        Text(caption)
                            .senkoType(.footnote).monospaced()
                            .foregroundStyle(SenkoColor.secondary)
                            .textSelection(.enabled)
                    }
                }
                Section {
                    ForEach($items) { $item in
                        ConfigConfirmRow(item: $item)
                    }
                }
            }
            .navigationTitle(items.count == 1 ? AppLocalized("Confirm change") : AppLocalized("Confirm \(items.count) changes"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { gate.userReject() } label: {
                        Label(AppLocalized("Cancel"), systemImage: "xmark")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { gate.userApprove(items: items) } label: {
                        if anyApproved {
                            Label(AppLocalized("Apply"), systemImage: "checkmark")
                        } else {
                            Label(AppLocalized("Reject All"), systemImage: "nosign")
                        }
                    }
                    .labelStyle(.titleAndIcon)
                    .tint(anyApproved ? SenkoColor.ember : SenkoColor.error)
                }
            }
        }
    }
}

private struct ConfigConfirmRow: View {
    @Binding var item: PendingConfigItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.verb)
                    .senkoType(.caption, emphasis: true).monospaced()
                    .padding(.horizontal, SenkoSpace.s6)
                    .padding(.vertical, SenkoSpace.s2)
                    .background(Capsule().fill(SenkoColor.ember.opacity(SenkoOpacity.toneFill)))
                Text(item.displayName).senkoType(.headline)
                Spacer(minLength: 8)
                Toggle(isOn: $item.isApproved) { EmptyView() }
                    .labelsHidden()
            }
            Text(item.path)
                .senkoType(.caption).monospaced()
                .foregroundStyle(SenkoColor.secondary)
            HStack(alignment: .top, spacing: SenkoSpace.s6) {
                Text(item.oldDisplay).foregroundStyle(SenkoColor.secondary).strikethrough(!item.oldDisplay.isEmpty)
                Image(systemName: "arrow.forward").foregroundStyle(SenkoColor.secondary)
                Text(item.newDisplay)
            }
            .senkoType(.footnote).monospaced()
            .lineLimit(4)
            switch item.risk {
            case .sensitive:
                Label(AppLocalized("Reversible, but worth a quick look."), systemImage: "exclamationmark.triangle")
                    .senkoType(.caption).foregroundStyle(SenkoColor.warning)
            case .destructive:
                Label(AppLocalized("This may affect later tool calls."), systemImage: "exclamationmark.octagon")
                    .senkoType(.caption).foregroundStyle(SenkoColor.error)
            case .normal:
                EmptyView()
            }
        }
        .opacity(item.isApproved ? 1 : 0.55)
        .padding(.vertical, 2)
    }
}
