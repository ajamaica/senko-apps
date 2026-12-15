import SwiftUI
import AVFoundation
import PhotosUI
import Translation

/// Full-screen live camera. Each mode works in real time, then a photo is reviewed
/// locally and handed to the existing task composer.
struct SenkoCameraTaskView: View {
    let onUse: (String, InputAttachment) -> Void
    @Environment(\.dismiss) private var dismiss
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
    /// Live results carried into the review so the draft can include them.
    @State private var panelHeight: CGFloat?
    @State private var shutterBlink = false
    @State private var shutterCount = 0
    /// iPhone Duo's outer display: Close and the mode's tools move to the side rail (see `sideRailActions`).
    @State private var sideRail = WindowMetrics.hasSideRail()
    @Namespace private var modeIndicator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var liveTranslation: String?
    /// The review's "Text in photo" row is open (Translate with a live translation keeps the original folded away).
    @State private var showsOriginalText = false
    @State private var arSummary: String?
    @AppStorage("cameraTranslationLanguage") private var translationLanguage = Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "en") ?? "English"
    @AppStorage("cameraTranslationTarget") private var translationTarget = Locale.current.language.languageCode?.identifier ?? "en"
    @AppStorage("cameraMeasureMetric") private var metric = Locale.current.measurementSystem == .metric

    private enum LiveBackend { case capture, liveText, augmentedReality }
    private var backend: LiveBackend { backend(for: mode) }
    private func backend(for mode: CameraIntent) -> LiveBackend {
        switch mode {
        case .ask: .capture
        case .read, .translate: SenkoLiveTextScanner.isAvailable && !liveTextFailed ? .liveText : .capture
        case .measure: SenkoARMeasureModel.isSupported ? .augmentedReality : .capture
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
        return CameraTranslationGate.notice(visible: liveText.items.isEmpty ? nil : liveText.pair,
                                            sameLanguage: liveText.alreadyInTarget, readiness: translationReadiness,
                                            downloading: downloadingPair)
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

    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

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
            // A different camera engine starts fresh, so its predecessor's error no longer applies.
            if backend(for: old) != backend(for: new) { error = nil }
        }
        .onChange(of: translationTarget) { _, target in
            liveText.setTarget(Locale.Language(identifier: target))
            translationLanguage = SenkoTranslationLanguages.displayName(Locale.Language(identifier: target))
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
                recognitionMessage = text.isEmpty ? "No readable text found. Retake the photo, enter text below, or let Senko inspect the image." : nil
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
                SenkoLiveTextScanner(model: liveText) { message in
                    liveTextFailed = true
                    error = message
                }
                .overlay { SenkoLiveTextOverlay(model: liveText, translating: mode == .translate) }
                .id(previewID)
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
            closeButton
            Spacer()
            liveTools(compact: false)
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            CameraCircleLabel(symbol: "xmark")
        }.accessibilityLabel("Close").accessibilityIdentifier("camera.close")
    }

    /// The current mode's top controls. `compact` draws them as circles that fit the Duo's side rail.
    @ViewBuilder private func liveTools(compact: Bool) -> some View {
        switch backend {
        case .capture:
            if !frontCamera {
                Button { flash.toggle() } label: {
                    CameraCircleLabel(symbol: flash ? "bolt.fill" : "bolt.slash", tint: flash ? .yellow : .white)
                }.accessibilityLabel(flash ? "Turn flash off" : "Turn flash on")
                    .disabled(frontCamera || !cameraReady || capturing)
            }
        case .liveText:
            if mode == .translate { languageMenu(compact: compact) }
        case .augmentedReality:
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

    private func languageMenu(compact: Bool) -> some View {
        let target = Locale.Language(identifier: translationTarget)
        return Menu {
            Picker("Translate into", selection: $translationTarget) {
                ForEach(translationLanguages, id: \.minimalIdentifier) { language in
                    Text(SenkoTranslationLanguages.displayName(language)).tag(language.minimalIdentifier)
                }
            }
        } label: {
            if compact {
                // The rail is too narrow for the language name: the icon with the target's short code under it.
                VStack(spacing: 2) {
                    CameraCircleLabel(symbol: "translate")
                    Text((target.languageCode?.identifier ?? translationTarget).uppercased())
                        .font(SenkoType.micro.font())
                        // style: exception (Camera and media overlays: the target-language code shrinks to fit the narrow camera rail)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        // On its own dark chip: readable over a bright page as well as a dark scene.
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        // style: exception (Camera and media overlays: the target-language chip over the live viewfinder)
                        .background(.black.opacity(0.45), in: Capsule())
                }
            } else {
                HStack(spacing: 6) {
                    if let source = liveText.sourceLanguage, !liveText.alreadyInTarget {
                        Text(SenkoTranslationLanguages.displayName(source))
                        // style: exception (Camera and media overlays: the target-language chip over the live viewfinder)
                        Image(systemName: "arrow.forward").font(.caption.weight(.bold)).accessibilityHidden(true)
                    } else {
                        Image(systemName: "translate").accessibilityHidden(true)
                    }
                    Text(SenkoTranslationLanguages.displayName(target))
                    // style: exception (Camera and media overlays: the target-language chip over the live viewfinder)
                    Image(systemName: "chevron.down").font(.caption.weight(.bold)).accessibilityHidden(true)
                }
                .cameraPill()
            }
        }
        .accessibilityLabel("Translate into \(SenkoTranslationLanguages.displayName(target))")
        .accessibilityIdentifier("camera.liveLanguage")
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
                    liveCaption(liveText.items.isEmpty ? mode.liveHint : nil, count: liveText.textLines.count)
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

    private func liveCaption(_ hint: String?, count: Int?) -> some View {
        Group {
            if let hint {
                Text(LocalizedStringKey(hint))
            } else if let count {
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
        let translated = mode == .translate ? liveText.translation(for: item) : nil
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
            if backend == .capture, zoomPresets.count > 1, !frontCamera { zoomChips }
            GlassEffectContainer(spacing: 24) { HStack {
                leadingControl.frame(width: 64, height: 64)
                Spacer()
                shutter
                Spacer()
                trailingControl.frame(width: 64, height: 64)
            } }
            .padding(.horizontal, 32)
            liveModePicker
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
                .disabled(mode != .ask || capturing || saving || loadingPhoto || !cameraReady || !authorized || !UIImagePickerController.isCameraDeviceAvailable(.front))
                .opacity(mode == .ask ? 1 : 0)
        case .liveText:
            Button {
                let text = mode == .translate ? liveText.translatedTranscript : liveText.transcript
                UIPasteboard.general.string = text
                copiedText = text
            } label: {
                Image(systemName: copiedText != nil && copiedText == (mode == .translate ? liveText.translatedTranscript : liveText.transcript) ? "checkmark" : "doc.on.doc")
                    // style: exception (Camera and media overlays: the camera's glass circles over the viewfinder)
                    .font(.title3.weight(.semibold)).frame(width: 52, height: 52)
                    .cameraGlass(Circle())
            }.accessibilityLabel(mode == .translate ? "Copy all translated text" : "Copy all text")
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

    private var liveModePicker: some View {
        HStack(spacing: 4) {
            ForEach(CameraIntent.allCases) { intent in
                Button { withSenkoAnimation(.standard) { mode = intent } } label: {
                    Text(LocalizedStringKey(intent.title)).textCase(.uppercase)
                        .font(SenkoType.footnote.font(emphasis: true)).tracking(1)
                        // style: exception (Camera and media overlays: the mode strip's labels shrink to keep every mode on the viewfinder)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        // style: exception (Camera and media overlays: the mode strip over the viewfinder)
                        .foregroundStyle(mode == intent ? SenkoColor.ember : .white)
                        .padding(.horizontal, 12).frame(minHeight: 36)
                        .background {
                            if mode == intent {
                                // style: exception (Camera and media overlays: the mode strip over the viewfinder)
                                Capsule().fill(.black.opacity(0.35))
                                    .matchedGeometryEffect(id: "mode", in: modeIndicator)
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                    // The visible title is uppercased; announce the plain mode name. A String
                    // label, because a Text label picks up the .textCase styling.
                    .accessibilityLabel(AppLocalized(String.LocalizationValue(intent.title)))
                    .accessibilityAddTraits(mode == intent ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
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
            let translated = mode == .translate ? liveText.translatedTranscript : nil
            Task {
                defer { capturing = false }
                do {
                    let frame = try await liveText.capture()
                    guard let data = frame.jpegData(compressionQuality: 0.92) else { throw SenkoCameraImageProcessor.Failure.encoding }
                    process(data) { liveTranslation = translated }
                } catch {
                    self.error = "Couldn’t capture the photo. Please try again."
                }
            }
        case .augmentedReality:
            arMeasure.addPoint()
        }
    }

    private func captureMeasurement() {
        guard let summary = arMeasure.ruler.summary(metric: metric) else { return }
        capturing = true
        Task {
            defer { capturing = false }
            guard let frame = await arMeasure.snapshot(), let data = frame.jpegData(compressionQuality: 0.92) else {
                error = "Couldn’t capture the measurement. Please try again."
                return
            }
            process(data) { arSummary = summary }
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

    /// Immersive review: the photo stays full screen and the request is composed over it.
    private var reviewScreen: some View {
        NavigationStack {
            ZStack {
                // style: exception (Camera and media overlays: the review screen's black backdrop behind the photo)
                Color.black.ignoresSafeArea()
                // The photo again, blurred and dimmed, behind everything: a fitted photo no longer floats in a black void.
                // An overlay of a clear colour, so the filled image takes the screen's size and never widens the stack.
                if let image {
                    Color.clear
                        .overlay { Image(uiImage: image).resizable().scaledToFill().blur(radius: 40, opaque: true) }
                        .clipped().opacity(0.45)
                        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
                }
                VStack(spacing: 12) {
                    reviewTopBar
                    // The photo takes the space between the controls so nothing covers
                    // it, which also keeps every point on the photo ruler tappable.
                    reviewImage
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.horizontal, 8)
                        .layoutPriority(-1)
                    reviewPanel
                    if let error {
                        // A key, not a plain string: the message is translated like the live view's.
                        Label { Text(LocalizedStringKey(error)) } icon: { Image(systemName: "exclamationmark.circle") }
                            // style: exception (Camera and media overlays: the review error capsule on glass over the photo)
                            .font(SenkoType.manrope(16, relativeTo: .callout))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .glassEffect(.regular.tint(SenkoColor.error.opacity(0.35)), in: .capsule)
                            .accessibilityElement(children: .combine).accessibilityAddTraits(.updatesFrequently)
                            .padding(.horizontal, 16)
                    }
                    composer
                }
                .padding(.bottom, 8)
            }
            .toolbar(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button { focusedField = nil } label: {
                        Label("Done", systemImage: "checkmark").labelStyle(.titleAndIcon)
                    }.frame(minHeight: 44)
                        .accessibilityLabel("Dismiss keyboard")
                }
            }
        }
        // Retake and Choose a photo stack in the Duo's side rail on its outer display.
        .sideRailActions(sideRail) {
            GlassEffectContainer(spacing: 12) {
                VStack(spacing: 12) { retakeButton(compact: true); reviewPhotoPicker }
            }
        }
        .tracksSideRail($sideRail)
        .environment(\.colorScheme, .dark)
        // style: exception (Camera and media overlays: white review controls with an ember tint over the photo)
        .foregroundStyle(.white).tint(SenkoColor.ember)
        .statusBarHidden()
    }

    @ViewBuilder private var reviewImage: some View {
        if let image {
            if mode == .measure && arSummary == nil {
                // Sized to the photo so taps map directly onto it.
                SenkoPhotoRuler(image: image, measurement: $measurement)
                    .aspectRatio(image.size, contentMode: .fit)
            } else {
                Image(uiImage: image).resizable().scaledToFit()
                    // style: exception (Camera and media overlays: the reviewed photo's own corner and shadow)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    // style: exception (Camera and media overlays: the reviewed photo's own corner and shadow)
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
                    .accessibilityLabel("Photo to use in your task")
            }
        }
    }

    private var reviewTopBar: some View {
        VStack(spacing: 12) {
            if !sideRail {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 12) {
                        retakeButton(compact: false)
                        Spacer()
                        reviewPhotoPicker
                    }
                }
            }
            modeSelector
        }
        .padding(.horizontal, 16).padding(.top, 8)
    }

    /// `compact` draws Retake as a circle that fits the Duo's side rail.
    private func retakeButton(compact: Bool) -> some View {
        Button { retake() } label: {
            if compact {
                CameraCircleLabel(symbol: "arrow.counterclockwise")
            } else {
                Label("Retake", systemImage: "arrow.counterclockwise").cameraPill()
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

    private var modeSelector: some View {
        HStack(spacing: 2) {
            ForEach(CameraIntent.allCases) { intent in
                Button { focusedField = nil; withSenkoAnimation(.standard) { mode = intent } } label: {
                    // style: exception (Camera and media overlays: the review mode strip on glass over the photo)
                    Text(LocalizedStringKey(intent.title)).font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
                        // style: exception (Camera and media overlays: the review mode strip's labels shrink to keep every mode on the glass bar)
                        .lineLimit(1).minimumScaleFactor(0.75)
                        // style: exception (Camera and media overlays: the review mode strip on glass over the photo)
                        .foregroundStyle(mode == intent ? SenkoColor.paper : .white)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .background {
                            if mode == intent {
                                Capsule().fill(SenkoColor.ember).matchedGeometryEffect(id: "reviewMode", in: modeIndicator)
                            }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
                    .accessibilityAddTraits(mode == intent ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular, in: .capsule)
        .senkoHaptic(.selection, trigger: mode)
    }

    /// Mode-specific tools. Ask keeps the photo clear and offers quick questions instead.
    @ViewBuilder private var reviewPanel: some View {
        if mode == .ask {
            askSuggestionsRow
        } else {
            let content = VStack(alignment: .leading, spacing: 16) {
                if mode == .translate { translateReview } else if mode == .read { textReview }
                if mode == .measure {
                    if let arSummary { arSummaryReview(arSummary) } else { measurementControls }
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            // One scroll view sized to its content. Swapping views as the keyboard
            // appears would recreate the text fields and drop their focus.
            ScrollViewReader { proxy in
                ScrollView {
                    content.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                }
                // Opening "Text in photo" brings it into view; it opens below what the panel shows.
                .onChange(of: showsOriginalText) { _, open in
                    guard open else { return }
                    withSenkoAnimation(.standard, reduceMotion: reduceMotion) { proxy.scrollTo(Self.originalTextID, anchor: .bottom) }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            // Shrinks (and scrolls) when the keyboard leaves less room, so the
            // composer below never slides under the keyboard.
            // The Duo's outer display is short: a lower cap leaves the photo room, and the panel scrolls.
            .frame(minHeight: 0, maxHeight: panelHeight.map { min($0, panelCap) } ?? panelCap)
            // More below than the panel shows: its last lines fade out, so nothing ends in a half-cut line.
            .mask {
                VStack(spacing: 0) {
                    // style: exception (Camera and media overlays: the review panel's fade mask and glass over the photo)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity((panelHeight ?? 0) > panelCap + 1 ? 0 : 1)],
                                   startPoint: .top, endPoint: .bottom).frame(height: 28)
                }
            }
            // style: exception (Camera and media overlays: the review panel's fade mask and glass over the photo)
            .glassEffect(.regular, in: .rect(cornerRadius: 28))
            .padding(.horizontal, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var reviewLanguageMenu: some View {
        Menu {
            Picker("Translate into", selection: $translationTarget) {
                ForEach(translationLanguages, id: \.minimalIdentifier) { language in
                    Text(SenkoTranslationLanguages.displayName(language)).tag(language.minimalIdentifier)
                }
            }
        } label: {
            HStack(spacing: 8) {
                // "Spanish → English" when the live view settled on the text's language; the target alone otherwise.
                if liveTranslation != nil, let source = liveText.sourceLanguage, !liveText.alreadyInTarget {
                    Text(SenkoTranslationLanguages.displayName(source)).lineLimit(1)
                    // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                    Image(systemName: "arrow.forward").font(.caption.weight(.bold)).accessibilityHidden(true)
                } else {
                    Image(systemName: "translate").accessibilityHidden(true)
                }
                Text(translationLanguage).lineLimit(1)
                // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).accessibilityHidden(true)
            }
            // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
            .font(SenkoType.manrope(16, relativeTo: .callout, medium: true))
            .padding(.horizontal, 14).frame(minHeight: 44)
            // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
            .background(.white.opacity(0.08), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Translate into \(translationLanguage)")
        .accessibilityIdentifier("camera.translationLanguage")
    }

    /// Translate's review: the language chip and Copy on one row, then the result. With a live translation that is the
    /// result, and the photo's own text folds into a row to open; without one (a photo from the library) the text is.
    private var translateReview: some View {
        let translation = liveTranslation.flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if translationLanguages.isEmpty {
                    // No on-device language list (it didn't load): any language Senko can translate into, typed.
                    TextField("Language", text: $translationLanguage)
                        .focused($focusedField, equals: .language)
                        .padding(.horizontal, 14).frame(minHeight: 44)
                        // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                        .background(.white.opacity(0.08), in: Capsule())
                        .accessibilityLabel("Translate into")
                        .accessibilityIdentifier("camera.translationLanguage")
                } else {
                    reviewLanguageMenu
                    Spacer(minLength: 8)
                }
                if let translation { copyCircle(translation, label: "Copy all translated text") }
            }
            if let translation {
                // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                Text(translation).font(SenkoType.manrope(17, relativeTo: .body)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("camera.liveTranslation")
                Button { withSenkoAnimation(.standard, reduceMotion: reduceMotion) { showsOriginalText.toggle() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "text.viewfinder").accessibilityHidden(true)
                        Text("Text in photo")
                        Spacer(minLength: 8)
                        // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                        if recognizing { ProgressView().controlSize(.small) }
                        // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                            .rotationEffect(.degrees(showsOriginalText ? 180 : 0)).accessibilityHidden(true)
                    }
                    // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                    .font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsOriginalText ? Text("Expanded") : Text("Collapsed"))
                .accessibilityIdentifier("camera.originalToggle")
                if showsOriginalText { recognizedTextBlock.id(Self.originalTextID) }
                Text("Translated on this device. Senko will double-check it.")
                    // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                    .font(SenkoType.caption.font()).foregroundStyle(.white.opacity(0.65))
            } else {
                textReview
            }
        }
    }

    /// Copy as a 44 pt circle with the camera's check-mark confirmation.
    private func copyCircle(_ text: String, label: LocalizedStringKey) -> some View {
        Button {
            UIPasteboard.general.string = text
            copiedText = text
        } label: {
            Image(systemName: copiedText == text ? "checkmark" : "doc.on.doc")
                // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                .font(.system(size: 17, weight: .medium))
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
                // style: exception (Camera and media overlays: the review panel's language chip, text and copy circle on glass over the photo)
                .background(.white.opacity(0.08), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private static let originalTextID = "camera.originalText"

    /// The Duo's outer display is short. Text modes get a little more of it than Measure: there the result is the text,
    /// and the photo is its context.
    private var panelCap: CGFloat { sideRail ? (textMode ? 290 : 240) : 360 }

    private var askSuggestions: [String] {
        var suggestions = [String]()
        if let label = insight.label { suggestions.append(String(localized: "What is this \(label)?")) }
        suggestions += [String(localized: "What is this?"), String(localized: "How do I use it?"),
                        String(localized: "Is anything wrong here?"), String(localized: "Where can I get one?")]
        return suggestions
    }

    private var askSuggestionsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(askSuggestions, id: \.self) { suggestion in
                        let chosen = question == suggestion
                        Button { withSenkoAnimation(.standard) { question = chosen ? "" : suggestion } } label: {
                            // style: exception (Camera and media overlays: the question chips on glass over the photo)
                            Text(suggestion).font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true)).lineLimit(1)
                                .padding(.horizontal, 16).frame(minHeight: 40)
                                .glassEffect(chosen ? .regular.tint(SenkoColor.ember.opacity(0.55)).interactive() : .regular.interactive(), in: .capsule)
                        }.buttonStyle(.plain)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
        }
        // On the Duo the chips would run on under the side rail: there the row ends at its own edge.
        .scrollClipDisabled(!sideRail)
        .senkoHaptic(.selection, trigger: question)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField(mode == .ask ? "Ask about this photo…" : "Add a question (optional)", text: $question, axis: .vertical)
                    .focused($focusedField, equals: .question)
                    .lineLimit(1...5)
                    .padding(.horizontal, 18).padding(.vertical, 13)
                    .frame(minHeight: 50)
                    // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25))
                    .accessibilityLabel("Your question, optional")
                    .accessibilityIdentifier("camera.question")
                    .submitLabel(.send)
                Button { focusedField = nil; prepareTask() } label: {
                    ZStack {
                        // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                        Circle().fill(canUsePhoto ? AnyShapeStyle(SenkoColor.ember) : AnyShapeStyle(.white.opacity(0.14)))
                        // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                        if saving { ProgressView().tint(SenkoColor.paper) }
                        else {
                            // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                            Image(systemName: "arrow.up").font(.title3.weight(.bold))
                                // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                                .foregroundStyle(canUsePhoto ? SenkoColor.paper : .white.opacity(0.4))
                        }
                    }
                    .frame(width: 50, height: 50)
                    .senkoAnimation(.quick, value: canUsePhoto)
                }
                .buttonStyle(ShutterStyle())
                .disabled(!canUsePhoto)
                .accessibilityLabel(saving ? "Preparing photo" : "Use photo")
                .accessibilityIdentifier("camera.usePhoto")
            }
            if let hint = reviewHint {
                // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                Text(hint).font(SenkoType.caption.font()).foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
    }

    private func arSummaryReview(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("AR measurements", systemImage: "ruler").font(SenkoType.headline.font())
            // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
            Text(summary).font(SenkoType.manrope(20, relativeTo: .title3, medium: true)).monospacedDigit()
                .foregroundStyle(SenkoColor.ember)
                .accessibilityIdentifier("camera.measurementResult")
            Text("Measured live with augmented reality. Results are estimates.")
                // style: exception (Camera and media overlays: the review composer and send circle on glass over the photo)
                .font(SenkoType.caption.font()).foregroundStyle(.white.opacity(0.65))
        }
    }

    /// Shown only when something blocks sending or is in progress.
    private var reviewHint: LocalizedStringKey? {
        if loadingPhoto { return "Preparing your photo…" }
        if textMode && recognizing { return "Reading text on this device…" }
        if mode == .translate && translationLanguage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Choose a language to continue."
        }
        if mode == .measure && estimate == nil && arSummary == nil { return "Mark four points and enter the reference length." }
        return nil
    }

    private func retake() {
        withSenkoAnimation(.standard) { image = nil }
        photoData = nil; selection = nil; error = nil; focusedField = nil
        photoID = UUID(); recognizedText = ""; recognitionMessage = nil
        recognizing = false; measurement.reset(); cameraReady = false
        arSummary = nil; liveTranslation = nil; arMeasure.reset(); liveText.selected = nil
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
        recognizedText = ""
        recognitionMessage = nil
        measurement.reset()
        arSummary = nil
        liveTranslation = nil
        showsOriginalText = false
        cameraReady = false
        error = nil
    }

    private var textReview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Text in photo", systemImage: "text.viewfinder")
                    .font(SenkoType.headline.font())
                Spacer()
                // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                if recognizing { ProgressView().accessibilityLabel("Reading text") }
                else { copyCircle(recognizedText, label: "Copy all text").disabled(recognizedText.isEmpty) }
            }
            recognizedTextBlock
        }
    }

    /// The photo's text, editable, with what to do when there is none.
    private var recognizedTextBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
            if let recognitionMessage { Text(LocalizedStringKey(recognitionMessage)).font(SenkoType.manrope(16, relativeTo: .callout)).foregroundStyle(.white.opacity(0.7)) }
            TextField("Recognized text", text: $recognizedText, axis: .vertical)
                .focused($focusedField, equals: .recognizedText)
                .lineLimit(3...8).padding(14)
                // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Text in photo, editable")
                .disabled(recognizing).accessibilityIdentifier("camera.recognizedText")
            // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
            Text("Check names, dates, and numbers before continuing.").font(SenkoType.caption.font()).foregroundStyle(.white.opacity(0.65))
        }
    }

    private var measurementControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(measurement.points.count < 2 ? "Tap both ends of the known-size reference." : measurement.points.count < 4 ? "Now tap both ends of the object to measure." : "Measurement ready")
                .font(SenkoType.headline.font()).accessibilityIdentifier("camera.measurementStep")
            Text("Keep the reference and object flat in the same plane. Photograph them straight on.")
                // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                .font(SenkoType.manrope(16, relativeTo: .callout)).foregroundStyle(.white.opacity(0.7))
            // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
            Text("Reference length").font(SenkoType.manrope(15, relativeTo: .subheadline, medium: true))
            HStack(spacing: 12) {
                TextField("e.g. 10", text: $referenceLength).keyboardType(.decimalPad).keepsLeftToRight()
                    .focused($focusedField, equals: .reference)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Reference length").accessibilityIdentifier("camera.referenceLength")
                Picker("Unit", selection: $measurementUnit) {
                    Text("mm").tag("mm")
                    Text("cm").tag("cm")
                    Text("in").tag("in")
                }.pickerStyle(.menu).frame(minWidth: 64, minHeight: 48)
            }
            if let estimate {
                Text("Estimated length: \(estimate.formatted(.number.precision(.fractionLength(1)))) \(measurementUnit)")
                    // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                    .font(SenkoType.manrope(20, relativeTo: .title3, medium: true)).monospacedDigit().foregroundStyle(SenkoColor.ember)
                    .accessibilityAddTraits(.updatesFrequently).accessibilityIdentifier("camera.measurementResult")
            } else if measurement.points.count == 4 {
                Text("Enter a positive reference length and make sure each pair of points is spaced apart.")
                    // style: exception (Camera and media overlays: the review panel's text and measuring controls on glass over the photo)
                    .font(SenkoType.manrope(16, relativeTo: .callout)).foregroundStyle(.white.opacity(0.7))
            }
            HStack {
                Button { measurement.undo() } label: { Label("Undo point", systemImage: "arrow.uturn.backward") }
                    .disabled(measurement.points.isEmpty)
                Spacer()
                Button { measurement.reset() } label: { Label("Reset points", systemImage: "arrow.counterclockwise") }
                    .disabled(measurement.points.isEmpty)
            }.buttonStyle(.senko(.secondary, size: .compact))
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
                    .frame(width: geometry.size.width, height: geometry.size.height)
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
