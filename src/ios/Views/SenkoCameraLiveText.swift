import SwiftUI
#if !targetEnvironment(macCatalyst)
import VisionKit
#endif
import NaturalLanguage
@preconcurrency import Translation

/// One tracked text line or barcode, in the scanner view's coordinate space.
struct SenkoLiveTextItem: Identifiable, Equatable {
    let id: UUID
    var quad: CameraQuad
    var text: String
    var isBarcode: Bool
}

/// Live text state shared by the scanner, its overlays, and on-device translation.
@MainActor @Observable
final class SenkoLiveTextModel {
    private(set) var items: [SenkoLiveTextItem] = []
    /// Translation cache keyed by `CameraLiveText.translationKey`.
    private(set) var translations: [String: String] = [:]
    /// Last translation shown per tracked line, kept while the scanner refines its text so labels don't flicker.
    private(set) var shown: [UUID: String] = [:]
    /// Settled language of the visible text; translation waits for it so iOS can offer the right download.
    private(set) var sourceLanguage: Locale.Language?
    private(set) var target = Locale.Language(identifier: "en")
    var selected: SenkoLiveTextItem?
    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored weak var scanner: DataScannerViewController?
    #endif
    @ObservationIgnored private var pending: [String] = []
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored private var wake: AsyncStream<Void>.Continuation?
    @ObservationIgnored private var vote = CameraLanguageVote()
    @ObservationIgnored private var detectedText = ""

    var textLines: [(quad: CameraQuad, text: String)] {
        items.filter { !$0.isBarcode }.map { ($0.quad, $0.text) }
    }
    var transcript: String { CameraLiveText.transcript(textLines) }
    var translatedTranscript: String {
        var visible: [String: String] = [:]
        for item in items where !item.isBarcode {
            if let key = CameraLiveText.translationKey(item.text), let text = shown[item.id] { visible[key] = text }
        }
        return CameraLiveText.transcript(textLines, translations: visible)
    }
    /// The text is already in the target language, so there's nothing to translate.
    var alreadyInTarget: Bool { sourceLanguage.map { CameraLiveText.sameLanguage($0, target) } ?? false }

    func translation(for item: SenkoLiveTextItem) -> String? { shown[item.id] }

    #if !targetEnvironment(macCatalyst)
    func update(_ recognized: [RecognizedItem]) {
        items = recognized.map { item in
            let bounds = item.bounds
            let quad = CameraQuad(topLeft: bounds.topLeft, topRight: bounds.topRight,
                                  bottomRight: bounds.bottomRight, bottomLeft: bounds.bottomLeft)
            switch item {
            case .text(let text): return SenkoLiveTextItem(id: item.id, quad: quad, text: text.transcript, isBarcode: false)
            case .barcode(let code): return SenkoLiveTextItem(id: item.id, quad: quad, text: code.payloadStringValue ?? "", isBarcode: true)
            @unknown default: return SenkoLiveTextItem(id: item.id, quad: quad, text: "", isBarcode: true)
            }
        }
        if let selected, let current = items.first(where: { $0.id == selected.id }) { self.selected = current }
        detectSourceLanguage()
        refreshShown()
        enqueueVisible()
    }
    #endif

    func select(_ id: UUID) { selected = items.first { $0.id == id } }

    /// Clears cached results when the target language changes.
    func setTarget(_ language: Locale.Language) {
        guard language.minimalIdentifier != target.minimalIdentifier else { return }
        target = language
        translations.removeAll()
        shown.removeAll()
        attempted.removeAll()
        pending.removeAll()
        enqueueVisible()
    }

    /// Runs for the lifetime of a `.translationTask`; newest lines translate first.
    ///
    /// `prepare` is the user's Download: only then is the system's download sheet asked for, once, and `prepared` hears
    /// how it went: ready, unsupported, or still needing the download (the user closed the sheet, which is their answer
    /// and not a problem to report). Without it the caller has checked that both languages are on the device, so nothing
    /// is presented.
    ///
    /// `sessionPair` is the pair this session translates. The queue and the cache belong to the visible pair (`pair`),
    /// so once the target or the detected language has moved on (a download can outlast either) this session takes
    /// nothing more from the queue and saves nothing: SwiftUI replaces it with the new pair's.
    func runTranslations(_ session: TranslationSession, for sessionPair: CameraLanguagePair, prepare: Bool = false,
                         prepared: (CameraTranslationReadiness) -> Void = { _ in }) async {
        if prepare {
            do {
                try await session.prepareTranslation()
                prepared(.ready)
            } catch {
                prepared(Self.isUnsupported(error) ? .unsupported : .needsDownload)
                return
            }
        }
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        wake = continuation
        continuation.yield()
        defer { continuation.finish() }
        for await _ in stream {
            while !Task.isCancelled, CameraTranslationGate.owns(sessionPair, visible: pair), let key = pending.popLast() {
                do {
                    let response = try await session.translate(key)
                    // The pair changed while this line was translating: its result is for the old pair, and the
                    // queue was already rebuilt for the new one.
                    guard CameraTranslationGate.owns(sessionPair, visible: pair) else { return }
                    translations[key] = response.targetText
                    refreshShown()
                } catch is CancellationError {
                    pending.append(key)
                    return
                } catch {
                    // Leave untranslatable lines (a brand name, mixed scripts) as they are.
                    if Task.isCancelled { pending.append(key); return }
                }
            }
            if Task.isCancelled || !CameraTranslationGate.owns(sessionPair, visible: pair) { return }
        }
    }

    private static func isUnsupported(_ error: Error) -> Bool {
        switch error {
        case TranslationError.unsupportedLanguagePairing, TranslationError.unsupportedSourceLanguage,
             TranslationError.unsupportedTargetLanguage: true
        default: false
        }
    }

    /// "Spanish to Klingon can't be translated on this iPhone."
    var unsupportedMessage: String {
        let from = SenkoTranslationLanguages.displayName(sourceLanguage ?? target)
        let to = SenkoTranslationLanguages.displayName(target)
        return String(localized: "\(from) to \(to) can’t be translated on this iPhone.")
    }

    /// The visible text's language and the target, when the text's language has settled.
    var pair: CameraLanguagePair? {
        sourceLanguage.map { CameraLanguagePair(source: $0.minimalIdentifier, target: target.minimalIdentifier) }
    }

    /// Detects the dominant language of the visible text, settling before switching.
    private func detectSourceLanguage() {
        let text = items.filter { !$0.isBarcode }.map(\.text).joined(separator: "\n")
        guard text != detectedText else { return }
        detectedText = text
        guard text.count >= 12 else { return }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).max(by: { $0.value < $1.value }),
              best.value >= 0.6, vote.observe(best.key.rawValue), let current = vote.current else { return }
        sourceLanguage = Locale.Language(identifier: current)
        // Lines that failed under the previous guess get another try with the right source.
        attempted = Set(translations.keys)
        pending.removeAll()
        enqueueVisible()
    }

    private func refreshShown() {
        var next: [UUID: String] = [:]
        for item in items where !item.isBarcode {
            if let key = CameraLiveText.translationKey(item.text), let text = translations[key] { next[item.id] = text }
            else if let previous = shown[item.id] { next[item.id] = previous }
        }
        if next != shown { shown = next }
    }

    private func enqueueVisible() {
        var added = false
        for item in items where !item.isBarcode {
            guard let key = CameraLiveText.translationKey(item.text), attempted.insert(key).inserted else { continue }
            pending.append(key)
            added = true
        }
        if added { wake?.yield() }
    }

    func capture() async throws -> UIImage {
        #if targetEnvironment(macCatalyst)
        throw CancellationError()
        #else
        guard let scanner else { throw CancellationError() }
        return try await scanner.capturePhoto()
        #endif
    }
}

#if targetEnvironment(macCatalyst)
struct SenkoLiveTextScanner: View {
    let model: SenkoLiveTextModel
    let onUnavailable: (String) -> Void
    static var isAvailable: Bool { false }
    var body: some View { EmptyView() }
}
#else
/// Full-screen live text camera. Highlights and translations are drawn by SwiftUI overlays.
struct SenkoLiveTextScanner: UIViewControllerRepresentable {
    let model: SenkoLiveTextModel
    let onUnavailable: (String) -> Void

    static var isAvailable: Bool { DataScannerViewController.isSupported && DataScannerViewController.isAvailable }

    func makeCoordinator() -> Coordinator { Coordinator(model: model, onUnavailable: onUnavailable) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text(), .barcode(symbologies: [.qr, .aztec, .dataMatrix, .ean13, .upce])],
            qualityLevel: .accurate, recognizesMultipleItems: true,
            isHighFrameRateTrackingEnabled: true, isPinchToZoomEnabled: true,
            isGuidanceEnabled: false, isHighlightingEnabled: false)
        scanner.delegate = context.coordinator
        // style: exception (Camera and media overlays: the scanner's black backdrop)
        scanner.view.backgroundColor = .black
        model.scanner = scanner
        context.coordinator.start(scanner)
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        context.coordinator.onUnavailable = onUnavailable
    }

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.startTask?.cancel()
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let model: SenkoLiveTextModel
        var onUnavailable: (String) -> Void
        var startTask: Task<Void, Never>?
        init(model: SenkoLiveTextModel, onUnavailable: @escaping (String) -> Void) {
            self.model = model; self.onUnavailable = onUnavailable
        }

        /// Scanning can only start once the controller is in a window.
        func start(_ scanner: DataScannerViewController) {
            startTask = Task { [weak scanner] in
                for _ in 0..<20 {
                    guard let scanner, !Task.isCancelled else { return }
                    if scanner.view.window != nil {
                        do { try scanner.startScanning() } catch { onUnavailable("Live text couldn’t start. Take a photo instead.") }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            model.update(allItems)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            model.update(allItems)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didRemove removedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            model.update(allItems)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didTapOn item: RecognizedItem) {
            SenkoHaptics.play(.selection)
            model.select(item.id)
        }
        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onUnavailable("Live text isn’t available. Take a photo instead.")
        }
    }
}
#endif

/// Draws highlights (Read) or in-place translations (Translate) on top of tracked text.
struct SenkoLiveTextOverlay: View {
    let model: SenkoLiveTextModel
    let translating: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.items) { item in
                if translating, !item.isBarcode, let translated = model.translation(for: item) {
                    translatedLabel(translated, quad: item.quad, selected: model.selected?.id == item.id)
                } else {
                    highlight(item)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func highlight(_ item: SenkoLiveTextItem) -> some View {
        let selected = model.selected?.id == item.id
        return Path { path in
            path.addLines([item.quad.topLeft, item.quad.topRight, item.quad.bottomRight, item.quad.bottomLeft])
            path.closeSubpath()
        }
        // style: exception (Camera and media overlays: the text boxes drawn on the live viewfinder)
        .fill(selected ? SenkoColor.ember.opacity(0.35) : .white.opacity(0.14))
        // style: exception (Camera and media overlays: the text boxes drawn on the live viewfinder)
        .stroke(selected ? SenkoColor.ember : .white.opacity(0.9), lineWidth: selected ? 2.5 : 1.5)
        // A dark edge under the white line, so the box shows on white paper as well as on a dark sign.
        // style: exception (Camera and media overlays: the text boxes drawn on the live viewfinder)
        .shadow(color: .black.opacity(0.55), radius: 1.5)
    }

    private func translatedLabel(_ text: String, quad: CameraQuad, selected: Bool) -> some View {
        Text(text)
            // style: exception (Camera and media overlays: the translated labels drawn over the text in the viewfinder)
            .font(.system(size: max(9, quad.height * 0.72), weight: .semibold))
            // style: exception (Camera and media overlays: a translated label shrinks to cover the text it replaces in the viewfinder)
            .minimumScaleFactor(0.35).lineLimit(max(1, Int(quad.height / 28) + 1))
            // style: exception (Camera and media overlays: the translated labels drawn over the text in the viewfinder)
            .foregroundStyle(.black)
            .padding(.horizontal, 3)
            .frame(width: max(24, quad.width + 8), height: max(14, quad.height + 4))
            // Opaque: at 92% the text underneath showed through around the label's edges.
            // style: exception (Camera and media overlays: the translated labels drawn over the text in the viewfinder)
            .background(.white, in: RoundedRectangle(cornerRadius: 4))
            // The tapped line keeps Read's ember outline.
            // style: exception (Camera and media overlays: the translated labels drawn over the text in the viewfinder)
            .overlay { if selected { RoundedRectangle(cornerRadius: 4).strokeBorder(SenkoColor.ember, lineWidth: 2.5) } }
            // style: exception (Camera and media overlays: the translated labels drawn over the text in the viewfinder)
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .rotationEffect(.radians(quad.angle))
            .position(quad.center)
    }
}

/// Target languages supported by on-device translation, sorted by display name.
struct SenkoTranslationLanguages {
    static func load() async -> [Locale.Language] {
        let languages = await LanguageAvailability().supportedLanguages
        var seen = Set<String>()
        return languages.filter { seen.insert($0.minimalIdentifier).inserted }
            .sorted { displayName($0).localizedCaseInsensitiveCompare(displayName($1)) == .orderedAscending }
    }

    static func displayName(_ language: Locale.Language, locale: Locale = .current) -> String {
        let name = locale.localizedString(forIdentifier: language.minimalIdentifier)
            ?? locale.localizedString(forLanguageCode: language.languageCode?.identifier ?? "")
            ?? language.minimalIdentifier
        // Spanish, French and others write language names in lowercase; in a picker or a label they start a line.
        return name.prefix(1).capitalized(with: locale) + name.dropFirst()
    }
}
