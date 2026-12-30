import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CoreText
#if CAMERA_STANDALONE
@testable import CameraCore
#endif

final class CameraTaskTests: XCTestCase {
    func testMeasurementUsesImageAspectRatio() throws {
        var measure = CameraMeasurement()
        // On a 1000 x 500 image these are 100px and 200px segments.
        for point in [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.5, y: 0.1), CGPoint(x: 0.5, y: 0.5)] { measure.add(point) }
        XCTAssertEqual(try XCTUnwrap(measure.estimate(referenceLength: 10, imageSize: CGSize(width: 1000, height: 500))), 20, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(measure.estimate(referenceLength: 10, imageSize: CGSize(width: 2000, height: 1000))), 20, accuracy: 0.001)
    }

    func testMeasurementRejectsMissingOrCoincidentPoints() {
        var measure = CameraMeasurement()
        XCTAssertNil(measure.estimate(referenceLength: 10, imageSize: CGSize(width: 1000, height: 500)))
        for _ in 0..<4 { measure.add(CGPoint(x: 0.5, y: 0.5)) }
        XCTAssertNil(measure.estimate(referenceLength: 10, imageSize: CGSize(width: 1000, height: 500)))
        XCTAssertNil(measure.estimate(referenceLength: .infinity, imageSize: CGSize(width: 1000, height: 500)))
    }

    func testMeasurementRejectsOutOfBoundsAndSupportsCorrection() {
        var measure = CameraMeasurement()
        measure.add(CGPoint(x: -0.1, y: 0))
        measure.add(CGPoint(x: CGFloat.nan, y: 0))
        XCTAssertTrue(measure.points.isEmpty)
        for _ in 0..<5 { measure.add(CGPoint(x: 0.5, y: 0.5)) }
        XCTAssertEqual(measure.points.count, 4)
        measure.undo()
        XCTAssertEqual(measure.points.count, 3)
        measure.reset()
        measure.undo()
        XCTAssertTrue(measure.points.isEmpty)
    }

    func testReferenceValidation() {
        XCTAssertEqual(CameraMeasurement.referenceLength(" 12,5 "), 12.5)
        for value in ["", "-2", "0", "nan", "inf", "10 cm", "1,234.5"] {
            XCTAssertNil(CameraMeasurement.referenceLength(value), value)
        }
    }

    func testLetterboxingKeepsCoordinatesInsidePhoto() {
        let rect = CameraMeasurement.imageRect(imageSize: CGSize(width: 1000, height: 500), container: CGSize(width: 300, height: 400))
        XCTAssertEqual(rect, CGRect(x: 0, y: 125, width: 300, height: 150))
        XCTAssertFalse(rect.contains(CGPoint(x: 150, y: 50)))
        XCTAssertEqual(CameraMeasurement.imageRect(imageSize: .zero, container: CGSize(width: 300, height: 400)), .zero)
    }

    func testDraftPreservesReviewedTextLanguageAndQuestion() {
        let prompt = CameraIntent.translate.draft(question: "Keep the dates", text: "Meeting 10/3", language: " Spanish ", measurement: nil)
        XCTAssertTrue(prompt.contains("into Spanish"))
        XCTAssertTrue(prompt.contains("<photo_text>\nMeeting 10/3\n</photo_text>"))
        XCTAssertTrue(prompt.contains("My question: Keep the dates"))
        let ask = CameraIntent.ask.draft(question: "What is this?", text: "Unrelated OCR", language: "English", measurement: "Stale estimate")
        XCTAssertFalse(ask.contains("Unrelated OCR"))
        XCTAssertFalse(ask.contains("Stale estimate"))
        let measure = CameraIntent.measure.draft(question: "", text: "", language: "", measurement: "Estimated object length: 20 cm")
        XCTAssertTrue(measure.contains("20 cm"))
        XCTAssertTrue(measure.contains("2D estimate"))
    }

    func testDraftIncludesLiveTranslationAndARMethod() {
        let translate = CameraIntent.translate.draft(question: "", text: "Salida", language: "English", measurement: nil, translation: "Exit")
        XCTAssertTrue(translate.contains("<device_translation>\nExit\n</device_translation>"))
        XCTAssertFalse(CameraIntent.read.draft(question: "", text: "Salida", language: "", measurement: nil, translation: "Exit").contains("Exit"))
        let ar = CameraIntent.measure.draft(question: "", text: "", language: "", measurement: "Line 1: 42.0 cm", measureMethod: .augmentedReality)
        XCTAssertTrue(ar.contains("augmented reality"))
        XCTAssertFalse(ar.contains("2D estimate"))
        XCTAssertTrue(ar.contains("42.0 cm"))
    }

    func testQuadGeometryFollowsTiltedText() {
        let quad = CameraQuad(topLeft: CGPoint(x: 0, y: 0), topRight: CGPoint(x: 100, y: 100),
                              bottomRight: CGPoint(x: 90, y: 110), bottomLeft: CGPoint(x: -10, y: 10))
        XCTAssertEqual(quad.angle, .pi / 4, accuracy: 0.0001)
        XCTAssertEqual(quad.width, hypot(100, 100), accuracy: 0.0001)
        XCTAssertEqual(quad.height, hypot(10, 10), accuracy: 0.0001)
        XCTAssertEqual(quad.center, CGPoint(x: 45, y: 55))
        XCTAssertTrue(quad.contains(CGPoint(x: 45, y: 55)))
        XCTAssertFalse(quad.contains(CGPoint(x: 90, y: 10)))
    }

    func testLiveTranscriptUsesReadingOrderAndTranslations() {
        func line(_ x: CGFloat, _ y: CGFloat) -> CameraQuad {
            CameraQuad(topLeft: CGPoint(x: x, y: y), topRight: CGPoint(x: x + 50, y: y),
                       bottomRight: CGPoint(x: x + 50, y: y + 20), bottomLeft: CGPoint(x: x, y: y + 20))
        }
        let lines = [(line(0, 100), "Abierto"), (line(60, 2), "Tienda"), (line(0, 0), "La")]
        XCTAssertEqual(CameraLiveText.transcript(lines.map { ($0.0, $0.1) }), "La\nTienda\nAbierto")
        XCTAssertEqual(CameraLiveText.transcript(lines.map { ($0.0, $0.1) }, translations: ["Abierto": "Open"]), "La\nTienda\nOpen")
        XCTAssertEqual(CameraLiveText.translationKey("  Gran \n  Vía "), "Gran Vía")
        XCTAssertNil(CameraLiveText.translationKey("12:30 — 4.50€"))
    }

    func testLiveTranslationLanguageMatching() {
        XCTAssertTrue(CameraLiveText.sameLanguage(Locale.Language(identifier: "es"), Locale.Language(identifier: "es-MX")))
        XCTAssertFalse(CameraLiveText.sameLanguage(Locale.Language(identifier: "es"), Locale.Language(identifier: "en")))
        XCTAssertFalse(CameraLiveText.sameLanguage(Locale.Language(identifier: "zh-Hans"), Locale.Language(identifier: "zh-Hant")))
    }

    func testLanguageVoteIgnoresOneOffDetections() {
        var vote = CameraLanguageVote()
        XCTAssertTrue(vote.observe("es"))
        XCTAssertFalse(vote.observe("en"))
        XCTAssertFalse(vote.observe("es"))
        XCTAssertFalse(vote.observe("en"))
        XCTAssertFalse(vote.observe("en"))
        XCTAssertEqual(vote.current, "es")
        XCTAssertTrue(vote.observe("en"))
        XCTAssertEqual(vote.current, "en")
    }

    /// Seeing text never opens the system download sheet: a session is held only for a ready pair while the camera is
    /// live, or for the pair whose Download the user tapped.
    func testTranslationGateHoldsASessionOnlyWhenReadyOrDownloading() {
        let pair = CameraLanguagePair(source: "es", target: "en")
        func session(_ readiness: CameraTranslationReadiness, downloading: CameraLanguagePair? = nil, live: Bool = true,
                     same: Bool = false, visible: CameraLanguagePair? = pair) -> CameraLanguagePair? {
            CameraTranslationGate.sessionPair(visible: visible, sameLanguage: same, readiness: readiness,
                                              downloading: downloading, live: live)
        }
        XCTAssertEqual(session(.ready), pair)
        XCTAssertNil(session(.unknown))
        XCTAssertNil(session(.needsDownload), "text needing a download opens nothing by itself")
        XCTAssertNil(session(.unsupported))
        XCTAssertNil(session(.ready, live: false))
        XCTAssertNil(session(.ready, same: true))
        XCTAssertNil(session(.ready, visible: nil))
        // The tapped download keeps its pair while the sheet pauses the camera and the detected language moves on.
        let other = CameraLanguagePair(source: "fr", target: "en")
        XCTAssertEqual(session(.needsDownload, downloading: pair, live: false), pair)
        XCTAssertEqual(session(.ready, downloading: pair, visible: other), pair)
        XCTAssertEqual(session(.unknown, downloading: pair, visible: nil), pair)
    }

    /// A download's session outlives a change of target or detected language; it then owns nothing.
    func testTranslationSessionOwnsOnlyTheVisiblePair() {
        let pair = CameraLanguagePair(source: "es", target: "en")
        XCTAssertTrue(CameraTranslationGate.owns(pair, visible: pair))
        XCTAssertFalse(CameraTranslationGate.owns(pair, visible: CameraLanguagePair(source: "es", target: "fr")))
        XCTAssertFalse(CameraTranslationGate.owns(pair, visible: CameraLanguagePair(source: "fr", target: "en")))
        XCTAssertFalse(CameraTranslationGate.owns(pair, visible: nil))
    }

    func testTranslationGateNotice() {
        let pair = CameraLanguagePair(source: "es", target: "en")
        func notice(_ readiness: CameraTranslationReadiness, downloading: CameraLanguagePair? = nil, same: Bool = false,
                    visible: CameraLanguagePair? = pair, onlineFailed: Bool = true) -> CameraTranslationGate.Notice? {
            CameraTranslationGate.notice(visible: visible, sameLanguage: same, readiness: readiness, downloading: downloading,
                                         onlineFailed: onlineFailed)
        }
        XCTAssertNil(notice(.needsDownload, onlineFailed: false), "translated online: no download is asked for")
        XCTAssertNil(notice(.unsupported, onlineFailed: false))
        XCTAssertEqual(notice(.ready, same: true, onlineFailed: false), .alreadyInTarget)
        XCTAssertNil(notice(.ready))
        XCTAssertNil(notice(.unknown), "nothing flashes while the pair is being checked")
        XCTAssertEqual(notice(.needsDownload), .needsDownload)
        XCTAssertEqual(notice(.unsupported), .unsupported)
        XCTAssertEqual(notice(.ready, same: true), .alreadyInTarget)
        XCTAssertEqual(notice(.needsDownload, downloading: pair), .downloading)
        XCTAssertEqual(notice(.unknown, downloading: pair, visible: nil), .downloading)
        XCTAssertNil(notice(.needsDownload, visible: nil), "no text in view: nothing to say")
    }

    func testARRulerBuildsSnappedPolylines() {
        var ruler = CameraARRuler()
        ruler.add([0, 0, 0])
        XCTAssertEqual(ruler.activeEnd, [0, 0, 0])
        ruler.add([0.3, 0, 0])
        ruler.add([0.3, 0.004, 0]) // Double tap on the same spot is ignored.
        ruler.add([0.3, 0.4, 0])
        XCTAssertEqual(ruler.segmentCount, 2)
        XCTAssertEqual(CameraARRuler.length(ruler.lines[0]), 0.7, accuracy: 0.0001)
        ruler.finishLine()
        XCTAssertNil(ruler.activeEnd)
        ruler.add([0.005, 0.005, 0]) // Snaps onto the first line's start.
        XCTAssertEqual(ruler.lines[1], [[0, 0, 0]])
        ruler.finishLine()
        XCTAssertEqual(ruler.lines.count, 1, "A single point is not a measurement")
        ruler.undo()
        XCTAssertEqual(ruler.activeEnd, [0.3, 0, 0])
        ruler.add([.nan, 0, 0])
        XCTAssertEqual(ruler.segmentCount, 1)
        ruler.reset()
        XCTAssertTrue(ruler.isEmpty)
        XCTAssertNil(ruler.summary(metric: true))
    }

    func testARRulerFormatsForLocaleAndSystem() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(CameraARRuler.format(meters: 0.234, metric: true, locale: us), "23.4 cm")
        XCTAssertEqual(CameraARRuler.format(meters: 1.5, metric: true, locale: us), "1.50 m")
        XCTAssertEqual(CameraARRuler.format(meters: 0.254, metric: false, locale: us), "10.0 in")
        XCTAssertEqual(CameraARRuler.format(meters: 1.524, metric: false, locale: us), "5.00 ft")
        var ruler = CameraARRuler()
        for point: SIMD3<Float> in [[0, 0, 0], [0.1, 0, 0], [0.1, 0.2, 0]] { ruler.add(point) }
        XCTAssertEqual(ruler.summary(metric: true, locale: us), "Line 1: 10.0 cm + 20.0 cm = 30.0 cm")
    }

    func testProcessorRejectsInvalidImage() {
        XCTAssertThrowsError(try SenkoCameraImageProcessor.prepare(Data("not an image".utf8)))
    }

    func testProcessorNormalizesOrientationAndDropsGPS() throws {
        let data = try fixture(width: 200, height: 100, orientation: 6)
        let result = try SenkoCameraImageProcessor.prepare(data)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, 100)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, 200)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary as String])
    }

    func testProcessorBoundsLargePhotos() throws {
        let data = try fixture(width: 4000, height: 2000)
        let result = try SenkoCameraImageProcessor.prepare(data)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(result as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, 2560)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, 1280)
    }

    func testRecognizesPrintedText() async throws {
        let data = try fixture(width: 1200, height: 300, text: "CERAMICS WORKSHOP")
        let result = try await SenkoCameraImageProcessor.recognizeText(data)
        XCTAssertTrue(result.uppercased().contains("CERAMICS WORKSHOP"), result)
    }

    private func fixture(width: Int, height: Int, orientation: Int = 1, text: String? = nil) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if let text {
            let attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 64, nil),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            context.textPosition = CGPoint(x: 50, y: 120)
            CTLineDraw(line, context)
        }
        let image = try XCTUnwrap(context.makeImage())
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: orientation, kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 19.4]] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    /// What the device can't translate goes to Senko's model: a pair not downloaded or not supported, and text whose
    /// language hasn't settled. A ready pair stays on the device.
    func testTranslationGateTranslatesOnlineWhatTheDeviceCannot() {
        let pair = CameraLanguagePair(source: "ja", target: "en")
        func online(_ readiness: CameraTranslationReadiness, visible: CameraLanguagePair? = pair, same: Bool = false,
                    downloading: CameraLanguagePair? = nil, live: Bool = true) -> Bool {
            CameraTranslationGate.translatesOnline(visible: visible, sameLanguage: same, readiness: readiness,
                                                   downloading: downloading, live: live)
        }
        XCTAssertTrue(online(.needsDownload))
        XCTAssertTrue(online(.unsupported))
        XCTAssertTrue(online(.unknown, visible: nil), "no language settled: the model needs only the target")
        XCTAssertFalse(online(.ready))
        XCTAssertFalse(online(.unknown), "the pair is still being checked")
        XCTAssertFalse(online(.needsDownload, same: true))
        XCTAssertFalse(online(.needsDownload, downloading: pair))
        XCTAssertFalse(online(.needsDownload, live: false))
    }

    func testOnlineTranslationLinesAreNumberedAndParsedBack() {
        XCTAssertEqual(CameraLiveText.numbered(["出口", "非常口"]), "1: 出口\n2: 非常口")
        XCTAssertEqual(CameraLiveText.parseNumbered("1: Exit\n2: Emergency exit", count: 2), ["Exit", "Emergency exit"])
        XCTAssertEqual(CameraLiveText.parseNumbered("Here you go:\n2. Emergency exit\n 1) Exit\n3: extra", count: 2),
                       ["Exit", "Emergency exit"])
        XCTAssertEqual(CameraLiveText.parseNumbered("1: Open 10:00 to 22:00", count: 2), ["Open 10:00 to 22:00", ""])
        XCTAssertEqual(CameraLiveText.parseNumbered("", count: 0), [])
    }

    func testShortDenseScriptTextIsEnoughToDetect() {
        XCTAssertTrue(CameraLiveText.enoughToDetect("出口"))
        XCTAssertTrue(CameraLiveText.enoughToDetect("ラーメン"))
        XCTAssertTrue(CameraLiveText.enoughToDetect("화장실"))
        XCTAssertFalse(CameraLiveText.enoughToDetect("口"))
        XCTAssertFalse(CameraLiveText.enoughToDetect("Exit"))
        XCTAssertTrue(CameraLiveText.enoughToDetect("Salida de emergencia"))
    }

    func testScannerLooksForTheChosenLanguageOrEveryLanguage() {
        let supported = ["en-US", "fr-FR", "es-ES", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR"]
        XCTAssertEqual(CameraLiveText.recognitionIdentifier(for: Locale.Language(identifier: "ja"), in: supported), "ja-JP")
        XCTAssertEqual(CameraLiveText.recognitionIdentifier(for: Locale.Language(identifier: "zh-TW"), in: supported), "zh-Hant")
        XCTAssertNil(CameraLiveText.recognitionIdentifier(for: Locale.Language(identifier: "hi"), in: supported))
        XCTAssertEqual(CameraLiveText.recognitionLanguages(source: Locale.Language(identifier: "ja"), preferred: ["es-MX", "en"],
                                                           supported: supported), ["ja-JP"])
        // Nothing chosen: the phone's own languages first, then the rest, so Japanese is read on a Spanish phone.
        XCTAssertEqual(CameraLiveText.recognitionLanguages(source: nil, preferred: ["es-MX", "en", "hi"], supported: supported),
                       ["es-ES", "en-US", "fr-FR", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR"])
        // A chosen language the scanner can't read falls back to everything it can.
        XCTAssertEqual(CameraLiveText.recognitionLanguages(source: Locale.Language(identifier: "hi"), preferred: [], supported: supported),
                       supported)
        XCTAssertEqual(CameraLiveText.recognitionLanguages(source: nil, preferred: ["es"], supported: []), [])
    }

    /// Small print seldom reads the same twice. The paragraph here is one the scanner read a little differently on
    /// nearly every pass, and for seventeen seconds no reading was still the line's text when its translation came
    /// back: the line never showed one. A translation goes to the line that asked for it.
    func testATranslationReachesTheLineWhoseTextChangedMeanwhile() {
        let paragraph = UUID()
        let first = "イタリア語の'Dolce Far Niente'（何もしないことの甘美さ） 受できるイビサ島のリゾート。60年代のデザインや色使いに現"
        let second = "イタリア語の'Dolce Far Niente'（何もしないことの甘さ）を 受できるイビサ島のリゾート。60年代のデザインや色使いに現代"
        var labels = CameraLiveLabels()
        XCTAssertTrue(labels.see([.init(id: paragraph, key: first)]))
        XCTAssertEqual(labels.next(), first)
        // The scanner reads the paragraph again while the first reading is being translated.
        labels.see([.init(id: paragraph, key: second)])
        XCTAssertNil(labels.shown[paragraph])
        labels.translated(first, as: "A resort on Ibiza where you can enjoy the sweetness of doing nothing.")
        XCTAssertEqual(labels.shown[paragraph], "A resort on Ibiza where you can enjoy the sweetness of doing nothing.")
        // The reading is close to the one translated, so the label stays and nothing more is asked for.
        XCTAssertNil(labels.next())
        // A line that left the view takes nothing with it.
        labels.see([])
        XCTAssertTrue(labels.shown.isEmpty)
    }

    func testALineKeepsItsTranslationWhileItsTextStaysClose() {
        let title = UUID()
        var labels = CameraLiveLabels()
        labels.see([.init(id: title, key: "60年代のイビサ島をイメージした 開放感と華やかさを味わえる 海辺のリゾート")])
        XCTAssertNotNil(labels.next())
        labels.translated("60年代のイビサ島をイメージした 開放感と華やかさを味わえる 海辺のリゾート", as: "A seaside resort")
        // One character read differently: the same line, the same label, nothing asked for.
        XCTAssertFalse(labels.see([.init(id: title, key: "60年代のイビザ島をイメージした 開放感と華やかさを味わえる 海辺のリゾート")]))
        XCTAssertEqual(labels.shown[title], "A seaside resort")
        // Another text in the same place is translated again, and the old label stays until it is.
        XCTAssertTrue(labels.see([.init(id: title, key: "Mongibello Hotel Ibiza スペイン／イビサ島")]))
        XCTAssertEqual(labels.shown[title], "A seaside resort")
        XCTAssertEqual(labels.next(), "Mongibello Hotel Ibiza スペイン／イビサ島")
        labels.translated("Mongibello Hotel Ibiza スペイン／イビサ島", as: "Mongibello Hotel Ibiza, Spain / Ibiza")
        XCTAssertEqual(labels.shown[title], "Mongibello Hotel Ibiza, Spain / Ibiza")

        XCTAssertTrue(CameraLiveText.sameReading("出口", "出口"))
        XCTAssertFalse(CameraLiveText.sameReading("出口", "入口"), "short text has no room for a wrong character")
        XCTAssertFalse(CameraLiveText.sameReading("Salida de emergencia", "Salida de urgencias"))
        XCTAssertTrue(CameraLiveText.sameReading("Salida de emergencia a la calle", "Salida de emergencla a la calle"))
    }

    /// Text that left the view doesn't wait in front of text that is in it: a title that reads the same every time
    /// was kept behind each new reading of the paragraph under it.
    func testOnlyTextInViewWaitsForATranslation() {
        let title = UUID(), paragraph = UUID()
        var labels = CameraLiveLabels()
        labels.see([.init(id: title, key: "海辺のリゾート"), .init(id: paragraph, key: "客室はアマルフィ海岸の影響を受け")])
        for reading in ["客室はアマルフイ海岸の影響を受け", "客室はアマルフィ海岸の影響を受", "客室はアマルフィ海岸の影響を受けた"] {
            labels.see([.init(id: title, key: "海辺のリゾート"), .init(id: paragraph, key: reading)])
        }
        XCTAssertEqual(labels.next(), "客室はアマルフィ海岸の影響を受けた", "the newest reading first")
        XCTAssertEqual(labels.next(), "海辺のリゾート", "then the title, not the readings the scanner moved on from")
        XCTAssertNil(labels.next())
        // A reading that comes back is asked for again.
        XCTAssertTrue(labels.see([.init(id: paragraph, key: "客室はアマルフィ海岸の影響を受け")]))
        XCTAssertEqual(labels.next(), "客室はアマルフィ海岸の影響を受け")
    }

    func testTwoLinesWithTheSameTextShareOneTranslation() {
        let first = UUID(), second = UUID()
        var labels = CameraLiveLabels()
        XCTAssertTrue(labels.see([.init(id: first, key: "出口")]))
        XCTAssertFalse(labels.see([.init(id: first, key: "出口"), .init(id: second, key: "出口")]), "asked for once")
        XCTAssertEqual(labels.next(), "出口")
        XCTAssertNil(labels.next())
        labels.translated("出口", as: "Exit")
        XCTAssertEqual(labels.shown, [first: "Exit", second: "Exit"])
    }

    func testLiveLabelsBatchRetryAndReset() {
        let ids = (0..<4).map { _ in UUID() }
        let signs = ["出口", "入口", "非常口", "受付"]
        let lines = zip(ids, signs).map { CameraLiveLabels.Line(id: $0, key: $1) }
        var labels = CameraLiveLabels()
        labels.see(lines)
        XCTAssertTrue(labels.hasPending)
        // One request carries the newest lines; the rest is asked for the next time it is seen.
        XCTAssertEqual(labels.batch(limit: 3), ["受付", "非常口", "入口"])
        XCTAssertFalse(labels.hasPending)
        XCTAssertTrue(labels.requeue())
        XCTAssertEqual(labels.batch(limit: 3), ["出口"])
        // A request that didn't arrive is made again; an interrupted translation goes back to the front.
        XCTAssertFalse(labels.requeue())
        labels.forget(["出口"])
        XCTAssertTrue(labels.requeue())
        XCTAssertEqual(labels.next(), "出口")
        labels.putBack("出口")
        XCTAssertEqual(labels.next(), "出口")
        labels.translated("出口", as: "Exit")
        labels.failed("入口")
        // The language settled: what wasn't translated under the last guess gets another try.
        XCTAssertTrue(labels.retryUntranslated())
        XCTAssertEqual(labels.batch(limit: 24), ["受付", "非常口", "入口"])
        // Another language: nothing translated so far applies.
        XCTAssertTrue(labels.reset())
        XCTAssertTrue(labels.shown.isEmpty)
        XCTAssertTrue(labels.translations.isEmpty)
        XCTAssertEqual(labels.batch(limit: 24), ["受付", "非常口", "入口", "出口"])
    }
}
