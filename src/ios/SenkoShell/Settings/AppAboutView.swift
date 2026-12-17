import SwiftUI

struct AboutView: View {
    /// Where the app's source is published, as GPL v3 requires the app to say.
    static let sourceURL = URL(string: "https://github.com/ajamaica/senko-apps")!
    private var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "1.0") (\(info["CFBundleVersion"] as? String ?? "1"))"
    }
    private var built: String {
        guard let executable = Bundle.main.executableURL,
              let values = try? executable.resourceValues(forKeys: [.contentModificationDateKey]),
              let date = values.contentModificationDate else { return AppLocalized("Unknown") }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
    var body: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    Image("SenkoMark").resizable().scaledToFit().frame(width: 88,height: 88).accessibilityHidden(true)
                    Text("Senko").senkoType(.display)
                    Text("Version \(version)").foregroundStyle(SenkoColor.secondary)
                    Text("Built \(built)").senkoType(.caption).foregroundStyle(SenkoColor.secondary).textSelection(.enabled)
                    Text("identity_intro_subtitle_idea").multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical,24)
            }.listRowBackground(SenkoColor.surface)
            Section("Open source") {
                Text("Senko is also open source, licensed under the GNU General Public License v3 (GPLv3).")
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                // Upstream license notice, kept verbatim in every locale.
                Text(verbatim: "Based on the great work of OpenMinis © its contributors, GPLv3.")
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Link(destination: Self.sourceURL) {
                    SenkoSettingsRowLabel(title: "Senko source code", symbol: "chevron.left.forwardslash.chevron.right")
                }.accessibilityIdentifier("about.source")
                NavigationLink { SenkoCoreLicensesView() } label: {
                    SenkoSettingsRowLabel(title: "Open-Source Licenses",symbol: "doc.text")
                }.accessibilityIdentifier("about.licenses")
            }.listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text("About Senko"))
    }
}
