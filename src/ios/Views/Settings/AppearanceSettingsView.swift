import SwiftUI
import UIKit

/// One app icon the user can pick.
private struct AppIconOption: Identifiable {
    let id: Int
    let title: String
    let subtitle: String
    /// The alternate icon to ask the system for; nil is the app's own icon.
    let iconName: String?
    /// The bundled picture shown in the grid.
    let imageName: String
}

/// One language the app can be shown in.
private struct LanguageOption: Identifiable {
    /// The stored code and the name of the app's `.lproj` folder; empty follows the device.
    let id: String
    /// Written in the language itself and never translated, so anyone can find their own.
    let name: String
}

/// In the order the language page lists them.
private let supportedLanguages: [LanguageOption] = [
    LanguageOption(id: "", name: "System"),
    LanguageOption(id: "en", name: "English"),
    LanguageOption(id: "zh-Hans", name: "简体中文"),
    LanguageOption(id: "zh-Hant", name: "繁體中文"),
    LanguageOption(id: "ja", name: "日本語"),
    LanguageOption(id: "ko", name: "한국어"),
    LanguageOption(id: "es", name: "Español"),
    LanguageOption(id: "fr", name: "Français"),
    LanguageOption(id: "de", name: "Deutsch"),
    LanguageOption(id: "ru", name: "Русский"),
    LanguageOption(id: "id", name: "Bahasa Indonesia"),
    LanguageOption(id: "ms", name: "Bahasa Melayu"),
    LanguageOption(id: "fil", name: "Filipino"),
    LanguageOption(id: "th", name: "ไทย"),
    LanguageOption(id: "tr", name: "Türkçe"),
    LanguageOption(id: "pl", name: "Polski"),
    LanguageOption(id: "ro", name: "Română"),
    LanguageOption(id: "pt-BR", name: "Português (Brasil)"),
    LanguageOption(id: "hi", name: "हिन्दी"),
    LanguageOption(id: "uk", name: "Українська"),
    LanguageOption(id: "it", name: "Italiano"),
    LanguageOption(id: "vi", name: "Tiếng Việt"),
    LanguageOption(id: "nl", name: "Nederlands"),
    LanguageOption(id: "ar", name: "العربية"),
]

private extension FontScaleLevel {
    /// What VoiceOver reads as the slider's value.
    var spokenName: LocalizedStringKey {
        switch self {
        case .xSmall: "Extra small"
        case .small: "Small"
        case .default: "Default"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra large"
        }
    }
}

/// One text size: its name over a smaller button, the stepped control and a larger button.
private struct FontScaleRow: View {
    let label: String
    @Binding var level: FontScaleLevel

    private var levels: [FontScaleLevel] { FontScaleLevel.allCases }
    private var index: Int { levels.firstIndex(of: level) ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(LocalizedStringKey(label))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                stepButton(letter: .footnote, by: -1)
                    .accessibilityLabel("Decrease text size")
                SteppedTrack(step: index, steps: levels.count) { picked in
                    guard levels.indices.contains(picked), levels[picked] != level else { return }
                    level = levels[picked]
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(LocalizedStringKey(label)))
                .accessibilityValue(Text(level.spokenName))
                .accessibilityAdjustableAction { direction in
                    let moved: Int
                    switch direction {
                    case .increment: moved = index + 1
                    case .decrement: moved = index - 1
                    @unknown default: return
                    }
                    level = levels[min(max(moved, 0), levels.count - 1)]
                }
                stepButton(letter: .title, by: 1)
                    .accessibilityLabel("Increase text size")
            }
        }
        .padding(.vertical, 2)
    }

    /// A 48-point "A" that moves to the neighbouring level, and is off when there is none. The neighbour is looked
    /// up when the button is tapped, so two quick taps move two levels.
    private func stepButton(letter: SenkoType, by offset: Int) -> some View {
        Button {
            let target = index + offset
            if levels.indices.contains(target) { level = levels[target] }
        } label: {
            Text("A")
                .senkoType(letter, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
                .frame(minWidth: SenkoControl.hitArea, minHeight: SenkoControl.hitArea)
        }
        .buttonStyle(.plain)
        .disabled(!levels.indices.contains(index + offset))
    }
}

/// A track with one mark per step and a thumb on the current one. A tap or a drag picks the step under the finger
/// and reports it once, when the finger lifts.
private struct SteppedTrack: View {
    let step: Int
    let steps: Int
    let onPick: (Int) -> Void

    @Environment(\.layoutDirection) private var direction
    @State private var draggedStep: Int?

    private let thumbSize: CGFloat = 22
    private let markSize: CGFloat = 6
    private let trackHeight = SenkoControl.Slider.drawnTrack

    private var height: CGFloat { max(SenkoControl.Slider.touchHeight, thumbSize + SenkoSpace.s8) }
    private var last: Int { steps - 1 }

    var body: some View {
        GeometryReader { box in
            let width = box.size.width
            let shown = draggedStep ?? step
            let middle = height / 2
            ZStack {
                Capsule()
                    .fill(SenkoColor.raised)
                    .frame(width: width, height: trackHeight)
                    .position(x: width / 2, y: middle)
                Capsule()
                    .fill(SenkoColor.ember)
                    .frame(width: x(of: shown, in: width), height: trackHeight)
                    .position(x: x(of: shown, in: width) / 2, y: middle)
                ForEach(0..<steps, id: \.self) { mark in
                    Circle()
                        .fill(mark <= shown ? SenkoColor.ember : SenkoColor.raised)
                        .frame(width: markSize, height: markSize)
                        .position(x: x(of: mark, in: width), y: middle)
                }
                Circle()
                    .fill(SenkoColor.thumb)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: SenkoColor.shadow, radius: 2, y: 1)
                    .position(x: x(of: shown, in: width), y: middle)
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let under = nearestStep(to: drag.location.x, in: width)
                        if draggedStep != under { draggedStep = under }
                    }
                    .onEnded { drag in
                        draggedStep = nil
                        onPick(nearestStep(to: drag.location.x, in: width))
                    }
            )
        }
        .frame(height: height)
    }

    /// Where a step sits, measured from the leading edge.
    private func x(of step: Int, in width: CGFloat) -> CGFloat {
        last > 0 ? width * CGFloat(step) / CGFloat(last) : 0
    }

    /// The step nearest a touch. A drag's location is physical, so it is turned into a leading distance first.
    private func nearestStep(to touchX: CGFloat, in width: CGFloat) -> Int {
        guard width > 0, steps > 1 else { return 0 }
        let along = readingX(touchX, width: width, in: direction) / width
        return Int((min(max(along, 0), 1) * CGFloat(last)).rounded())
    }
}

/// The colour themes as tiles. Each tile is drawn in its own theme's colours, whichever theme is chosen.
private struct ColorThemePicker: View {
    let selected: SenkoAppTheme
    let columns: Int
    let select: (SenkoAppTheme) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SenkoSpace.s8), count: columns), spacing: SenkoSpace.s8) {
            ForEach(SenkoAppTheme.allCases) { theme in
                let isSelected = theme == selected
                Button { select(theme) } label: {
                    VStack(spacing: SenkoSpace.s8) {
                        swatch(theme)
                        // A proper name: the same in every language.
                        Text(verbatim: theme.name)
                            .senkoType(.micro, emphasis: isSelected)
                            .foregroundStyle(isSelected ? SenkoColor.ember : SenkoColor.ink)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(SenkoSpace.s8)
                    .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                    .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(
                        isSelected ? SenkoColor.ember : SenkoColor.line,
                        lineWidth: isSelected ? SenkoBorder.strong : SenkoBorder.regular))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: theme.name))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("appearance.colorTheme.\(theme.rawValue)")
            }
        }
        .padding(.vertical, SenkoSpace.s4)
    }

    /// A small page in the theme: its canvas, a card on it, a line of text and the accent.
    private func swatch(_ theme: SenkoAppTheme) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            Capsule().fill(SenkoColor.preview("ink", in: theme))
                .frame(width: SenkoSpace.s32, height: SenkoSpace.s4)
            Capsule().fill(SenkoColor.preview("ember", in: theme))
                .frame(width: SenkoSpace.s20, height: SenkoSpace.s8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(SenkoSpace.s8)
        .background(SenkoColor.preview("surface", in: theme), in: RoundedRectangle(cornerRadius: SenkoRadius.xs))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xs)
            .strokeBorder(SenkoColor.preview("line", in: theme), lineWidth: SenkoBorder.regular))
        .padding(SenkoSpace.s8)
        .background(SenkoColor.preview("paper", in: theme), in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm)
            .strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityHidden(true)
    }
}

struct AppearanceSettingsView: View {
    @AppStorage("appearanceMode") private var appearanceMode: Int = 0
    @AppStorage("appIconMode") private var appIconMode: Int = 0
    @AppStorage(SenkoAppTheme.defaultsKey) private var colorTheme: Int = 0
    @AppStorage("appLanguage") private var appLanguage: String = ""
    @AppStorage(SenkoMascotStore.enabledKey) private var showMascot = true
    @ObservedObject private var fontSettings: FontSettings

    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var model: AppearanceSettingsModel

    init(suspendForRemount: @escaping () -> Void) {
        self.init(adapter: .live(suspendForRemount: suspendForRemount))
    }

    init(adapter: AppearanceSettingsAdapter) {
        _appearanceMode = AppStorage(wrappedValue: 0, "appearanceMode", store: adapter.defaults)
        _appIconMode = AppStorage(wrappedValue: 0, "appIconMode", store: adapter.defaults)
        _colorTheme = AppStorage(wrappedValue: 0, SenkoAppTheme.defaultsKey, store: adapter.defaults)
        _appLanguage = AppStorage(wrappedValue: "", "appLanguage", store: adapter.defaults)
        _showMascot = AppStorage(wrappedValue: true, SenkoMascotStore.enabledKey, store: adapter.defaults)
        _fontSettings = ObservedObject(wrappedValue: adapter.fonts)
        _model = StateObject(wrappedValue: AppearanceSettingsModel(adapter: adapter))
    }

    private let iconOptions: [AppIconOption] = [
        // The app's own icon is the cat. The copper mark stays as a choice.
        AppIconOption(
            id: 0, title: "Senko", subtitle: "Cat mascot", iconName: nil,
            imageName: "AlternateIcons/AppIcon-Senko"),
        AppIconOption(
            id: 1, title: "Light", subtitle: "Always light", iconName: "AppIcon-Light",
            imageName: "AlternateIcons/AppIcon-Light"),
        AppIconOption(
            id: 2, title: "Dark", subtitle: "Always dark", iconName: "AppIcon-Dark",
            imageName: "AlternateIcons/AppIcon-Dark"),
    ]

    var body: some View {
        let _ = appIconMode
        List {
            Section {
                Picker("Theme", selection: Binding(get: { appearanceMode }, set: { model.selectTheme($0) })) {
                    Label("System", systemImage: "circle.lefthalf.filled").tag(0)
                    Label("Light", systemImage: "sun.max").tag(1)
                    Label("Dark", systemImage: "moon").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(minHeight: 48)

                ColorThemePicker(selected: SenkoAppTheme(rawValue: colorTheme) ?? .senko,
                                 columns: typeSize.isAccessibilitySize ? 1 : SenkoAppTheme.allCases.count) {
                    model.selectColorTheme($0)
                }
            } header: {
                Text("Theme")
            } footer: {
                Text("Choose how Senko looks on this device.")
            }
            .listRowBackground(SenkoColor.surface)

            if model.supportsAlternateIcons {
                Section {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 4), spacing: 8) {
                        ForEach(iconOptions) { option in
                            Button { model.selectIcon(id: option.id, name: option.iconName) } label: {
                                VStack(spacing: 8) {
                                    if let img = UIImage(named: option.imageName) {
                                        Image(uiImage: img).resizable().scaledToFit()
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                                    }
                                    Text(LocalizedStringKey(option.title))
                                        .senkoType(.micro)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity, minHeight: 78)
                                .padding(.vertical, 8)
                                .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(
                                    model.selectedIconID == option.id ? SenkoColor.ember : SenkoColor.line,
                                    lineWidth: model.selectedIconID == option.id ? SenkoBorder.strong : SenkoBorder.regular))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(model.isChangingIcon)
                            .accessibilityLabel(Text(LocalizedStringKey(option.title)))
                            .accessibilityHint(Text(LocalizedStringKey(option.subtitle)))
                            .accessibilityAddTraits(model.selectedIconID == option.id ? .isSelected : [])
                        }
                    }
                } header: {
                    Text("App Icon")
                }.listRowBackground(SenkoColor.surface)
            }

            Section {
                Toggle(isOn: Binding(get: { showMascot }, set: { model.setShowMascot($0) })) {
                    Label("Show Senko on Home", systemImage: "cat")
                }
                .frame(minHeight: 48)
            } header: {
                Text("Home")
            } footer: {
                Text("Senko's look can change for holidays.")
            }.listRowBackground(SenkoColor.surface)

            Section {
                FontScaleRow(
                    label: "Chat Input",
                    level: Binding(get: { fontSettings.chatInputScale }, set: { model.setFont(.chatInput, $0) })
                )
                FontScaleRow(
                    label: "Message Text",
                    level: Binding(get: { fontSettings.messageBaseScale }, set: { model.setFont(.message, $0) })
                )
                FontScaleRow(
                    label: "App text",
                    level: Binding(get: { fontSettings.appBaseScale }, set: { model.setFont(.app, $0) })
                )
                if fontSettings.isModified {
                    Button("Reset to Defaults") {
                        model.resetFonts()
                    }
                    .buttonStyle(.senko(.secondary))
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            } header: {
                Text("Font Size")
            } footer: {
                Text("Text size changes apply immediately.")
            }.listRowBackground(SenkoColor.surface)

            Section {
                NavigationLink {
                    List {
                        Section {
                            ForEach(supportedLanguages) { lang in
                                Button {
                                    model.selectLanguage(lang.id)
                                } label: {
                                    HStack(spacing: 12) {
                                        Text(lang.name)
                                            .foregroundStyle(SenkoColor.ink)
                                        Spacer()
                                        if appLanguage == lang.id {
                                            Image(systemName: "checkmark")
                                                .foregroundStyle(SenkoColor.ember)
                                                .fontWeight(.semibold)
                                        }
                                    }
                                }
                            }
                        } header: {
                            Text("Language")
                        } footer: {
                            Text("System follows your device language.")
                        }.listRowBackground(SenkoColor.surface)
                    }
                    .senkoSettingsChrome()
                    .senkoNavigationTitle(Text("Language"))
                } label: {
                    HStack {
                        Label("Language", systemImage: "globe")
                        Spacer()
                        Text(supportedLanguages.first(where: { $0.id == appLanguage })?.name ?? "System")
                            .foregroundStyle(SenkoColor.secondary)
                    }
                    .frame(minHeight: 48)
                }
            }.listRowBackground(SenkoColor.surface)

        }
        .senkoSettingsChrome()
        .alert(
            "Couldn’t change icon",
            isPresented: Binding(
                get: { model.iconError != nil }, set: { if !$0 { model.dismissIconError() } }
            )
        ) {
            Button("OK", role: .cancel) { model.dismissIconError() }
        } message: {
            Text(model.iconError ?? "")
        }
        .senkoNavigationTitle(Text("Appearance"))
        .background(BackSwipeGuard())
    }


}

/// Keeps the navigation controller's back swipe out of the way of the text-size controls, which are dragged
/// sideways, for as long as the page is in a window.
private struct BackSwipeGuard: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView { GuardView() }

    func updateUIView(_ view: UIView, context: Context) {}

    private final class GuardView: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            setBackSwipe(enabled: false)
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil { setBackSwipe(enabled: true) }
        }

        /// Sets the swipe of the nearest navigation controller up the responder chain, if there is one.
        private func setBackSwipe(enabled: Bool) {
            var responder: UIResponder? = self
            while let current = responder {
                if let navigation = current as? UINavigationController {
                    navigation.interactivePopGestureRecognizer?.isEnabled = enabled
                    return
                }
                responder = current.next
            }
        }
    }
}

