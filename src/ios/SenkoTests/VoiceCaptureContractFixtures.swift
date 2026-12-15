#if DEBUG
    import Foundation
    import CryptoKit
    import XCTest
    @testable import Senko

    enum OwnedVoiceCaptureObservations {
        static func formatter() -> ISO8601DateFormatter {
            let value = ISO8601DateFormatter()
            value.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return value
        }
        static func dictionary(_ value: [String: Any]) -> [String: Any] {
            let id = value["id"] as? String
            let timestamp = value["capturedAt"] as? String
            let format = formatter()
            let date = timestamp.flatMap { format.date(from: $0) }
            return [
                "keys": value.keys.sorted(),
                "stableEntries": value.filter { $0.key != "id" && $0.key != "capturedAt" },
                "idIsUUID": id.flatMap(UUID.init(uuidString:)) != nil,
                "timestampRoundTrips": date.map { format.string(from: $0) == timestamp } ?? false,
            ]
        }
        static func observe(_ row: [String: Any], recordDynamic: ([String: Any]) -> Void = { _ in })
            -> [String: Any]
        {
            let bytes = Data(base64Encoded: row["audio"] as! String)!
            switch row["kind"] as! String {
            case "parse":
                let value = CapturedVoiceInput.parseWavHeader(bytes)
                return [
                    "sampleRate": value.sampleRate, "channels": value.channels,
                    "bitsPerSample": value.bitsPerSample,
                    "durationBitPattern": String(value.durationSeconds.bitPattern),
                ]
            case "metadata":
                let before = Date()
                let value = CapturedVoiceInput(
                    audioData: bytes, model: row["model"] as? String, language: row["language"] as? String,
                    onDeviceRecognition: row["onDevice"] as? Bool, vadSegmentCount: row["vad"] as! Int,
                    vadEndReason: row["end"] as? String, vadRunningDuration: row["running"] as? Double,
                    sessionId: row["session"] as? String)
                let after = Date()
                let withAudio = value.toDict(includeAudio: true)
                let withoutAudio = value.toDict(includeAudio: false)
                let repeated = value.toDict(includeAudio: true)
                recordDynamic([
                    "before": before.timeIntervalSince1970, "after": after.timeIntervalSince1970,
                    "capturedAt": value.capturedAt.timeIntervalSince1970, "id": value.id,
                    "withAudio": withAudio, "withoutAudio": withoutAudio, "repeated": repeated,
                ])
                return [
                    "withAudio": dictionary(withAudio), "withoutAudio": dictionary(withoutAudio),
                    "repeatedExactly": NSDictionary(dictionary: repeated).isEqual(to: withAudio),
                    "idMatchesObject": withAudio["id"] as? String == value.id,
                    "idStableAcrossToggle": withAudio["id"] as? String == withoutAudio["id"] as? String,
                    "dateWithinCall": value.capturedAt >= before && value.capturedAt <= after,
                    "dateMatchesObjectFormat": withAudio["capturedAt"] as? String
                        == formatter().string(from: value.capturedAt),
                    "dateStableAcrossToggle": withAudio["capturedAt"] as? String == withoutAudio["capturedAt"]
                        as? String,
                    "properties": [
                        "model": value.model as Any? ?? NSNull(),
                        "language": value.language as Any? ?? NSNull(),
                        "onDevice": value.onDeviceRecognition as Any? ?? NSNull(),
                        "byteCount": value.byteCount, "sampleRate": value.sampleRate,
                        "channels": value.channels, "bitsPerSample": value.bitsPerSample,
                        "durationBitPattern": String(value.durationSeconds.bitPattern),
                        "vad": value.vadSegmentCount, "end": value.vadEndReason as Any? ?? NSNull(),
                        "running": value.vadRunningDuration as Any? ?? NSNull(),
                        "session": value.sessionId as Any? ?? NSNull(),
                        "audioBase64": value.audioData.base64EncodedString(),
                        "fullAudio": value.fullSessionAudio?.base64EncodedString() as Any? ?? NSNull(),
                        "fullDuration": value.fullSessionDurationSeconds as Any? ?? NSNull(),
                        "truncated": value.fullSessionTruncated,
                    ],
                ]
            default:
                let capture = VoiceInputCapture.shared
                guard capture.getAll(includeAudio: true).isEmpty else {
                    return ["precondition": "capture store must be empty"]
                }
                defer { capture.clear() }
                var states: [[String: Any]] = []
                var raw: [[String: Any]] = []
                var identities: [String: String] = [:]
                var times: [String: String] = [:]
                var bounds: [String: (String, String)] = [:]
                let format = formatter()
                for index in 0...(row["count"] as! Int) {
                    if index > 0 {
                        let label = "owned-capture-\(index)"
                        let start = Date()
                        capture.record(
                            audioData: bytes, model: label, language: "owned-language",
                            onDeviceRecognition: index.isMultiple(of: 2), vadSegmentCount: index,
                            vadEndReason: "owned-end", vadRunningDuration: Double(index) / 4)
                        let end = Date()
                        bounds[label] = (format.string(from: start), format.string(from: end))
                        raw.append([
                            "record": index, "start": start.timeIntervalSince1970,
                            "end": end.timeIntervalSince1970,
                        ])
                    }
                    let withAudio = capture.getAll(includeAudio: true)
                    let withoutAudio = capture.getAll(includeAudio: false)
                    let repeated = capture.getAll(includeAudio: true)
                    var stableIdentity = true
                    var stableTime = true
                    var timeWithinCall = true
                    for entry in withAudio {
                        guard let label = entry["model"] as? String, let id = entry["id"] as? String,
                            let time = entry["capturedAt"] as? String, let interval = bounds[label]
                        else {
                            stableIdentity = false
                            stableTime = false
                            timeWithinCall = false
                            continue
                        }
                        if let previous = identities[label] {
                            stableIdentity = stableIdentity && previous == id
                        }
                        if let previous = times[label] { stableTime = stableTime && previous == time }
                        identities[label] = id
                        times[label] = time
                        timeWithinCall = timeWithinCall && time >= interval.0 && time <= interval.1
                    }
                    raw.append([
                        "afterRecords": index, "withAudio": withAudio, "withoutAudio": withoutAudio,
                        "repeated": repeated,
                    ])
                    let ids = withAudio.compactMap { $0["id"] as? String }
                    let timestamps = withAudio.compactMap { $0["capturedAt"] as? String }
                    states.append([
                        "afterRecords": index, "withAudio": withAudio.map(dictionary),
                        "withoutAudio": withoutAudio.map(dictionary),
                        "repeatedExactly": NSArray(array: repeated).isEqual(to: withAudio),
                        "idsDistinct": Set(ids).count == withAudio.count, "idsStable": stableIdentity,
                        "timesStable": stableTime, "timesWithinCalls": timeWithinCall,
                        "idsSameAcrossToggle": ids == withoutAudio.compactMap { $0["id"] as? String },
                        "timesSameAcrossToggle": timestamps
                            == withoutAudio.compactMap { $0["capturedAt"] as? String },
                        "timesNondecreasing": zip(timestamps, timestamps.dropFirst()).allSatisfy { $0 <= $1 },
                    ])
                }
                capture.clear()
                let cleared = capture.getAll(includeAudio: true)
                recordDynamic(["states": raw, "cleared": cleared])
                return ["states": states, "cleared": cleared]
            }
        }
    }
#endif

/// Replays exact public observations frozen before the replacement tests were authored.
#if DEBUG
    final class FrozenVoiceCaptureContracts: NSObject {
        private final class Corpus: @unchecked Sendable {
            let rows: [[String: Any]]
            let index: [String: [String: Any]]
            let expected: [String: [String: Any]]
            let methods: [String: [String]]

            init() throws {
                guard
                    let url = Bundle(for: FrozenVoiceCaptureContracts.self).url(
                        forResource: "VoiceCaptureContracts", withExtension: "json")
                else {
                    throw NSError(domain: "VoiceCaptureFixture", code: 1)
                }
                let bytes = try Data(contentsOf: url)
                let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
                guard digest == "d5a375dfba77c5b9bd690abbf357496d6dbda20c7a84a588fa81d559c0644db3" else {
                    throw NSError(domain: "VoiceCaptureFixture", code: 2)
                }
                let value = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
                rows = value["cases"] as! [[String: Any]]
                index = Dictionary(uniqueKeysWithValues: rows.map { ($0["name"] as! String, $0) })
                expected = value["expected"] as! [String: [String: Any]]
                methods = value["methods"] as! [String: [String]]
            }
        }
        private static let corpus = Result { try Corpus() }

        static func verify(_ method: String?, file: StaticString = #filePath, line: UInt = #line) {
            do {
                let data = try corpus.get()
                let preferred = Locale.preferredLanguages.first ?? ""
                let language: String
                if preferred == "en" || preferred.hasPrefix("en-") {
                    language = "en"
                } else if preferred == "zh-Hans" || preferred.hasPrefix("zh-Hans-") {
                    language = "zh"
                } else {
                    XCTFail("Unsupported fixture locale: \(preferred)", file: file, line: line)
                    return
                }
                let names: [String]
                if let method {
                    guard let assigned = data.methods[method], !assigned.isEmpty else {
                        XCTFail("Missing method assignment: \(method)", file: file, line: line)
                        return
                    }
                    names = assigned
                } else {
                    names = data.rows.map { $0["name"] as! String }
                    XCTAssertEqual(names.count, 822, file: file, line: line)
                    print(
                        "OWNED_VOICE_CAPTURE_REPLAY locale=\(language) cases=\(names.count) preferred=\(preferred)"
                    )
                }
                for name in names {
                    guard let input = data.index[name], let expected = data.expected[language]?[name] else {
                        XCTFail("Missing frozen row: \(name)", file: file, line: line)
                        continue
                    }
                    let observed = OwnedVoiceCaptureObservations.observe(input)
                    let actualBytes = try JSONSerialization.data(
                        withJSONObject: observed, options: [.sortedKeys])
                    let expectedBytes = try JSONSerialization.data(
                        withJSONObject: expected, options: [.sortedKeys])
                    XCTAssertEqual(
                        actualBytes, expectedBytes, "Frozen voice observation: \(name), locale \(language)",
                        file: file, line: line)
                }
            } catch {
                XCTFail("Voice fixture replay failed: \(error)", file: file, line: line)
            }
        }

    }
#endif
