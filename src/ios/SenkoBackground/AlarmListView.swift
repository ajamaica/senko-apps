//
//  AlarmListView.swift
//  SenkoApp
//
//  Alarms and timers Senko has set, opened from a tool result or Advanced settings.
//

import SwiftUI

struct AlarmListView: View {
    private let presentedAsSheet: Bool
    @StateObject private var model: AlarmListViewModel
    @State private var confirmingClear = false
    @State private var sideRail = WindowMetrics.hasSideRail()
    @Environment(\.dismiss) private var dismiss

    init(presentedAsSheet: Bool = true) {
        self.init(presentedAsSheet: presentedAsSheet, service: .live)
    }

    init(presentedAsSheet: Bool, service: AlarmService) {
        self.presentedAsSheet = presentedAsSheet
        _model = StateObject(wrappedValue: AlarmListViewModel(service: service))
    }

    var body: some View {
        if presentedAsSheet {
            NavigationStack { page }
        } else {
            page
        }
    }

    private var page: some View {
        let sections = model.groupedByWeek
        return content(sections)
            .senkoSettingsChrome()
            .senkoNavigationTitle(Text("alarms.page.title"))
            .toolbar { toolbarItems(hasAlarms: !sections.isEmpty) }
            // As a sheet on the Duo's side rail, Close and Clear all move there as icon circles. Pushed from
            // Settings, the system moves the lone Clear all into the rail itself.
            .sideRailActions(railActive) {
                Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Close")
                if !sections.isEmpty {
                    Button(role: .destructive) { confirmingClear = true } label: { SenkoCircleLabel(symbol: "trash") }
                        .buttonStyle(.senkoCircle).accessibilityLabel("Clear all")
                        .disabled(model.isLoading)
                }
            }
            .tracksSideRail($sideRail)
            .onAppear { model.load() }
            .alert(Text("Clear all alarms?"), isPresented: $confirmingClear) {
                Button(role: .destructive) { model.clearAll() } label: { Text("Clear all") }
                Button(role: .cancel) {} label: { Text("Cancel") }
            } message: {
                Text(verbatim: AppLocalized("This removes \(model.alarms.count) alarms and can’t be undone."))
            }
            .alert(Text(verbatim: AppLocalized("Couldn’t delete \(model.failedCancelCount) alarms")),
                   isPresented: failedCancelAlert) {
                Button(role: .cancel) {} label: { Text("OK") }
            } message: {
                Text("Anything still on this list can ring. Try deleting it again.")
            }
    }

    private var railActive: Bool { presentedAsSheet && sideRail }

    private var failedCancelAlert: Binding<Bool> {
        Binding(get: { model.failedCancelCount > 0 }, set: { if !$0 { model.failedCancelCount = 0 } })
    }

    @ToolbarContentBuilder
    private func toolbarItems(hasAlarms: Bool) -> some ToolbarContent {
        if presentedAsSheet && !sideRail {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: {
                    Label("Close", systemImage: "xmark").labelStyle(.titleAndIcon)
                }
            }
        }
        // Left out rather than dimmed, so VoiceOver doesn't find a button that does nothing.
        if hasAlarms && !railActive {
            ToolbarItem(placement: .primaryAction) {
                Button(role: .destructive) { confirmingClear = true } label: {
                    Label("Clear all", systemImage: "trash").labelStyle(.titleAndIcon)
                }
                .tint(SenkoColor.error)
                .disabled(model.isLoading)
            }
        }
    }

    @ViewBuilder
    private func content(_ sections: [AlarmSection]) -> some View {
        if !sections.isEmpty {
            List {
                ForEach(sections) { section in
                    Section(section.title) {
                        ForEach(section.alarms) { alarm in
                            AlarmRow(alarm: alarm)
                                .listRowBackground(SenkoColor.surface)
                                .swipeActions {
                                    // Rows may be out of date until the load ends.
                                    if !model.isLoading {
                                        Button(role: .destructive) { model.delete(id: alarm.id) } label: {
                                            Label("Delete", systemImage: "trash")
                                        }
                                    }
                                }
                        }
                    }
                }
            }
        } else if model.isLoading {
            SenkoSpinner()
                .accessibilityLabel("Checking your alarms")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = model.loadError {
            AlarmStatusPage(symbol: "exclamationmark.triangle", heading: "Alarms didn’t load",
                            message: Text(verbatim: message), retry: { model.load() })
        } else {
            AlarmStatusPage(symbol: "alarm", heading: "No alarms yet",
                            message: Text("Ask Senko to set an alarm or start a timer."), retry: nil)
        }
    }
}

private struct AlarmRow: View {
    let alarm: AlarmItem
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // At accessibility sizes the large time needs the whole width.
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s6))
            : AnyLayout(HStackLayout(spacing: SenkoSpace.s12))
        layout {
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(verbatim: alarm.displayTime)
                    .senkoType(.display)
                    .monospacedDigit()
                    .foregroundStyle(SenkoColor.ink)
                if !alarm.label.isEmpty {
                    Text(verbatim: alarm.label)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ink)
                }
                if !alarm.subtitle.isEmpty {
                    Text(verbatim: alarm.subtitle)
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                }
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            trailing
        }
        .padding(.vertical, SenkoSpace.s4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var trailing: some View {
        let weekday = alarm.weekdayLabel
        if isActive || weekday != nil {
            HStack(spacing: SenkoSpace.s6) {
                stateGlyph
                if let weekday {
                    Text(verbatim: weekday)
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                }
            }
        }
    }

    private var isActive: Bool { alarm.state == "alerting" || alarm.state == "countdown" }

    @ViewBuilder
    private var stateGlyph: some View {
        if alarm.state == "alerting" {
            Image(systemName: "bell.fill")
                .foregroundStyle(SenkoColor.ember)
                .symbolEffect(.pulse, isActive: !reduceMotion)
                .accessibilityLabel("Ringing now")
        } else if alarm.state == "countdown" {
            Image(systemName: "timer")
                .foregroundStyle(SenkoColor.ember)
                .accessibilityLabel("Counting down")
        }
    }
}

/// The centred page for an empty list or a failed load.
private struct AlarmStatusPage: View {
    let symbol: String
    let heading: LocalizedStringKey
    let message: Text
    let retry: (() -> Void)?

    var body: some View {
        // Scrolls only when large text no longer fits, and stays centred otherwise.
        ViewThatFits(in: .vertical) {
            column.frame(maxWidth: .infinity, maxHeight: .infinity)
            ScrollView { column.frame(maxWidth: .infinity) }
        }
    }

    private var column: some View {
        SenkoSectionEmpty(title: Text(heading), systemImage: symbol, message: message) {
            if let retry {
                Button(action: retry) {
                    Label("Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.senko(.secondary, size: .compact))
            }
        }
    }
}
