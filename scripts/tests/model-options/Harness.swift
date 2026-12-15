import Foundation
@main struct Harness {
    static func main() throws {
        let lines = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).split(separator: "\n")
        for line in lines {
            let test = try JSONSerialization.jsonObject(with: Data(line.utf8)) as! [String: Any]
            let input = test["input"] as! String
            #if BASELINE
            let output = LegacyOptions.snapshot(input)
            #else
            let options = try ModelUseOptions(input)
            func nullable<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
            let raw = options.passthrough, image = options.image, chat = options.chat, config = options.imageConfig
            let output: [String: Any] = [
                "passthrough": ["active":raw.active,"endpoint":nullable(raw.endpoint),"method":raw.method,
                    "headers":raw.headers,"body":raw.body,"bodyMode":raw.bodyMode,"warnings":raw.warnings],
                "image":["body":image.body,"headers":image.headers,"path":nullable(image.path),"warnings":image.warnings],
                "chat":["body":chat.body,"headers":chat.headers,"warnings":chat.warnings],
                "imageConfig":["prompt":nullable(config.prompt),"n":config.n,"size":nullable(config.size),
                    "quality":nullable(config.quality),"endpointOverride":nullable(config.endpointOverride)],
                "generationConfig":nullable(options.generationConfig),"customEndpoint":nullable(options.customEndpoint)
            ]
            #endif
            let bytes = try JSONSerialization.data(withJSONObject: ["id": test["id"]!, "output": output], options: [.sortedKeys])
            print(String(decoding: bytes, as: UTF8.self))
        }
    }
}
