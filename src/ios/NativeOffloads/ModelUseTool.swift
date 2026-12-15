import Foundation

/// `senko-model-use`: list, search and call the models configured in Senko
/// (`ModelUseOffloadBridge` does the work).
enum ModelUseTool {
    static let name = "senko-model-use"

    static let help = """
        senko-model-use - List, search, and invoke LLM models

        USAGE:
          senko-model-use <command> [options]

        COMMANDS:
          list                           List models you can use
          search <query>                 Search models by name or id
          run [options]                  Send messages to a model

        LIST / SEARCH OPTIONS:
          --all                          Show all configured models (default: agent loop only)
          --provider <name>              Filter by provider (e.g. Anthropic, OpenAI)
          --modality <type>              Filter by modality (image, audio, video, pdf, text)

        RUN OPTIONS:
          --model <id_or_name>           Model id, display name, or entry_id (required).
                                         Use qualified `<instance_label>/<model_id>` (e.g.
                                         `deepseek/deepseek-v4-flash`) to disambiguate when
                                         the same model_id is configured under multiple
                                         provider instances. See `list` output for labels.
          --provider <label_or_id>       Restrict --model lookup to a specific provider
                                         instance. Matches `instance_label` (case-insensitive)
                                         or instance UUID. Alternative to the qualified
                                         `<label>/<model_id>` form when --model id is ambiguous.
          --input <path>                 Path to input JSON file (OpenAI messages format)
          --prompt <text>                Inline user-message text. Mutually exclusive with --input.
          --prompt-file <path>           Read user-message text from file (plain text, not JSON).
          --output <path>                Path to write output (default: stdout)
          --system <text>                Custom system prompt. When omitted a short default is used
                                         describing the calling environment (a sub-call from the
                                         in-app agent loop). It explicitly does NOT assign the model
                                         an identity, and is echoed back as `injected_system_prompt`
                                         in the result. Pass --system '' to send none.
          --system-file <path>           Read system prompt from file
          --max-tokens <n>               Max output tokens (default: 4096)
          --temperature <n>              Temperature 0.0-2.0
          --stream                       Stream output token by token
          --endpoint <kind|path>         Force the endpoint for THIS call. Built-in kinds:
                                         auto (default) | images-gen | chat. ALSO accepts a
                                         CUSTOM PATH starting with "/" (e.g.
                                         /api/v3/images/generations) which replaces the
                                         ENTIRE path on the provider's own base URL host.
                                         Default follows the provider's saved preference.

        INPUT FORMAT (OpenAI Chat Completions JSON — the ONLY input format):
          The --input / stdin body MUST be OpenAI Chat Completions shape. It is
          provider-agnostic: standard fields are AUTOMATICALLY CONVERTED to
          whatever the selected model's provider (Anthropic, Gemini, OpenAI
          Responses, etc.) expects on the wire. Do NOT hand-write provider-
          native bodies as the primary input.
          {
            "messages": [
              {"role": "user", "content": "Hello"}
            ]
          }
          Or pass a single user message via stdin.

          AUDIO INPUT (audio_input models, e.g. gpt-4o-audio / Qwen-Audio):
            Add an input_audio content block to a user message (official
            OpenAI shape; forwarded verbatim on both the Chat Completions and
            Responses API paths). The model MUST declare the audio_input
            modality (see `list --modality audio`), otherwise the call fails
            with an explicit modality error.
            {"messages":[{"role":"user","content":[
              {"type":"text","text":"Write down what is said in this recording."},
              {"type":"input_audio","input_audio":{"data":"<base64 audio>","format":"wav"}}
            ]}]}
            "data" must be valid base64. "format" is optional and defaults to "wav".
            Audio input works with OpenAI-compatible providers only; the command
            refuses audio input for any other provider type.
            Note: a server with a dedicated speech-to-text endpoint, such as
            /v1/audio/transcriptions, wants a multipart/form-data upload. This command
            cannot send one, in passthrough mode either: passthrough bodies are JSON
            only. For transcription, call a chat model that takes audio, as above.

          Standard-mode extras (OpenAI-compatible providers, all endpoints):
            extra_body     object — merged VERBATIM into the final request body
                           (your keys win; `model` stays locked). Use for
                           provider fields our schema doesn't model, e.g.
                           OpenRouter web search: {"extra_body":{"plugins":
                           [{"id":"web"}]}} — these are NOT converted.
            extra_headers  string map — added to request headers; same-name
                           REPLACES the default (incl. auth headers).

        PASSTHROUGH MODE (raw escape hatch; response is NOT parsed):
          For endpoints/formats our schema doesn't model at all (video gen,
          TTS, provider-native APIs), add a top-level "passthrough" object:
            {"passthrough": {
               "endpoint": "/v1/audio/speech",   // "/abs/path" replaces the
                                                  // whole path on the provider's
                                                  // base host; omit = chat path
               "method":  "POST",                // default POST
               "headers": {"X-Custom": "1"},     // same-name REPLACES defaults
               "body":    {"input": "hi", "voice": "alloy"},
               "body_mode": "replace"            // replace = body IS the whole
                                                  // request body; merge (default)
                                                  // = layered over the converted
                                                  // OpenAI baseline, model locked
            }}
          Passthrough values are sent VERBATIM (no conversion). The response is
          returned RAW: full bytes to --output (required for binary), or inline
          text up to 64KB; the result JSON reports http_status, content_type,
          bytes and the fully-assembled endpoint_url. You (or a follow-up
          script) own parsing. OpenAI-compatible providers only for now.

        IMAGE GENERATION FIELDS (only for image_output models):
          IMPORTANT: image generation is SLOW — typically 1-5 minutes per
          request. When invoking this command from shell_execute, set the
          largest timeout you can (e.g. timeout: 600) so the generation isn't
          killed mid-render. The default tool timeout will often be too short.

          Use the SAME messages format as text models: put the image prompt
          in the user message, and image parameters under "generation_config".

          OpenAI-style (DALL-E / gpt-image-1 / gpt-image-2 etc.) — generation_config:
            n         integer, number of images (default 1)
            size      "1024x1024" | "1792x1024" | "1024x1792" | etc.
            quality   "standard" | "hd"

          Gemini image models (generation_config):
            aspect_ratio       "1:1" | "16:9" | "9:16" | "4:3" | "3:4"
            image_size         "512px" | "1K" | "2K" | "4K"
            number_of_images   integer, 1 to 4
            person_generation  "DONT_ALLOW" | "ALLOW_ADULT"

          Example (OpenAI image model):
            {"messages":[{"role":"user","content":"a red panda astronaut"}],
             "generation_config":{"size":"1792x1024","quality":"hd","n":1}}
          Example (Gemini image model):
            {"messages":[{"role":"user","content":"a red panda astronaut"}],
             "generation_config":{"aspect_ratio":"16:9","image_size":"2K"}}

        OPTIONS FOR EVERY COMMAND:
          --help, -h                     Print this help and exit with status 0; runs nothing else
          --compact                      Print the JSON on one line, not indented with sorted keys
          -q, --quiet                    Print only "data" ({} if none); on failure only "error"

        EXAMPLES:
          senko-model-use list
          senko-model-use list --modality image
          senko-model-use search gpt
          senko-model-use search flash --modality audio
          senko-model-use run --model gpt-4o --prompt 'Name three uses for a paperclip'
          senko-model-use run --model gpt-4o --prompt-file /var/senko/workspace/question.txt
          senko-model-use run --model gpt-4o --input /var/senko/workspace/input.json
          senko-model-use run --model OpenAI/gpt-4o --prompt 'Hello'
          senko-model-use run --model gpt-4o --provider OpenAI --prompt 'Hello'
          echo 'Say good morning in Spanish' | senko-model-use run --model gpt-4o
          senko-model-use run --model gpt-4o --prompt 'Hello' --output /var/senko/workspace/hi.txt
          senko-model-use run --model gpt-4o --system 'Be brief.' \\
              --input /var/senko/workspace/input.json --output /var/senko/workspace/out.txt

          The model and provider names here are illustrations, not a list of what is
          configured; `senko-model-use list` shows that. --output must be an absolute
          path.

        """

    /// Default system prompt when the caller passes neither --system nor
    /// --system-file. Some Responses-API providers reject requests without
    /// instructions, so it can't be dropped; it describes the calling
    /// environment and explicitly is not an identity, because sub-models took
    /// an identity line literally (upstream #103).
    private static let defaultSystemPrompt =
        "You are being called as a sub-agent from inside an app named Senko. This describes where the call comes from, "
        + "not who you are: keep your own identity. You are handling one focused task handed over by the parent agent loop. "
        + "Answer that request directly and briefly, without repeating it and without commentary about yourself or the process."

    static func run(_ call: NativeToolCall) -> Int32 {
        autoreleasepool {
            if call.wantsHelp { return call.help(help) }
            guard let command = call.subcommand else {
                _ = call.help(help)
                return call.usage("unknown", "No command specified. Use --help for usage.")
            }
            switch command {
            case "managed-mcp": return managedMCP(call)
            case "list": return list(call)
            case "search": return search(call)
            case "run": return runModel(call)
            default:
                _ = call.help(help)
                return call.usage(command, "Unknown command '\(command)'. Valid commands: list, search, run. Use --help for details.")
            }
        }
    }

    // MARK: - list / search

    private static func list(_ call: NativeToolCall) -> Int32 {
        let provider = call.value("--provider")
        let modality = call.value("--modality")
        let showAll = call.has("--all")
        let result = NativeTool.onMain {
            ModelUseOffloadBridge.listModels(provider: provider, modalityFilter: modality, showAll: showAll).json
        }
        return call.ok("list", result ?? [:])
    }

    private static func search(_ call: NativeToolCall) -> Int32 {
        let words = call.positionals
        guard !words.isEmpty else {
            return call.usage("search", "No search query provided. Usage: senko-model-use search <query>")
        }
        let query = words.joined(separator: " ")
        let provider = call.value("--provider")
        let modality = call.value("--modality")
        let showAll = call.has("--all")
        let result = NativeTool.onMain {
            ModelUseOffloadBridge.searchModels(query: query, modalityFilter: modality, showAll: showAll,
                                               provider: provider).json
        }
        return call.ok("search", result ?? [:])
    }

    // MARK: - run

    /// Host path of an input file the caller named, or nil when it can't be
    /// found. Callers report the original argument so the message shows the
    /// full path that was typed.
    private static func existingInputPath(_ call: NativeToolCall, _ path: String) -> String? {
        if path.isEmpty { return nil }
        if RustNativeInvocation.current != nil { return call.hostPath(path) }
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    /// `{"messages":[{"role":"user","content":text}]}` as JSON text.
    private static func userMessage(_ text: String) -> String? {
        let body = ["messages": [["role": "user", "content": text]]]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Reads a text file named by an option. On failure prints an `invalid_args`
    /// error and returns nil; the caller exits 2.
    private static func readText(_ call: NativeToolCall, _ path: String, notFound: String, readFailed: (String) -> String) -> String? {
        guard let hostPath = existingInputPath(call, path) else {
            call.fail("run", .invalidArgs, "\(notFound): \(path)")
            return nil
        }
        do {
            return try String(contentsOfFile: hostPath, encoding: .utf8)
        } catch {
            call.fail("run", .invalidArgs, readFailed(error.localizedDescription))
            return nil
        }
    }

    private static func runModel(_ call: NativeToolCall) -> Int32 {
        guard let model = call.value("--model") else {
            return call.usage("run", "--model is required. Usage: senko-model-use run --model <id_or_name>")
        }
        // Disambiguates when several provider instances expose the same model id.
        let provider = call.value("--provider")
        let inputPath = call.value("--input")
        let promptText = call.value("--prompt")
        let promptFile = call.value("--prompt-file")
        let outputPath = call.value("--output")
        var systemPrompt = call.value("--system")
        let systemFile = call.value("--system-file")
        let endpoint = call.value("--endpoint")
        let stream = call.has("--stream")

        var maxTokens = call.value("--max-tokens").map { Int(($0 as NSString).intValue) } ?? 4096
        if maxTokens <= 0 { maxTokens = 4096 }
        let temperature = call.value("--temperature").map { ($0 as NSString).doubleValue } ?? -1  // -1: not set

        if let systemFile, systemPrompt == nil {
            guard let text = readText(call, systemFile, notFound: "System file not found",
                                      readFailed: { "Failed to read system file \(systemFile): \($0)" }) else {
                return NativeTool.Exit.invalidArgs
            }
            systemPrompt = text
        }

        // --prompt / --prompt-file are plain user-message text; --input wins over both.
        var prompt = promptText
        if prompt == nil, let promptFile {
            guard let text = readText(call, promptFile, notFound: "Prompt file not found",
                                      readFailed: { "Failed to read prompt file: \($0)" }) else {
                return NativeTool.Exit.invalidArgs
            }
            prompt = text
        }

        var inputJSON: String?
        if let inputPath {
            guard let text = readText(call, inputPath, notFound: "Input file not found",
                                      readFailed: { "Failed to read input file: \($0)" }) else {
                return NativeTool.Exit.invalidArgs
            }
            inputJSON = text
        } else if let prompt, !prompt.isEmpty {
            inputJSON = userMessage(prompt)
        } else if let piped = call.readStdin(), !piped.isEmpty {
            // JSON passes through; plain text becomes a single user message.
            let trimmed = piped.trimmingCharacters(in: .whitespacesAndNewlines)
            inputJSON = trimmed.hasPrefix("{") || trimmed.hasPrefix("[") ? piped : userMessage(piped)
        }
        guard var inputJSON, !inputJSON.isEmpty else {
            return call.usage("run", "No input provided. Use one of: --input <path>, --prompt <text>, --prompt-file <path>, or pipe text/JSON via stdin.")
        }

        // An explicit `--system ''` is kept: it sends no system prompt.
        let injectedSystemPrompt = systemPrompt == nil
        let system = systemPrompt ?? defaultSystemPrompt

        // --endpoint rides in the input JSON as image_endpoint; ModelUseOptions
        // validates it. Non-object input is left alone.
        if let endpoint, let data = inputJSON.data(using: .utf8),
           var object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            object["image_endpoint"] = endpoint
            if let patched = try? JSONSerialization.data(withJSONObject: object),
               let text = String(data: patched, encoding: .utf8) {
                inputJSON = text
            }
        }

        // The host doesn't inherit the shell's cwd, so --output must be absolute.
        var outputHostPath: String?
        if let outputPath {
            guard outputPath.hasPrefix("/") else {
                return call.usage("run", "--output must be an absolute path, got \"\(outputPath)\". senko-model-use runs on the host and does not inherit the shell's current directory, so relative paths can't be resolved. Use an absolute path like /var/senko/workspace/out.jpg.")
            }
            guard let hostPath = call.hostPathForWriting(outputPath) else {
                return call.usage("run", "--output path \"\(outputPath)\" is not writable from the Linux environment. Use a path like /var/senko/workspace/out.jpg.")
            }
            outputHostPath = hostPath
        }

        let outcome = RunOutcome()
        // Streaming writes tokens straight to stdout. The bridge echoes the
        // default prompt as `injected_system_prompt` when it was sent.
        let handle = ModelUseOffloadBridge.runModel(
            idOrName: model, providerFilter: provider, inputJSON: inputJSON, systemPrompt: system,
            maxTokens: maxTokens, temperature: temperature, outputHostPath: outputHostPath,
            streamFd: stream ? call.stdout : -1, systemPromptIsDefault: injectedSystemPrompt
        ) { data, error in
            outcome.finish(data, error)
        }
        // Checked separately: a timeout must not pass as a run that returned nothing.
        guard NativeTool.wait(outcome.done, seconds: runTimeout) else {
            handle.cancel()
            if NativeTool.isCancelled { return call.fail("run", .internalError, "model request was cancelled") }
            return call.fail("run", .internalError, "model request timed out after \(Int(runTimeout))s")
        }
        let (result, errorMessage) = outcome.value
        if let errorMessage {
            return call.fail("run", .internalError, errorMessage)
        }

        // A streamed answer is already on stdout; routes that don't stream
        // (images, passthrough) still print their result.
        if printsResult(result) {
            call.ok("run", result ?? [:])
        }
        // Passthrough results carry the provider's HTTP status; non-2xx exits
        // non-zero (the raw body was still delivered) so scripts see it in $?.
        if result?["passthrough"] as? Bool == true {
            let status = result?["http_status"] as? Int ?? 0
            if status < 200 || status >= 300 { return NativeTool.Exit.error }
        }
        return NativeTool.Exit.success
    }

    // MARK: - managed-mcp

    /// Relays one MCP message to Senko's managed backend and prints the raw
    /// JSON-RPC reply (compact, no envelope). Used by the guest's MCP shim.
    private static func managedMCP(_ call: NativeToolCall) -> Int32 {
        guard let input = call.value("--json") else { return call.usage("managed-mcp", "--json <message> is required.") }
        guard input.utf16.count <= 16000 else {
            return call.usage("managed-mcp", "--json is too large (\(input.utf16.count) UTF-16 units; the limit is 16000).")
        }
        let outcome = RunOutcome()
        ModelUseOffloadBridge.managedMCP(input) { reply in
            outcome.finish(reply, nil)
        }
        // A token refresh plus the 130 s request, under the sandbox bridge's 280 s limit.
        guard outcome.done.wait(timeout: .now() + 230) == .success else {
            // The relay is still waiting, so a paid call may have gone through: warn
            // here rather than leave the guest shim to report a plain failure.
            guard let warning = ModelUseManagedMCP.lostReply(to: input) else { return NativeTool.Exit.error }
            call.write(NativeTool.render(warning, compact: true, quiet: false), to: call.stdout)
            return NativeTool.Exit.success
        }
        call.write(NativeTool.render(outcome.value.result ?? [:], compact: true, quiet: false), to: call.stdout)
        return NativeTool.Exit.success
    }

    /// A streamed answer is already on stdout; every other result is printed.
    static func printsResult(_ result: [String: Any]?) -> Bool {
        result?["streamed"] as? Bool != true
    }

    /// How long `run` waits for the model, matching the help text.
    static let runTimeout: TimeInterval = 600
}

/// The completion of a bridge call, written once from any thread and read by
/// the waiting tool thread.
private final class RunOutcome: @unchecked Sendable {
    let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var result: [String: Any]?
    private var error: String?
    private var finished = false

    func finish(_ result: [String: Any]?, _ error: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        self.result = result
        self.error = error
        done.signal()
    }

    var value: (result: [String: Any]?, error: String?) {
        lock.lock(); defer { lock.unlock() }
        return (result, error)
    }
}
