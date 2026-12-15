import XCTest
import Combine
import CryptoKit
@testable import Senko

@MainActor
final class IncomingCoordinatorBoundaryTests: XCTestCase {
    private func emit(_ records: [[String: Any]], marker: String, expected: String?) throws {
        let data = try JSONSerialization.data(withJSONObject: records, options: [.sortedKeys])
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        print(marker + "_JSON " + data.base64EncodedString() + " END_RECORD")
        print(marker + "_SHA256 " + hash)
        if let expected { XCTAssertEqual(hash, expected) }
    }

    private func focusJSON(_ value: [String: Bool?]) -> [String: Any] {
        value.mapValues { $0.map { $0 as Any } ?? NSNull() }
    }

    func testFocusParsingConsumptionAndHighlightMatrix() throws {
        var inputs: [String?] = [nil, "", " ", ",", ",,,", ":", ":true", "a", "a:", " a : true ",
            "a:false", "a:1", "a:0", "a:TRUE", "a:FaLsE", "a:yes", "a=1", "a:true:extra",
            "a:false,a:true", "a:true,a", "a,a:false", "a:true,a:", "a,b:false,c:true", "a, a ,a", "a:\nfalse",
            "\t:a,b", "名字:true,emoji😀:0", "a: true ,b: false ", "a: true\n", "a: 1.0", "a:01", "a: true,false"]
        for value in ["true", "false", "1", "0", "", "unknown"] { inputs.append(" first : \(value) , second:\(value)") }
        var records: [[String: Any]] = []
        for input in inputs {
            let coordinator = DeepLinkCoordinator()
            coordinator.pendingFocus = ["previous": true]
            coordinator.setFocus(rawQueryValue: input)
            let before = coordinator.pendingFocus
            let consumed = coordinator.consumeFocus()
            let keys = Set(consumed.keys).union(["absent", "previous"])
            let decisions = Dictionary(uniqueKeysWithValues: keys.map { key in
                (key, [DeepLinkCoordinator.shouldFocus(key, current: false, in: consumed),
                       DeepLinkCoordinator.shouldFocus(key, current: true, in: consumed)])
            })
            records.append(["input": input ?? NSNull(), "before": focusJSON(before), "consumed": focusJSON(consumed),
                            "after": focusJSON(coordinator.pendingFocus), "again": focusJSON(coordinator.consumeFocus()),
                            "decisions": decisions])
            XCTAssertEqual(before, consumed)
            XCTAssertTrue(coordinator.pendingFocus.isEmpty)
            XCTAssertFalse(DeepLinkCoordinator.shouldFocus("absent", current: false, in: consumed))
        }
        try emit(records, marker: "INCOMING_FOCUS", expected: "5600086e12e1e1b640521f95d4f85fd90aa0fb7ff24c0ce99534b809c84faa64")
    }

    @MainActor private final class Windows {
        let registry = SenkoWindowRegistry()
        let first = SenkoWindowContext()
        let second = SenkoWindowContext()
        init() {
            first.sessionIds = ["chat-first"]; second.sessionIds = ["chat-second"]
            let firstID = first.id
            registry.candidate = { WindowCandidate(id: $0.id, isKey: $0.id == firstID, isForeground: true, sessionIds: $0.sessionIds) }
            for window in [first, second] { window.registry = registry; registry.register(window) }
        }
    }

    func testDocumentAndImageClaimMatrix() throws {
        let url = URL(fileURLWithPath: "/tmp/fixture-document.txt")
        var records: [[String: Any]] = []
        for origin in [nil, "chat-first", "chat-second", "missing-chat"] as [String?] {
            let windows = Windows(), coordinator = DeepLinkCoordinator()
            coordinator.requestDocument(url, from: origin)
            let first = coordinator.claim(.document, for: windows.first)
            let second = coordinator.claim(.document, for: windows.second)
            let nilAfter = coordinator.claim(.document, for: nil)
            records.append(["case": "document", "origin": origin ?? NSNull(), "first": first, "second": second,
                            "nilAfter": nilAfter, "pending": coordinator.pendingOfficeDocument?.absoluteString ?? NSNull()])
            coordinator.requestImageProject(url, from: origin)
            let secondFirst = coordinator.claim(.imageProject, for: windows.second)
            let firstSecond = coordinator.claim(.imageProject, for: windows.first)
            records.append(["case": "image-reversed", "origin": origin ?? NSNull(), "second": secondFirst, "first": firstSecond,
                            "repeat": coordinator.claim(.imageProject, for: windows.first),
                            "pending": coordinator.pendingImageProject?.absoluteString ?? NSNull()])
        }
        let coordinator = DeepLinkCoordinator()
        records.append(["case": "empty", "document": coordinator.claim(.document, for: nil), "image": coordinator.claim(.imageProject, for: nil)])
        coordinator.requestDocument(url)
        records.append(["case": "nil-window", "first": coordinator.claim(.document, for: nil), "second": coordinator.claim(.document, for: nil)])
        coordinator.requestDocument(url)
        records.append(["case": "repeat-url", "claim": coordinator.claim(.document, for: nil)])
        coordinator.pendingOfficeDocument = nil
        records.append(["case": "clear", "claim": coordinator.claim(.document, for: nil)])
        coordinator.pendingOfficeDocument = url
        records.append(["case": "direct-set", "claim": coordinator.claim(.document, for: nil)])
        coordinator.requestImageProject(url)
        records.append(["case": "other-kind", "image": coordinator.claim(.imageProject, for: nil), "document": coordinator.claim(.document, for: nil)])
        try emit(records, marker: "INCOMING_CLAIMS", expected: "ad0024836783eaf14f1d505d13be7153bb274d2110bd8d5c3435bb46f2951c50")
    }

    func testPublishedRequestsExposeCorrectOwnershipToObservers() throws {
        let windows = Windows(), coordinator = DeepLinkCoordinator()
        var records: [[String: Any]] = []
        var subscriptions = Set<AnyCancellable>()
        for (label, window) in [("first", windows.first), ("second", windows.second)] {
            coordinator.$pendingOfficeDocument.dropFirst().sink { value in
                guard value != nil else { return }
                records.append(["window": label, "claim": coordinator.claim(.document, for: window),
                                "published": value!.lastPathComponent])
            }.store(in: &subscriptions)
        }
        coordinator.requestDocument(URL(fileURLWithPath: "/tmp/first.txt"), from: "chat-second")
        coordinator.requestDocument(URL(fileURLWithPath: "/tmp/second.txt"), from: "chat-first")
        records.sort { ($0["published"] as! String, $0["window"] as! String) < ($1["published"] as! String, $1["window"] as! String) }
        XCTAssertEqual(records.count, 4)
        try emit(records, marker: "INCOMING_PUBLICATION", expected: "018a8c0de4d4d851fd5454d9cd8eb552c28b4c9f5442cb13c64904d3c2350633")
        withExtendedLifetime(subscriptions) {}
    }
}
