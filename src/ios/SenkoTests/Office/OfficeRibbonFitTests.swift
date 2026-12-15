import XCTest
@testable import Senko

/// The ribbon's overflow (plan ruling 7; SPEC "Wide layout, ribbon, shortcuts and pointer" 5),
/// pinned by ribbon/cases.json. Android mirror: OfficeRibbonFitTest.kt.
final class OfficeRibbonFitTests: XCTestCase {
    func testFitCases() throws {
        let cases = try XCTUnwrap(OfficeFixtures.json("ribbon/cases.json") as? [[String: Any]])
        XCTAssertEqual(cases.count, 9)
        for c in cases {
            let name = c["name"] as! String, e = c["expected"] as! [String: Any]
            let groups = (c["groups"] as! [[NSNumber]]).map { $0.map(\.doubleValue) }
            let fit = OfficeRibbonFit.fit(groups, available: (c["available"] as! NSNumber).doubleValue)
            XCTAssertEqual(fit, OfficeRibbonFit.Fit(groups: e["groups"] as! Int, items: e["items"] as! Int, more: e["more"] as! Bool), name)
        }
    }
}
