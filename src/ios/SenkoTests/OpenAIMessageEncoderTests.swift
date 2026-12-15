import Foundation
import XCTest
#if !SWIFT_PACKAGE
@testable import Senko
#endif

final class OpenAIMessageEncoderTests: XCTestCase {
    private let formats: [OpenAIMessageEncoder.Format] = [.chatCompletions, .responses]

    private func canonical(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    }

    func testPlainMessagesKeepScalarTextIncludingEmptyContent() throws {
        for role: LLMMessage.Role in [.user, .assistant] {
            for text in ["", "hello", " \n", "e\u{301}\0👩🏽‍💻"] {
                for format in formats {
                    let message = LLMMessage(role: role, content: text)
                    XCTAssertEqual(try canonical(OpenAIMessageEncoder.encode(message, format: format)),
                                   try canonical(["role": role.rawValue, "content": text]))
                }
            }
        }
    }

    func testChatAttachmentEnvelopesAndOrdering() throws {
        let message = LLMMessage(role: .user, content: "caption",
            images: [.init(mimeType: "image/png", data: Data([0, 1, 255])),
                     .init(mimeType: "custom", data: Data())],
            audios: [.init(format: "wav", base64Data: "YWJj"),
                     .init(format: "mp3", base64Data: "ZGVm")])
        let expected: [String: Any] = ["role": "user", "content": [
            ["type": "image_url", "image_url": ["url": "data:image/png;base64,AAH/"]],
            ["type": "image_url", "image_url": ["url": "data:custom;base64,"]],
            ["type": "input_audio", "input_audio": ["data": "YWJj", "format": "wav"]],
            ["type": "input_audio", "input_audio": ["data": "ZGVm", "format": "mp3"]],
            ["type": "text", "text": "caption"],
        ]]
        XCTAssertEqual(try canonical(OpenAIMessageEncoder.encode(message, format: .chatCompletions)),
                       try canonical(expected))
    }

    func testResponsesImageURLsAreFlatAndTextUsesInputType() throws {
        let message = LLMMessage(role: .assistant, content: "caption",
            images: [.init(mimeType: "image/png", data: Data([0, 1, 255]))],
            audios: [.init(format: "wav", base64Data: "YWJj")])
        let expected: [String: Any] = ["role": "assistant", "content": [
            ["type": "input_image", "image_url": "data:image/png;base64,AAH/"],
            ["type": "input_audio", "input_audio": ["data": "YWJj", "format": "wav"]],
            ["type": "input_text", "text": "caption"],
        ]]
        XCTAssertEqual(try canonical(OpenAIMessageEncoder.encode(message, format: .responses)),
                       try canonical(expected))
    }

    func testEmptyAttachmentsStillUseArrayWithoutEmptyTextBlock() throws {
        for format in formats {
            let image = LLMMessage(role: .user, content: "", images: [.init(mimeType: "", data: Data())])
            let audio = LLMMessage(role: .user, content: "", audios: [.init(format: "", base64Data: "")])
            for message in [image, audio] {
                let parts = try XCTUnwrap(OpenAIMessageEncoder.encode(message, format: format)["content"] as? [[String: Any]])
                XCTAssertEqual(parts.count, 1)
                XCTAssertNil(parts[0]["text"])
            }
        }
    }

    func testAudioStringsAreOpaqueAndBytePreserved() throws {
        let payload = "not base64\n\0e\u{301} 👩🏽‍💻"
        let message = LLMMessage(role: .assistant, content: "",
            audios: [.init(format: "custom\n\0", base64Data: payload)])
        let expected: [String: Any] = ["role": "assistant", "content": [
            ["type": "input_audio", "input_audio": ["data": payload, "format": "custom\n\0"]]
        ]]
        for format in formats {
            XCTAssertEqual(try canonical(OpenAIMessageEncoder.encode(message, format: format)),
                           try canonical(expected))
        }
    }

    func testWhitespaceAndUnicodeTextSurviveAlongsideAttachments() throws {
        for text in [" ", "\n\t", "e\u{301}\0👩🏽‍💻"] {
            for format in formats {
                let message = LLMMessage(role: .user, content: text,
                    audios: [.init(format: "wav", base64Data: "")])
                let parts = try XCTUnwrap(OpenAIMessageEncoder.encode(message, format: format)["content"] as? [[String: Any]])
                XCTAssertEqual(parts.count, 2)
                XCTAssertEqual(Array(try XCTUnwrap(parts.last?["text"] as? String).utf8), Array(text.utf8))
            }
        }
    }
}
