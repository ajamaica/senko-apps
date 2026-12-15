import XCTest
@testable import Senko

/// Notification / Live Activity strings must follow the in-app language, not
/// the system language, and must not leak English literals.
@MainActor
final class NotificationLocalizationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        Bundle.setLanguage("es")
    }

    override func tearDown() {
        Bundle.setLanguage(nil)
        super.tearDown()
    }

    func testToolDisplayNamesFollowInAppLanguage() {
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "file_read"), "Leer archivo")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "file_write"), "Escribir archivo")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "file_edit"), "Editar archivo")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "read_image"), "Leer imagen")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "text"), "Respondiendo")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "thinking"), "Pensando…")
        XCTAssertEqual(AgentLiveActivityManager.displayName(forTool: "something_else"), "Trabajando")
    }

    func testEveryToolDisplayNameIsTranslatedInEveryLocale() {
        let tools = ["browser", "shell", "file_read", "file_write", "file_edit", "read_image",
                     "memory", "text", "thinking", "code_interpret", "unknown"]
        // The labels the app shows in English are the baseline a translation must differ from.
        Bundle.setLanguage("en")
        let englishNames = Dictionary(uniqueKeysWithValues: tools.map { ($0, AgentLiveActivityManager.displayName(forTool: $0)) })
        XCTAssertEqual(englishNames["file_read"], "Read File", "English labels did not load")
        XCTAssertEqual(englishNames["unknown"], "Working", "English labels did not load")
        // Loanwords that are legitimately identical to the English.
        let loanwords: [String: Set<String>] = [
            "shell": ["de", "es", "fr", "fil", "id", "ms", "pl", "pt-BR", "ro", "th", "tr", "hi", "it", "vi", "nl", "ar"],
            "browser": ["de", "es", "fr", "fil", "ro", "it", "nl"],
            "memory": ["fil"],
            "file_edit": ["id"],
        ]
        for code in ["de", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant",
                     "fil", "hi", "id", "ms", "pl", "pt-BR", "ro", "th", "tr", "uk", "it", "vi", "nl", "ar"] {
            Bundle.setLanguage(code)
            for tool in tools {
                let name = AgentLiveActivityManager.displayName(forTool: tool)
                let english = englishNames[tool]
                if loanwords[tool]?.contains(code) == true { continue }
                XCTAssertNotEqual(name, english, "\(tool) untranslated in \(code)")
            }
        }
    }

    func testStreamingStatusIsLocalized() {
        XCTAssertEqual(AgentLiveActivityManager.displayStatus(forToolStatus: "streaming"), "Transmitiendo")
        XCTAssertEqual(AgentLiveActivityManager.displayStatus(forToolStatus: "ls -la"), "ls -la")
    }

    func testElapsedDurationIsLocaleAware() {
        let en = BackgroundKeepAliveManager.formatElapsed(135, locale: Locale(identifier: "en"))
        let ja = BackgroundKeepAliveManager.formatElapsed(135, locale: Locale(identifier: "ja"))
        let ru = BackgroundKeepAliveManager.formatElapsed(135, locale: Locale(identifier: "ru"))
        XCTAssertEqual(en, "2m 15s")
        XCTAssertNotEqual(ja, en)
        XCTAssertNotEqual(ru, en)
        XCTAssertTrue(ja.contains("2") && ja.contains("15"))
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(45, locale: Locale(identifier: "en")), "45s")
        XCTAssertEqual(BackgroundKeepAliveManager.formatElapsed(3725, locale: Locale(identifier: "en")), "1h 2m")
    }

    func testConfigConfirmBodyPluralAndLanguage() {
        XCTAssertEqual(ConfigConfirmationGate.reviewSummaryBody(count: 1),
                       "1 cambio necesita tu revisión: abre Senko para aprobarlo o rechazarlo.")
        XCTAssertEqual(ConfigConfirmationGate.reviewSummaryBody(count: 3),
                       "3 cambios necesitan tu revisión: abre Senko para aprobarlos o rechazarlos.")
        XCTAssertEqual(ConfigConfirmationGate.notificationTitle, "⚙️ Cambio de configuración pendiente de aprobación")
        Bundle.setLanguage("ru")
        XCTAssertTrue(ConfigConfirmationGate.reviewSummaryBody(count: 2).contains("2 изменения"))
        XCTAssertTrue(ConfigConfirmationGate.reviewSummaryBody(count: 5).contains("5 изменений"))
    }

    func testToolDescriptionFallbacksAreLocalized() {
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: "").toolDescription, "Comando de shell")
        XCTAssertEqual(AssistantBlock(kind: .fileReadTool(path: ""), content: "").toolDescription, "Leer archivo")
    }

    func testToolLabelsPreserveArgumentsAndCapturedContentBoundaries() {
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: "  "), content: "$ ignored").toolDescription, "  ")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: "$ ls\nnext").toolDescription, "ls")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: "$ ls\r\nnext").toolDescription, "ls\r\nnext")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: "$ ").toolDescription, "")
        XCTAssertEqual(AssistantBlock(kind: .shellTool(command: ""), content: " $ ls").toolDescription, "Comando de shell")
        XCTAssertEqual(AssistantBlock(kind: .browserTool(action: ""), content: "Browser: open\nnext").toolDescription, "open")
        XCTAssertEqual(AssistantBlock(kind: .browserTool(action: ""), content: "browser: open").toolDescription, "Acción del navegador")
    }

    func testFileToolLabelsUseFinalComponentAndCurrentLanguage() {
        let extensionless = AssistantBlock(kind: .fileReadTool(path: "/tmp/dot.dir/noext"), content: "")
        XCTAssertEqual(extensionless.toolDescription, "Leer archivo")
        XCTAssertEqual(AssistantBlock(kind: .fileWriteTool(path: "/var/senko/work/a.md/"), content: "").toolDescription, "a.md")
        XCTAssertEqual(AssistantBlock(kind: .fileEditTool(path: "a/b.c/."), content: "").toolDescription, ".")
        XCTAssertEqual(AssistantBlock(kind: .readImageTool(path: "/tmp/a%2Fb.txt"), content: "").toolDescription, "a%2Fb.txt")
        Bundle.setLanguage("en")
        XCTAssertEqual(extensionless.toolDescription, "Read file")
        Bundle.setLanguage("es")
        XCTAssertEqual(extensionless.toolDescription, "Leer archivo")
    }

    func testPlainLiteralFollowsInAppEnglishOverSpanishLike() {
        Bundle.setLanguage("en")
        XCTAssertEqual(AppLocalized("Read File"), "Read File")
    }

    func testValueEqualToKeyDoesNotFallBackToSystem() {
        // de "Shell" == key; must stay "Shell", never the system translation.
        Bundle.setLanguage("de")
        XCTAssertEqual(AppLocalized("Shell"), "Shell")
        Bundle.setLanguage("ja")
        XCTAssertEqual(AppLocalized("Shell"), "シェル")
    }

    func testInterpolatedLiteralUsesInAppCatalogValue() {
        let x = "x"
        XCTAssertEqual(AppLocalized("Senko: \(x)"), "Senko: x")
        Bundle.setLanguage("de")
        XCTAssertEqual(AppLocalized("\(5) tasks"), "5 Aufgaben")
        Bundle.setLanguage("ru")
        XCTAssertEqual(AppLocalized("\(5) tasks"), "5 задач")
        XCTAssertEqual(AppLocalized("\(2) tasks"), "2 задачи")
    }

    func testMissingKeyReturnsKeyWithoutCrash() {
        XCTAssertEqual(AppLocalized("zz-not-in-catalog-\(7)"), "zz-not-in-catalog-7")
        XCTAssertEqual(AppLocalized(LocalizedStringResource("zz-missing-resource")), "zz-missing-resource")
    }

    func testVoiceErrorsFollowLanguageChangesWithinTheApp() {
        let noAudio = VoiceProviderError.noAudioData
        let missingModel = VoiceProviderError.httpError(404, nil)
        let languages = [
            ("es", "No se devolvió ningún audio.", "La solicitud falló (HTTP 404): revisa la Base URL del proveedor y el nombre del modelo"),
            ("en", "No audio was returned.", "Request failed (HTTP 404) — check the provider's Base URL and model name"),
            ("ja", "音声が返されませんでした。", "リクエスト失敗（HTTP 404）— プロバイダーのベース URL とモデル名を確認してください"),
            ("es", "No se devolvió ningún audio.", "La solicitud falló (HTTP 404): revisa la Base URL del proveedor y el nombre del modelo"),
        ]
        for (language, audio, model) in languages {
            Bundle.setLanguage(language)
            XCTAssertEqual(noAudio.errorDescription, audio)
            XCTAssertEqual(noAudio.localizedDescription, audio)
            XCTAssertEqual(missingModel.errorDescription, model)
            XCTAssertEqual(missingModel.localizedDescription, model)
            XCTAssertEqual(VoiceProviderError.httpError(500, Data("backend detail".utf8)).errorDescription,
                           "Request failed (HTTP 500): backend detail", "provider diagnostics remain unchanged")
            XCTAssertEqual(VoiceProviderError.parseError("raw error 🙂").errorDescription, "raw error 🙂")
        }
    }

    func testVoiceErrorsReturnToSystemLanguageAfterAnOverride() {
        Bundle.setLanguage(nil)
        let systemAudio = VoiceProviderError.noAudioData.localizedDescription
        let systemModel = VoiceProviderError.httpError(404, nil).localizedDescription
        Bundle.setLanguage("ja")
        XCTAssertEqual(VoiceProviderError.noAudioData.localizedDescription, "音声が返されませんでした。")
        Bundle.setLanguage(nil)
        XCTAssertEqual(VoiceProviderError.noAudioData.localizedDescription, systemAudio)
        XCTAssertEqual(VoiceProviderError.httpError(404, nil).localizedDescription, systemModel)
        Bundle.setLanguage("zz-unavailable")
        XCTAssertEqual(VoiceProviderError.noAudioData.localizedDescription, systemAudio)
    }

    func testResourceOverloadFollowsInAppLanguageAndKeyEqualValue() {
        Bundle.setLanguage("de")
        XCTAssertEqual(AppLocalized(LocalizedStringResource("Shell")), "Shell")
        Bundle.setLanguage("ja")
        XCTAssertEqual(AppLocalized(LocalizedStringResource("Task")), "タスク")
    }

    func testAppBundleLocaleKeepsRegion() {
        Bundle.setLanguage("de")
        XCTAssertEqual(AppBundle.locale.language.languageCode?.identifier, "de")
        XCTAssertEqual(AppBundle.locale.region, Locale.current.region)
    }

    func testSuggestionStringsAreTranslatedInEveryLocale() {
        let name = "x"
        let count = 3
        let english: [String: String] = [
            "tomorrow body": "3 things on tomorrow. Want a brief?",
            "routine body": "You often ask for “x”. Want it done for you?",
            "pick-up body": "Pick up where you left off?",
            "try body": "Want to try “x”?",
            "stop": "Stop these",
            "tag": "Proactive",
        ]
        for code in ["de", "es", "fr", "ja", "ko", "ru", "zh-Hans", "zh-Hant",
                     "fil", "hi", "id", "ms", "pl", "pt-BR", "ro", "th", "tr", "uk", "it", "vi", "nl", "ar"] {
            Bundle.setLanguage(code)
            let actual: [String: String] = [
                "tomorrow body": AppLocalized("\(count) things on tomorrow. Want a brief?"),
                "routine body": AppLocalized("You often ask for “\(name)”. Want it done for you?"),
                "pick-up body": AppLocalized("Pick up where you left off?"),
                "try body": AppLocalized("Want to try “\(name)”?"),
                "stop": AppLocalized("Stop these"),
                "tag": AppLocalized("Proactive"),
            ]
            for (label, value) in actual {
                XCTAssertNotEqual(value, english[label], "\(label) untranslated in \(code)")
            }
        }
    }

    func testIntentFallbackStringsAreLocalized() {
        XCTAssertEqual(SendPromptIntent.noResponseText, "Sin respuesta.")
        XCTAssertEqual(AppLocalized(LocalizedStringResource("Task")), "Tarea")
    }
}

private extension String {
}

/// App-group language hand-off used by the Live Activity widget extension.
final class WidgetLanguageTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "WidgetLanguageTests.\(UUID().uuidString)"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testStoreAndReadBack() {
        XCTAssertNil(SharedLanguage.storedCode(defaults: defaults))
        SharedLanguage.store("de", defaults: defaults)
        XCTAssertEqual(SharedLanguage.storedCode(defaults: defaults), "de")
        SharedLanguage.store(nil, defaults: defaults)
        XCTAssertNil(SharedLanguage.storedCode(defaults: defaults))
        SharedLanguage.store("", defaults: defaults)
        XCTAssertNil(SharedLanguage.storedCode(defaults: defaults))
    }

    func testResolverUsesStoredLanguageBundle() {
        let bundle = SharedLanguage.bundle(for: "es", in: Bundle.main)
        XCTAssertEqual(SharedLanguage.localized("Open Senko", bundle: bundle), "Abrir Senko")
        XCTAssertEqual(SharedLanguage.localized("Pause spoken reply", bundle: SharedLanguage.bundle(for: "ja", in: Bundle.main)),
                       "音声での返信を一時停止")
    }

    func testResolverFallsBackToSystemBundleWhenNoOverrideOrUnknownCode() {
        XCTAssertEqual(SharedLanguage.bundle(for: nil, in: Bundle.main), Bundle.main)
        XCTAssertEqual(SharedLanguage.bundle(for: "", in: Bundle.main), Bundle.main)
        XCTAssertEqual(SharedLanguage.bundle(for: "xx", in: Bundle.main), Bundle.main)
    }

    func testPluralResolvesPerLanguage() {
        let ru = SharedLanguage.bundle(for: "ru", in: Bundle.main)
        XCTAssertEqual(SharedLanguage.localized("\(1) tasks", bundle: ru), "1 задача")
        XCTAssertEqual(SharedLanguage.localized("\(3) tasks", bundle: ru), "3 задачи")
        XCTAssertEqual(SharedLanguage.localized("\(5) tasks", bundle: ru), "5 задач")
    }

    func testSetLanguageMirrorsToSharedSuite() {
        Bundle.setLanguage("fr")
        XCTAssertEqual(SharedLanguage.storedCode(), "fr")
        Bundle.setLanguage(nil)
        XCTAssertNil(SharedLanguage.storedCode())
    }
}
