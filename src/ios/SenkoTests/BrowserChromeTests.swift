import XCTest
@testable import Senko

final class BrowserInputResolverTests: XCTestCase {
    func testFullURLIsKept() {
        XCTAssertEqual(BrowserInputResolver.resolve("http://example.com/a?b=1")?.absoluteString, "http://example.com/a?b=1")
        XCTAssertEqual(BrowserInputResolver.resolve("  https://example.com  ")?.absoluteString, "https://example.com")
    }

    func testHostsGetHTTPS() {
        XCTAssertEqual(BrowserInputResolver.resolve("example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(BrowserInputResolver.resolve("news.bbc.co.uk/sport")?.absoluteString, "https://news.bbc.co.uk/sport")
        XCTAssertEqual(BrowserInputResolver.resolve("localhost:8080")?.absoluteString, "https://localhost:8080")
        XCTAssertEqual(BrowserInputResolver.resolve("192.168.0.1")?.absoluteString, "https://192.168.0.1")
    }

    func testWordsBecomeSearches() {
        XCTAssertEqual(BrowserInputResolver.resolve("go")?.absoluteString, "https://www.google.com/search?q=go")
        XCTAssertEqual(BrowserInputResolver.resolve("hello world")?.absoluteString, "https://www.google.com/search?q=hello%20world")
        XCTAssertEqual(BrowserInputResolver.resolve("a&b=c")?.absoluteString, "https://www.google.com/search?q=a%26b%3Dc")
        XCTAssertEqual(BrowserInputResolver.resolve("version 1.5")?.absoluteString, "https://www.google.com/search?q=version%201.5")
        XCTAssertEqual(BrowserInputResolver.resolve("3.14")?.absoluteString, "https://www.google.com/search?q=3.14")
    }

    func testEmptyInputResolvesToNothing() {
        XCTAssertNil(BrowserInputResolver.resolve("   "))
    }

    func testDisplayHostDropsWWW() {
        XCTAssertEqual(BrowserInputResolver.displayHost("https://www.google.com/search?q=x"), "google.com")
        XCTAssertEqual(BrowserInputResolver.displayHost("https://maps.google.com"), "maps.google.com")
    }
}

final class BrowserSuggestionParserTests: XCTestCase {
    func testParsesSuggestionList() {
        let json = #"["go",["google","google maps","Google","google docs","google chrome","google drive"]]"#
        XCTAssertEqual(BrowserSuggestionProvider.parse(Data(json.utf8)),
                       ["google", "google maps", "google docs", "google chrome", "google drive"])
    }

    func testMalformedResponsesGiveNothing() {
        XCTAssertEqual(BrowserSuggestionProvider.parse(Data("not json".utf8)), [])
        XCTAssertEqual(BrowserSuggestionProvider.parse(Data(#"["go"]"#.utf8)), [])
        XCTAssertEqual(BrowserSuggestionProvider.parse(Data(#"{"q":"go"}"#.utf8)), [])
    }

    func testRequestEncodesQuery() {
        let url = BrowserSuggestionProvider.requestURL(for: "a b&c")
        XCTAssertEqual(url?.host, "suggestqueries.google.com")
        XCTAssertTrue(url?.absoluteString.contains("q=a%20b%26c") == true)
    }

    func testSuggestionsComeFromBingWhileGoogleIsUnreachable() {
        BrowserSearchFallback.forget()
        defer { BrowserSearchFallback.forget() }
        BrowserSearchFallback.noteUnreachable("www.google.com")
        let url = BrowserSuggestionProvider.requestURL(for: "a b&c")
        XCTAssertEqual(url?.absoluteString, "https://api.bing.com/osjson.aspx?query=a%20b%26c")
        // Bing's answer has the shape the parser already reads.
        XCTAssertEqual(BrowserSuggestionProvider.parse(Data(#"["sh",["shanghai","shanghai disneyland"]]"#.utf8)),
                       ["shanghai", "shanghai disneyland"])
    }
}

final class BrowserBookmarkStoreTests: XCTestCase {
    private var fileURL: URL!

    override func setUp() {
        super.setUp()
        fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("bookmarks-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: fileURL)
        super.tearDown()
    }

    @MainActor
    func testAddPersistsAndDeduplicates() {
        let store = BrowserBookmarkStore(fileURL: fileURL)
        store.add(url: "https://example.com", title: "Example")
        store.add(url: "https://example.com", title: "Again")
        store.add(url: "about:blank", title: "")
        XCTAssertEqual(store.bookmarks.map(\.title), ["Example"])
        let reloaded = BrowserBookmarkStore(fileURL: fileURL)
        XCTAssertTrue(reloaded.contains(url: "https://example.com"))
        XCTAssertEqual(reloaded.bookmarks.first?.domain, "example.com")
    }

    @MainActor
    func testToggleRemoves() {
        let store = BrowserBookmarkStore(fileURL: fileURL)
        store.toggle(url: "https://a.com", title: "A")
        store.toggle(url: "https://b.com", title: "B")
        store.toggle(url: "https://a.com", title: "A")
        XCTAssertEqual(store.bookmarks.map(\.url), ["https://b.com"])
        XCTAssertEqual(BrowserBookmarkStore(fileURL: fileURL).bookmarks.map(\.url), ["https://b.com"])
    }

    func testZoomStepsClamp() {
        XCTAssertEqual(BrowserZoom.next(after: 1), 1.1)
        XCTAssertEqual(BrowserZoom.previous(before: 1), 0.9)
        XCTAssertEqual(BrowserZoom.next(after: 3), 3)
        XCTAssertEqual(BrowserZoom.previous(before: 0.5), 0.5)
    }
}
