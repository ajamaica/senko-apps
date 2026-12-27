import SwiftUI
import AVFoundation
import PhotosUI
import Translation

/// Full-screen live camera. Each mode works in real time, then a photo is reviewed
/// locally and handed to the existing task composer.
struct SenkoCameraTaskView: View {
    let onUse: (String, InputAttachment) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.senkoIsStandaloneWindow) private var isStandaloneWindow
    @Environment(\.senkoCloseWindow) private var closeWindow
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var focusedField: Field?
    @State private var copiedText: String?
    private enum Field: Hashable { case question, language, recognizedText, reference }
    @State private var mode = CameraIntent.ask
    @State private var image: UIImage?
    @State private var selection: PhotosPickerItem?
    @State private var question = ""
    @State private var authorized = false
    @State private var requestingAccess = true
    @State private var captureID = 0
    @State private var capturing = false
    @State private var frontCamera = false
    @State private var error: String?
    @State private var loadingPhoto = false
    @State private var saving = false
    @State private var photoData: Data?
    @State private var photoID = UUID()
    @State private var previewID = UUID()
    @State private var cameraReady = false
    @State private var flash = false
    @State private var visible = true
    @State private var recognizing = false
    @State private var recognizedText = ""
    @State private var recognitionMessage: String?
    @State private var measurement = CameraMeasurement()
    @State private var referenceLength = ""
    @State private var measurementUnit = "cm"
    @State private var processingTask: Task<Void, Never>?
    @State private var captureTimeout: Task<Void, Never>?
    @State private var zoom: CGFloat = 1
    @State private var zoomPresets: [CGFloat] = []
    @State private var insight = CameraLiveInsight()
    @State private var liveText = SenkoLiveTextModel()
    @State private var liveTextFailed = false
    @State private var arMeasure = SenkoARMeasureModel()
    @State private var translationLanguages: [Locale.Language] = []
    /// Whether the visible text's language pair is on the device (`CameraTranslationGate`).
    @State private var translationReadiness = CameraTranslationReadiness.unknown
    /// The pair whose Download the user tapped, while the system's sheet is up.
    @State private var downloadingPair: CameraLanguagePair?
    /// Keep short results compact while allowing longer results to scroll.
    @State private var panelHeight: CGFloat?
    @State private var shutterBlink = false
    @State private var shutterCount = 0
    /// iPhone Duo's outer display: Close and the mode's tools move to the side rail (see `sideRailActions`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var expandedReview = false
    @State private var fullPhoto = false
    @State private var sheet: ReviewSheet?
    @State private var draft = ""
    @State private var useReference = false
    @State private var capturedSource: String?
    private enum ReviewSheet: String, Identifiable {
        case question, text
        var id: String { rawValue }
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var liveTranslation: String?
    /// Live and review both open on the translation when one is available.
    @State private var showsOriginalText = false
    @State private var capturedRuler: CameraARRuler?
    private var arSummary: String? { capturedRuler?.summary(metric: metric) }
    @AppStorage("cameraTranslationLanguage") private var translationLanguage = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "English"
    @AppStorage("cameraTranslationTarget") private var translationTarget = Locale.current.language.languageCode?.identifier ?? "en"
    /// The language the text is in, when the user chose it; empty to detect it.
    @AppStorage("cameraTranslationSource") private var translationSource = ""
    private var chosenSource: Locale.Language? { translationSource.isEmpty ? nil : Locale.Language(identifier: translationSource) }
    /// What the live scanner looks for: in Translate, the chosen language or every language it reads.
    private var scannerLanguages: [String] {
        guard mode == .translate else { return [] }
        return CameraLiveText.recognitionLanguages(source: chosenSource, preferred: Locale.preferredLanguages,
                                                   supported: SenkoLiveTextScanner.recognitionLanguages)
    }
    /// The languages the scanner reads and the device translates.
    private var sourceLanguages: [Locale.Language] {
        let readable = SenkoLiveTextScanner.recognitionLanguages
        return translationLanguages.filter { CameraLiveText.recognitionIdentifier(for: $0, in: readable) != nil }
    }
    @AppStorage("cameraMeasureMetric") private var metric = Locale.current.measurementSystem == .metric

    private enum LiveBackend { case capture, liveText, augmentedReality }
    private var backend: LiveBackend { backend(for: mode) }
    private func backend(for mode: CameraIntent) -> LiveBackend {
        switch mode {
        case .ask: .capture
        case .read, .translate: SenkoLiveTextScanner.isAvailable && !liveTextFailed ? .liveText : .capture
        case .measure: SenkoARMeasureModel.isSupported && !useReference ? .augmentedReality : .capture
        }
    }
    private var liveActive: Bool { image == nil && cameraAvailable && authorized && scenePhase == .active }
    private var translating: Bool { mode == .translate && backend == .liveText }
    /// The pair a translation session is held for. Seeing text never asks for a download by itself: the system's sheet
    /// opened and closed as the camera paused under it and the detected language moved (`CameraTranslationGate`).
    private var translationSessionPair: CameraLanguagePair? {
        CameraTranslationGate.sessionPair(
            visible: translating ? liveText.pair : nil, sameLanguage: liveText.alreadyInTarget,
            readiness: translationReadiness, downloading: downloadingPair, live: liveActive)
    }
    private var translationConfiguration: TranslationSession.Configuration? {
        guard let pair = translationSessionPair else { return nil }
        return TranslationSession.Configuration(source: Locale.Language(identifier: pair.source),
                                                target: Locale.Language(identifier: pair.target), preferredStrategy: .lowLatency)
    }
    private var translationNotice: CameraTranslationGate.Notice? {
        guard translating else { return nil }
        return CameraTranslationGate.notice(visible: liveText.items.isEmpty && chosenSource == nil ? nil : liveText.pair,
                                            sameLanguage: liveText.alreadyInTarget, readiness: translationReadiness,
                                            downloading: downloadingPair, onlineFailed: liveText.onlineFailed)
    }
    /// Senko's model translates what the device can't, with nothing to download.
    private var translatesOnline: Bool {
        CameraTranslationGate.translatesOnline(
            visible: translating ? liveText.pair : nil, sameLanguage: liveText.alreadyInTarget,
            readiness: translationReadiness, downloading: downloadingPair, live: translating && liveActive)
    }

    private var textMode: Bool { mode == .read || mode == .translate }
    private var estimate: Double? {
        guard let image, let length = CameraMeasurement.referenceLength(referenceLength) else { return nil }
        return measurement.estimate(referenceLength: length, imageSize: image.size)
    }
    private var canUsePhoto: Bool {
        photoData != nil && !saving && !loadingPhoto && !(textMode && recognizing)
            && (mode != .translate || !translationLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            && (mode != .measure || estimate != nil || arSummary != nil)
    }

    private var cameraAvailable: Bool { SenkoCaptureEngine.hasCamera }

    var body: some View {
        Group {
            if image == nil { liveScreen.transition(.opacity) } else { reviewScreen.transition(.opacity) }
        }
        .task(id: copiedText) {
            // "Copied" confirms briefly, then the control returns to its resting state.
            guard copiedText != nil else { return }
            try? await Task.sleep(for: .seconds(1.6))
            copiedText = nil
        }
        .senkoHaptic(.success, trigger: copiedText) { _, new in new != nil }
        .task { await refreshAccess(request: true) }
        .onAppear {
            visible = true; zoomPresets = presets(); arMeasure.metric = metric
            liveText.setTarget(Locale.Language(identifier: translationTarget))
            liveText.setSource(chosenSource)
        }
        .onDisappear {
            visible = false
            processingTask?.cancel()
            captureTimeout?.cancel()
            cameraReady = false
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refreshAccess(request: false) }
            } else {
                captureTimeout?.cancel()
                if capturing { error = "Capture interrupted. Please take the photo again." }
                capturing = false
                cameraReady = false
                previewID = UUID()
            }
        }
        .onChange(of: mode) { old, new in
            liveText.selected = nil
            showsOriginalText = false
            expandedReview = false
            focusedField = nil
            // A different camera engine starts fresh, so its predecessor's error no longer applies.
            if backend(for: old) != backend(for: new) { error = nil }
        }
        .onChange(of: translationTarget) { _, target in
            liveTranslation = nil
            showsOriginalText = false
            liveText.setTarget(Locale.Language(identifier: target))
            translationLanguage = SenkoTranslationLanguages.displayName(Locale.Language(identifier: target))
        }
        .onChange(of: translationSource) { _, _ in
            liveTranslation = nil
            showsOriginalText = false
            liveText.setSource(chosenSource)
        }
        .translationTask(translationConfiguration) { session in
            // Only the user's Download asks the system for its sheet; a ready pair translates without one.
            let download = downloadingPair
            guard let pair = download ?? translationSessionPair else { return }
            await liveText.runTranslations(session, for: pair, prepare: download != nil) { result in
                if download == liveText.pair { translationReadiness = result }
                downloadingPair = nil
            }
        }
        .task(id: translatesOnline ? translationTarget : nil) {
            guard translatesOnline else { return }
            await liveText.runOnlineTranslations { lines, language in
                try await CameraOnlineTranslation.translate(lines, into: language)
            }
        }
        .task(id: translating ? liveText.pair : nil) {
            translationReadiness = .unknown
            guard translating, let pair = liveText.pair else { return }
            let status = await LanguageAvailability().status(from: Locale.Language(identifier: pair.source),
                                                             to: Locale.Language(identifier: pair.target))
            guard !Task.isCancelled else { return }
            translationReadiness = switch status {
            case .installed: .ready
            case .supported: .needsDownload
            default: .unsupported
            }
        }
        .task(id: mode == .translate) {
            guard mode == .translate else { return }
            if translationLanguages.isEmpty { translationLanguages = await SenkoTranslationLanguages.load() }
            // With the picker, the target is the one saved choice. The name the draft uses follows it: a language typed
            // in the old free-text field could disagree with the target, and picking the same target changed nothing.
            if !translationLanguages.isEmpty {
                translationLanguage = SenkoTranslationLanguages.displayName(Locale.Language(identifier: translationTarget))
            }
        }
        .task(id: selection) {
            guard let item = selection else { return }
            loadingPhoto = true
            defer { if selection == item { loadingPhoto = false } }
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw SenkoCameraImageProcessor.Failure.unreadable
                }
                let processed = try await Task.detached(priority: .userInitiated) {
                    try SenkoCameraImageProcessor.prepare(data)
                }.value
                guard !Task.isCancelled, visible, selection == item else { return }
                insight = CameraLiveInsight()
                accept(processed)
            } catch {
                if !Task.isCancelled, selection == item { self.error = "Couldn’t load the photo. Please try again." }
            }
        }
        .task(id: photoID) {
            guard let data = photoData else { return }
            let id = photoID
            recognizing = true
            defer { if photoID == id { recognizing = false } }
            do {
                let text = try await SenkoCameraImageProcessor.recognizeText(data)
                guard !Task.isCancelled, visible, photoID == id else { return }
                recognizedText = text
                recognitionMessage = text.isEmpty ? "No readable text found. Enter text or continue with the photo." : nil
            } catch {
                guard !Task.isCancelled, photoID == id else { return }
                recognitionMessage = "Text recognition wasn’t available. You can enter text or continue with the photo."
            }
        }
    }

    // MARK: - Live camera

    private var liveScreen: some View {
        ZStack {
            // style: exception (Camera and media overlays: the black backdrop and shutter blink behind the live viewfinder)
            Color.black.ignoresSafeArea()
            liveLayer.ignoresSafeArea()
            // The system Camera blinks the viewfinder when the shutter fires.
            // style: exception (Camera and media overlays: the black backdrop and shutter blink behind the live viewfinder)
            Color.black.ignoresSafeArea().opacity(shutterBlink ? 1 : 0).allowsHitTesting(false)
            VStack(spacing: 12) {
                if !sideRail { liveTopBar }
                liveStatus
                Spacer(minLength: 0)
                liveCard
                liveBottomBar
            }
        }
        // Close and the mode's tools stack in the Duo's side rail on its outer display.
        .sideRailActions(sideRail) {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 12) { closeButton; liveTools(compact: true) }
            }
        }
        .tracksSideRail($sideRail)
        .environment(\.colorScheme, .dark)
        // style: exception (Camera and media overlays: white controls with an ember tint over the live viewfinder)
        .foregroundStyle(.white).tint(SenkoColor.ember)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        .senkoHaptic(.actionConfirmed, trigger: shutterCount)
        // Keep the screen awake while aiming at text or measuring.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    @ViewBuilder private var liveLayer: some View {
        if liveActive {
            switch backend {
            case .capture:
                capturePreview.overlay {
                    // style: exception (Camera and media overlays: the black veil over the viewfinder until the camera is ready)
                    Color.black.opacity(cameraReady || error != nil ? 0 : 1).allowsHitTesting(false)
                        .senkoAnimation(.emphasized, value: cameraReady)
                }
            case .liveText:
                SenkoLiveTextScanner(model: liveText, languages: scannerLanguages) { message in
                    liveTextFailed = true
                    error = message
                }
                .overlay { SenkoLiveTextOverlay(model: liveText, translating: mode == .translate && !showsOriginalText) }
                // A scanner looks for the languages it was made with.
                .id("\(previewID) \(scannerLanguages.joined(separator: ","))")
            case .augmentedReality:
                SenkoARMeasureView(model: arMeasure).id(previewID)
            }
        } else {
            VStack(spacing: 16) {
                // style: exception (Camera and media overlays: the camera's placeholder on the black viewfinder area (no access, opening))
                Image(systemName: "camera").font(.largeTitle)
                // style: exception (Camera and media overlays: the camera's placeholder on the black viewfinder area (no access, opening))
                if requestingAccess { ProgressView("Opening camera…") }
                else if !cameraAvailable {
                    Text("Choose a photo to get started.")
                } else if !authorized {
                    Text("Allow camera access to take a photo, or choose one from your library.")
                        .multilineTextAlignment(.center)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Open Settings", systemImage: "gear").cameraPill()
                    }.buttonStyle(.plain)
                }
            }
            // style: exception (Camera and media overlays: the camera's placeholder on the black viewfinder area (no access, opening))
            .font(SenkoType.manrope(16, relativeTo: .callout))
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var capturePreview: some View {
        let generation = previewID
        return SenkoCameraPreview(captureID: captureID, frontCamera: frontCamera, flash: flash, zoom: zoom,
                                  onZoom: { zoom = $0 }, onInsight: { insight = $0 }, onReady: {
            guard previewID == generation else { return }
            cameraReady = true
            error = nil
        }, onFailure: { message in
            guard previewID == generation else { return }
            captureTimeout?.cancel()
            capturing = false
            cameraReady = false
            error = message
        }) { photo in
            guard visible, scenePhase == .active, previewID == generation, capturing else { return }
            captureTimeout?.cancel()
            capturing = false
            process(photo)
        }
        .id(previewID)
    }

    private var liveTopBar: some View {
        GlassEffectContainer(spacing: 12) { liveTopBarContent }
    }

    private var liveTopBarContent: some View {
        HStack(spacing: 12) {
            if !isStandaloneWindow { closeButton }
            Spacer()
            liveTools(compact: false)
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var closeButton: some View {
        Button {
            if let closeWindow { closeWindow() } else { dismiss() }
        } label: {
            CameraCircleLabel(symbol: "xmark")
        }.accessibilityLabel("Close").accessibilityIdentifier("camera.close")
    }

    /// The current mode's top controls. `compact` draws them as circles that fit the Duo's side rail.
    @ViewBuilder private func liveTools(compact: Bool) -> some View {
        switch backend {
        case .capture:
            if mode == .measure && SenkoARMeasureModel.isSupported {
                Button { useReference = false; error = nil } label: {
                    if compact { CameraCircleLabel(symbol: "arkit") }
                    else { Label("Live AR", systemImage: "arkit").cameraPill() }
                }.accessibilityLabel("Live AR").disabled(capturing)
            } else if !frontCamera {
                Button { flash.toggle() } label: {
                    CameraCircleLabel(symbol: flash ? "bolt.fill" : "bolt.slash", tint: flash ? .yellow : .white)
                }.accessibilityLabel(flash ? "Turn flash off" : "Turn flash on")
                    .disabled(frontCamera || !cameraReady || capturing)
            }
        case .liveText:
            if mode == .translate {
                if compact { languageMenu(compact: true) }
                Button { showsOriginalText.toggle() } label: {
                    CameraCircleLabel(symbol: showsOriginalText ? "translate" : "eye")
                }
                .accessibilityLabel(showsOriginalText ? "Show translation" : "Show original")
                .disabled(liveText.translatedTranscript == liveText.transcript)
            }
        case .augmentedReality:
            Button { useReference = true; arMeasure.reset(); error = nil } label: {
                CameraCircleLabel(symbol: "photo")
            }.accessibilityLabel("Photo ruler").disabled(capturing)
            Button { metric.toggle(); arMeasure.metric = metric } label: {
                if compact {
                    CameraCircleText(text: metric ? "cm" : "in")
                } else {
                    Label(metric ? "cm" : "in", systemImage: "ruler").cameraPill()
                }
            }.accessibilityLabel(metric ? "Units: metric. Switch to imperial" : "Units: imperial. Switch to metric")
            Button { arMeasure.reset() } label: {
                if compact {
                    CameraCircleLabel(symbol: "eraser")
                } else {
                    Label("Clear", systemImage: "xmark").cameraPill()
                }
            }.accessibilityLabel("Clear").disabled(arMeasure.ruler.isEmpty)
        }
    }

    /// Both ends of the translation, always shown: with only the target on screen it read as either end.
    private func languageMenu(compact: Bool) -> some View {
        let target = Locale.Language(identifier: translationTarget)
        // The chosen language, or the detected one once it settles.
        let source = liveText.sourceLanguage
        let sourceName = source.map { SenkoTranslationLanguages.displayName($0) } ?? String(localized: "Detect language")
        return Menu {
            Picker(selection: $translationSource) {
                Text("Detect language").tag("")
                ForEach(sourceLanguages, id: \.minimalIdentifier) { language in
                    Text(SenkoTranslationLanguages.displayName(language)).tag(language.minimalIdentifier)
                }
            } label: {
                Label("Translate from", systemImage: "text.viewfinder")
            }.pickerStyle(.menu)
            Picker(selection: $translationTarget) {
                ForEach(translationLanguages, id: \.minimalIdentifier) { language in
                    Text(SenkoTranslationLanguages.displayName(language)).tag(language.minimalIdentifier)
                }
            } label: {
                Label("Translate into", systemImage: "translate")
            }.pickerStyle(.menu)
            if translationReadiness == .needsDownload, downloadingPair == nil, let pair = liveText.pair {
                // Never asked of the user: without it the lines go to Senko's model, which needs a connection.
                Button { downloadingPair = pair } label: {
                    Label("Download for offline use", systemImage: "arrow.down.circle")
                }
            }
        } label: {
            if compact {
                // The rail is too narrow for language names: the icon with the two short codes under it.
                VStack(spacing: 2) {
                    CameraCircleLabel(symbol: "translate")
                    HStack(spacing: 2) {
                        if let source {
                            Text(Self.shortCode(source))
                        } else {
                            Image(systemName: "text.viewfinder")
                        }
                        Image(systemName: "arrow.forward")
                        Text(Self.shortCode(target))
                    }
                    .font(SenkoType.micro.font())
                    // style: exception (Camera and media overlays: the language codes shrink to fit the narrow camera rail)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    // On its own dark chip: readable over a bright page as well as a dark scene.
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    // style: exception (Camera and media overlays: the language chip over the live viewfinder)
                    .background(.black.opacity(0.45), in: Capsule())
                }
            } else {
                HStack(spacing: 6) {
                    Text(sourceName)
                    // style: exception (Camera and media overlays: the language chip over the live viewfinder)
                    Image(systemName: "arrow.forward").font(.caption.weight(.bold)).accessibilityHidden(true)
                    Text(SenkoTranslationLanguages.displayName(target))
                    // style: exception (Camera and media overlays: the language chip over the live viewfinder)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).accessibilityHidden(true)
                }
                .lineLimit(1)
                .cameraPill()
            }
        }
        .accessibilityLabel("Translate from \(sourceName) into \(SenkoTranslationLanguages.displayName(target))")
        .accessibilityIdentifier("camera.liveLanguage")
    }

    private static func shortCode(_ language: Locale.Language) -> String {
        (language.languageCode?.identifier ?? language.minimalIdentifier).uppercased()
    }

    @ViewBuilder private var liveStatus: some View {
        let message: String? = if let error { error }
            else if backend == .augmentedReality, let hint = arMeasure.trackingHint { hint }
            else if (mode == .read || mode == .translate) && backend == .capture && SenkoLiveTextScanner.isAvailable == false {
                "Live text isn’t supported on this device. Take a photo to read it."
            } else if mode == .measure && backend == .capture {
                "AR measuring isn’t supported on this device. Take a photo with a known-size reference."
            } else { nil }
        VStack(spacing: 8) {
            if let message {
                // style: exception (Camera and media overlays: the live status capsule on glass over the viewfinder)
                Text(LocalizedStringKey(message)).font(SenkoType.manrope(16, relativeTo: .callout)).multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect(.regular, in: .capsule)
                    .accessibilityAddTraits(.updatesFrequently)
                if error != nil, authorized, !capturing, !loadingPhoto {
                    Button { liveTextFailed = false; cameraReady = false; previewID = UUID(); self.error = nil } label: {
                        Label("Retry camera", systemImage: "arrow.clockwise").cameraPill()
                    }
                }
            }
        }.padding(.horizontal, 24)
    }

    /// Mode-specific live results, above the controls.
    @ViewBuilder private var liveCard: some View {
        switch (mode, backend) {
        case (.ask, _) where insight.link != nil || insight.label != nil:
            HStack(spacing: 8) {
                if let link = insight.link { linkChip(link) }
                if let label = insight.label {
                    Button {
                        question = String(localized: "What is this \(label)? Tell me what’s useful to know.")
                        takePhoto()
                    } label: {
                        Label {
                            Text("Ask about the \(label)")
                        } icon: {
                            SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember)
                        }
                        .lineLimit(1).cameraPill()
                    }.disabled(!cameraReady || capturing)
                }
            }.padding(.horizontal, 16).transition(.opacity)
        case (.read, .liveText), (.translate, .liveText):
            // One place for what Translate has to say, above the shutter: nothing appears and goes at the top while
            // text comes into view.
            Group {
                if let item = liveText.selected {
                    selectedTextCard(item)
                } else if let notice = translationNotice {
                    translationNoticeCard(notice)
                } else {
                    // Lines in view that couldn't be sent for translation: say so, and not a count of lines.
                    liveCaption(liveText.items.isEmpty ? mode.liveHint
                                : translatesOnline && liveText.onlineFailed ? "Couldn’t translate. Check your connection and try again." : nil,
                                count: liveText.textLines.count, online: translatesOnline && liveText.usedOnline)
                }
            }
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: translationNotice)
            .animation(SenkoMotion.animation(.standard, reduceMotion: reduceMotion), value: liveText.selected?.id)
        case (.measure, .augmentedReality):
            VStack(spacing: 6) {
                if let readout = arMeasure.liveReadout {
                    // style: exception (Camera and media overlays: the AR readout card on glass over the viewfinder)
                    Text(readout).font(SenkoType.manrope(40, relativeTo: .largeTitle, medium: true)).monospacedDigit()
                        .contentTransition(.numericText())
                        .accessibilityIdentifier("camera.arReadout")
                }
                Text(LocalizedStringKey(!arMeasure.surfaceFound ? "Move iPhone slowly to find a surface."
                    : arMeasure.ruler.isDrawing ? "Aim at the end point and tap +. Tap ✓ to finish the line." : mode.liveHint))
                    .font(SenkoType.footnote.font()).multilineTextAlignment(.center)
                if arMeasure.ruler.segmentCount > 0 {
                    Button { captureMeasurement() } label: {
                        Label("Ask Senko about this", systemImage: "arrow.up.circle.fill")
                            .cameraFilledPill()
                    }.disabled(capturing).accessibilityIdentifier("camera.arUse")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            // style: exception (Camera and media overlays: the AR readout card on glass over the viewfinder)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .accessibilityElement(children: .contain)
        default:
            liveCaption(mode.liveHint, count: nil)
        }
    }

    /// Why nothing is being translated, and the one thing to do about it.
    private func translationNoticeCard(_ notice: CameraTranslationGate.Notice) -> some View {
        let source = SenkoTranslationLanguages.displayName(liveText.sourceLanguage ?? liveText.target)
        let target = SenkoTranslationLanguages.displayName(liveText.target)
        let message: String = switch notice {
        case .alreadyInTarget: String(localized: "This text is already in \(source). Choose another language to translate into.")
        case .needsDownload: String(localized: "Translating \(source) to \(target) needs a download.")
        case .downloading: String(localized: "Downloading…")
        case .unsupported: liveText.unsupportedMessage
        }
        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                // style: exception (Camera and media overlays: the translation notice card on glass over the viewfinder)
                if notice == .downloading { ProgressView().controlSize(.small) }
                Text(message).font(SenkoType.footnote.font(emphasis: true)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notice == .needsDownload {
                Button { downloadingPair = liveText.pair } label: {
                    Label("Download", systemImage: "arrow.down.circle").cameraFilledPill()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("camera.translateDownload")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        // style: exception (Camera and media overlays: the translation notice card on glass over the viewfinder)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 16)
        .transition(.opacity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera.translateNotice")
    }

    private func liveCaption(_ hint: String?, count: Int?, online: Bool = false) -> some View {
        HStack(spacing: 6) {
            if let hint {
                Text(LocalizedStringKey(hint))
            } else if let count {
                if online { Image(systemName: "cloud").accessibilityLabel("Translated online") }
                Text("^[\(count) line](inflect: true) of text")
            }
        }
        .font(SenkoType.footnote.font(emphasis: true)).multilineTextAlignment(.center)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 24)
    }

    private func linkChip(_ payload: String) -> some View {
        let url = URL(string: payload).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") ? $0 : nil }
        return Button {
            if let url { openURL(url) } else { UIPasteboard.general.string = payload; copiedText = payload }
        } label: {
            Label(url.flatMap(\.host) ?? (copiedText == payload ? String(localized: "Copied") : String(localized: "Copy code")),
                  systemImage: url == nil ? "qrcode" : "safari")
                .lineLimit(1).cameraFilledPill()
        }.accessibilityHint(url == nil ? "Copies the scanned code" : "Opens the scanned link")
    }

    private func selectedTextCard(_ item: SenkoLiveTextItem) -> some View {
        let translated = mode == .translate && !showsOriginalText ? liveText.translation(for: item) : nil
        let shown = translated ?? item.text
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    if translated != nil {
                        // style: exception (Camera and media overlays: the selected-text card on glass over the viewfinder)
                        Text(item.text).font(SenkoType.footnote.font()).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                    }
                    // style: exception (Camera and media overlays: the selected-text card on glass over the viewfinder)
                    Text(shown).font(SenkoType.manrope(17, relativeTo: .body, medium: true)).lineLimit(5).textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button { liveText.selected = nil } label: {
                    // style: exception (Camera and media overlays: the selected-text card on glass over the viewfinder)
                    Image(systemName: "xmark.circle.fill").font(.title3).foregroundStyle(.white.opacity(0.6))
                        .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Dismiss")
            }
            HStack(spacing: 8) {
                Button {
                    UIPasteboard.general.string = shown
                    copiedText = shown
                } label: {
                    Label(copiedText == shown ? "Copied" : "Copy", systemImage: copiedText == shown ? "checkmark" : "doc.on.doc")
                }
                ForEach(Self.actions(in: item.text), id: \.url) { action in
                    Button { openURL(action.url) } label: { Label(action.title, systemImage: action.icon).lineLimit(1) }
                }
            }
            // style: exception (Camera and media overlays: the selected-text card on glass over the viewfinder)
            .font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true)).buttonStyle(.bordered).controlSize(.regular)
        }
        .padding(16)
        // style: exception (Camera and media overlays: the selected-text card on glass over the viewfinder)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera.liveSelection")
    }

    private struct LiveAction { let title: String; let icon: String; let url: URL }
    /// Phone numbers, links, and addresses in a tapped line become one-tap actions.
    private static func actions(in text: String) -> [LiveAction] {
        let types: NSTextCheckingResult.CheckingType = [.link, .phoneNumber, .address]
        guard let detector = try? NSDataDetector(types: types.rawValue) else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).prefix(2).compactMap { match in
            switch match.resultType {
            case .link:
                guard let url = match.url else { return nil }
                return url.scheme == "mailto" ? LiveAction(title: String(localized: "Email"), icon: "envelope", url: url)
                    : LiveAction(title: String(localized: "Open"), icon: "safari", url: url)
            case .phoneNumber:
                let digits = match.phoneNumber?.filter { $0.isNumber || $0 == "+" } ?? ""
                return URL(string: "tel:\(digits)").map { LiveAction(title: String(localized: "Call"), icon: "phone", url: $0) }
            case .address:
                guard let range = Range(match.range, in: text),
                      let query = String(text[range]).addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                      let url = URL(string: "maps://?q=\(query)") else { return nil }
                return LiveAction(title: String(localized: "Map"), icon: "map", url: url)
            default: return nil
            }
        }
    }

    private var liveBottomBar: some View {
        VStack(spacing: 14) {
            if translating && !sideRail { languageMenu(compact: false) }
            if backend == .capture, zoomPresets.count > 1, !frontCamera { zoomChips }
            GlassEffectContainer(spacing: 24) { HStack {
                leadingControl.frame(width: 64, height: 64)
                Spacer()
                shutter
                Spacer()
                trailingControl.frame(width: 64, height: 64)
            } }
            .padding(.horizontal, 32)
            modeDock
        }
        .padding(.top, 12).padding(.bottom, 8)
        // style: exception (Camera and media overlays: the bottom bar's dark gradient over the viewfinder)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var zoomChips: some View {
        let active = zoomPresets.last { $0 <= zoom + 0.05 } ?? zoomPresets[0]
        return HStack(spacing: 6) {
            ForEach(zoomPresets, id: \.self) { preset in
                let selected = preset == active
                let value = selected ? zoom : preset
                Button { withSenkoAnimation(.standard) { zoom = preset } } label: {
                    Text(selected ? "\(Self.zoomLabel(value))×" : Self.zoomLabel(value))
                        .font(SenkoType.caption.font(emphasis: true)).monospacedDigit()
                        // style: exception (Camera and media overlays: the zoom chips over the viewfinder)
                        .foregroundStyle(selected ? SenkoColor.ember : .white)
                        .frame(width: selected ? 44 : 36, height: selected ? 44 : 36)
                        // style: exception (Camera and media overlays: the zoom chips over the viewfinder)
                        .background(.black.opacity(0.5), in: Circle())
                }.accessibilityLabel("Zoom \(Self.zoomLabel(preset)) times")
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        // style: exception (Camera and media overlays: the zoom chips over the viewfinder)
        .padding(4).background(.black.opacity(0.25), in: Capsule())
    }

    /// Camera-style zoom labels: ".5", "1", "2", "1.4".
    private static func zoomLabel(_ value: CGFloat) -> String {
        let tenths = Int((value * 10).rounded())
        if tenths < 10 { return ".\(tenths)" }
        return tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)"
    }

    @ViewBuilder private var leadingControl: some View {
        if backend == .augmentedReality {
            Button { arMeasure.undo() } label: {
                // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                Image(systemName: "arrow.uturn.backward").font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                    .cameraGlass(Circle())
            }.accessibilityLabel("Undo point").disabled(arMeasure.ruler.isEmpty)
        } else {
            PhotosPicker(selection: $selection, matching: .images) {
                // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                Image(systemName: "photo.on.rectangle").font(.title3).frame(width: 52, height: 52)
                    // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                    .cameraGlass(RoundedRectangle(cornerRadius: 16))
            }.accessibilityLabel("Choose a photo").disabled(capturing || saving || loadingPhoto)
        }
    }

    @ViewBuilder private var trailingControl: some View {
        switch backend {
        case .capture:
            Button { frontCamera.toggle(); flash = false; zoom = 1; cameraReady = false; previewID = UUID(); zoomPresets = presets() } label: {
                // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                Image(systemName: "arrow.triangle.2.circlepath").font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                    .cameraGlass(Circle())
            }.accessibilityLabel("Switch camera")
                .disabled(mode != .ask || capturing || saving || loadingPhoto || !cameraReady || !authorized || !SenkoCaptureEngine.hasMultipleCameras)
                .opacity(mode == .ask ? 1 : 0)
        case .liveText:
            Button {
                let text = mode == .translate && !showsOriginalText ? liveText.translatedTranscript : liveText.transcript
                UIPasteboard.general.string = text
                copiedText = text
            } label: {
                Image(systemName: copiedText != nil && copiedText == (mode == .translate && !showsOriginalText ? liveText.translatedTranscript : liveText.transcript) ? "checkmark" : "doc.on.doc")
                    // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                    .font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                    .cameraGlass(Circle())
            }.accessibilityLabel(mode == .translate && !showsOriginalText ? "Copy all translated text" : "Copy all text")
                .disabled(liveText.textLines.isEmpty)
        case .augmentedReality:
            Button { arMeasure.finishLine() } label: {
                // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                Image(systemName: "checkmark").font(.title3.weight(.bold)).frame(width: 52, height: 52)
                    .cameraGlass(Circle())
            }.accessibilityLabel("Finish line").disabled(!arMeasure.ruler.isDrawing)
        }
    }

    private var shutter: some View {
        let isAR = backend == .augmentedReality
        let enabled = isAR ? arMeasure.surfaceFound && !capturing
            : backend == .liveText ? !capturing && !loadingPhoto
            : authorized && cameraAvailable && cameraReady && scenePhase == .active && !capturing && !loadingPhoto
        return Button { if isAR { arMeasure.addPoint() } else { takePhoto() } } label: {
            ZStack {
                // style: exception (Camera and media overlays: the shutter ring over the viewfinder)
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                // style: exception (Camera and media overlays: the shutter ring over the viewfinder)
                Circle().fill(.white).frame(width: 64, height: 64)
                // style: exception (Camera and media overlays: the shutter ring over the viewfinder)
                if isAR { Image(systemName: "plus").font(.title.weight(.bold)).foregroundStyle(.black) }
                // style: exception (Camera and media overlays: the shutter ring over the viewfinder)
                if capturing || loadingPhoto { ProgressView().tint(.black) }
            }
        }
        .buttonStyle(ShutterStyle())
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(isAR ? "Add point" : "Take photo")
        .accessibilityValue(capturing ? "Capturing" : enabled ? "Ready" : "Unavailable")
        .accessibilityIdentifier("camera.shutter")
    }

    private var modeDock: some View {
        SenkoModeControl(modes: CameraIntent.allCases.map { intent in
            let symbol: String = switch intent {
            case .ask: "bubble.left.and.text.bubble.right"
            case .read: "text.viewfinder"
            case .translate: "translate"
            case .measure: "ruler"
            }
            return SenkoMode(id: intent, title: AppLocalized(String.LocalizationValue(intent.title)),
                             symbol: symbol, accessibilityID: "camera.mode." + intent.rawValue)
        }, selection: $mode)
        .padding(.horizontal, SenkoSpace.s16)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            let modes = CameraIntent.allCases
            guard let index = modes.firstIndex(of: mode), abs(value.translation.width) > abs(value.translation.height) else { return }
            // Swiping toward the start of the line picks the next mode: the translation is physical
            // (DragGestureDirectionTests), the row mirrors.
            let forward = readingDelta(value.translation.width, in: layoutDirection)
            let next = forward < 0 ? min(index + 1, modes.count - 1) : max(index - 1, 0)
            withSenkoAnimation(.standard) { mode = modes[next] }
        })
        .senkoHaptic(.selection, trigger: mode)
    }

    // style: exception (Camera and media overlays: the shutter's press scale over the viewfinder)
    private struct ShutterStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            // style: exception (Motion: the camera shutter's own press, to 0.9 where senkoPress goes to its token)
            configuration.label.scaleEffect(configuration.isPressed ? 0.9 : 1)
                .senkoAnimation(.quick, value: configuration.isPressed)
        }
    }

    // MARK: - Capture

    private func presets() -> [CGFloat] {
        guard cameraAvailable else { return [] }
        return SenkoCaptureEngine.device(front: frontCamera).map(SenkoCaptureEngine.presets(for:)) ?? []
    }

    private func takePhoto() {
        if backend != .augmentedReality {
            shutterCount += 1
            if !reduceMotion {
                shutterBlink = true
                withAnimation(Animation.senko(.standard).delay(0.05)) { shutterBlink = false }
            }
        }
        switch backend {
        case .capture:
            capturing = true
            captureID += 1
            captureTimeout?.cancel()
            captureTimeout = Task {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard capturing else { return }
                capturing = false
                cameraReady = false
                previewID = UUID()
                error = "The camera didn’t finish capturing. Please try again."
            }
        case .liveText:
            capturing = true
            let target = translationTarget
            let source = liveText.sourceLanguage.map { SenkoTranslationLanguages.displayName($0) }
            let translated = mode == .translate && liveText.translatedTranscript != liveText.transcript
                ? liveText.translatedTranscript : nil
            Task {
                defer { capturing = false }
                do {
                    let frame = try await liveText.capture()
                    guard let data = frame.jpegData(compressionQuality: 0.92) else { throw SenkoCameraImageProcessor.Failure.encoding }
                    process(data) {
                        if translationTarget == target {
                            liveTranslation = translated
                            capturedSource = source
                        }
                    }
                } catch {
                    self.error = "Couldn’t capture the photo. Please try again."
                }
            }
        case .augmentedReality:
            arMeasure.addPoint()
        }
    }

    private func captureMeasurement() {
        let ruler = arMeasure.ruler
        guard ruler.segmentCount > 0 else { return }
        capturing = true
        Task {
            defer { capturing = false }
            guard let frame = await arMeasure.snapshot(), let data = frame.jpegData(compressionQuality: 0.92) else {
                error = "Couldn’t capture the measurement. Please try again."
                return
            }
            process(data) { capturedRuler = ruler }
        }
    }

    /// Normalizes a captured photo off the main thread, then opens the review.
    private func process(_ photo: Data, then: @escaping @MainActor () -> Void = {}) {
        loadingPhoto = true
        processingTask?.cancel()
        processingTask = Task {
            defer { loadingPhoto = false }
            do {
                let processed = try await Task.detached(priority: .userInitiated) {
                    try SenkoCameraImageProcessor.prepare(photo)
                }.value
                guard !Task.isCancelled, visible else { return }
                accept(processed)
                then()
            } catch { if !Task.isCancelled { self.error = "Couldn’t prepare the photo. Please try again." } }
        }
    }

    // MARK: - Review

    private var reviewScreen: some View {
        GeometryReader { bounds in
            let size = bounds.size
            let wide = size.width > size.height && size.width > SenkoControl.hitArea * 11
            let layout = wide ? AnyLayout(HStackLayout(spacing: SenkoSpace.s0))
                              : AnyLayout(VStackLayout(spacing: SenkoSpace.s0))
            layout {
                preview(topInset: bounds.safeAreaInsets.top, wide: wide)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .layoutPriority(wide ? 0 : -1)
                reviewTray(height: size.height, wide: wide)
                    .frame(width: wide ? size.width / 2 : nil)
            }
        }
        // style: exception (Camera and media overlays: dark matte behind uncropped images and ruler marks)
        .background(Color.black.ignoresSafeArea())
        .sideRailActions(sideRail) {
            GlassEffectContainer(spacing: SenkoSpace.s12) {
                VStack(spacing: SenkoSpace.s12) { retakeButton(compact: true); reviewPhotoPicker }
            }
        }
        .tracksSideRail($sideRail)
        .tint(SenkoColor.ember)
        .statusBarHidden()
        .sheet(item: $sheet) { editSheet($0) }
        .fullScreenCover(isPresented: $fullPhoto) {
            if let image {
                ZStack(alignment: .topTrailing) {
                    // style: exception (Camera and media overlays: full frame on the photo viewer's black matte)
                    Color.black.ignoresSafeArea()
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityLabel("Photo to use in your task")
                    SenkoCircleButton("xmark", label: "Back to review") { fullPhoto = false }
                        .accessibilityIdentifier("camera.full.close").padding(SenkoSpace.s16)
                }.environment(\.colorScheme, .dark)
            }
        }
    }

    private func preview(topInset: CGFloat, wide: Bool) -> some View {
        let marking = mode == .measure && capturedRuler == nil
        let fit = marking || capturedRuler != nil
        let bleed = !fit && !wide && (image?.size.height ?? 0) > (image?.size.width ?? 0)
        let top = bleed ? topInset : SenkoSpace.s0
        let overlap = bleed ? SenkoRadius.sheet : SenkoSpace.s0
        return ZStack {
            if let image {
                if marking {
                    SenkoPhotoRuler(image: image, measurement: $measurement)
                        .aspectRatio(image.size, contentMode: .fit)
                        .padding(.top, sideRail ? SenkoSpace.s0 : SenkoControl.hitArea + SenkoSpace.s16)
                } else {
                    Color.clear.overlay {
                        Image(uiImage: image).resizable()
                            .aspectRatio(contentMode: fit || image.size.width >= image.size.height ? .fit : .fill)
                            .accessibilityLabel("Photo to use in your task")
                    }
                    .clipped().contentShape(Rectangle())
                    .onTapGesture { focusedField = nil; fullPhoto = true }
                    .padding(.top, fit && !sideRail ? SenkoControl.hitArea + SenkoSpace.s16 : SenkoSpace.s0)
                }
            }
            VStack(spacing: SenkoSpace.s0) {
                if !sideRail {
                    GlassEffectContainer(spacing: SenkoSpace.s12) {
                        HStack(spacing: SenkoSpace.s12) {
                            retakeButton(compact: false)
                            Spacer()
                            if !marking && fit { fullPhotoButton }
                            reviewPhotoPicker
                        }
                    }
                    .padding(.horizontal, SenkoSpace.s16).padding(.top, SenkoSpace.s8)
                }
                Spacer(minLength: SenkoSpace.s0)
                if !marking && (!fit || sideRail) && focusedField == nil {
                    fullPhotoButton.frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.horizontal, SenkoSpace.s16).padding(.bottom, SenkoSpace.s12)
                }
            }
            .padding(.top, top)
            .padding(.bottom, overlap)
        }
        .clipped()
        // The portrait photo extends under the camera cutout and the panel’s rounded corners.
        // Keep all controls, ruler points and annotated images inside the usable area.
        .padding(.top, -top)
        .padding(.bottom, -overlap)
        .environment(\.colorScheme, .dark)
    }

    private var fullPhotoButton: some View {
        Button { focusedField = nil; fullPhoto = true } label: {
            CameraCircleLabel(symbol: "arrow.up.left.and.arrow.down.right")
        }.accessibilityLabel("View full photo").accessibilityIdentifier("camera.full")
    }

    private func retakeButton(compact: Bool) -> some View {
        Button { retake() } label: {
            if compact {
                CameraCircleLabel(symbol: "arrow.counterclockwise")
            } else {
                // style: exception (Camera and media overlays: white retake label over the photo, like the adjacent controls)
                Label("Retake", systemImage: "arrow.counterclockwise").foregroundStyle(.white).cameraPill()
            }
        }
        .accessibilityLabel("Retake")
        .disabled(saving).accessibilityIdentifier("camera.retake")
    }

    private var reviewPhotoPicker: some View {
        PhotosPicker(selection: $selection, matching: .images) {
            CameraCircleLabel(symbol: "photo.on.rectangle")
        }.accessibilityLabel("Choose a photo").disabled(capturing || saving || loadingPhoto)
    }

    private func reviewTray(height: CGFloat, wide: Bool) -> some View {
        let editing = focusedField != nil
        let fraction = wide ? 1.0 : editing ? 0.82 : expandedReview ? 0.78 : 0.58
        let limit = height * fraction
        let inset = wide || editing ? SenkoSpace.s12 : SenkoSpace.s0
        return VStack(spacing: SenkoSpace.s0) {
            if !editing && !wide {
                Button { toggleReview() } label: {
                    Capsule().fill(SenkoColor.line)
                        .frame(width: SenkoControl.Circle.diameter, height: SenkoSpace.s4)
                        .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("camera.expand")
                .accessibilityLabel(expandedReview ? "Collapse review" : "Expand review")
                .simultaneousGesture(DragGesture().onEnded { value in
                    withSenkoAnimation(.standard, reduceMotion: reduceMotion) { expandedReview = value.translation.height < 0 }
                })
            }
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s10) {
                    switch mode {
                    case .ask: askPanel
                    case .read, .translate: textPanel(showAll: wide || expandedReview)
                    case .measure:
                        if let ruler = capturedRuler { arPanel(ruler) } else { measurementControls }
                    }
                    if mode != .ask && !question.isEmpty {
                        SenkoChip(verbatim: question, systemImage: "pencil", isSelected: false) { showEditor(.question) }
                    }
                    if let error {
                        Text(LocalizedStringKey(error)).senkoType(.footnote).foregroundStyle(SenkoColor.error)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if let hint = reviewHint {
                        Text(hint).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                }
                .padding(.horizontal, SenkoSpace.s20).padding(.top, inset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: expandedReview || wide ? .infinity : panelHeight)
            .layoutPriority(-0.5)
            HStack(spacing: SenkoSpace.s12) {
                if editing {
                    SenkoCircleButton("keyboard.chevron.compact.down", label: "Dismiss keyboard") { focusedField = nil }
                } else if mode != .ask {
                    SenkoCircleButton("questionmark.bubble", label: "Add a question") { showEditor(.question) }
                        .accessibilityIdentifier("camera.addQuestion")
                }
                Button(action: prepareTask) {
                    HStack(spacing: SenkoSpace.s10) {
                        Text(saving ? "Preparing photo" : "Continue to chat")
                        Image(systemName: "arrow.forward").accessibilityHidden(true)
                    }.frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .disabled(!canUsePhoto)
                .accessibilityIdentifier("camera.usePhoto")
            }
            .padding(.horizontal, SenkoSpace.s20).padding(.vertical, SenkoSpace.s12)
            if !editing { modeDock.padding(.bottom, SenkoSpace.s8) }
        }
        .frame(maxWidth: .infinity, maxHeight: limit, alignment: .bottom)
        .fixedSize(horizontal: false, vertical: !wide && !expandedReview)
        .foregroundStyle(SenkoColor.ink)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: SenkoRadius.sheet, bottomLeadingRadius: wide ? SenkoRadius.sheet : SenkoRadius.none,
                                   topTrailingRadius: wide ? SenkoRadius.none : SenkoRadius.sheet)
                .fill(SenkoColor.paper).ignoresSafeArea(edges: .bottom)
        }
    }

    private func toggleReview() {
        focusedField = nil
        withSenkoAnimation(.standard, reduceMotion: reduceMotion) { expandedReview.toggle() }
    }

    private func showEditor(_ kind: ReviewSheet) {
        draft = kind == .question ? question : recognizedText
        sheet = kind
    }

    private func editSheet(_ editing: ReviewSheet) -> some View {
        let isText = editing == .text
        let label: LocalizedStringKey = isText ? "Edit text" : "Add a question"
        return SenkoSheetScaffold(title: label, close: { sheet = nil }) {
            SenkoField(label, focused: focusedField != nil, showsLabel: false) {
                TextEditor(text: $draft)
                    .focused($focusedField, equals: isText ? .recognizedText : .question)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: SenkoControl.hitArea * (isText ? 5 : 3))
                    .accessibilityIdentifier(isText ? "camera.recognizedText" : "camera.question")
            }
            if isText {
                Text("Check names, dates, and numbers before continuing.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        } footer: {
            Button {
                if isText {
                    if draft != recognizedText { liveTranslation = nil; showsOriginalText = false }
                    recognizedText = draft
                    recognitionMessage = nil
                } else { question = draft }
                sheet = nil
            } label: { Text("Done").frame(maxWidth: .infinity) }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("camera.saveEdit")
        }
    }

    @ViewBuilder private var askPanel: some View {
        if focusedField == nil { Text("Ask Senko").senkoType(.title, emphasis: true) }
        SenkoField("Ask about this photo…", focused: focusedField == .question, showsLabel: false, fieldSpeaks: true) {
            HStack(spacing: SenkoSpace.s10) {
                SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                TextField("Ask about this photo…", text: $question, axis: .vertical)
                    .focused($focusedField, equals: .question)
                    .lineLimit(1...4).accessibilityIdentifier("camera.question")
            }
        }
        if expandedReview || dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: SenkoSpace.s4) { suggestions }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SenkoSpace.s8) { suggestions }
            }
        }
    }

    private var suggestions: some View {
        ForEach(askSuggestions, id: \.self) { item in
            SenkoChip(value: item, isSelected: question == item) {
                question = question == item ? "" : item
            }
        }
    }

    @ViewBuilder private var reviewLanguage: some View {
        if translationLanguages.isEmpty {
            SenkoField("Translate into", focused: focusedField == .language, showsLabel: false) {
                TextField("Language", text: $translationLanguage)
                    .focused($focusedField, equals: .language)
                    .onChange(of: translationLanguage) { _, _ in liveTranslation = nil }
                    .accessibilityIdentifier("camera.translationLanguage")
            }
        } else {
            Menu {
                Picker("Translate into", selection: $translationTarget) {
                    ForEach(translationLanguages, id: \.minimalIdentifier) { language in
                        Text(SenkoTranslationLanguages.displayName(language)).tag(language.minimalIdentifier)
                    }
                }
            } label: {
                HStack(spacing: SenkoSpace.s6) {
                    if liveTranslation != nil, let capturedSource, capturedSource != translationLanguage {
                        Text(capturedSource)
                        Image(systemName: "arrow.forward").senkoIcon(SenkoIconSize.inline)
                    }
                    Text(translationLanguage)
                    Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.ember)
                }
                .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                .frame(minHeight: SenkoControl.hitArea)
            }.accessibilityLabel("Translate into \(translationLanguage)").accessibilityIdentifier("camera.translationLanguage")
        }
    }

    @ViewBuilder private func textPanel(showAll: Bool) -> some View {
        let translated = mode == .translate ? liveTranslation : nil
        let original = showsOriginalText || translated == nil
        let value = original ? recognizedText : translated ?? ""
        HStack(spacing: SenkoSpace.s4) {
            if mode == .translate { reviewLanguage }
            else { Text("Text in photo").senkoType(.title, emphasis: true) }
            Spacer(minLength: SenkoSpace.s0)
            if original {
                SenkoCircleButton("pencil", label: "Edit text") { showEditor(.text) }
                    .disabled(recognizing).accessibilityIdentifier("camera.editText")
            }
            SenkoCircleButton(copiedText == value ? "checkmark" : "doc.on.doc",
                              label: original ? "Copy all text" : "Copy all translated text") {
                UIPasteboard.general.string = value
                copiedText = value
            }.disabled(recognizing || value.isEmpty)
        }
        if recognizing {
            Text("Reading text on this device…").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        } else if value.isEmpty {
            Text(LocalizedStringKey(recognitionMessage ?? "No readable text found. Enter text or continue with the photo."))
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
        } else {
            Text(value).senkoType(.headline, plain: true)
                .lineLimit(showAll ? nil : 4).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(original ? "camera.source" : "camera.liveTranslation")
        }
        if let translated {
            SenkoChip(showsOriginalText ? "Show translation" : "Show original",
                      systemImage: showsOriginalText ? "translate" : "eye", isSelected: false) {
                showsOriginalText.toggle()
            }
            .accessibilityIdentifier("camera.originalToggle")
            if showAll {
                Text(showsOriginalText ? translationLanguage : String(localized: "Original"))
                    .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                Text(showsOriginalText ? translated : recognizedText).senkoType(.body).textSelection(.enabled)
                Text("Translated on this device. Senko will double-check it.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        } else if mode == .translate && !recognizing {
            Text("Continue to chat to translate this photo.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
    }

    private var askSuggestions: [String] {
        var suggestions = [String]()
        if let label = insight.label { suggestions.append(String(localized: "What is this \(label)?")) }
        suggestions += [String(localized: "What is this?"), String(localized: "How do I use it?"),
                        String(localized: "Is anything wrong here?"), String(localized: "Where can I get one?")]
        return suggestions
    }

    private func arPanel(_ ruler: CameraARRuler) -> some View {
        let lines = ruler.lines.filter { $0.count > 1 }
        let length = lines.map(CameraARRuler.length).reduce(0, +)
        return VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            HStack {
                Text("Live AR").senkoType(.headline)
                Spacer()
                Picker("Units", selection: $metric) {
                    Text("cm").tag(true)
                    Text("in").tag(false)
                }.pickerStyle(.segmented)
                    .frame(maxWidth: SenkoControl.hitArea * 3)
            }
            Text(CameraARRuler.format(meters: length, metric: metric))
                .senkoType(.display, emphasis: true).monospacedDigit()
                .accessibilityIdentifier("camera.measurementResult")
            HStack {
                Text(lines.count > 1 ? "Estimated total" : "Estimated length")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                Spacer()
                SenkoChip("Details", systemImage: "info.circle", isSelected: expandedReview, action: toggleReview)
            }
            if expandedReview {
                Text(arSummary ?? "").senkoType(.body)
                Text("Measured live with augmented reality. Results are estimates.")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        }
    }

    /// Shown only when something blocks sending or is in progress.
    private var reviewHint: LocalizedStringKey? {
        if loadingPhoto { return "Preparing your photo…" }
        if mode == .translate && translationLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Choose a language to continue."
        }
        return nil
    }

    private func retake() {
        withSenkoAnimation(.standard) { image = nil }
        showsOriginalText = false
        expandedReview = false
        arMeasure.metric = metric
        photoData = nil; selection = nil; error = nil; focusedField = nil
        photoID = UUID(); recognizedText = ""; recognitionMessage = nil
        recognizing = false; measurement.reset(); cameraReady = false
        capturedRuler = nil; liveTranslation = nil; arMeasure.reset(); liveText.selected = nil
    }

    private func refreshAccess(request: Bool) async {
        guard cameraAvailable else { requestingAccess = false; return }
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        if status == .notDetermined && request {
            authorized = await AVCaptureDevice.requestAccess(for: .video)
        } else { authorized = status == .authorized }
        requestingAccess = false
    }

    private func accept(_ data: Data) {
        guard let preview = UIImage(data: data) else {
            error = "This photo couldn’t be opened. Try another image."
            return
        }
        withSenkoAnimation(.standard) { image = preview }
        photoData = data
        photoID = UUID()
        recognizing = true
        expandedReview = false
        capturedSource = nil
        recognizedText = ""
        recognitionMessage = nil
        measurement.reset()
        capturedRuler = nil
        liveTranslation = nil
        showsOriginalText = false
        cameraReady = false
        error = nil
    }

    @ViewBuilder private var measurementControls: some View {
        let count = measurement.points.count
        HStack(spacing: SenkoSpace.s4) {
            Text(count < 2 ? "Tap both ends of the known-size reference." : count < 4 ? "Now tap both ends of the object to measure." : "Measurement ready")
                .senkoType(.headline).accessibilityIdentifier("camera.measurementStep")
            Spacer(minLength: SenkoSpace.s0)
            SenkoCircleButton("arrow.uturn.backward", label: "Undo point") { measurement.undo() }.disabled(count == 0)
            SenkoCircleButton("arrow.counterclockwise", label: "Reset points") { measurement.reset() }.disabled(count == 0)
        }
        HStack(spacing: SenkoSpace.s8) {
            SenkoField("Reference length", focused: focusedField == .reference, showsLabel: false) {
                TextField("Reference length", text: $referenceLength).keyboardType(.decimalPad).keepsLeftToRight()
                    .focused($focusedField, equals: .reference).accessibilityIdentifier("camera.referenceLength")
            }
            Picker("Unit", selection: $measurementUnit) {
                Text("mm").tag("mm")
                Text("cm").tag("cm")
                Text("in").tag("in")
            }.pickerStyle(.segmented)
                .frame(maxWidth: SenkoControl.hitArea * 3)
        }
        if let estimate {
            Text("Estimated length: \(estimate.formatted(.number.precision(.fractionLength(1)))) \(measurementUnit)")
                .senkoType(.title, emphasis: true).monospacedDigit()
                .accessibilityAddTraits(.updatesFrequently).accessibilityIdentifier("camera.measurementResult")
        } else if count == 4 {
            Text("Enter a positive reference length and make sure each pair of points is spaced apart.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
        if count < 4 || expandedReview {
            Text("Keep the reference and object flat in the same plane. Photograph them straight on.")
                .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
        }
    }

    private func prepareTask() {
        guard canUsePhoto, let data = photoData else { return }
        saving = true
        error = nil
        let measured = arSummary.map { "AR measurements:\n\($0)" }
            ?? estimate.map { "User-marked reference: \(referenceLength) \(measurementUnit). Estimated object length: \($0.formatted(.number.precision(.fractionLength(1)))) \(measurementUnit)." }
        let prompt = mode.draft(question: question, text: recognizedText, language: translationLanguage, measurement: measured,
                                translation: liveTranslation, measureMethod: arSummary == nil ? .photoReference : .augmentedReality)
        processingTask = Task {
            defer { saving = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("InputAttachments", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let url = directory.appendingPathComponent("photo_\(UUID().uuidString).jpg")
                    try data.write(to: url, options: .atomic)
                    return url
                }.value
                guard !Task.isCancelled, visible else { try? FileManager.default.removeItem(at: url); return }
                onUse(prompt, InputAttachment(fileName: url.lastPathComponent, cacheURL: url, kind: .image))
            } catch { if !Task.isCancelled { self.error = "Couldn’t save the photo. Please try again." } }
        }
    }

}

private struct SenkoPhotoRuler: View {
    let image: UIImage
    @Binding var measurement: CameraMeasurement

    var body: some View {
        GeometryReader { geometry in
            let rect = CameraMeasurement.imageRect(imageSize: image.size, container: geometry.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Path { path in
                    for pair in [0, 2] where measurement.points.count > pair + 1 {
                        path.move(to: display(measurement.points[pair], in: rect))
                        path.addLine(to: display(measurement.points[pair + 1], in: rect))
                    }
                // style: exception (Camera and media overlays: the photo ruler's marks drawn on the photo)
                }.stroke(.white, style: StrokeStyle(lineWidth: 3, dash: [6, 3]))
                ForEach(Array(measurement.points.enumerated()), id: \.offset) { index, point in
                    // style: exception (Camera and media overlays: the photo ruler's marks drawn on the photo)
                    Text("\(index + 1)").font(SenkoType.caption.font(emphasis: true)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(SenkoColor.ember, in: Circle())
                        // style: exception (Camera and media overlays: the photo ruler's marks drawn on the photo)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                        .position(display(point, in: rect))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                guard rect.contains(point), rect.width > 0, rect.height > 0 else { return }
                measurement.add(CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Photo ruler, \(measurement.points.count) of 4 points placed")
            .accessibilityIdentifier("camera.ruler")
        }
    }

    private func display(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + point.x * rect.width, y: rect.minY + point.y * rect.height)
    }
}

/// The shared 40/18/48 circular control, on glass because it sits over the camera.
private struct CameraCircleLabel: View {
    let symbol: String
    var tint: Color = .white
    @Environment(\.isInSideRail) private var inSideRail

    var body: some View {
        // In the Duo's rail: the 48 pt circle of every other rail item (`sideRailCircle`).
        let side = inSideRail ? SenkoControl.hitArea : SenkoControl.Circle.diameter
        // style: exception (Camera and media overlays: the camera's glass circle over the viewfinder (rail circle on the Duo))
        Image(systemName: symbol).font(.system(size: inSideRail ? 20 : SenkoControl.Circle.glyph, weight: inSideRail ? .medium : .regular)).foregroundStyle(tint)
            .frame(width: side, height: side)
            .cameraGlass(Circle())
            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea).contentShape(Rectangle())
    }
}

/// `CameraCircleLabel` with a short text value (units) in place of a symbol, for the Duo side rail.
private struct CameraCircleText: View {
    let text: String
    @Environment(\.isInSideRail) private var inSideRail

    var body: some View {
        let side = inSideRail ? SenkoControl.hitArea : SenkoControl.Circle.diameter
        // style: exception (Camera and media overlays: the camera's glass circle over the viewfinder (rail circle on the Duo))
        Text(text).font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .cameraGlass(Circle())
            .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea).contentShape(Rectangle())
    }
}

private extension View {
    /// Interactive Liquid Glass for camera controls, matching the system Camera.
    nonisolated func cameraGlass(_ shape: some Shape) -> some View {
        glassEffect(.regular.interactive(), in: shape)
    }

    /// A glass capsule that keeps the circular controls' visible height and touch area.
    func cameraPill() -> some View {
        // style: exception (Camera and media overlays: the camera's glass pills over the viewfinder)
        font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
            .padding(.horizontal, 14).frame(minHeight: SenkoControl.Circle.diameter)
            .cameraGlass(Capsule())
            .frame(minHeight: SenkoControl.hitArea).contentShape(Rectangle())
    }

    /// The same capsule filled with ember, for the live view's primary action.
    func cameraFilledPill() -> some View {
        // style: exception (Camera and media overlays: the camera's glass pills over the viewfinder)
        font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
            .padding(.horizontal, 14).frame(minHeight: SenkoControl.Circle.diameter)
            .background(SenkoColor.ember, in: Capsule()).foregroundStyle(SenkoColor.paper)
            .frame(minHeight: SenkoControl.hitArea).contentShape(Rectangle())
    }
}
