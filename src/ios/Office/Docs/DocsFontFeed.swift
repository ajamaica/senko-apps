import CoreText
import Foundation

/// The host's font files for WordCraft (`WD_ADD_FONT`, design §7.2). WordCraft shapes and draws
/// text itself, so it needs font files; with Senko's patch it never scans a font folder on iOS.
/// `DocsEngine` runs `feed` once per process on its queue, before the first document.
///
/// Everything readable is too much on iOS: the iOS 27 simulator's /System/Library/Fonts holds
/// 263 files and 397 MB (139 MB of them color emoji), plus 61 MB of PingFang, over the core's
/// 192 MiB for added fonts and far more memory than a document needs (the core keeps every byte
/// it is given). So the feed is a documented subset, found through Core Text's font URLs:
/// 1. `documentFamilies`: the families WordCraft resolves Word, Pages and Google Docs fonts to
///    (its metric-compatible substitutes: Carlito for Calibri, Times New Roman, Arial, Courier
///    New, Helvetica Neue…), every face Core Text has of each. They cover Latin, Greek and
///    Cyrillic.
/// 2. For each script of Senko's languages (`scriptSamples`) the first font in Core Text's
///    cascade list for that language that has every glyph of the sample, unless a document
///    family already has them: Thai, and the CJK scripts of the user's preferred languages only
///    (`startupSamples`, D2 gate a). They load in the order of the user's preferred languages
///    (`orderedSamples`). WordCraft picks among CJK faces by the text's language (Senko patch
///    0003, fed the user's languages through `WD_SET_LANGUAGES`), not by load order.
///    Every other script is fed on demand (`feedScripts`): after an open, `WD_FONT_NEEDS` names
///    the scripts the document's text needs that no loaded face covers, and the matching
///    `onDemandSamples` (CJK by the document's or the user's language) are fed then.
/// 3. Fonts registered for the process (fonts the app bundles and registers; none today).
/// Every file must pass `admits`: readable from the sandbox, not color emoji (WordCraft draws
/// outlines), and not empty or over the core's 64 MiB cap.
public enum DocsFontFeed {
    /// What one feed did: what it sent, what the core kept, how long it took and the memory it added.
    public struct Report: Sendable {
        /// Files sent to the core, and their bytes.
        public let files: Int
        public let bytes: Int
        /// Faces the core added, and the files that added at least one.
        public let faces: Int
        public let keptFiles: Int
        /// Candidates found, and the ones skipped with why (`unreadable`, or the core's code).
        public let candidates: Int
        public let skipped: [String]
        /// For each script sample, the file chosen for it ("" when a document family has it).
        public let scripts: [String]
        public let milliseconds: Double
        /// `phys_footprint` after minus before, in bytes.
        public let footprintDelta: Int64

        public var summary: String {
            "files \(files) (\(keptFiles) kept), bytes \(bytes) (\(String(format: "%.1f", Double(bytes) / 1_048_576)) MiB), faces \(faces), "
                + "candidates \(candidates), ms \(Int(milliseconds.rounded())), footprint +\(String(format: "%.1f", Double(footprintDelta) / 1_048_576)) MiB, "
                + "skipped [\(skipped.joined(separator: ", "))], scripts [\(scripts.joined(separator: ", "))]"
        }
    }

    public struct Sample: Sendable {
        public let script: String
        /// A BCP 47 language that writes in the script (for Core Text's cascade list).
        public let language: String
        public let text: String
    }

    /// The core's cap on one font file.
    public static let maxFileBytes = 64 << 20

    /// A document family the feed always looks for; the tests check text set in it uses it.
    public static let documentFontProbe = "Times New Roman"

    /// See the type's comment, step 1. The first ones are WordCraft's substitutes for Word's
    /// default and common fonts (fonts/src/word.rs), then Pages' and Google Docs' defaults.
    static let documentFamilies = [
        "Carlito", "Times New Roman", "Arial", "Courier New", "Helvetica Neue", "Helvetica", "Georgia",
        "Verdana", "Trebuchet MS", "Menlo", "Palatino", "Apple Symbols",
    ]

    /// One sample per script of Senko's 17 languages (Latin first; Greek too, as Word documents
    /// often hold it). Avoid ASCII punctuation: the tests match glyph runs to samples by text.
    public static let scriptSamples = [
        Sample(script: "Latin", language: "en", text: "Quick brown fox Zażółć ğüşı ăîșț ñç"),
        Sample(script: "Greek", language: "el", text: "Καλημέρα κόσμε"),
        Sample(script: "Cyrillic", language: "ru", text: "Привет мир"),
        Sample(script: "Thai", language: "th", text: "สวัสดีชาวโลก"),
        Sample(script: "Japanese", language: "ja", text: "こんにちは世界"),
        Sample(script: "Korean", language: "ko", text: "안녕하세요 세계"),
        Sample(script: "Simplified Chinese", language: "zh-Hans", text: "你好世界这是中文"),
        Sample(script: "Traditional Chinese", language: "zh-Hant", text: "你好世界這是繁體中文"),
    ]

    /// The CJK samples (fed at startup only for the user's preferred languages).
    static let cjkScripts: Set<String> = ["Japanese", "Korean", "Simplified Chinese", "Traditional Chinese"]

    /// Samples for scripts fed only when a document needs them, by ISO 15924 code (`WD_FONT_NEEDS`).
    /// `Hani` (Han without kana or hangul) is resolved by language (`samples(forScript:languages:)`).
    static let onDemandSamples: [String: Sample] = [
        "Jpan": scriptSamples[4], "Kore": scriptSamples[5], "Bopo": scriptSamples[7],
        "Grek": scriptSamples[1], "Cyrl": scriptSamples[2], "Thai": scriptSamples[3],
        "Arab": Sample(script: "Arabic", language: "ar", text: "مرحبا بالعالم"),
        "Hebr": Sample(script: "Hebrew", language: "he", text: "שלום עולם"),
        "Deva": Sample(script: "Devanagari", language: "hi", text: "नमस्ते दुनिया"),
        "Beng": Sample(script: "Bengali", language: "bn", text: "হ্যালো বিশ্ব"),
        "Taml": Sample(script: "Tamil", language: "ta", text: "வணக்கம் உலகம்"),
        "Telu": Sample(script: "Telugu", language: "te", text: "హలో ప్రపంచం"),
        "Knda": Sample(script: "Kannada", language: "kn", text: "ನಮಸ್ಕಾರ ಪ್ರಪಂಚ"),
        "Mlym": Sample(script: "Malayalam", language: "ml", text: "ഹലോ വേൾഡ്"),
        "Gujr": Sample(script: "Gujarati", language: "gu", text: "નમસ્તે વિશ્વ"),
        "Guru": Sample(script: "Gurmukhi", language: "pa", text: "ਸਤ ਸ੍ਰੀ ਅਕਾਲ"),
        "Orya": Sample(script: "Odia", language: "or", text: "ନମସ୍କାର"),
        "Sinh": Sample(script: "Sinhala", language: "si", text: "ආයුබෝවන්"),
        "Laoo": Sample(script: "Lao", language: "lo", text: "ສະບາຍດີ"),
        "Khmr": Sample(script: "Khmer", language: "km", text: "សួស្តី"),
        "Mymr": Sample(script: "Myanmar", language: "my", text: "မင်္ဂလာပါ"),
        "Tibt": Sample(script: "Tibetan", language: "bo", text: "བཀྲ་ཤིས་བདེ་ལེགས"),
        "Armn": Sample(script: "Armenian", language: "hy", text: "Բարեւ աշխարհ"),
        "Geor": Sample(script: "Georgian", language: "ka", text: "გამარჯობა"),
        "Ethi": Sample(script: "Ethiopic", language: "am", text: "ሰላም ልዑል"),
        "Syrc": Sample(script: "Syriac", language: "syr", text: "ܫܠܡܐ"),
        "Thaa": Sample(script: "Thaana", language: "dv", text: "ހެލޯ"),
    ]

    /// The samples to feed for one script code a document needs. `Hani` takes the CJK tradition of
    /// the first of `languages` (the document's run languages, then the user's) that names one, and
    /// Simplified Chinese when none does.
    static func samples(forScript code: String, languages: [String]) -> [Sample] {
        if code != "Hani" { return onDemandSamples[code].map { [$0] } ?? [] }
        return [languages.lazy.compactMap(cjkSample(for:)).first ?? scriptSamples[6]]
    }

    /// The CJK sample of a language (ja, ko, zh-Hans, zh-Hant, zh-TW…), or nil for a language not
    /// written with CJK.
    static func cjkSample(for language: String) -> Sample? {
        let locale = Locale(identifier: language)
        let code = locale.language.languageCode
        if code == .japanese { return scriptSamples[4] }
        if code == .korean { return scriptSamples[5] }
        if code == .chinese { return (locale.language.script ?? script(of: locale)) == .hanTraditional ? scriptSamples[7] : scriptSamples[6] }
        return nil
    }

    /// The samples fed at startup: every non-CJK script of Senko's languages, and the CJK ones of
    /// `preferred` only (D2 gate a: 123 MB of CJK fonts for every user cost too much memory).
    static func startupSamples(preferred: [String]) -> [Sample] {
        let wanted = Set(preferred.compactMap { cjkSample(for: $0)?.script })
        return orderedSamples(preferred: preferred).filter { !cjkScripts.contains($0.script) || wanted.contains($0.script) }
    }

    /// The files to feed, in order, with the file chosen for each script sample.
    static func choose() -> (files: [URL], scripts: [String]) {
        var files: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL?) {
            guard let url, url.isFileURL else { return }
            let file = URL(fileURLWithPath: url.standardizedFileURL.resolvingSymlinksInPath().path)
            guard admits(file), seen.insert(file.path).inserted else { return }
            files.append(file)
        }
        for family in documentFamilies {
            let wanted = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
            let faces = CTFontDescriptorCreateMatchingFontDescriptors(wanted, nil) as? [CTFontDescriptor] ?? []
            for face in faces { add(CTFontDescriptorCopyAttribute(face, kCTFontURLAttribute) as? URL) }
        }
        // The base the scripts fall back from: the probe family when present, else the system font.
        let base = CTFontCreateWithName(documentFontProbe as CFString, 12, nil)
        var scripts: [String] = []
        var chosen: [String: String] = [:]
        for sample in startupSamples(preferred: Locale.preferredLanguages) {
            let url = font(for: sample, base: base)
            chosen[sample.script] = url?.lastPathComponent ?? ""
            add(url)
        }
        for sample in scriptSamples {
            scripts.append("\(sample.script): \(chosen[sample.script] ?? "")")
        }
        let registered = CTFontManagerCopyRegisteredFontDescriptors(.process, true) as? [CTFontDescriptor] ?? []
        for face in registered { add(CTFontDescriptorCopyAttribute(face, kCTFontURLAttribute) as? URL) }
        return (files, scripts)
    }

    /// The files `feed` sends, in order.
    public static func candidates() -> [URL] { choose().files }

    /// Whether the feed may send `file`: a readable file of 1 byte to `maxFileBytes`, not color emoji.
    static func admits(_ file: URL) -> Bool {
        guard file.isFileURL, !file.lastPathComponent.localizedCaseInsensitiveContains("emoji"),
              FileManager.default.isReadableFile(atPath: file.path),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int else { return false }
        return (1...maxFileBytes).contains(size)
    }

    /// `scriptSamples` with the scripts of `preferred` (BCP 47 identifiers, most preferred first)
    /// moved to the front in that order; the rest keep Senko's order. A Chinese locale without a
    /// script is Traditional for TW, HK and MO and Simplified otherwise.
    static func orderedSamples(preferred: [String]) -> [Sample] {
        let preferred = preferred.map { Locale(identifier: $0) }
        func rank(_ sample: Sample) -> Int {
            let wanted = Locale(identifier: sample.language)
            let index = preferred.firstIndex {
                $0.language.languageCode == wanted.language.languageCode
                    && (wanted.language.script == nil || ($0.language.script ?? script(of: $0)) == wanted.language.script)
            }
            return index ?? preferred.count
        }
        return scriptSamples.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// A Chinese locale's script when it names only a region (zh-TW, zh-HK: Traditional).
    private static func script(of locale: Locale) -> Locale.Script? {
        guard locale.language.languageCode == .chinese else { return nil }
        switch locale.region?.identifier {
        case "TW", "HK", "MO": return .hanTraditional
        default: return .hanSimplified
        }
    }

    /// The file of the first font in Core Text's cascade for the sample's language that has all
    /// of its glyphs; nil when `base` has them already.
    private static func font(for sample: Sample, base: CTFont) -> URL? {
        let characters = Array(sample.text.replacingOccurrences(of: " ", with: "").utf16)
        if covers(base, characters) { return nil }
        let cascade = CTFontCopyDefaultCascadeListForLanguages(base, [sample.language] as CFArray) as? [CTFontDescriptor] ?? []
        for descriptor in cascade {
            let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
            if covers(font, characters) { return CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL }
        }
        let font = CTFontCreateForString(base, sample.text as CFString, CFRange(location: 0, length: (sample.text as NSString).length))
        return covers(font, characters) ? CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL : nil
    }

    private static func covers(_ font: CTFont, _ characters: [UniChar]) -> Bool {
        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
        return CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count)
    }

    /// Files already sent in this process (read and written on `DocsEngine.queue` only).
    nonisolated(unsafe) static var sentFiles = Set<String>()

    /// Reads each chosen file (skipping any the sandbox won't give) and hands it to `add`, which
    /// returns the faces the core added. Failures are recorded, never thrown: a document opens
    /// with whatever fonts made it. Runs on `DocsEngine.queue`.
    static func feed(add: (Data) throws -> Int) -> Report {
        let (files, scripts) = choose()
        return send(files, scripts: scripts, add: add)
    }

    /// Feeds the fonts for scripts a document needs (`WD_FONT_NEEDS`'s codes) that weren't fed
    /// yet: one file per script, chosen as at startup. `languages`: the document's run languages,
    /// then the user's. Runs on `DocsEngine.queue`.
    static func feedScripts(_ codes: [String], languages: [String], add: (Data) throws -> Int) -> Report {
        let base = CTFontCreateWithName(documentFontProbe as CFString, 12, nil)
        var files: [URL] = []
        var scripts: [String] = []
        for code in codes {
            for sample in samples(forScript: code, languages: languages) {
                let url = font(for: sample, base: base)
                scripts.append("\(code) \(sample.script): \(url?.lastPathComponent ?? "")")
                guard let url, url.isFileURL else { continue }
                let file = URL(fileURLWithPath: url.standardizedFileURL.resolvingSymlinksInPath().path)
                if admits(file), !files.contains(file) { files.append(file) }
            }
        }
        return send(files, scripts: scripts, add: add)
    }

    /// Sends `files` not sent before in this process.
    private static func send(_ files: [URL], scripts: [String], add: (Data) throws -> Int) -> Report {
        let before = footprint()
        let start = Date()
        let files = files.filter { !sentFiles.contains($0.path) }
        var sent = 0, bytes = 0, faces = 0, kept = 0
        var skipped: [String] = []
        for file in files {
            guard let data = try? Data(contentsOf: file, options: .alwaysMapped), !data.isEmpty else {
                skipped.append("\(file.lastPathComponent): unreadable")
                continue
            }
            do {
                let added = try add(data)
                sentFiles.insert(file.path)
                sent += 1
                bytes += data.count
                faces += added
                if added > 0 { kept += 1 }
            } catch let error as DocsEngine.BridgeError {
                skipped.append("\(file.lastPathComponent): \(error.code)")
            } catch {
                skipped.append("\(file.lastPathComponent): \(error)")
            }
        }
        let milliseconds = Date().timeIntervalSince(start) * 1000
        return Report(files: sent, bytes: bytes, faces: faces, keptFiles: kept, candidates: files.count, skipped: skipped,
                      scripts: scripts, milliseconds: milliseconds, footprintDelta: footprint() - before)
    }

    /// The process's physical footprint (what iOS's memory limit counts), or 0 if unknown.
    static func footprint() -> Int64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int64(info.phys_footprint) : 0
    }
}
