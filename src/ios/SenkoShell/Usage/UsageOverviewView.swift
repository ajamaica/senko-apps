import SwiftUI

@MainActor
struct UsageStatsView: View {
    @StateObject private var model = UsageStatsViewModel()
    var body: some View {
        List {
            if !model.isLoaded {
                HStack(spacing: SenkoSpace.s8) { SenkoSpinner(); Text("Loading usage…") }.listRowBackground(SenkoColor.surface)
            } else if model.providers.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: "chart.bar").senkoIcon(SenkoIconSize.large)
                        .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    Text("No usage yet").senkoType(.title)
                        .foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
                    Text("After your first chat, you’ll see how much each model has used on this device.")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                    .listRowBackground(SenkoColor.surface)
            } else {
                Section {
                    LabeledContent("Recorded tokens", value: UsageCount.text(model.grandTotalInput + model.grandTotalOutput + model.grandTotalCacheRead + model.grandTotalCacheCreation))
                        .senkoType(.body, emphasis: true)
                    DisclosureGroup("Token breakdown") {
                        UsageTokenRows(input: model.grandTotalInput, output: model.grandTotalOutput,
                                       read: model.grandTotalCacheRead, created: model.grandTotalCacheCreation, combinedInput: true)
                    }
                } footer: {
                    Text("Chat usage recorded on this device, across all dates. This is not your remaining plan balance.")
                }.listRowBackground(SenkoColor.surface)
                ForEach(model.providers) { group in
                    Section {
                        ForEach(group.models, id: \.rowKey) { row in
                            DisclosureGroup {
                                UsageTokenRows(input: row.inputTokens, output: row.outputTokens, read: row.cacheReadTokens, created: row.cacheCreationTokens)
                                LabeledContent("Daily Avg", value: UsageCount.text(row.dailyAvgTokens))
                                LabeledContent("Per-Session Avg", value: UsageCount.text(row.sessionAvgTokens))
                                LabeledContent("Sessions", value: String(row.distinctSessions.count))
                                LabeledContent("Active Days", value: String(row.distinctDays.count))
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(row.displayName).senkoType(.body, emphasis: true)
                                    if let caveat = row.attributionCaveat {
                                        Text(caveat).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                    }
                                    Text("\(UsageCount.text(row.totalTokens)) tokens")
                                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                                }.padding(.vertical, 4)
                            }
                        }
                    } header: { Text(group.id) }
                        .listRowBackground(SenkoColor.surface)
                }
            }
        }.senkoSettingsChrome().senkoNavigationTitle(Text("Usage")).task { await model.load() }
    }
}

private struct UsageTokenRows: View {
    let input: Int
    let output: Int
    let read: Int
    let created: Int
    var combinedInput = false
    private var allInput: Int { input + read + created }
    var body: some View {
        LabeledContent(combinedInput ? LocalizedStringKey("Total Input (incl. Cache)") : LocalizedStringKey("Input"),
                       value: UsageCount.text(combinedInput ? allInput : input))
        LabeledContent(combinedInput ? LocalizedStringKey("Output Tokens") : LocalizedStringKey("Output"), value: UsageCount.text(output))
        if read > 0 { LabeledContent("Cache Read", value: UsageCount.text(read)) }
        if created > 0 { LabeledContent("Cache Creation", value: UsageCount.text(created)) }
        if allInput > 0 && read > 0 {
            LabeledContent("Cache Hit Rate", value: String(format: "%.1f%%", Double(read) / Double(allInput) * 100))
        }
    }
}
