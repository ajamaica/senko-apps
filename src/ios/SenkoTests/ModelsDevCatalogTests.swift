import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class ModelsDevCatalogTests: XCTestCase {
    private func catalog(_ json: String) throws -> ModelsDevCatalog { try ModelsDevCatalog(data: Data(json.utf8)) }
    private func model(_ id: String, provider: String = "Custom") -> LLMModel {
        LLMModel(id: id, displayName: "original", provider: provider)
    }

    func testOwnProviderExactIdPrecedesNormalizedAliasesAndOtherProviders() throws {
        let c = try catalog(#"{"openai":{"id":"openai","models":{"A_M":{"id":"A_M","limit":{"context":10}},"a-m":{"id":"a-m","limit":{"context":20}}}},"a":{"id":"a","models":{"a-m":{"id":"a-m","limit":{"context":99}}}}}"#)
        XCTAssertEqual(c.enrich(model("a-m", provider: "OpenAI")).contextWindow, 20)
        XCTAssertEqual(c.enrich(model("vendor/a.m", provider: "OpenAI")).contextWindow, 10)
        XCTAssertEqual(c.enrich(model("vendor/a.m")).contextWindow, 99)
    }
    func testGoogleProviderOrderIsPreserved() throws {
        let c = try catalog(#"{"google":{"id":"google","models":{"A_M":{"id":"A_M","limit":{"context":10}}}},"google-vertex":{"id":"v","models":{"a-m":{"id":"a-m","limit":{"context":20}},"other":{"id":"other","limit":{"context":30}}}}}"#)
        XCTAssertEqual(c.enrich(model("a-m", provider: "Google")).contextWindow, 10)
        XCTAssertEqual(c.enrich(model("other", provider: "Google")).contextWindow, 30)
    }
    func testCrossProviderVoteAndAuthority() throws {
        let c = try catalog(#"{"a":{"id":"a","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":["LOW","HIGH"]}]}}},"b":{"id":"b","models":{"vendor/m":{"id":"m","reasoning_options":[{"type":"effort","values":["max"]}]}}},"c":{"id":"c","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":["max"]}]}}}}"#)
        let result = c.enrich(model("relay/m"))
        XCTAssertEqual(result.reasoningEffortValues, ["max"])
        XCTAssertEqual(result.effortDeclarationIsAuthoritative, false)
    }
    func testVoteTiesKeepFirstProviderAndArrayOrderIsSignificant() throws {
        let c = try catalog(#"{"a":{"id":"a","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":["low","high"]}]}}},"b":{"id":"b","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":["high","low"]}]}}}}"#)
        XCTAssertEqual(c.enrich(model("m")).reasoningEffortValues, ["low", "high"])
    }
    func testOwnProviderEmptyDeclarationDoesNotBorrowCrossProviderTiers() throws {
        let c = try catalog(#"{"openai":{"id":"openai","models":{"m":{"id":"m","reasoning_options":[]}}},"a":{"id":"a","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":["high"]}]}}}}"#)
        let own = c.enrich(model("m", provider: "OpenAI"))
        XCTAssertNil(own.reasoningEffortValues)
        XCTAssertEqual(own.declaresNoEffortTiers, true)
        XCTAssertNil(own.effortDeclarationIsAuthoritative)
        XCTAssertEqual(c.enrich(model("m")).reasoningEffortValues, ["high"])
    }
    func testMissingNullEmptyAndNonEffortDeclarationsStayDistinct() throws {
        for (field, expected) in [("", false), (",\"reasoning_options\":null", false),
                                   (",\"reasoning_options\":[]", true),
                                   (",\"reasoning_options\":[{\"type\":\"toggle\"}]", true),
                                   (",\"reasoning_options\":[{\"type\":\"effort\",\"values\":[]}]", true)] {
            let c = try catalog("{\"p\":{\"id\":\"p\",\"models\":{\"m\":{\"id\":\"m\"\(field)}}}}")
            XCTAssertEqual(c.enrich(model("m")).declaresNoEffortTiers, expected ? true : nil)
        }
    }
    func testMixedEffortValuesAreSkippedAndFirstEffortOptionWins() throws {
        let c = try catalog(#"{"p":{"id":"p","models":{"m":{"id":"m","reasoning_options":[{"type":"effort","values":[null,2,{},[],"HIGH",true,"high"]},{"type":"effort","values":["max"]}]}}}}"#)
        XCTAssertEqual(c.enrich(model("m")).reasoningEffortValues, ["high", "high"])
    }
    func testCatalogOverwritesAvailableFieldsAndPreservesAbsentOnes() throws {
        let c = try catalog(#"{"p":{"id":"p","models":{"m":{"id":"m","modalities":{"input":["pdf"],"output":["image"]},"limit":{"context":123,"output":42},"reasoning":false,"interleaved":true}}}}"#)
        var input = model("m"); input.contextWindow = 99; input.reasoningEffortValues = ["custom"]
        input.declaresNoEffortTiers = true; input.effortDeclarationIsAuthoritative = true
        let result = c.enrich(input)
        XCTAssertEqual(result.contextWindow, 123); XCTAssertEqual(result.maxOutputTokens, 42)
        XCTAssertEqual(result.modalityOverride, [.pdfInput, .imageOutput]); XCTAssertEqual(result.supportsReasoning, false)
        XCTAssertEqual(result.interleavedReasoningField, "reasoning_content")
        XCTAssertEqual(result.reasoningEffortValues, ["custom"])
        XCTAssertEqual(result.declaresNoEffortTiers, true); XCTAssertEqual(result.effortDeclarationIsAuthoritative, true)
        XCTAssertEqual(c.enrich(model("unknown")), model("unknown"))
    }
    func testExactEndpointPrecedesHostFallbackAndVersionSuffixIsSymmetric() throws {
        let c = try catalog(#"{"a":{"id":"a","api":"https://example.test/other","models":{"a":{"id":"a"}}},"b":{"id":"b","name":"Shown","api":"https://example.test/target/v1///","models":{"b":{"id":"b","name":"Label","reasoning_options":[{"type":"effort","values":["HIGH"]}]}}}}"#)
        for url in ["https://example.test/target", "https://example.test/target/v1/", "https://example.test/target///"] {
            let result = try XCTUnwrap(c.models(forBaseURL: url).first)
            XCTAssertEqual(result.id, "b"); XCTAssertEqual(result.provider, "Shown"); XCTAssertEqual(result.displayName, "Label")
            XCTAssertEqual(result.reasoningEffortValues, ["high"]); XCTAssertEqual(result.effortDeclarationIsAuthoritative, true)
        }
        XCTAssertTrue(c.models(forBaseURL: "https://different.test/target").isEmpty)
    }
    func testHostMatchingAndFamilyFiltering() throws {
        let c = try catalog(#"{"p":{"id":"fallback","api":"https://EXAMPLE.test/v2","models":{"chat":{"id":"chat"},"embed":{"id":"embed","family":"TEXT-EMBEDDING"},"mod":{"id":"mod","family":"moderation"}}}}"#)
        let result = c.models(forBaseURL: "https://example.test/another")
        XCTAssertEqual(result.map(\.id), ["chat"])
        XCTAssertEqual(result.first?.provider, "fallback")
        XCTAssertEqual(result.first?.declaresNoEffortTiers, false)
        XCTAssertNil(result.first?.effortDeclarationIsAuthoritative)
    }
    func testDictionaryKeysDriveLookupAndReleasedNames() throws {
        let c = try catalog(#"{"openai":{"id":"openai","models":{"Vendor/KEY":{"id":"different-id","release_date":"2026-02","limit":{"context":10}}}}}"#)
        XCTAssertEqual(c.enrich(model("vendor/key", provider: "OpenAI")).contextWindow, 10)
        XCTAssertNil(c.enrich(model("different-id", provider: "OpenAI")).contextWindow)
        XCTAssertNotNil(c.releases.byFullId["vendor/key"]); XCTAssertNotNil(c.releases.byTail["key"])
        XCTAssertNil(c.releases.byFullId["different-id"])
    }
    func testNewestReleaseWinsAndUnknownDatesAreSkipped() throws {
        let c = try catalog(#"{"a":{"id":"a","models":{"vendor/m":{"id":"m","release_date":"2026-01","cost":{"output":1}}}},"b":{"id":"b","models":{"vendor/m":{"id":"m","release_date":"2026-02-03","cost":{"output":2},"limit":{"context":100}},"bad":{"id":"bad","release_date":"unknown"}}}}"#)
        XCTAssertEqual(c.releases.byFullId["vendor/m"]?.outputCost, 2)
        XCTAssertEqual(c.releases.byTail["m"]?.context, 100)
        XCTAssertEqual(c.releases.byTail["m"]?.day, ModelReleaseIndex.parseReleaseDate("2026-02-03")?.day)
        XCTAssertNil(c.releases.byTail["bad"])
    }
    func testNormalizationMatchesRelaySpellingsWithoutMergingVersions() {
        for id in ["z-ai/GLM_5.2", "@cf/vendor/glm-5.2", "accounts/fireworks/models/glm_5_2"] {
            XCTAssertEqual(ModelsDevCatalog.normalizedKey(id), "glm-5-2")
        }
        XCTAssertNotEqual(ModelsDevCatalog.normalizedKey("glm-5.1"), ModelsDevCatalog.normalizedKey("glm-5.2"))
        XCTAssertEqual(ModelsDevCatalog.normalizedKey("///"), "///")
    }
    func testBundledRegistryDecodesAndResolvesItsOwnModelIds() throws {
        guard let path = ProcessInfo.processInfo.environment["SENKO_CATALOG_FIXTURE"] else { throw XCTSkip("Standalone fixture path not set") }
        let data = try Data(contentsOf: URL(fileURLWithPath: path)), c = try ModelsDevCatalog(data: data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])
        var checked = 0, enriched = 0
        for provider in json.values {
            guard let models = provider["models"] as? [String: Any] else { continue }
            for id in models.keys {
                let result = c.enrich(model(id))
                XCTAssertEqual(result.id, id)
                if result.contextWindow != nil { enriched += 1 }
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1000)
        XCTAssertGreaterThan(enriched, 1000)
        XCTAssertGreaterThan(c.releases.byFullId.count, 1000)
    }
}
