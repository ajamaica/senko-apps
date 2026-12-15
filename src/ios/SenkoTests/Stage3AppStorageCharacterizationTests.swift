import SwiftUI
import UIKit
import XCTest
@testable import Senko

@MainActor
final class Stage3AppStorageCharacterizationTests: XCTestCase {
    private struct Probe: View {
        @AppStorage private var value: Int
        let observed: (Int) -> Void
        init(defaults: UserDefaults, fallback: Int, observed: @escaping (Int) -> Void) {
            _value = AppStorage(wrappedValue: fallback, "probe", store: defaults)
            self.observed = observed
        }
        var body: some View {
            Text("\(value)")
                .onAppear { observed(value) }
                .onChange(of: value) { observed($0) }
        }
    }

    func testTypedAppStorageMatchesOwnerConversionForPresentValues() async throws {
        let cases: [(String, Any?)] = [
            ("absent", nil), ("valid-zero", 0), ("valid-one", 1), ("valid-two", 2),
            ("unknown", 77), ("string-numeric", "2"), ("string-invalid", "wrong"),
            ("boolean", true), ("fraction", 1.75), ("data", Data([1, 2])),
            ("array", [1, 2]), ("dictionary", ["a": 1])
        ]
        var scene: UIWindowScene?
        for _ in 0..<100 {
            scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            if scene != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let windowScene = try XCTUnwrap(scene, "Test host must have a connected scene")
        var records: [[String: String]] = []
        for fallback in [0, 1] {
            for (label, raw) in cases {
                let suite = "Stage3AppStorageProbe.\(UUID())"
                let defaults = UserDefaults(suiteName: suite)!
                defer { defaults.removePersistentDomain(forName: suite) }
                if let raw { defaults.set(raw, forKey: "probe") }
                let shown = expectation(description: "AppStorage \(label), default \(fallback)")
                var actual: Int?
                let host = UIHostingController(rootView: Probe(defaults: defaults, fallback: fallback) { value in
                    if actual == nil { actual = value; shown.fulfill() }
                })
                let window = UIWindow(windowScene: windowScene)
                window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
                window.rootViewController = host
                defer { window.isHidden = true; window.rootViewController = nil }
                window.makeKeyAndVisible()
                host.view.layoutIfNeeded()
                await fulfillment(of: [shown], timeout: 2)
                let expectedRaw = raw == nil ? fallback : defaults.integer(forKey: "probe")
                let actualLevel = OffloadPermissionLevel(rawValue: try XCTUnwrap(actual)) ?? .bypass
                let expectedLevel = OffloadPermissionLevel(rawValue: expectedRaw) ?? .bypass
                records.append(["type": label, "default": String(fallback),
                                "AppStorage": String(actual!), "ownerInteger": String(expectedRaw)])
                window.isHidden = true
                window.rootViewController = nil
                XCTAssertEqual(actual, expectedRaw,
                    "Raw integer conversion differs: \(label), fallback \(fallback).")
                XCTAssertEqual(actualLevel, expectedLevel,
                    "Wrong-type behavior differs: \(label), fallback \(fallback). Keep baseline semantics before integrating model read.")
            }
        }
        let data = try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys])
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.json")
        attachment.name = "AppStorage Int baseline characterization"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
