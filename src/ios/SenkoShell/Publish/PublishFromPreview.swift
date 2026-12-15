import SwiftUI
import UIKit

/// Where a chat's files live on this phone, by the guest folder each one is mounted at. The same
/// table the sandbox mounts, read here without the sandbox so a screen never waits on it.
enum PublishRoots {
    static func table(chat: String) -> [(target: String, source: URL)] {
        var table: [(String, URL)] = [(SenkoPaths.Guest.shared, AIChatViewModel.senkoSharedPersistentDir)]
        // The same characters the sandbox accepts in a chat id: it becomes a folder name.
        let plain = chat.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 }
        if !chat.isEmpty, plain {
            for bucket in ["workspace", "attachments"] {
                table.append(("/var/senko/\(bucket)", AIChatViewModel.senkoPersistentBase.appendingPathComponent(chat).appendingPathComponent(bucket)))
            }
        }
        for mount in ExecutionCoordinator.runtimeExternalMounts { table.append((mount.target, mount.source)) }
        return table.map { ($0.0, $0.1.resolvingSymlinksInPath()) }
    }

    /// The guest folder that holds `file`, when it is one a person may publish: below a root, not
    /// the root itself, and reached without a link. Nil otherwise.
    static func folder(holding file: URL, chat: String) -> PublishFolder.Path? {
        let folder = file.deletingLastPathComponent().standardizedFileURL.path
        for (target, source) in table(chat: chat) {
            for root in Set([source.path, source.standardizedFileURL.path]) where folder.hasPrefix(root + "/") {
                let below = folder.dropFirst(root.count + 1).split(separator: "/").map(String.init)
                guard !below.isEmpty, !below.contains(".."), PublishFolder.open(root: source, below: below) != nil,
                      let path = PublishFolder.parse(target + "/" + below.joined(separator: "/"), cwd: "/") else { return nil }
                return path
            }
        }
        return nil
    }
}

extension PublishTool.Environment {
    /// Publishing started by the person's own tap in the app. The tap is the proof that someone is
    /// there; the first publish of a folder and every delete still show the sheet.
    static func tapped(chat: String) -> PublishTool.Environment {
        PublishTool.Environment(
            chat: chat,
            root: { target in PublishRoots.table(chat: chat).first { $0.target == target }?.source },
            pack: { try PublishPacker.pack(directory: $0, fallbackName: $1) },
            backend: PublishBackend(dependencies: .live),
            attended: { true },
            ask: { await PublishConsentCoordinator.shared.ask($0) },
            links: .shared)
    }
}

/// What to tell the person when publishing fails. The backend's own sentence is shown when it sent
/// one; the app's refusals, written for the agent, get a line of their own.
enum PublishMessages {
    static func text(for error: Error) -> String {
        guard let error = error as? PublishError else { return AppLocalized("That did not work. Try again.") }
        switch error.code {
        case "unavailable": return AppLocalized("Publishing is not available right now.")
        case "subscription_required": return AppLocalized("Publishing needs a Senko subscription.")
        case "missing_index": return AppLocalized("This folder needs an index.html file.")
        case "too_large", "too_many_files": return AppLocalized("This app is too large to publish. The limit is 20 MB and 1,000 files.")
        default: return error.status > 0 && !error.message.isEmpty ? error.message : AppLocalized("That did not work. Try again.")
        }
    }
}

/// Publish and Update for the web preview: the folder that holds the previewed page, through the
/// same flow the `senko-publish` command runs.
@MainActor
final class PublishFromPreview: ObservableObject {
    enum State: Equatable {
        /// The page's folder cannot be published (it is a root itself, or outside the chat's files).
        case hidden
        case canPublish
        case published(url: String?)
        case working
        /// `updated`: the folder's app already existed, so this replaced what its address serves.
        case done(url: String?, updated: Bool)
        case failed(message: String)
    }

    @Published private(set) var state: State

    private let path: PublishFolder.Path?
    /// The folder on disk this was made for, to tell whether the preview still shows a page in it.
    private let pageFolder: URL?
    private let environment: PublishTool.Environment
    private let copy: (String) -> Void
    private let open: (URL) -> Void

    convenience init(fileURL: URL, chat: String?) {
        let chat = chat ?? ""
        self.init(path: PublishRoots.folder(holding: fileURL, chat: chat), environment: .tapped(chat: chat),
                  copy: { UIPasteboard.general.string = $0 }, open: { UIApplication.shared.open($0) },
                  pageFolder: fileURL.standardizedFileURL.deletingLastPathComponent())
    }

    /// Whether `page`, the address the preview shows right now, is a file in this folder. The menu
    /// asks at the moment of the tap: the page can change (a link to another folder, or to the web)
    /// an instant before the preview has caught up, and a tap must never publish or update the
    /// folder of a page that is no longer on screen.
    func isFor(page: String) -> Bool {
        guard let pageFolder else { return true }
        guard let url = URL(string: page), url.isFileURL else { return false }
        return url.standardizedFileURL.deletingLastPathComponent() == pageFolder
    }

    init(path: PublishFolder.Path?, environment: PublishTool.Environment,
         copy: @escaping (String) -> Void, open: @escaping (URL) -> Void, pageFolder: URL? = nil) {
        self.path = path
        self.pageFolder = pageFolder
        self.environment = environment
        self.copy = copy
        self.open = open
        state = .hidden
        state = resting
    }

    #if DEBUG
    /// A model that only shows `state`, for the debug gallery.
    convenience init(showing state: State) {
        self.init(path: nil, environment: .tapped(chat: ""), copy: { _ in }, open: { _ in })
        self.state = state
    }
    #endif

    /// Whether this device already has an app for the folder.
    var isPublished: Bool {
        guard let path else { return false }
        return environment.links.appID(chat: environment.chat, folder: path.folder) != nil
    }

    /// The app's public address, once a deploy has told this device what it is.
    var address: String? {
        guard let path else { return nil }
        return environment.links.url(chat: environment.chat, folder: path.folder)
    }

    private var resting: State {
        guard path != nil else { return .hidden }
        return isPublished ? .published(url: address) : .canPublish
    }

    /// Publishes the folder, or updates its app. Does nothing while one is already running.
    func publish() async {
        guard let path, state != .working else { return }
        state = .working
        do {
            let deployed = try await PublishFlow.deploy(path, environment: environment)
            state = .done(url: deployed.app.url, updated: !deployed.created)
        } catch let error as PublishError where error.code == "cancelled" {
            // The person closed the sheet: nothing happened, nothing to report.
            state = resting
        } catch {
            state = .failed(message: PublishMessages.text(for: error))
        }
    }

    /// Puts the result away.
    func dismissResult() {
        if state != .working { state = resting }
    }

    func copyLink() {
        if let address { copy(address) }
    }

    func openInBrowser() {
        if let address, let url = URL(string: address) { open(url) }
    }
}

/// The preview menu's publishing rows.
// style: exception (System alerts, menus and lists: the rows of the preview's system menu; draws nothing of its own)
struct PublishMenuItems: View {
    @ObservedObject var model: PublishFromPreview
    /// The address the preview shows at the moment of a tap.
    var currentPage: () -> String

    var body: some View {
        if model.state != .hidden {
            Section {
                Button { if model.isFor(page: currentPage()) { Task { await model.publish() } } } label: {
                    Label(AppLocalized(model.isPublished ? "Update published app" : "Publish"), systemImage: "arrow.up.circle")
                }
                .disabled(model.state == .working)
                if model.isPublished, model.address != nil {
                    Button { if model.isFor(page: currentPage()) { model.copyLink() } } label: {
                        Label(AppLocalized("Copy published link"), systemImage: "link")
                    }
                    Button { if model.isFor(page: currentPage()) { model.openInBrowser() } } label: {
                        Label(AppLocalized("Open published app"), systemImage: "globe")
                    }
                }
            }
        }
    }
}

/// Progress and the result of a publish, shown over the bottom of the preview it was started from.
struct PublishResultBar: View {
    @ObservedObject var model: PublishFromPreview
    /// "Copy link" reads "Copied" for a moment after a tap.
    @State private var copied = false

    var body: some View {
        switch model.state {
        case .working:
            bar {
                HStack(spacing: SenkoSpace.s10) {
                    SenkoSpinner()
                    Text(AppLocalized("Publishing…")).senkoType(.body, emphasis: true)
                    Spacer(minLength: 0)
                }.frame(minHeight: SenkoControl.hitArea)
            }
        case .done(let url, let updated):
            bar {
                heading(AppLocalized(updated ? "Updated (published app)" : "Published"),
                        detail: url.map(Self.host), symbol: "checkmark.circle.fill", color: SenkoColor.ember)
                if let url {
                    ViewThatFits(in: .horizontal) {
                        // A row only when every label fits whole on one line.
                        HStack(spacing: SenkoSpace.s8) { open.fixedSize(); copy.fixedSize(); share(url).fixedSize() }
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                            open
                            HStack(spacing: SenkoSpace.s8) { copy.fixedSize(); share(url).fixedSize() }
                        }
                        VStack(alignment: .leading, spacing: SenkoSpace.s8) { open; copy; share(url) }
                    }
                }
            }
        case .failed(let message):
            bar {
                heading(message, detail: nil, symbol: "exclamationmark.triangle", color: SenkoColor.error)
                Button { Task { await model.publish() } } label: { Label(AppLocalized("Try again"), systemImage: "arrow.clockwise") }
                    .buttonStyle(.senko(.secondary))
            }
        case .hidden, .canPublish, .published:
            EmptyView()
        }
    }

    /// The address as people say it: without the scheme.
    static func host(_ url: String) -> String {
        URL(string: url)?.host ?? url
    }

    private var open: some View {
        Button(action: model.openInBrowser) { Label(AppLocalized("Open"), systemImage: "globe") }
            .buttonStyle(.senko(.primary))
    }

    private var copy: some View {
        Button {
            model.copyLink()
            copied = true
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                copied = false
            }
        } label: {
            Label(AppLocalized(copied ? "Copied" : "Copy link"), systemImage: copied ? "checkmark" : "link")
        }
        .buttonStyle(.senko(.secondary))
    }

    @ViewBuilder private func share(_ url: String) -> some View {
        if let address = URL(string: url) {
            ShareLink(item: address) { Label(AppLocalized("Share"), systemImage: "square.and.arrow.up") }
                .buttonStyle(.senko(.secondary))
        }
    }

    private func heading(_ text: String, detail: String?, symbol: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: SenkoSpace.s12) {
            Image(systemName: symbol).senkoIcon(SenkoIconSize.large).foregroundStyle(color)
                .frame(minHeight: SenkoControl.hitArea).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(text).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea, alignment: .leading)
            Button(action: model.dismissResult) { SenkoCircleLabel(symbol: "xmark") }
                .buttonStyle(.plain).accessibilityLabel(AppLocalized("Close"))
        }
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s12) { content() }
            .foregroundStyle(SenkoColor.ink)
            .padding(.leading, SenkoSpace.s16).padding(.trailing, SenkoSpace.s8).padding(.top, SenkoSpace.s8).padding(.bottom, SenkoSpace.s16)
            .frame(maxWidth: 520, alignment: .leading)
            .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.xl))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xl).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
            .padding(.horizontal, SenkoSpace.s16).padding(.bottom, SenkoSpace.s12)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("publish-result")
    }
}
