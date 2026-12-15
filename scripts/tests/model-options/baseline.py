#!/usr/bin/env python3
"""Materialize historical pure option decoders ONLY in a temporary test directory.
The inherited implementations are never copied into production/repository files.
This is differential contract evidence, not independent-provenance evidence.
"""
import pathlib, subprocess, sys
ROOT=pathlib.Path(__file__).resolve().parents[3]
out=pathlib.Path(sys.argv[1]);out.mkdir(parents=True,exist_ok=True)
BASE='5b18c600'
def original(path):return subprocess.check_output(['git','show',BASE+':'+path],cwd=ROOT,text=True)
s=original('src/ios/NativeOffloads/ModelUseOffloadBridge.swift')
a=s[s.index('    // MARK: - Generation Config Passthrough'):s.index('    /// Execute a raw passthrough request')]
b=s[s.index('    /// Parse the optional `image_endpoint`'):s.index('    /// Resolve the Codex text model')]
wrapper='''
    static func toLinuxPath(_ path: String) -> String { path }
    static func snapshot(_ input: String) -> [String: Any] {
        func nullable<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
        let raw = parsePassthroughEnvelope(input)
        let image = parseImagePassthrough(input)
        let config = parseImageGenerationConfig(input)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
        return [
            "passthrough": ["active":raw.active,"endpoint":nullable(raw.endpoint),"method":raw.method,
                "headers":raw.headers,"body":raw.body,"bodyMode":raw.bodyMode,"warnings":raw.warnings],
            "image":["body":image.body,"headers":image.headers,"path":nullable(image.path),"warnings":image.warnings],
            "chat":["body":parsed["extra_body"] as? [String:Any] ?? [:],"headers":image.headers,"warnings":image.warnings],
            "imageConfig":["prompt":nullable(config.prompt),"n":config.n,"size":nullable(config.size),
                "quality":nullable(config.quality),"endpointOverride":nullable(parseEndpointOverride(input)?.rawValue)],
            "generationConfig":nullable(parseGenerationConfig(input)),"customEndpoint":nullable(parseCustomEndpointPath(input))
        ]
    }
'''
(out/'Legacy.swift').write_text('import Foundation\nimport CoreFoundation\nenum ImageEndpointMode: String { case auto, imagesGenerations = "images_generations", chatCompletions = "chat_completions" }\nenum LegacyOptions {\n'+a+b+wrapper+'}\n')
s=original('src/android/app/src/main/java/com/usesenko/app/sandbox/offload/ModelUseOffloadHandler.kt')
a=s[s.index('    private data class ImageGenConfig('):s.index('    /**\n     * Execute a raw passthrough request')]
wrapper='''
    fun snapshot(input: String): JSONObject {
        fun value(v: Any?): Any = v ?: JSONObject.NULL
        val raw = parsePassthroughEnvelope(input)
        val imageWarnings = mutableListOf<String>()
        val image = parseImagePassthrough(input, imageWarnings)
        val chatWarnings = mutableListOf<String>()
        val body = parseChatExtraBody(input, chatWarnings)
        val headers = parseExtraHeaders(input, chatWarnings)
        val config = parseImageGenConfig(input)
        val mode = when(config.endpointOverride?.name) { "imagesGenerations" -> "images_generations"; "chatCompletions" -> "chat_completions"; "auto" -> "auto"; else -> null }
        return JSONObject().put("passthrough", JSONObject().put("active",raw.active).put("endpoint",value(raw.endpoint)).put("method",raw.method)
            .put("headers",JSONObject(raw.headers)).put("body",JSONObject(raw.body)).put("bodyMode",raw.bodyMode).put("warnings",JSONArray(raw.warnings)))
            .put("image",JSONObject().put("body",JSONObject(image.body)).put("headers",JSONObject(image.headers)).put("path",value(image.path)).put("warnings",JSONArray(imageWarnings)))
            .put("chat",JSONObject().put("body",JSONObject(body)).put("headers",JSONObject(headers)).put("warnings",JSONArray(chatWarnings)))
            .put("imageConfig",JSONObject().put("prompt",value(config.prompt)).put("n",config.n).put("size",value(config.size)).put("quality",value(config.quality)).put("endpointOverride",value(mode)))
            .put("customEndpoint",value(parseCustomEndpointPath(input)))
    }
'''
(out/'Legacy.kt').write_text('package com.usesenko.app.sandbox.offload\nimport org.json.JSONObject\nimport org.json.JSONArray\nimport com.usesenko.app.provider.safeOptString\ndata class NativeOffloadResult(val exitCode: Int,val output: String)\nobject LegacyOptions {\n'+a+wrapper+'}\n')
(out/'Endpoint.kt').write_text('package com.usesenko.app.data.model\nenum class ImageEndpointMode { auto, imagesGenerations, chatCompletions }\n')
(out/'LegacyHarness.kt').write_text((ROOT/'scripts/tests/model-options/Harness.kt').read_text().split('private fun readOptions')[0].replace('readOptions(input)','LegacyOptions.snapshot(input)'))
