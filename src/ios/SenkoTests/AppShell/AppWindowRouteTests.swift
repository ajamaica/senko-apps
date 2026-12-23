import XCTest
@testable import Senko

final class AppWindowRouteTests: XCTestCase {
    func testFilesRouteKeepsARuntimeFolder() {
        let folder = RuntimeBrowserFiles.root.appendingPathComponent("var/senko")
        let back = SenkoAppWindowRoute.filesLocation(folder.absoluteString)
        XCTAssertEqual(back, folder)
        XCTAssertTrue(RuntimeBrowserFiles.isGuest(back))
    }

    func testFilesRouteReadsAPlainPathAsAFile() {
        let back = SenkoAppWindowRoute.filesLocation("/tmp/projects")
        XCTAssertTrue(back.isFileURL)
        XCTAssertEqual(back.path, "/tmp/projects")
    }

    func testFilesRouteSurvivesCoding() throws {
        let folder = RuntimeBrowserFiles.root.appendingPathComponent("var/senko")
        let route = SenkoAppWindowRoute.files(rootPath: RuntimeBrowserFiles.root.absoluteString,
                                              initialPath: folder.absoluteString, rootLabel: "/")
        let decoded = try JSONDecoder().decode(SenkoAppWindowRoute.self, from: JSONEncoder().encode(route))
        XCTAssertEqual(decoded, route)
    }
}
