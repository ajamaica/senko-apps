// swiftc src/ios/SenkoClip/ClipInvocation.swift scripts/tests/AppClipChecks.swift -o /tmp/clip-checks && /tmp/clip-checks
import Foundation

@main
struct AppClipChecks {
    static func main() {
        precondition(ClipArtifact.parse(URL(string: "https://senko.computer/clip/chat")!) == .chat)
        for link in ["http://senko.computer/clip/chat", "https://evil.example/clip/chat", "https://senko.computer.evil.example/clip/chat", "https://user@senko.computer/clip/chat", "https://senko.computer:444/clip/chat", "https://senko.computer/clip/chat?prompt=hello", "https://senko.computer/clip/pairs", "https://senko.computer/clip/%63hat", "https://senko.computer/clip/chat#other"] {
            precondition(ClipArtifact.parse(URL(string: link)!) == nil, link)
        }
        print("App Clip chat invocation checks passed")
    }
}
