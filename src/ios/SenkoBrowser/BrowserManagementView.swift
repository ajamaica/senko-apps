import SwiftUI
import UIKit
import WebKit

/// Browser settings: identity (user agent), page size (viewport), website
/// data and per-site cookies (browser-automation spec §8.3).
struct BrowserManagementView: View {
    @ObservedObject var pool: BrowserTabPool
    var presentedAsSheet: Bool = true

    @Environment(\.dismiss) private var dismiss
    @State private var cookieCount = 0

    struct Preset: Identifiable {
        let label: Text
        let width: Int
        let height: Int
        var id: String { "\(width)x\(height)" }
    }

    static let presets: [Preset] = [
        Preset(label: Text(verbatim: "iPhone"), width: 390, height: 844),
        Preset(label: Text(verbatim: "iPhone Pro"), width: 430, height: 932),
        Preset(label: Text(verbatim: "iPad"), width: 820, height: 1180),
        Preset(label: Text("Laptop"), width: 1280, height: 800),
        Preset(label: Text("Desktop"), width: 1440, height: 900),
        Preset(label: Text(verbatim: "Full HD"), width: 1920, height: 1080),
    ]

    private var close: (() -> Void)? { presentedAsSheet ? { dismiss() } : nil }

    var body: some View {
        List {
            Section {
                NavigationLink { BrowserIdentityPage(pool: pool, close: close) } label: {
                    SenkoSettingsRowLabel(title: "Browser identity", symbol: "person.crop.rectangle",
                                          status: LocalizedStringKey(pool.userAgentProfile.displayName))
                }
                NavigationLink { BrowserPageSizePage(pool: pool, close: close) } label: {
                    SenkoSettingsRowLabel(title: "Page size", symbol: "rectangle.dashed",
                                          status: "\(Int(pool.resolvedViewportSize().width)) × \(Int(pool.resolvedViewportSize().height))")
                }
                NavigationLink { BrowserWebsiteDataPage(close: close) } label: {
                    SenkoSettingsRowLabel(title: "Website data", symbol: "externaldrive",
                                          status: LocalizedStringKey(AppLocalized("Cookies") + " · \(cookieCount)"))
                }
            }.listRowBackground(SenkoColor.surface)
        }
        .browserSettingsPage("Browser settings", close: close)
        .onAppear {
            Task { cookieCount = await WKWebsiteDataStore.default().httpCookieStore.allCookies().count }
        }
    }
}

private extension View {
    /// `senkoSheetClose` moves the ✕ to iPhone Duo's side rail when it shows.
    @ViewBuilder
    func browserSettingsPage(_ title: LocalizedStringKey, close: (() -> Void)?) -> some View {
        let page = senkoSettingsChrome().senkoNavigationTitle(Text(title))
        if let close {
            page.senkoSheetClose("Close", action: close)
        } else {
            page
        }
    }
}

private struct BrowserSelectionMark: View {
    var body: some View {
        Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
    }
}

// MARK: - Identity

private struct BrowserIdentityPage: View {
    @ObservedObject var pool: BrowserTabPool
    let close: (() -> Void)?
    @State private var customUA = ""
    private var trimmedUA: String { customUA.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        List {
            Section {
                identityRow(.mobileSafari)
                identityRow(.desktopSafari)
            }.listRowBackground(SenkoColor.surface)
            Section {
                TextField("Custom user agent", text: $customUA, axis: .vertical)
                    .lineLimit(2...5)
                    .senkoType(.footnote).monospaced()
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minHeight: 48)
                Button {
                    pool.customUserAgentString = trimmedUA
                    pool.setUserAgentProfile(.custom)
                } label: {
                    HStack {
                        SenkoSettingsRowLabel(title: "Use custom identity", symbol: UserAgentProfile.custom.icon)
                        Spacer()
                        if pool.userAgentProfile == .custom { BrowserSelectionMark() }
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(trimmedUA.isEmpty)
                .accessibilityAddTraits(pool.userAgentProfile == .custom ? [.isSelected] : [])
            } header: {
                Text(LocalizedStringKey(UserAgentProfile.custom.displayName))
            }.listRowBackground(SenkoColor.surface)
        }
        .scrollDismissesKeyboard(.interactively)
        .browserSettingsPage("Browser identity", close: close)
        .onAppear { customUA = pool.customUserAgentString }
    }

    private func identityRow(_ profile: UserAgentProfile) -> some View {
        Button { pool.setUserAgentProfile(profile) } label: {
            HStack {
                SenkoSettingsRowLabel(title: LocalizedStringKey(profile.displayName), symbol: profile.icon)
                Spacer()
                if pool.userAgentProfile == profile { BrowserSelectionMark() }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let ua = profile.userAgentString {
                Button { UIPasteboard.general.string = ua } label: {
                    Label("Copy User Agent", systemImage: "doc.on.doc")
                }
            }
        }
        .accessibilityAddTraits(pool.userAgentProfile == profile ? [.isSelected] : [])
    }
}

// MARK: - Page size

private struct BrowserPageSizePage: View {
    @ObservedObject var pool: BrowserTabPool
    let close: (() -> Void)?
    @State private var customSize = false
    @State private var widthText = ""
    @State private var heightText = ""

    var body: some View {
        List { pageSizeSection }
            .scrollDismissesKeyboard(.interactively)
            .browserSettingsPage("Page size", close: close)
            .onAppear {
                customSize = pool.customViewportWidth > 0 && pool.customViewportHeight > 0
                if customSize {
                    widthText = String(pool.customViewportWidth)
                    heightText = String(pool.customViewportHeight)
                }
            }
    }

    private var stagedSize: (Int, Int)? {
        guard let w = Int(widthText), let h = Int(heightText), w > 0, h > 0 else { return nil }
        let cap = BrowserInputField.maxViewportSide
        return (min(w, cap), min(h, cap))
    }

    private var pageSizeSection: some View {
        Section {
            Picker(selection: Binding(get: { customSize }, set: { custom in
                customSize = custom
                if custom {
                    let size = pool.resolvedViewportSize()
                    if widthText.isEmpty { widthText = String(Int(size.width)) }
                    if heightText.isEmpty { heightText = String(Int(size.height)) }
                    applyStaged()
                } else {
                    pool.setGlobalViewport(width: 0, height: 0)
                }
            })) {
                Text("Automatic").tag(false)
                Text("Custom").tag(true)
            } label: {
                Label("Page size", systemImage: "rectangle.dashed")
            }
            .pickerStyle(.segmented)
            if customSize {
                HStack(spacing: SenkoSpace.s8) {
                    TextField("Width", text: $widthText).keyboardType(.numberPad).keepsLeftToRight()
                    Text("×").foregroundStyle(SenkoColor.secondary)
                    TextField("Height", text: $heightText).keyboardType(.numberPad).keepsLeftToRight()
                    Button(action: applyStaged) {
                        // Icon and title spelled out: a Label in this list row drew its icon only.
                        HStack(spacing: SenkoSpace.s6) {
                            Image(systemName: "checkmark.circle").accessibilityHidden(true)
                            Text("Apply").lineLimit(1)
                        }.fixedSize()
                    }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .disabled(stagedSize == nil)
                }
                .senkoType(.body).monospacedDigit()
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                if let warning = mismatchWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .senkoType(.caption)
                        .foregroundStyle(SenkoColor.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                    ForEach(BrowserManagementView.presets) { preset in presetButton(preset) }
                }
                .padding(.vertical, 4)
            }
        } footer: {
            let size = pool.resolvedViewportSize()
            if pool.customViewportWidth > 0, pool.customViewportHeight > 0 {
                Text("Pages are laid out at \(Int(size.width))×\(Int(size.height)).")
            } else {
                Text("Matches the browser identity: \(Int(size.width))×\(Int(size.height)).")
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private func presetButton(_ preset: BrowserManagementView.Preset) -> some View {
        let selected = pool.customViewportWidth == preset.width && pool.customViewportHeight == preset.height
        return Button {
            widthText = String(preset.width)
            heightText = String(preset.height)
            pool.setGlobalViewport(width: preset.width, height: preset.height)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 0) {
                    preset.label.senkoType(.footnote, emphasis: true)
                    Text(verbatim: "\(preset.width)×\(preset.height)").senkoType(.caption).monospacedDigit()
                        .foregroundStyle(SenkoColor.secondary)
                }
            } icon: {
                Image(systemName: preset.width >= 1024 ? "desktopcomputer" : preset.width >= 768 ? "ipad" : "iphone")
            }
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, SenkoSpace.s10)
            .background(selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : SenkoColor.raised,
                        in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func applyStaged() {
        guard let (w, h) = stagedSize else { return }
        pool.setGlobalViewport(width: w, height: h)
    }

    /// A wide page with a phone identity (or the reverse) often gets the
    /// wrong layout from the site.
    private var mismatchWarning: String? {
        let width = stagedSize?.0 ?? pool.customViewportWidth
        guard width > 0 else { return nil }
        if pool.userAgentProfile != .desktopSafari, width >= 768 {
            return AppLocalized("Wide pages usually expect a desktop identity. Consider Desktop Safari.")
        }
        if pool.userAgentProfile == .desktopSafari, width < 768 {
            return AppLocalized("Narrow pages usually expect a phone identity. Consider Mobile Safari.")
        }
        return nil
    }
}

// MARK: - Website data

private struct BrowserWebsiteDataPage: View {
    let close: (() -> Void)?
    @State private var search = ""
    @State private var cookies: [HTTPCookie] = []
    @State private var confirmClear = false

    var body: some View {
        List {
            websiteDataSection
            if !sites.isEmpty || !search.isEmpty { sitesSection }
        }
        .browserSettingsPage("Website data", close: close)
        .searchable(text: $search, prompt: "Filter websites")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .task { await reloadCookies() }
        .confirmationDialog("Clear website data?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button(role: .destructive) {
                BrowserWebsiteData.clearAll { cookies = [] }
            } label: { Label("Clear website data", systemImage: "trash") }
        } message: {
            Text("This will remove all cookies and website data from the Senko browser.")
        }
    }

    private var websiteDataSection: some View {
        Section {
            HStack {
                SenkoSettingsRowLabel(title: "Cookies", symbol: "list.bullet.rectangle")
                Spacer()
                Text(cookies.count, format: .number).foregroundStyle(SenkoColor.secondary)
            }
            Button(role: .destructive) { confirmClear = true } label: {
                SenkoSettingsRowLabel(title: "Clear website data", symbol: "trash", color: SenkoColor.error)
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private var sites: [(domain: String, count: Int)] {
        let grouped = Dictionary(grouping: cookies, by: \.domain)
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        return grouped.map { ($0.key, $0.value.count) }
            .filter { needle.isEmpty || $0.domain.lowercased().contains(needle) }
            .sorted { $0.domain.trimmingCharacters(in: ["."]) < $1.domain.trimmingCharacters(in: ["."]) }
    }

    private var sitesSection: some View {
        Section {
            if sites.isEmpty { Text("No matches").foregroundStyle(SenkoColor.secondary) }
            ForEach(sites, id: \.domain) { site in
                HStack(spacing: 14) {
                    BrowserSiteTile(domain: site.domain.trimmingCharacters(in: ["."]), size: 28)
                    Text(site.domain).senkoType(.body, emphasis: true).lineLimit(1)
                    Spacer()
                    Text(site.count, format: .number).foregroundStyle(SenkoColor.secondary)
                }
                .frame(minHeight: 48)
            }
            .onDelete { offsets in
                let list = sites
                Task { await delete(offsets.map { list[$0].domain }) }
            }
        } header: {
            Text(search.isEmpty ? "Websites" : "Results")
        }
        .listRowBackground(SenkoColor.surface)
    }

    @MainActor
    private func reloadCookies() async {
        cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
    }

    /// Removes every cookie of the given exact domains, then lets the backup
    /// forget them.
    @MainActor
    private func delete(_ domains: [String]) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let doomed = Set(domains)
        for cookie in cookies where doomed.contains(cookie.domain) { await store.deleteCookie(cookie) }
        cookies.removeAll { doomed.contains($0.domain) }
        for domain in domains { await CookieBackupStore.shared.reconcileDomainAfterUserEdit(domain) }
    }
}
