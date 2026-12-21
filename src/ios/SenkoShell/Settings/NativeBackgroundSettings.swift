import AVFoundation
import EventKit
import SwiftUI
import UserNotifications

struct EnhancedBackgroundSettingsView: View {
    @StateObject private var model = BackgroundSettingsModel(adapter: .live())
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("suggestionsEnabled") private var suggestionsEnabled = false
    /// SuggestionSettings isn't observable; bumping this re-reads the kind toggles after a change.
    @State private var suggestionKindRevision = 0
    @State private var calendarAuthStatus = EKEventStore.authorizationStatus(for: .event)
    @State private var requestingCalendar = false
    @State private var nextSuggestionDate: Date?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $model.enhancedBackgroundEnabled) {
                    settingLabel("Continue tasks in background", detail: "Keep Senko working when you switch apps. This also enables background audio.", icon: "moon")
                }
                .listRowBackground(focusedSurface("enhancedBackgroundExecution", current: model.enhancedBackgroundEnabled))
                Toggle(isOn: $model.backgroundSpeakEnabled) {
                    settingLabel("Background audio", detail: "Keep spoken replies and audio playing when you leave Senko.", icon: "speaker.wave.2")
                }
                .listRowBackground(focusedSurface("backgroundSpeakEnabled", current: model.backgroundSpeakEnabled))
            } header: {
                Text("While you’re away")
            } footer: {
                #if targetEnvironment(macCatalyst)
                Text("macOS manages background activity automatically.")
                #else
                Text("iOS controls background time. Tasks can still pause when resources are limited.")
                #endif
            }
            .listRowBackground(SenkoColor.surface)

            Section("Notifications & privacy") {
                Toggle(isOn: $model.backgroundNotificationsEnabled) {
                    settingLabel("Task notifications", detail: "Notify you when a task starts or finishes.", icon: "bell")
                }
                .accessibilityIdentifier("background.taskNotifications")
                if model.supportsLiveActivities {
                    Toggle(isOn: $model.liveActivityEnabled) {
                        settingLabel("Live progress", detail: "Show task progress on the Lock Screen and Dynamic Island.", icon: "rectangle.topthird.inset.filled")
                    }
                    .listRowBackground(focusedSurface("liveActivityEnabled", current: model.liveActivityEnabled))
                }
                Toggle(isOn: $model.liveActivityPrivacyMode) {
                    settingLabel("Hide task details", detail: "Keep chat titles and content out of notifications and live progress.", icon: "eye.slash")
                }
                Button {
                    Task { await model.manageNotifications() }
                } label: {
                    HStack(spacing: 16) {
                        #if targetEnvironment(macCatalyst)
                        settingLabel("Device notifications", detail: LocalizedStringKey(model.notificationStatusLabel), icon: "desktopcomputer")
                        #else
                        settingLabel("Device notifications", detail: LocalizedStringKey(model.notificationStatusLabel), icon: "iphone")
                        #endif
                        Spacer()
                        if model.requestingNotifications { SenkoSpinner() }
                        else { Image(systemName: "arrow.up.forward") }
                    }
                }
                .disabled(!model.notificationStatusLoaded || model.requestingNotifications)
                .accessibilityIdentifier("background.deviceNotifications")
            }
            .listRowBackground(SenkoColor.surface)

            Section {
                Toggle(isOn: suggestionsMasterBinding) {
                    settingLabel("Suggestions", detail: "A short notification when there's something worth doing. At most one a day.", icon: "bell.badge")
                }
                .accessibilityIdentifier("background.suggestions")
                suggestionToggle(.tomorrowBrief, "Tomorrow's brief", "An evening look at tomorrow's calendar.", "calendar")
                suggestionToggle(.makeRoutine, "Offer routines", "Suggests a routine when you keep asking for the same thing.", "arrow.triangle.2.circlepath")
                // direction: absolute (a speech bubble, its tail is not a reading direction)
                suggestionToggle(.pickUp, "Pick up a chat", "A nudge the next day about a chat you left open.", "bubble.left")
                suggestionToggle(.tryThis, "Ideas to try", "Now and then, something Senko can do that you haven't tried.", "lightbulb")
                if suggestionsEnabled, model.notificationStatusLoaded, model.notificationAccess.status == .denied {
                    Button {
                        Task { await model.manageNotifications() }
                    } label: {
                        HStack(spacing: SenkoSpace.s16) {
                            settingLabel("Device notifications", detail: LocalizedStringKey(model.notificationStatusLabel), icon: "iphone")
                            Spacer()
                            Image(systemName: "arrow.up.forward")
                        }
                    }
                    .disabled(model.requestingNotifications)
                }
                if suggestionsEnabled, isBriefEnabled, calendarAuthStatus != .fullAccess {
                    Button {
                        Task { await manageCalendarAccess() }
                    } label: {
                        HStack(spacing: SenkoSpace.s16) {
                            settingLabel("Calendar access", detail: "Full access needed for Tomorrow's brief.", icon: "calendar")
                            Spacer()
                            if requestingCalendar { SenkoSpinner() }
                            else { Image(systemName: "arrow.up.forward") }
                        }
                    }
                    .disabled(requestingCalendar)
                }
            } header: {
                Text("Suggestions from Senko")
            } footer: {
                if suggestionsEnabled, model.notificationStatusLoaded,
                   model.notificationAccess.status != .denied, let nextSuggestionDate {
                    Text("Next suggestion planned for \(nextSuggestionDate.formatted(date: .abbreviated, time: .shortened)).")
                }
            }
            .listRowBackground(SenkoColor.surface)

            #if !targetEnvironment(macCatalyst)
            Section {
                Toggle(isOn: $model.locationTrackingEnabled) {
                    settingLabel("Use location for background activity", detail: "Use low-accuracy location updates to help tasks continue. Precise location is not stored.", icon: "location")
                }
                .listRowBackground(focusedSurface("locationTrackingEnabled", current: model.locationTrackingEnabled))
                Button(action: model.openDeviceSettings) {
                    HStack {
                        Text("Location access").foregroundStyle(SenkoColor.ink)
                        Spacer()
                        Text(locationDescription).foregroundStyle(SenkoColor.secondary)
                        Image(systemName: "arrow.up.forward")
                    }
                    .frame(minHeight: 48)
                }
                HStack {
                    Text("Background support")
                    Spacer()
                    Text(supportDescription).foregroundStyle(model.survivalTier == .short ? SenkoColor.secondary : SenkoColor.ember)
                }
                .frame(minHeight: 48)
            } header: {
                Text("Additional support")
            } footer: {
                Text("Location access is optional and can increase battery use.")
            }
            .listRowBackground(SenkoColor.surface)
            #endif

            Section {
                NavigationLink {
                    BackgroundSpeechControls(model: model)
                } label: {
                    settingLabel("Speech playback", detail: "Voice, speed, pitch, and volume.", icon: "waveform")
                }
            }
            .listRowBackground(SenkoColor.surface)
        }
        .scrollContentBackground(.hidden)
        .background(SenkoColor.paper)
        .tint(SenkoColor.ember)
        .senkoNavigationTitle(Text("Background activity"))
        .toolbarRole(.editor)
        .task {
            await model.refreshNotificationStatus()
            refreshSuggestionStatus()
        }
        .onAppear {
            model.appeared()
            refreshSuggestionStatus()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                _ = model.becameActive()
                refreshSuggestionStatus()
                if suggestionsEnabled {
                    Task {
                        await SuggestionScheduler.replan()
                        refreshSuggestionStatus()
                    }
                }
            }
        }
        .onChange(of: model.locationTrackingEnabled) { _, enabled in model.locationTrackingChanged(to: enabled) }
        .alert("Couldn’t request notifications", isPresented: $model.notificationError) {
            Button("OK", role: .cancel) {}
        } message: {
            #if targetEnvironment(macCatalyst)
            Text("Try again, or review Senko’s notification access in System Settings.")
            #else
            Text("Try again, or review Senko’s notification access in iOS Settings.")
            #endif
        }
    }

    private var suggestionsMasterBinding: Binding<Bool> {
        Binding(
            get: { suggestionsEnabled },
            set: { on in
                Task {
                    if on {
                        // On at once; without notification access the row below says so.
                        suggestionsEnabled = true
                        await SuggestionOptIn.turnOn()
                        await model.refreshNotificationStatus()
                    } else {
                        suggestionsEnabled = false
                        await SuggestionScheduler.cancel(nil)
                    }
                    await SuggestionScheduler.replan()
                    refreshSuggestionStatus()
                }
            }
        )
    }

    private var isBriefEnabled: Bool {
        _ = suggestionKindRevision
        return SuggestionSettings().isOn(.tomorrowBrief)
    }

    private func refreshSuggestionStatus() {
        calendarAuthStatus = EKEventStore.authorizationStatus(for: .event)
        nextSuggestionDate = SuggestionSettings().nextPlanned()?.fireAt
    }

    private func manageCalendarAccess() async {
        if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
            requestingCalendar = true
            defer { requestingCalendar = false }
            _ = try? await CalendarTool.store.requestFullAccessToEvents()
            calendarAuthStatus = EKEventStore.authorizationStatus(for: .event)
            await SuggestionScheduler.replan()
            refreshSuggestionStatus()
        } else {
            model.openDeviceSettings()
        }
    }

    private func suggestionToggle(_ kind: SuggestionKind, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, _ icon: String) -> some View {
        Toggle(isOn: Binding(
            get: { _ = suggestionKindRevision; return SuggestionSettings().isOn(kind) },
            set: { on in
                let settings = SuggestionSettings()
                settings.set(kind, on: on)
                if on { settings.clearPause(for: kind) }
                suggestionKindRevision += 1
                Task {
                    if !on { await SuggestionScheduler.cancel(kind) }
                    await SuggestionScheduler.replan()
                    refreshSuggestionStatus()
                }
            }
        )) {
            settingLabel(title, detail: detail, icon: icon)
        }
        .disabled(!suggestionsEnabled)
    }

    private func focusedSurface(_ key: String, current: Bool) -> some View {
        SenkoColor.surface.overlay {
            if model.shouldFocus(key, current: current) {
                RoundedRectangle(cornerRadius: SenkoRadius.md)
                    .stroke(SenkoColor.ember, lineWidth: SenkoBorder.strong)
                    .padding(.horizontal, 6).padding(.vertical, 3)
            }
        }
    }

    private var locationDescription: LocalizedStringKey {
        switch model.locationAuthStatus {
        case .notDetermined: return "Not Requested"
        case .restricted: return "Restricted"
        case .denied: return "Denied"
        case .authorizedAlways: return "Always"
        case .authorizedWhenInUse: return "When In Use"
        @unknown default: return "Unknown"
        }
    }

    private var supportDescription: LocalizedStringKey {
        switch model.survivalTier {
        case .short: return "Limited"
        case .extended: return "Extended"
        }
    }

    private func settingLabel(_ title: LocalizedStringKey, detail: LocalizedStringKey, icon: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            SenkoRowGlyph(icon, width: .large).foregroundStyle(SenkoColor.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).foregroundStyle(SenkoColor.ink)
                Text(detail).senkoType(.body).foregroundStyle(SenkoColor.secondary)
            }
        }.padding(.vertical, 8)
    }
}

private struct BackgroundSpeechControls: View {
    @ObservedObject var model: BackgroundSettingsModel

    var body: some View {
        List {
            Section("Speech") {
                parameter("Speed", value: $model.speechRate, range: 0...1, step: 0.05, format: "%.2f")
                parameter("Pitch", value: $model.speechPitch, range: 0.5...2, step: 0.1, format: "%.1f")
                parameter("Volume", value: $model.speechVolume, range: 0...1, step: 0.1, format: "%.1f")
            }
            .listRowBackground(SenkoColor.surface)
            Section {
                voicePicker("English Voice", language: "en", selection: $model.speechVoiceEn)
                voicePicker("中文语音", language: "zh", selection: $model.speechVoiceZh)
            } header: {
                Text("Voice")
            } footer: {
                #if targetEnvironment(macCatalyst)
                Text("Choose a specific voice for each language. Manage downloaded voices in System Settings.")
                #else
                Text("Choose a specific voice for each language. Manage downloaded voices in iOS Accessibility settings.")
                #endif
            }
            .listRowBackground(SenkoColor.surface)
            Section {
                Button(action: model.resetSpeechSettings) { Text("Reset to Defaults") }
                Button(action: model.previewSpeech) { Text("Preview voice") }
            }
            .listRowBackground(SenkoColor.surface)
        }
        .environment(\.defaultMinListRowHeight, 44)
        .scrollContentBackground(.hidden)
        .background(SenkoColor.paper)
        .tint(SenkoColor.ember)
        .senkoNavigationTitle(Text("Speech playback"))
        .onDisappear { model.stopPreview() }
    }

    private func parameter(_ title: LocalizedStringKey, value: Binding<Float>, range: ClosedRange<Float>, step: Float, format: String) -> some View {
        SenkoSliderRow(title, value: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Float($0) }),
                       in: Double(range.lowerBound)...Double(range.upperBound), step: Double(step),
                       format: { String(format: format, $0) })
    }

    private func voiceTitle(_ voice: SettingsSpeechVoice) -> Text {
        switch voice.quality {
        case .standard:
            return Text(verbatim: voice.name)
        case .enhanced:
            return Text(verbatim: voice.name + " (") + Text("Enhanced") + Text(verbatim: ")")
        case .premium:
            return Text(verbatim: voice.name + " (") + Text("Premium") + Text(verbatim: ")")
        }
    }

    private func voicePicker(_ title: LocalizedStringKey, language: String, selection: Binding<String>) -> some View {
        Picker(selection: selection) {
            Text("System Default").tag("")
            ForEach(model.voices(language: language)) { voice in
                voiceTitle(voice).tag(voice.id)
            }
        }
        label: { Text(title) }
        .pickerStyle(.menu)
    }
}

@MainActor
final class SpeechPreviewPlayer: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var holdsIntent = false
    private var activeUtterance: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ utterance: AVSpeechUtterance) {
        if synthesizer.isSpeaking { stop() }
        else { releaseIntent() }
        activeUtterance = utterance
        AudioSessionCoordinator.shared.begin(.replyTTS)
        holdsIntent = true
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        releaseIntent()
    }

    private func releaseIntent(for utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance else { return }
        releaseIntent()
    }

    private func releaseIntent() {
        activeUtterance = nil
        guard holdsIntent else { return }
        holdsIntent = false
        AudioSessionCoordinator.shared.end(.replyTTS)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseIntent(for: utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.releaseIntent(for: utterance) }
    }
}
