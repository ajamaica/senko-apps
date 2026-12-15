import SwiftUI

/// "New Document" sheet: one card per bundled template (design spec §6).
struct OfficeTemplatePicker: View {
    @Environment(\.dismiss) private var dismiss
    let templates: [OfficeDocumentsModel.Template]
    let onChoose: (OfficeDocumentsModel.Template) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: SenkoSpace.s14)], spacing: SenkoSpace.s14) {
                    ForEach(templates) { template in
                        Button { onChoose(template) } label: {
                            VStack(spacing: SenkoSpace.s12) {
                                Image(systemName: template.symbol)
                                    .senkoIcon(SenkoIconSize.display, weight: .light)
                                    .foregroundStyle(SenkoColor.ember)
                                    .frame(maxWidth: .infinity, minHeight: 110)
                                    .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                                    .accessibilityHidden(true)
                                Text(template.title)
                                    .senkoType(.body, emphasis: true)
                                    .foregroundStyle(SenkoColor.ink)
                            }
                            .padding(SenkoSpace.s12)
                            .senkoCard(large: true)
                            .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
                        }
                        .buttonStyle(SenkoEntryButtonStyle())
                        .accessibilityIdentifier("office.template.\(template.id)")
                    }
                }
                .padding(SenkoSpace.s20)
            }
            .background(SenkoColor.paper.ignoresSafeArea())
            .navigationTitle("New Document")
            .navigationBarTitleDisplayMode(.inline)
            .senkoSheetClose("Cancel", usesRail: false) { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }
}
