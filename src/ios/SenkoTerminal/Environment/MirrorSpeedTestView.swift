import SwiftUI

/// The "Package sources" section of Device environment: one row per category. The host sets the
/// row background.
struct MirrorsSectionView: View {
    @ObservedObject private var model = MirrorSpeedTestViewModel.shared

    var body: some View {
        Section {
            ForEach(MirrorCategory.allCases) { category in
                NavigationLink {
                    MirrorCategoryDetailView(category: category, model: model)
                } label: {
                    HStack(spacing: SenkoSpace.s12) {
                        SenkoRowGlyph(category.symbol)
                            .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                            Text(category.title).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink)
                            if model.isActive(for: category), let active = model.selectedMirror(for: category) {
                                Text(active.name).senkoType(.caption)
                                    .foregroundStyle(SenkoColor.secondary)
                            }
                        }
                        Spacer(minLength: SenkoSpace.s8)
                        if let ms = model.fastestResult(for: category)?.latencyMs { MirrorLatencyBadge(ms: ms) }
                    }
                    .frame(minHeight: 48)
                }
                .accessibilityIdentifier("mirrors.\(category.rawValue)")
            }
        } header: {
            Text("Package sources")
        } footer: {
            Text("Use a nearby source if installing packages is slow.")
        }
        .onAppear { model.refreshStoredSelections() }
    }
}

/// Picks and tests the source for one category.
struct MirrorCategoryDetailView: View {
    let category: MirrorCategory
    @ObservedObject var model: MirrorSpeedTestViewModel
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { model.useCustomMirror[category] == true },
                                     set: { model.setUseCustom($0, for: category) })) {
                    Label {
                        Text("Use a different source").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink)
                    } icon: {
                        SenkoRowGlyph("arrow.triangle.branch")
                            .foregroundStyle(SenkoColor.ember)
                    }
                }
                .disabled(model.selectedMirror(for: category) == nil || model.isAutoDetecting)
                .frame(minHeight: 48)
                .accessibilityIdentifier("mirrors.useSource")
                if model.isActive(for: category), let active = model.selectedMirror(for: category) {
                    VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                        Text(active.name).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink)
                        Text(active.baseURL).senkoType(.caption).monospaced().foregroundStyle(SenkoColor.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(minHeight: 48, alignment: .leading)
                    .accessibilityElement(children: .combine)
                } else {
                    Text("Using the default source").senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
                        .frame(minHeight: 48, alignment: .leading)
                }
            } header: {
                Text("In use")
            } footer: {
                if model.selectedMirror(for: category) == nil { Text("Choose a source below to turn this on.") }
            }
            .listRowBackground(SenkoColor.surface)

            Section {
                ForEach(model.rows(for: category)) { row in mirrorRow(row) }
            } header: {
                model.hasResults(for: category) ? Text("Speed results") : Text("Available sources")
            }
            .listRowBackground(SenkoColor.surface)

            Section {
                Button { model.runTest(for: category) } label: {
                    Label(model.isTesting ? "Testing…" : "Test speed", systemImage: "bolt")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .disabled(model.isTesting)
                .accessibilityIdentifier("mirrors.testSpeed")
                if model.isTesting {
                    SenkoProgressBar(value: model.testProgress)
                        .accessibilityLabel(Text("Speed test progress"))
                }
            }
            .listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsPage()
        .navigationTitle(category.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.refreshStoredSelections() }
    }

    private func mirrorRow(_ row: MirrorTestResult) -> some View {
        let selected = model.selectedMirrorId[category] == row.mirror.id
        return Button { model.selectMirror(row.mirror) } label: {
            HStack(spacing: SenkoSpace.s12) {
                SenkoRowGlyph(selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? SenkoColor.ember : SenkoColor.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                    // At the accessibility sizes the badge goes under the name, so neither breaks mid-word.
                    let nameLayout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s2))
                        : AnyLayout(HStackLayout(spacing: SenkoSpace.s6))
                    nameLayout {
                        Text(row.mirror.name).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink)
                        if row.mirror.isOfficial {
                            SenkoBadge("Official", tone: .neutral).fixedSize()
                        }
                    }
                    Text(row.mirror.regionTitle).senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                    Text(row.mirror.baseURL).senkoType(.caption).monospaced().foregroundStyle(SenkoColor.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: SenkoSpace.s8)
                if let ms = row.latencyMs {
                    MirrorLatencyText(ms: ms).senkoType(.caption).monospaced()
                } else if model.hasResults(for: category) {
                    Text("No response").senkoType(.caption)
                        .foregroundStyle(SenkoColor.error)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isAutoDetecting)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text("Uses this source"))
    }
}

/// A latency in the color of its speed band.
private struct MirrorLatencyText: View {
    let ms: Int

    private var color: Color {
        switch MirrorLatencyBand(ms: ms) {
        case .fast: SenkoColor.success
        case .moderate: SenkoColor.warning
        case .slow: SenkoColor.error
        }
    }

    var body: some View {
        Text("\(ms) ms")
            .foregroundStyle(color)
            .accessibilityLabel(Text("\(ms) milliseconds"))
    }
}

/// The fastest latency of a category, on the section's rows, in the tone of its speed band.
private struct MirrorLatencyBadge: View {
    let ms: Int

    /// The badge tone rule: a slow source needs attention (warning); fast and normal ones are neutral. A failed test
    /// has no time and shows no badge.
    private var tone: SenkoBadge.Tone {
        switch MirrorLatencyBand(ms: ms) {
        case .fast, .moderate: .neutral
        case .slow: .warning
        }
    }

    var body: some View {
        SenkoBadge("\(ms) ms", tone: tone, monospacedDigits: true)
            .accessibilityLabel(Text("\(ms) milliseconds"))
    }
}
