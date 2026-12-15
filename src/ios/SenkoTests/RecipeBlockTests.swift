import XCTest
@testable import Senko

/// Shared fixtures: src/shared/blocks/recipe/fixtures (Android: RecipeBlockTest).
final class RecipeBlockTests: XCTestCase {
    func testFixtureCases() throws {
        for c in try SharedBlockFixtures.blockCases("recipe") {
            let b = RecipeBlock.parse(c.body)
            guard let e = c.expect else { XCTAssertNil(b, c.name); continue }
            let block = try XCTUnwrap(b, c.name)
            XCTAssertEqual(block.title, e.fixtureString("title"), c.name)
            XCTAssertEqual(block.servings, e.fixtureString("servings"), c.name)
            XCTAssertEqual(block.time, e.fixtureString("time"), c.name)
            XCTAssertEqual(block.sourceURL?.absoluteString, e.fixtureString("source_url"), c.name)
            XCTAssertEqual(block.ingredients, e["ingredients"] as? [String], c.name)
            XCTAssertEqual(block.steps, e["steps"] as? [String], c.name)
        }
    }

    func testMetaNextStepAndHeight() throws {
        var b = try XCTUnwrap(RecipeBlock.parse(#"{"title":"T","time":"5 min","steps":["a","b","c"]}"#))
        XCTAssertEqual(b.meta, "5 min")
        XCTAssertEqual(RecipeCardModel.nextStep(count: 3) { _ in false }, 0)
        XCTAssertEqual(RecipeCardModel.nextStep(count: 3) { $0 < 2 }, 2)
        XCTAssertNil(RecipeCardModel.nextStep(count: 3) { _ in true })
        XCTAssertEqual(RecipeCardModel.cardHeight(for: b), 12 + 40 + 20 + 44)
        b.steps = []
        XCTAssertEqual(RecipeCardModel.cardHeight(for: b), 12 + 40 + 20)
    }

    @MainActor
    func testTicksPersistPerBodyWithStepOffset() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "RecipeBlockTests"))
        defaults.removePersistentDomain(forName: "RecipeBlockTests")
        let store = ChecklistTickStore(defaults: defaults, key: "test.recipe.ticks")
        let body = #"{"title":"T","ingredients":["a"],"steps":["s1","s2"]}"#
        let b = try XCTUnwrap(RecipeBlock.parse(body))
        let model = RecipeCardModel(block: b, body: body, store: store)
        model.toggleStep(0)
        model.toggleIngredient(0)
        XCTAssertEqual(store.overrides(forBody: body), [0: true, 1000: true])
        let reopened = RecipeCardModel(block: b, body: body, store: store)
        XCTAssertTrue(reopened.stepDone(0))
        XCTAssertTrue(reopened.ingredientDone(0))
        XCTAssertEqual(reopened.nextStep, 1)
        XCTAssertEqual(reopened.doneSteps, 1)
    }

    func testRegistered() {
        XCTAssertTrue(RichBlockRegistry.renderer(for: "recipe") == RecipeBlockRenderer.self)
    }
}
