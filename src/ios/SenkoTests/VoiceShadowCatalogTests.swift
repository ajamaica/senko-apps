import XCTest
@testable import Senko

final class VoiceShadowCatalogTests: XCTestCase {
    private func instance(_ id:String,base:String?="https://relay.test",created:TimeInterval=0,enabled:Bool=true,label:String?=nil) -> ProviderInstance {
        ProviderInstance(id:id,label:label ?? id,providerType:.openAI,credentialType:.apiKey,isEnabled:enabled,createdAt:Date(timeIntervalSince1970:created),customBaseURL:base)
    }
    private func entry(_ owner:String,_ id:String,flags:ModelModality = .audioInput,modified:Date?=nil,hidden:Bool=false,override:ModelModality?=nil) -> ModelEntry {
        ModelEntry(uuid:id,providerInstanceId:owner,model:LLMModel(id:id,displayName:id,provider:"Test",modalityOverride:flags),overrides:ModelOverrides(modalityOverride:override),isHidden:hidden,userModifiedAt:modified)
    }
    private func rows(_ catalog:VoiceShadowCatalog,_ instances:[ProviderInstance]) -> [VoiceShadowCatalog.Provider] {
        catalog.providers(instances:instances,isDisabled:{ _ in false },isAvailable:{ _ in true })
    }

    func testNewestModificationIncludesNonvoiceAndOnlyRepresentativeEntriesAppear() {
        let entries=[entry("a","a-voice"),entry("a","a-text",flags:.textOnly,modified:Date(timeIntervalSince1970:100)),entry("b","b-voice",flags:.audioOutput,modified:Date(timeIntervalSince1970:50))]
        let result=rows(VoiceShadowCatalog(entries:entries),[instance("b",created:0),instance("a",base:" HTTPS://RELAY.TEST/v1/// ",created:10)])
        XCTAssertEqual(result.map(\.id),["a"])
        XCTAssertEqual(result[0].inputModels.map(\.uuid),["a-voice"]);XCTAssertTrue(result[0].outputModels.isEmpty)
    }

    func testRepresentativeTiesUseOldestCreationThenID() {
        let catalog=VoiceShadowCatalog(entries:[entry("a","a"),entry("b","b"),entry("c","c")])
        XCTAssertEqual(rows(catalog,[instance("b",created:0),instance("c",created:1),instance("a",created:0)]).map(\.id),["a"])
        XCTAssertEqual(rows(catalog,[instance("a",created:5),instance("c",created:1),instance("b",created:0)]).map(\.id),["b"])
        // A stored date earlier than distantPast must not be replaced by that sentinel.
        let ancient=Date.distantPast.addingTimeInterval(-100)
        let older=VoiceShadowCatalog(entries:[entry("a","a",modified:ancient),entry("b","b")])
        XCTAssertEqual(rows(older,[instance("a"),instance("b")]).map(\.id),["b"])
    }

    func testHiddenEntriesBaseCapabilitiesAndOriginalOrderRemainVisible() {
        let entries=[entry("a","hidden",hidden:true,override:.textOnly),entry("a","both",flags:[.audioInput,.audioOutput]),entry("a","override-only",flags:.textOnly,override:.audioOutput),entry("a","tts",flags:.audioOutput)]
        let catalog=VoiceShadowCatalog(entries:entries)
        let result=rows(catalog,[instance("a")])
        XCTAssertEqual(result[0].inputModels.map(\.uuid),["hidden","both"])
        XCTAssertEqual(result[0].outputModels.map(\.uuid),["both","tts"])
        XCTAssertTrue(VoiceShadowCatalog.containsVoice(in:entries,for:"a"))
        XCTAssertFalse(VoiceShadowCatalog.containsVoice(in:entries,for:"missing"))
        XCTAssertFalse(VoiceShadowCatalog.containsVoice(in:[entries[2]],for:"a"))
    }

    func testVisibilityAndAvailabilityShortCircuitInInstanceOrder() {
        let instances=[instance("off",enabled:false),instance("empty"),instance("hidden"),instance("unavailable"),instance("yes")]
        let catalog=VoiceShadowCatalog(entries:instances.filter { $0.id != "empty" }.map { entry($0.id,$0.id) })
        var calls:[String]=[]
        let result=catalog.providers(instances:instances,isDisabled:{ calls.append("hidden:"+$0);return $0=="hidden" },isAvailable:{ calls.append("available:"+$0.id);return $0.id != "unavailable" })
        XCTAssertEqual(calls,["hidden:hidden","hidden:unavailable","available:unavailable","hidden:yes","available:yes"])
        XCTAssertEqual(result.map(\.id),["yes"])
        XCTAssertTrue(catalog.hasDuplicates(instances:instances))
    }

    func testEmptyBasesStaySeparateAndRowsSortByLabelThenID() {
        let instances=[instance("c",base:nil,label:"Same"),instance("b",base:" ",label:"Same"),instance("a",base:"/",label:"Alpha")]
        let catalog=VoiceShadowCatalog(entries:instances.map { entry($0.id,$0.id) })
        XCTAssertFalse(catalog.hasDuplicates(instances:instances))
        XCTAssertEqual(rows(catalog,instances).map(\.id),["a","b","c"])
        let duplicateID=[instance("p",base:nil),instance("q",base:"id:p",created:-1)]
        let collision=VoiceShadowCatalog(entries:[entry("p","p"),entry("q","q")])
        XCTAssertEqual(rows(collision,duplicateID).map(\.id),["q"])
    }

    func testNormalizationRetainsLegacyFullURLSemantics() {
        let cases:[(String?,String)]=[(nil,""),(" /v1/// ",""),(" HTTPS://Host/A/V1/// ","https://host/a"),("https://host/v1/v1///","https://host/v1"),("https://host/v1?X=Y","https://host/v1?x=y")]
        for (raw,expected) in cases { XCTAssertEqual(VoiceShadowCatalog.normalizedKey(raw),expected) }
    }
}
