import XCTest
@testable import Senko

final class VoiceProviderSelectionTests: XCTestCase {
    private func instance(_ type: ProviderType = .openAI, base: String? = nil, id: String = "p") -> ProviderInstance {
        ProviderInstance(id: id, label: "Provider", providerType: type, credentialType: .oauth, customBaseURL: base)
    }

    func testSentinelsBypassCredentialReadsForEveryProviderType() {
        for type in ProviderType.allCases {
            XCTAssertEqual(VoiceProviderFactory.selection(for: instance(type, id: SystemVoiceProvider.builtinProviderId), loadAPIKey: { _ in XCTFail();return nil }), .system)
            XCTAssertEqual(VoiceProviderFactory.selection(for: instance(type, id: SenkoManaged.instanceID), loadAPIKey: { _ in XCTFail();return nil }), .managed)
        }
    }

    func testNativeDefaultsAndUnsupportedTypesReadKeyExactlyOnce() {
        let cases: [(ProviderType, VoiceProviderFactory.Selection?)] = [
            (.openAI, .http(.openAI, id:"p",baseURL:"https://api.openai.com",key:"")),
            (.openAIResponses, .http(.openAI,id:"p",baseURL:"https://api.openai.com",key:"")),
            (.xAI, .http(.xai,id:"p",baseURL:"https://api.x.ai",key:"")),
            (.openRouter, .http(.openRouter,id:"p",baseURL:"https://openrouter.ai/api",key:"")),
            (.gemini, .http(.gemini,id:"p",baseURL:"https://generativelanguage.googleapis.com/v1beta",key:"")),
            (.anthropic,nil),(.apple,nil),(.antigravity,nil),(.kimiCode,nil),(.unsupported,nil)
        ]
        for (type, expected) in cases {
            var reads:[String]=[]
            let result=VoiceProviderFactory.selection(for:instance(type,base:" \n "),loadAPIKey:{ reads.append($0);return "" })
            XCTAssertEqual(result,expected);XCTAssertEqual(reads,["p"])
        }
    }

    func testVendorRoutesKeepRawTrimmedBaseAndOptionalKey() {
        let cases:[(String,VoiceProviderFactory.HTTPProvider)]=[
            ("groq.com",.groq),("dashscope",.alibaba),("minimax",.miniMax),("xiaomimimo",.mimo),
            ("elevenlabs",.elevenLabs),("tts.speech.microsoft.com",.azure),("deepgram",.deepgram)]
        for type in [ProviderType.openAI,.openAIResponses] {
            for (marker,vendor) in cases {
                let base="https://RELAY.test/"+marker.uppercased()
                XCTAssertEqual(VoiceProviderFactory.selection(for:instance(type,base:" \n"+base+" \n"),loadAPIKey:{ _ in nil }),.http(vendor,id:"p",baseURL:base,key:nil))
            }
        }
        XCTAssertEqual(VoiceProviderFactory.selection(for:instance(.anthropic,base:"https://relay.test/minimax"),loadAPIKey:{ _ in "key" }),.http(.miniMax,id:"p",baseURL:"https://relay.test/minimax",key:"key"))
    }

    func testOverlappingVendorNamesUseEstablishedPriority() {
        let cases:[(String,VoiceProviderFactory.Selection?)]=[
            ("https://volcano.test/groq.com/dashscope/minimax",.http(.groq,id:"p",baseURL:"https://volcano.test/groq.com/dashscope/minimax",key:"key")),
            ("https://relay.test/minimax/xfyun",.http(.miniMax,id:"p",baseURL:"https://relay.test/minimax/xfyun",key:"key")),
            ("https://relay.test/volcano/xfyun",.doubao(id:"p",key:"key")),
            ("https://relay.test/xfyun/elevenlabs",nil)
        ]
        for (base,expected) in cases {
            XCTAssertEqual(VoiceProviderFactory.selection(for:instance(base:base),loadAPIKey:{ _ in "key" }),expected)
        }
    }

    func testCompoundCredentialsPreserveWhitespaceRulesAndIgnoreExtras() {
        let value=instance(base:"https://iat-api.xfyun.cn")
        for key in [nil,"","a;b","a; ;b; \t"] as [String?] {
            XCTAssertNil(VoiceProviderFactory.selection(for:value,loadAPIKey:{ _ in key }))
        }
        XCTAssertEqual(VoiceProviderFactory.selection(for:value,loadAPIKey:{ _ in " ; \na ;\tb\t; c ; ignored" }),.xunfei(id:"p",appID:"\na",key:"b",secret:"c"))
        for marker in ["openspeech.bytedance.com","volcano.test"] {
            XCTAssertEqual(VoiceProviderFactory.selection(for:instance(base:"https://"+marker),loadAPIKey:{ _ in "a;b;c" }),.doubao(id:"p",key:"a;b;c"))
        }
    }

    func testAzureOnlyStripsOneExactTrailingComponent() {
        for (suffix,expected) in [("/cognitiveservices",""),("/cognitiveservices/","/cognitiveservices/"),("/CognitiveServices","/CognitiveServices"),("/cognitiveservices/cognitiveservices","/cognitiveservices")] {
            let root="https://eastasia.tts.speech.microsoft.com"
            XCTAssertEqual(VoiceProviderFactory.selection(for:instance(base:root+suffix),loadAPIKey:{ _ in "key" }),.http(.azure,id:"p",baseURL:root+expected,key:"key"))
        }
    }
}
