import XCTest
import AVFoundation
@testable import Senko

final class VoiceTurnDirectionTests: XCTestCase {
    func testKeepsSelectedSideWithoutStrongEvidence() {
        let side = VoiceTurnDirection.resolve(selected: 0, first: "ja-JP", second: "es-ES", hypotheses: ["ja": 0.4, "es": 0.6])
        XCTAssertEqual(side, 0)
    }

    func testFlipsWhenTheOtherLanguageIsClear() {
        XCTAssertEqual(VoiceTurnDirection.resolve(selected: 0, first: "ja-JP", second: "es-ES", hypotheses: ["es": 0.95]), 1)
        XCTAssertEqual(VoiceTurnDirection.resolve(selected: 1, first: "ja-JP", second: "es-ES", hypotheses: ["ja": 0.9]), 0)
    }

    func testNeverFlipsBetweenRegionsOfOneLanguage() {
        XCTAssertEqual(VoiceTurnDirection.resolve(selected: 0, first: "en-US", second: "en-GB", hypotheses: ["en": 1]), 0)
    }

    func testChineseKeysFollowScript() {
        XCTAssertEqual(VoiceTurnDirection.nlKey(for: "zh-CN"), "zh-Hans")
        XCTAssertEqual(VoiceTurnDirection.nlKey(for: "zh-TW"), "zh-Hant")
        XCTAssertEqual(VoiceTurnDirection.nlKey(for: "zh-HK"), "zh-Hant")
        XCTAssertEqual(VoiceTurnDirection.nlKey(for: "es-MX"), "es")
    }

    func testRecognizerHypothesesDetectTheSpokenLanguage() {
        let hypotheses = VoiceTurnDirection.hypotheses(for: "¿Dónde está la estación de tren más cercana?", first: "en-US", second: "es-ES")
        XCTAssertGreaterThan(hypotheses["es"] ?? 0, VoiceTurnDirection.flipConfidence)
        XCTAssertEqual(VoiceTurnDirection.resolve(selected: 0, first: "en-US", second: "es-ES", hypotheses: hypotheses), 1)
    }
}

final class VoiceTranslateCatalogTests: XCTestCase {
    func testPlaceholderUsesTheBubbleLanguage() {
        XCTAssertEqual(VoiceEnterTextPlaceholder.text(for: "ja-JP"), "テキストを入力")
        XCTAssertEqual(VoiceEnterTextPlaceholder.text(for: "es-ES"), "Introducir texto")
        XCTAssertEqual(VoiceEnterTextPlaceholder.text(for: "zh-TW"), "輸入文字")
    }

    func testNativePlaceholdersNormalizeOnlyTheirLookup() {
        for (code, expected) in [("es_419", "Introducir texto"), ("zh-Hans-TW", "输入文本"),
                                 ("zh_Hant_HK", "輸入文字"), ("iw-IL", "הזן טקסט"),
                                 ("sw-KE", "Ingiza maandishi"), ("uk-UA", "Введіть текст"),
                                 ("nb-NO", "Skriv inn tekst")] {
            XCTAssertEqual(VoiceEnterTextPlaceholder.text(for: code), expected, code)
        }
        for code in VoiceEnterTextPlaceholder.table.keys {
            XCTAssertFalse(VoiceEnterTextPlaceholder.text(for: code).isEmpty, code)
        }
    }

    func testPlaceholderFallsBackToTheAppLanguage() {
        XCTAssertEqual(VoiceEnterTextPlaceholder.text(for: "zz-ZZ"), String(localized: "Enter text"))
    }

    func testExportListsEachTurnWithItsTranslation() {
        let turns = [
            VoiceTurn(side: 0, sourceLanguage: "en-US", targetLanguage: "es-ES", sourceText: "Hello",
                      translatedText: "Hola", state: .done),
            VoiceTurn(side: 1, sourceLanguage: "es-ES", targetLanguage: "en-US", sourceText: "¿Qué tal?", state: .failed),
        ]
        let text = VoiceTurn.export(turns) { $0 == "en-US" ? "English" : "Spanish" }
        XCTAssertEqual(text, "English: Hello\nSpanish: Hola\n\nSpanish: ¿Qué tal?")
    }

    /// Only a supported pair that isn't installed gets the Download offer; nothing spoken or typed opens the sheet.
    func testOnlySupportedButMissingLanguagesNeedADownload() {
        XCTAssertTrue(VoiceTranslator.needsDownload(.supported))
        XCTAssertFalse(VoiceTranslator.needsDownload(.installed))
        XCTAssertFalse(VoiceTranslator.needsDownload(.unsupported))
    }

    func testTranslateOptionsKeepOnlyTranslatableLanguages() {
        let speech = ["en-US", "es-MX", "sw-KE", "ja-JP"].map(VoiceLanguages.option(for:))
        let options = VoiceLanguageCatalog.translateOptions(speech: speech, translatable: ["en", "es", "ja"], keeping: [])
        XCTAssertEqual(options.map(\.code), ["en-US", "es-MX", "ja-JP"])
    }

    @MainActor
    func testSpeechLocalesMapToTranslationLanguages() {
        let supported = ["en-Latn-US", "en-Latn-GB", "es-Latn-ES", "zh-Hans-CN", "zh-Hant-TW", "pt-Latn-BR"]
        XCTAssertEqual(VoiceTranslator.translationLanguage(for: "en-GB", supported: supported), "en-Latn-GB")
        XCTAssertEqual(VoiceTranslator.translationLanguage(for: "es-MX", supported: supported), "es-Latn-ES")
        XCTAssertEqual(VoiceTranslator.translationLanguage(for: "zh-HK", supported: supported), "zh-Hant-TW")
        XCTAssertEqual(VoiceTranslator.translationLanguage(for: "sw-KE", supported: supported), "sw-KE")
        XCTAssertEqual(VoiceTranslator.translationLanguage(for: "ja-JP", supported: []), "ja-JP")
    }

    func testPickerListsTheCurrentChoiceFirstThenAlphabetically() {
        let options = ["es-ES", "de-DE", "en-US"].map(VoiceLanguages.option(for:))
        let ordered = VoiceLanguageCatalog.pickerOrder(options, selected: "es-ES").map(\.code)
        XCTAssertEqual(ordered.first, "es-ES")
        XCTAssertEqual(Set(ordered.dropFirst()), ["de-DE", "en-US"])
        let rest = Array(ordered.dropFirst()).map { VoiceLanguages.option(for: $0).label }
        XCTAssertEqual(rest, rest.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    func testTranslateOptionsKeepCurrentChoicesAndFallBackWhenUnknown() {
        let speech = ["en-US", "sw-KE"].map(VoiceLanguages.option(for:))
        XCTAssertEqual(VoiceLanguageCatalog.translateOptions(speech: speech, translatable: ["en"], keeping: ["sw-KE"]).map(\.code),
                       ["en-US", "sw-KE"])
        XCTAssertEqual(VoiceLanguageCatalog.translateOptions(speech: speech, translatable: [], keeping: []).map(\.code),
                       ["en-US", "sw-KE"])
    }
}

final class VoiceLanguageDefaultTests: XCTestCase {
    func testMissingRegionFallsBackToLikelyRegion() {
        let supported = ["en-AE", "en-GB", "en-US", "es-ES", "es-MX"]
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "en-MX", in: supported), "en-US")
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "es-AR", in: supported), "es-ES")
        XCTAssertEqual(VoiceLanguages.bestSupportedMatch(for: "es-MX", in: supported), "es-MX")
    }
}

@MainActor
final class VoiceTranslateLifecycleTests: XCTestCase {
    private var listens = 0
    private var utterances: [AVSpeechUtterance] = []
    private var savedPlayback: Any?
    private var savedFirst: Any?
    private var savedSecond: Any?

    override func setUp() async throws {
        savedPlayback = UserDefaults.standard.object(forKey: "voice.playTranslations")
        savedFirst = UserDefaults.standard.object(forKey: "voice.translate.first")
        savedSecond = UserDefaults.standard.object(forKey: "voice.translate.second")
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(savedPlayback, forKey: "voice.playTranslations")
        UserDefaults.standard.set(savedFirst, forKey: "voice.translate.first")
        UserDefaults.standard.set(savedSecond, forKey: "voice.translate.second")
    }

    private func model(translation: @escaping (String, String, String) async throws -> String = { _, _, _ in "Hola" }) -> VoiceWorkspaceModel {
        let model = VoiceWorkspaceModel(mode: .translate, io: .init(
            listen: { [weak self] in self?.listens += 1 }, translate: translation,
            speak: { [weak self] in self?.utterances.append($0) }))
        model.firstLanguage = "en-US"
        model.secondLanguage = "es-ES"
        model.playTranslations = false
        return model
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(550)) }

    private func segment(_ model: VoiceWorkspaceModel, text: String = "Hello") {
        model.input.setTranscript(text)
        model.receivedTurn()
    }

    func testAutomaticTurnsResumeAndAlternateWithoutPlayback() async throws {
        let model = model()
        defer { model.close() }
        model.start()
        XCTAssertEqual(listens, 1)
        segment(model)
        model.receivedTurn() // duplicate final notifications must not submit twice
        try await settle()
        XCTAssertEqual(model.turns.count, 1)
        XCTAssertEqual(model.turns.first?.state, .done)
        XCTAssertEqual(model.speaker, 1)
        XCTAssertEqual(listens, 2)
        segment(model, text: "Gracias")
        try await settle()
        XCTAssertEqual(model.speaker, 0)
        XCTAssertEqual(listens, 3)
    }

    func testPlaybackMustFinishBeforeListeningAndOldCompletionIsIgnored() async throws {
        let model = model()
        defer { model.close() }
        model.playTranslations = true
        model.start()
        segment(model)
        try await settle()
        XCTAssertTrue(model.speaking)
        XCTAssertEqual(listens, 1)
        let first = try XCTUnwrap(utterances.first)
        model.finishedSpeech(first)
        try await settle()
        XCTAssertEqual(listens, 2)
        segment(model)
        try await settle()
        XCTAssertTrue(model.speaking)
        model.finishedSpeech(first)
        try await settle()
        XCTAssertTrue(model.speaking)
        XCTAssertEqual(listens, 2)
        model.pause()
        model.finishedSpeech(try XCTUnwrap(utterances.last))
        try await settle()
        XCTAssertFalse(model.running)
        XCTAssertEqual(listens, 2)
    }

    func testPauseInvalidatesUncooperativeTranslation() async throws {
        var continuation: CheckedContinuation<String, Never>?
        let model = model { _, _, _ in await withCheckedContinuation { continuation = $0 } }
        defer { model.close() }
        model.start()
        segment(model)
        await Task.yield()
        model.pause()
        continuation?.resume(returning: "Late result")
        try await settle()
        XCTAssertEqual(model.turns.first?.state, .failed)
        XCTAssertNil(model.turns.first?.translatedText)
        XCTAssertFalse(model.running)
        XCTAssertFalse(model.busy)
        XCTAssertEqual(listens, 1)
    }

    func testLanguageChangeCancelsScheduledRestart() async throws {
        let model = model()
        defer { model.close() }
        model.start()
        segment(model)
        await Task.yield()
        model.secondLanguage = "fr-FR"
        try await settle()
        XCTAssertFalse(model.running)
        XCTAssertEqual(listens, 1)
    }

    func testFailureStopsAutomaticLoop() async throws {
        let model = model { _, _, _ in throw NSError(domain: "test", code: 1) }
        defer { model.close() }
        model.start()
        segment(model)
        try await settle()
        XCTAssertFalse(model.running)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.turns.first?.state, .failed)
        XCTAssertEqual(listens, 1)
    }

    func testTypedTurnDoesNotStartAutomaticCapture() async throws {
        let model = model()
        defer { model.close() }
        model.submitTyped("Hello", side: 0)
        try await settle()
        XCTAssertEqual(model.turns.first?.state, .done)
        XCTAssertEqual(listens, 0)
        XCTAssertFalse(model.running)
    }

    func testAudioInterruptionStopsAndDoesNotAutoResume() async throws {
        let model = model()
        defer { model.close() }
        model.start()
        NotificationCenter.default.post(name: AVAudioSession.interruptionNotification, object: nil,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
        try await settle()
        XCTAssertFalse(model.running)
        XCTAssertEqual(listens, 1)
    }

    func testStartErrorStopsLoop() async throws {
        let model = model()
        defer { model.close() }
        model.start()
        model.input.startError = "Microphone unavailable"
        try await settle()
        XCTAssertFalse(model.running)
        XCTAssertEqual(model.error, "Microphone unavailable")
        XCTAssertEqual(listens, 1)
    }

    func testIdenticalLanguagesCannotStart() {
        let model = model()
        defer { model.close() }
        model.secondLanguage = "en-GB"
        model.start()
        XCTAssertFalse(model.running)
        XCTAssertNotNil(model.error)
        XCTAssertEqual(listens, 0)
    }

    func testPermissionDenialStopsAndClosePreventsRestart() async throws {
        let model = model()
        model.start()
        model.input.permissionDenied = true
        try await settle()
        XCTAssertFalse(model.running)
        model.close()
        model.start()
        XCTAssertEqual(listens, 1)
    }

    func testSenkoSpeechPlaysSynthesizedAudioAndResumesListening() async throws {
        var synthesized: [String] = []
        var played: [Data] = []
        var finishPlayback: CheckedContinuation<Void, Never>?
        let model = VoiceWorkspaceModel(mode: .translate, io: .init(
            listen: { [weak self] in self?.listens += 1 },
            translate: { _, _, _ in "Hola" },
            speak: { [weak self] in self?.utterances.append($0) },
            senkoSpeech: { text in
                synthesized.append(text)
                return Data("mp3-hola".utf8)
            },
            playAudio: { data in
                played.append(data)
                await withCheckedContinuation { finishPlayback = $0 }
            }
        ))
        defer { model.close() }
        model.firstLanguage = "en-US"
        model.secondLanguage = "es-ES"
        model.playTranslations = true
        model.start()
        segment(model)
        try await settle()
        XCTAssertEqual(synthesized, ["Hola"])
        XCTAssertEqual(played, [Data("mp3-hola".utf8)])
        XCTAssertTrue(utterances.isEmpty, "Senko audio must be used instead of phone TTS")
        XCTAssertTrue(model.speaking)
        XCTAssertEqual(listens, 1)
        finishPlayback?.resume()
        try await settle()
        XCTAssertFalse(model.speaking)
        XCTAssertEqual(model.speaker, 1)
        XCTAssertEqual(listens, 2)
    }

    func testSenkoSpeechFailureFallsBackToSystemVoice() async throws {
        var attempts = 0
        let model = VoiceWorkspaceModel(mode: .translate, io: .init(
            listen: { [weak self] in self?.listens += 1 },
            translate: { _, _, _ in "Hola" },
            speak: { [weak self] in self?.utterances.append($0) },
            senkoSpeech: { _ in
                attempts += 1
                throw NSError(domain: "offline", code: -1009)
            },
            playAudio: { _ in XCTFail("should not play audio after synthesis failure") }
        ))
        defer { model.close() }
        model.firstLanguage = "en-US"
        model.secondLanguage = "es-ES"
        model.playTranslations = true
        model.start()
        segment(model)
        try await settle()
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(utterances.map(\.speechString), ["Hola"])
        XCTAssertTrue(model.speaking)
        model.finishedSpeech(try XCTUnwrap(utterances.first))
        try await settle()
        XCTAssertFalse(model.speaking)
        XCTAssertEqual(listens, 2)
    }

    func testPauseDuringSenkoSpeechCancelsSynthesisAndDoesNotResume() async throws {
        var finishSynth: CheckedContinuation<Data, Error>?
        var played = 0
        let model = VoiceWorkspaceModel(mode: .translate, io: .init(
            listen: { [weak self] in self?.listens += 1 },
            translate: { _, _, _ in "Hola" },
            speak: { [weak self] in self?.utterances.append($0) },
            senkoSpeech: { _ in
                try await withCheckedThrowingContinuation { finishSynth = $0 }
            },
            playAudio: { _ in played += 1 }
        ))
        defer { model.close() }
        model.firstLanguage = "en-US"
        model.secondLanguage = "es-ES"
        model.playTranslations = true
        model.start()
        segment(model)
        await Task.yield()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(model.speaking)
        model.pause()
        XCTAssertFalse(model.speaking)
        XCTAssertFalse(model.running)
        finishSynth?.resume(returning: Data("late-mp3".utf8))
        try await settle()
        XCTAssertEqual(played, 0)
        XCTAssertTrue(utterances.isEmpty)
        XCTAssertEqual(listens, 1)
    }

    func testSenkoSpeechChunksPlaySequentiallyAndFallbackCarriesRemainingText() async throws {
        let firstSentence = String(repeating: "a", count: 150) + "."
        let secondSentence = String(repeating: "b", count: 150) + "."
        let combined = firstSentence + " " + secondSentence
        var synthesized: [String] = []
        var playedCount = 0
        let model = VoiceWorkspaceModel(mode: .translate, io: .init(
            listen: { [weak self] in self?.listens += 1 },
            translate: { _, _, _ in combined },
            speak: { [weak self] in self?.utterances.append($0) },
            senkoSpeech: { chunk in
                synthesized.append(chunk)
                if synthesized.count == 2 { throw NSError(domain: "quota", code: 429) }
                return Data("chunk-1".utf8)
            },
            playAudio: { _ in playedCount += 1 }
        ))
        defer { model.close() }
        model.firstLanguage = "en-US"
        model.secondLanguage = "es-ES"
        model.playTranslations = true
        model.submitTyped("Long text", side: 0)
        try await settle()
        XCTAssertEqual(synthesized, [firstSentence, secondSentence])
        XCTAssertEqual(playedCount, 1)
        XCTAssertEqual(utterances.map(\.speechString), [secondSentence])
    }
}

final class VoiceSpeechChunksTests: XCTestCase {
    func testShortTextStaysSingleChunk() {
        XCTAssertEqual(VoiceSpeechChunks.chunks(for: "Hello there!"), ["Hello there!"])
        XCTAssertEqual(VoiceSpeechChunks.chunks(for: "   \n "), [])
    }

    func testLongTextSplitsAtBoundariesUnderBackendLimit() {
        let sentence = "This is a clear sentence with natural pacing. "
        let long = String(repeating: sentence, count: 150)
        let chunks = VoiceSpeechChunks.chunks(for: long)
        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertLessThanOrEqual(chunks[0].count, VoiceSpeechChunks.firstMaxChars)
        for chunk in chunks.dropFirst() {
            XCTAssertLessThanOrEqual(chunk.count, VoiceSpeechChunks.nextMaxChars)
        }
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 5000 })
    }
}

final class VoiceTranslatePresentationTests: XCTestCase {
    func testRegionalLabelsKeepShortTitleAndSeparateIdentity() {
        let us = VoiceTranslateLanguageLabel(code: "en-US", locale: Locale(identifier: "en"))
        let uk = VoiceTranslateLanguageLabel(code: "en-GB", locale: Locale(identifier: "en"))
        XCTAssertEqual(us.title, "English")
        XCTAssertEqual(us.title, uk.title)
        XCTAssertEqual(us.detail, "United States")
        XCTAssertEqual(uk.detail, "United Kingdom")
        let latinAmerica = VoiceTranslateLanguageLabel(code: "es-419", locale: Locale(identifier: "en"))
        XCTAssertEqual(latinAmerica.title, "Spanish")
        XCTAssertEqual(latinAmerica.detail, "Latin America")
    }

    func testLabelsFollowDisplayLocaleAndPreserveExplicitScript() {
        let spanish = VoiceTranslateLanguageLabel(code: "en-US", locale: Locale(identifier: "es"))
        XCTAssertEqual(spanish.title, "inglés")
        XCTAssertEqual(spanish.detail, "Estados Unidos")
        let chinese = VoiceTranslateLanguageLabel(code: "zh-Hant-TW", locale: Locale(identifier: "en"))
        XCTAssertEqual(chinese.title, "Chinese")
        XCTAssertTrue(chinese.detail?.contains("Traditional") == true)
        XCTAssertTrue(chinese.detail?.contains("Taiwan") == true)
        XCTAssertNil(VoiceTranslateLanguageLabel(code: "ja", locale: Locale(identifier: "en")).detail)
    }
}

final class VoiceDeliveryTests: XCTestCase {
    func testReactionsFollowSustainedChangesAndSettleInSilence() {
        for sampleRate in [16_000, 44_100, 48_000] {
            var detector = VoiceDelivery()
            func play(_ frames: Int, _ amplitude: Double, _ frequency: Double = 180) {
                let samples = (0..<(frames * sampleRate / 20)).map { index in
                    Float(amplitude * sin(2 * .pi * frequency * Double(index) / Double(sampleRate)))
                }
                for start in stride(from: 0, to: samples.count, by: 512) {
                    let buffer = samples[start..<min(start + 512, samples.count)].withUnsafeBytes { Data($0) }
                    detector.consume(buffer, sampleRate: Double(sampleRate))
                }
            }
            play(20, 0.1)
            play(2, 0.5)
            XCTAssertEqual(detector.pose, .steady)
            play(15, 0.02)
            XCTAssertEqual(detector.pose, .soft)
            play(15, 0.1, 245)
            XCTAssertEqual(detector.pose, .lively)
            play(15, 0.1)
            XCTAssertEqual(detector.pose, .steady)
            play(15, 0.3)
            XCTAssertEqual(detector.pose, .lively)
            play(24, 0)
            XCTAssertEqual(detector.pose, .steady)
        }
    }
}

final class VoiceNoteArchiveTests: XCTestCase {
    func testNotesAndTranscriptStaySeparate() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("meeting-\(UUID().uuidString).md")
        let text = "# Studio\n\n## Actions\nPack paint.\n\n## Transcript\n\nMañana a las 10.\n李: 好。\n"
        try text.write(to: url, atomically: true, encoding: .utf8)
        try text.write(to: directory.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        let entries = VoiceNoteArchive.list(in: directory)
        XCTAssertEqual(entries.count, 1)
        let entry = try XCTUnwrap(entries.first)
        XCTAssertEqual(entry.title, "Studio")
        XCTAssertEqual(entry.preview, "Pack paint.")
        let doc = try entry.read()
        XCTAssertEqual(doc.notes, "## Actions\nPack paint.")
        XCTAssertEqual(doc.transcript, "Mañana a las 10.\n李: 好。")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), text)
    }

    func testDeleteRemovesArchivedNoteAndLeavesOthersIntact() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("meeting-\(UUID().uuidString).md")
        let second = directory.appendingPathComponent("meeting-\(UUID().uuidString).md")
        try "# First\n\nBody.\n".write(to: first, atomically: true, encoding: .utf8)
        try "# Second\n\nKeep.\n".write(to: second, atomically: true, encoding: .utf8)

        XCTAssertTrue(try VoiceNoteArchive.delete(first, in: directory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        XCTAssertEqual(VoiceNoteArchive.list(in: directory).map(\.title), ["Second"])
        XCTAssertFalse(try VoiceNoteArchive.delete(first, in: directory))
    }

    func testDeleteRefusesNonNoteFilesAndFilesOutsideDirectory() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let notesDir = root.appendingPathComponent("Voice")
        let otherDir = root.appendingPathComponent("Other")
        try FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let unrelated = notesDir.appendingPathComponent("other.md")
        let outside = otherDir.appendingPathComponent("meeting-\(UUID().uuidString).md")
        let link = notesDir.appendingPathComponent("meeting-\(UUID().uuidString).md")
        try "# Keep\n".write(to: unrelated, atomically: true, encoding: .utf8)
        try "# Outside\n".write(to: outside, atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        XCTAssertFalse(try VoiceNoteArchive.delete(unrelated, in: notesDir))
        XCTAssertFalse(try VoiceNoteArchive.delete(outside, in: notesDir))
        XCTAssertFalse(try VoiceNoteArchive.delete(link, in: notesDir))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }
}
