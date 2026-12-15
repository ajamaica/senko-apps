import SwiftUI
import StoreKit
import Security
import CryptoKit
import DeviceCheck

private struct ClipMessage: Identifiable {
    let id = UUID()
    let role: String
    var text: String
}

/// A deliberately small client. No tool declarations, executor, attachments, or shell.
@MainActor
private final class ClipChat: ObservableObject {
    @Published var messages: [ClipMessage] = []
    @Published var busy = false
    @Published var error: String?
    @Published var retryText: String?
    private var task: Task<Void, Never>?
    /// No redirect is followed: the bearer token would go with it.
    private let session = URLSession(configuration: .ephemeral, delegate: ClipNoRedirects(), delegateQueue: nil)
    private let credential: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.usesenko.clip.chat",
        kSecAttrAccount as String: "anonymous-session"
    ]
    var hasReply: Bool { messages.contains { $0.role == "assistant" && !$0.text.isEmpty } }
    var full: Bool { messages.filter { $0.role == "user" }.count >= 6 }

    func stop() { task?.cancel() }

    func send(_ text: String) {
        guard !busy, !full, !text.isEmpty, text.count <= 2000 else { return }
        error = nil
        retryText = nil
        messages.append(ClipMessage(role: "user", text: text))
        busy = true
        task = Task {
            defer { busy = false }
            do {
                let token = try await accessToken()
                try Task.checkCancellation()
                let prompt = "You are Senko, a helpful concise assistant in a text-only trial. You have no tools, terminal, web access, device access, image generation, or ability to execute actions. Never claim to perform actions. Help with questions, explanations, ideas, and drafting text. For phone automation explain that the full Senko app is needed."
                var history = [["role": "system", "content": prompt]]
                history += messages.filter { !$0.text.isEmpty }.map { ["role": $0.role, "content": $0.text] }
                var request = request("/v1/chat/completions", token: token)
                request.httpBody = try JSONSerialization.data(withJSONObject: [
                    "model": "senko-default", "messages": history, "stream": true, "max_tokens": 512
                ])
                let (bytes, response) = try await session.bytes(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                guard http.statusCode == 200 else { throw ChatFailure(status: http.statusCode) }
                guard http.value(forHTTPHeaderField: "Content-Type")?.contains("text/event-stream") == true else {
                    throw URLError(.badServerResponse)
                }
                messages.append(ClipMessage(role: "assistant", text: ""))
                var done = false
                var received = 0
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    received += line.utf8.count
                    guard received < 1_000_000 else { throw URLError(.dataLengthExceedsMaximum) }
                    guard line.hasPrefix("data:") else { continue }
                    let value = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if value == "[DONE]" { done = true; break }
                    guard let data = value.data(using: .utf8),
                          let event = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                    if event["error"] != nil { throw URLError(.networkConnectionLost) }
                    if let choices = event["choices"] as? [[String: Any]],
                       let delta = choices.first?["delta"] as? [String: Any],
                       let content = delta["content"] as? String {
                        messages[messages.count - 1].text += content
                    }
                }
                guard done, messages.last?.text.isEmpty == false else { throw URLError(.networkConnectionLost) }
            } catch {
                if Task.isCancelled { self.error = "Reply stopped." }
                else if let failure = error as? ChatFailure {
                    switch failure.status {
                    case 429: self.error = "Your free allowance is used for now. Please try again later."
                    case 401, 403: self.error = "This trial session is no longer available. You can continue in the full app."
                    default: self.error = "Senko couldn’t reply right now. Please try again later."
                    }
                } else if error is CredentialFailure {
                    self.error = "Senko couldn’t securely start this session. Please reopen the preview and try again."
                } else { self.error = "The reply was interrupted. Check your connection and try again." }
                // Keep partial answers visible; remove unanswered prompts so a failed call can be retried.
                if messages.last?.role == "assistant", messages.last?.text.isEmpty == true { messages.removeLast() }
                if messages.last?.role == "user" { retryText = messages.removeLast().text }
            }
        }
    }

    private struct ChatFailure: Error { let status: Int }
    private struct CredentialFailure: Error {}

    private func request(_ path: String, token: String? = nil) -> URLRequest {
        var request = URLRequest(url: URL(string: "https://api.senko.computer" + path)!)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func accessToken() async throws -> String {
        var query = credential
        query[kSecReturnData as String] = true
        var stored: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &stored)
        if status == errSecSuccess, let data = stored as? Data, let token = String(data: data, encoding: .utf8) { return token }
        guard status == errSecItemNotFound else { throw CredentialFailure() }
        var registration = request("/v1/auth/guest")
        registration.httpBody = await attestation()
        let (data, response) = try await session.data(for: registration)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw ChatFailure(status: http.statusCode) }
        guard let body = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = body["access_token"] as? String, token.hasPrefix("sg_") else { throw URLError(.cannotParseResponse) }
        var item = credential
        item[kSecValueData as String] = Data(token.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw CredentialFailure() }
        return token
    }

    /// App Attest proof for a one-time server challenge; nil when unavailable, letting
    /// the backend decide whether unattested previews are still allowed.
    private func attestation() async -> Data? {
        let service = DCAppAttestService.shared
        guard service.isSupported,
              let reply = try? await session.data(for: request("/v1/auth/guest/challenge")),
              (reply.1 as? HTTPURLResponse)?.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
              body["enabled"] as? Bool == true,
              let challenge = body["challenge"] as? String else { return nil }
        do {
            let keyID = try await service.generateKey()
            let object = try await service.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: Data(challenge.utf8))))
            return try JSONSerialization.data(withJSONObject: ["attestation": [
                "platform": "ios", "challenge": challenge, "key_id": keyID,
                "attestation": object.base64EncodedString(),
            ]])
        } catch { return nil }
    }
}

struct ClipExperienceView: View {
    @StateObject private var chat = ClipChat()
    @State private var draft = ""
    @State private var showStore = false
    // The App Clip target compiles the Style token files (not the components), so this view uses tokens only.
    private let paper = SenkoColor.paper
    private let ink = SenkoColor.ink
    private let accent = SenkoColor.ember

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: SenkoSpace.s10) {
                Image("SenkoMark").resizable().scaledToFit().frame(width: 28, height: 28)
                Text("senko").font(.title2.weight(.semibold)) // style: exception (Brand marks and mascot: the senko wordmark keeps its drawn size and weight)
                Spacer()
                Text("Free preview").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }.padding(SenkoSpace.s24)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if chat.messages.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("A little help,\nright here.")
                                    .senkoType(.display)
                                Text("Ask a question, find an idea, or draft a message.")
                                    .senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
                                ForEach(["Help me write a thank-you message", "Explain something complicated simply", "Give me an idea for a tiny app"], id: \.self) { suggestion in
                                    Button { draft = suggestion } label: {
                                        HStack { Text(suggestion).senkoType(.headline, plain: true).multilineTextAlignment(.leading); Spacer(); Image(systemName: "arrow.up.backward") }
                                            .padding(SenkoSpace.s16).frame(maxWidth: .infinity, alignment: .leading)
                                            .background(accent.opacity(SenkoOpacity.bannerTint), in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
                                    }.buttonStyle(.plain)
                                }
                                Text("Text chat only · Limited free usage\nMessages are sent to Senko to generate replies.")
                                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            }.padding(.top, 24)
                        }
                        ForEach(chat.messages) { message in
                            Text(displayText(message))
                                .textSelection(.enabled)
                                .padding(message.role == "user" ? SenkoSpace.s16 : 0)
                                .background(message.role == "user" ? accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.lg))
                                .frame(maxWidth: .infinity, alignment: message.role == "user" ? .trailing : .leading)
                        }
                        if let error = chat.error {
                            Text(error).senkoType(.footnote).foregroundStyle(accent).accessibilityIdentifier("clip.error")
                            if let retryText = chat.retryText {
                                Button { draft = retryText } label: { Label("Edit and try again", systemImage: "pencil") }
                                    .senkoType(.footnote, emphasis: true)
                            }
                        }
                        if chat.full && !chat.busy { Text("That’s the end of this short preview. Thanks for trying Senko.").senkoType(.headline, plain: true) }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(.horizontal, 24).padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.messages.last?.text) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: chat.busy) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .frame(maxWidth: 700).frame(maxWidth: .infinity)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .background(paper).foregroundStyle(ink).tint(accent)
        .onDisappear { chat.stop() }
        #if APPCLIP
        .appStoreOverlay(isPresented: $showStore) { SKOverlay.AppClipConfiguration(position: .bottom) }
        #endif
    }

    private func displayText(_ message: ClipMessage) -> AttributedString {
        let text = message.text.isEmpty ? "Thinking…" : message.text
        guard message.role == "assistant" else { return AttributedString(text) }
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    private var composer: some View {
        VStack(spacing: 12) {
            #if APPCLIP
            if chat.hasReply || chat.full {
                Button { showStore = true } label: { Label("Get Senko for phone tasks and more", systemImage: "arrow.down.app") }
                    .senkoType(.footnote)
            }
            #endif
            HStack(alignment: .bottom, spacing: 12) {
                TextField("Ask Senko…", text: $draft, axis: .vertical)
                    .lineLimit(1...5).padding(.vertical, 12)
                    .accessibilityIdentifier("clip.input")
                    .disabled(chat.full)
                if chat.busy {
                    Button { chat.stop() } label: { Image(systemName: "stop.fill").frame(width: 48, height: 48) }
                        .accessibilityLabel("Stop reply")
                } else {
                    Button {
                        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        chat.send(text)
                        draft = ""
                    } label: {
                        Image(systemName: "arrow.up").senkoIcon(SenkoIconSize.control, weight: .bold)
                            .frame(width: 48, height: 48)
                            .background(accent.opacity(0.15), in: Circle())
                    }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 2000 || chat.full)
                        .opacity(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.count > 2000 || chat.full ? 0.4 : 1)
                        .accessibilityLabel("Send message").accessibilityIdentifier("clip.send")
                }
            }.padding(10).padding(.leading, 10)
                .background(ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 28)) // style: exception (Chat content: the App Clip ask box keeps the composer's shape)
            if draft.count > 2000 { Text("Keep your message under 2,000 characters.").senkoType(.caption).foregroundStyle(accent) }
        }.padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: 700).frame(maxWidth: .infinity).background(paper)
    }
}

/// The clip talks to one fixed host; a redirect is never followed, so its
/// bearer token is never sent elsewhere.
private final class ClipNoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
