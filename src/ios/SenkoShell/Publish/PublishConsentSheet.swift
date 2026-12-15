import SwiftUI

/// The sheet that stands between the agent and the web: what will be published, replaced or deleted,
/// who can see it, and two buttons. Only a tap here publishes anything.
/// The sheet's buttons do nothing for a moment after it appears, so a tap that was already on its
/// way to whatever was on screen before (or a double tap) cannot publish or delete anything.
struct PublishConsentTapGuard: Equatable {
    static let delay: TimeInterval = 0.7
    /// When the sheet appeared; nil until it has.
    var shownAt: Date?

    func responds(at now: Date = Date()) -> Bool {
        guard let shownAt else { return false }
        return now.timeIntervalSince(shownAt) >= Self.delay
    }
}

struct PublishConsentSheet: View {
    let request: PublishConsentRequest
    let answer: (PublishConsentAnswer) -> Void
    @State private var taps = PublishConsentTapGuard()

    /// A button's answer, once the sheet has been up long enough to have been read.
    private func tapped(_ choice: PublishConsentAnswer) {
        if taps.responds() { answer(choice) }
    }

    private var isDelete: Bool {
        if case .delete = request.kind { return true }
        return false
    }

    private var title: String {
        switch request.kind {
        case .publish: return AppLocalized("Publish this app?")
        case .replace: return AppLocalized("Replace the published app?")
        case .delete: return AppLocalized("Delete this app?")
        }
    }

    private var address: String? {
        switch request.kind {
        case .publish: return nil
        case .replace(let url), .delete(let url): return url.isEmpty ? nil : url
        }
    }

    private var notice: String {
        isDelete ? AppLocalized("The app and everything it stored will be deleted.")
            : AppLocalized("Anyone with the link can open it.")
    }

    private var contents: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(request.bytes), countStyle: .file)
        return AppLocalized("Files: \(request.files)") + " · " + size
    }

    private static let rules: [(symbol: String, text: String.LocalizationValue)] = [
        ("exclamationmark.shield", "No phishing or scams."),
        ("ladybug", "No malware."),
        ("person.crop.circle.badge.questionmark", "No pretending to be someone else."),
        ("nosign", "Nothing illegal."),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s20) {
                    Text(title)
                        .senkoType(.title)
                        .foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    summary
                    Label(notice, systemImage: isDelete ? "exclamationmark.triangle" : "globe")
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(isDelete ? SenkoColor.error : SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    if request.showsTerms && !isDelete { terms }
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(SenkoColor.paper)
            .safeAreaInset(edge: .bottom) { actions }
            .navigationBarTitleDisplayMode(.inline)
            // The app's own language lookup: this sheet is hosted outside the window's root view.
            .senkoSheetClose(LocalizedStringKey(AppLocalized("Cancel"))) { answer(.cancelled) }
        }
        .tint(SenkoColor.ember)
        .onAppear { if taps.shownAt == nil { taps.shownAt = Date() } }
        // A swipe down, or the sheet being taken away for any other reason, is Cancel.
        .onDisappear { answer(.cancelled) }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s10) {
            Text(request.name)
                .senkoType(.headline)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let address {
                detail("link", address).textSelection(.enabled)
                if case .replace = request.kind {
                    Text(AppLocalized("What is at this address now will be replaced."))
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // The agent names the folder: nothing invisible in it may change how the path reads.
            if !request.folder.isEmpty { detail("folder", PublishPacker.withoutInvisibles(request.folder)) }
            if !isDelete { detail("doc.on.doc", contents) }
        }
        .padding(SenkoSpace.s16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .senkoCard()
    }

    private func detail(_ symbol: String, _ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).accessibilityHidden(true)
        }
        .senkoType(.body)
        .foregroundStyle(SenkoColor.secondary)
    }

    private var terms: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s10) {
            Text(AppLocalized("By publishing, you agree to these rules:"))
                .senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Self.rules, id: \.symbol) { rule in
                detail(rule.symbol, AppLocalized(rule.text))
            }
        }
    }

    private var actions: some View {
        VStack(spacing: SenkoSpace.s10) {
            if isDelete {
                Button { tapped(.accepted) } label: {
                    Label(AppLocalized("Delete app and its data"), systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.destructive))
                .accessibilityIdentifier("publish-consent-delete")
            } else {
                Button { tapped(.accepted) } label: {
                    Label(AppLocalized("Publish"), systemImage: "arrow.up.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.primary))
                .accessibilityIdentifier("publish-consent-publish")
            }
            Button { tapped(.cancelled) } label: {
                Label(AppLocalized("Cancel"), systemImage: "xmark").frame(maxWidth: .infinity)
            }
            .buttonStyle(.senko(.secondary))
            .accessibilityIdentifier("publish-consent-cancel")
        }
        .padding(.horizontal, SenkoSpace.s24)
        .padding(.vertical, SenkoSpace.s12)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .background(SenkoColor.paper)
    }
}
