import SwiftUI
import UIKit

struct WebAppAddToHomeSheet: View {
    let htmlURL: URL
    let sourceSessionId: String?
    @Environment(\.dismiss) private var dismiss
    @State private var classification: WebAppPathClassifier.Classified?
    @State private var unsupportedScope = false
    @State private var titleInput = ""
    @State private var category: LauncherCategory = .other
    @State private var opening = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if unsupportedScope {
                    Section {
                        HStack(spacing: SenkoSpace.s12) {
                            Image(systemName: "exclamationmark.triangle").senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.warning)
                            VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                                Text("Can't add this file").senkoType(.body, emphasis: true)
                                Text("Only files inside a session, the shared folder, or a mounted folder can be added to the Home Screen.")
                                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            }
                        }
                    }
                } else {
                    Section {
                        HStack {
                            Spacer()
                            LauncherTilePreview(category: category, title: titleInput)
                            Spacer()
                        }.padding(.vertical, 4)
                    }.listRowBackground(Color.clear)

                    Section {
                        TextField("Title", text: $titleInput)
                    } header: { Text("Title").senkoType(.headline) }.textCase(nil)

                    Section {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SenkoSpace.s12), count: 4), spacing: SenkoSpace.s12) {
                            ForEach(LauncherCategory.allCases, id: \.self) { choice in
                                Button { category = choice } label: {
                                    VStack(spacing: SenkoSpace.s4) {
                                        // The category's own colour: the same as on the Home Screen icon it makes.
                                        ZStack {
                                            Circle().fill(choice.color.opacity(0.2))
                                            Image(systemName: choice.symbol).senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(choice.color)
                                        }
                                        .frame(width: 44, height: 44)
                                        .overlay { if choice == category { Circle().stroke(choice.color, lineWidth: SenkoBorder.strong) } }
                                        Text(choice.label).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                                    }.frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(choice == category ? .isSelected : [])
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 21, leading: 16, bottom: 21, trailing: 16))
                    } header: { Text("Category").senkoType(.headline) }.textCase(nil)

                    Section {
                        Button(action: saveAndOpenLauncher) {
                            Label("Continue in Safari", systemImage: "safari").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.senko(.primary))
                        .disabled(classification == nil || titleInput.trimmingCharacters(in: .whitespaces).isEmpty)
                        .senkoLoading(opening)
                        .listRowInsets(EdgeInsets(top: 14, leading: 0, bottom: 0, trailing: 0))
                        .listRowBackground(Color.clear)
                    } footer: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Safari will open the launcher page. Tap the Share button → Add to Home Screen to pin the icon.")
                            if sourceSessionId != nil { Label("Associated with session", systemImage: "bubble") }
                            if let errorMessage { Text(errorMessage).foregroundStyle(SenkoColor.error) }
                        }
                    }
                }
            }
            .navigationTitle("Add to Home Screen")
            .navigationBarTitleDisplayMode(.inline)
            // The ✕ keeps the old "Cancel" name; it moves to iPhone Duo's side rail when it shows.
            .senkoSheetClose("Cancel") { dismiss() }
            .task { await onAppear() }
        }
    }

    @MainActor private func onAppear() async {
        guard classification == nil, !unsupportedScope else { return }
        guard let found = WebAppPathClassifier.classify(hostURL: htmlURL) else {
            unsupportedScope = true
            return
        }
        classification = found
        let metadata = await Task.detached(priority: .userInitiated) { [htmlURL] in
            WebAppHtmlMetadata.parse(htmlURL: htmlURL)
        }.value
        guard !Task.isCancelled, titleInput.isEmpty else { return }
        titleInput = metadata.title.flatMap { $0.isEmpty ? nil : $0 } ?? htmlURL.deletingPathExtension().lastPathComponent
    }

    @MainActor private func saveAndOpenLauncher() {
        guard let classification, !opening else { return }
        let title = titleInput.trimmingCharacters(in: .whitespaces)
        guard let url = buildLauncherURL(classification: classification, title: title, category: category) else {
            errorMessage = AppLocalized("Couldn't build the launcher URL.")
            return
        }
        opening = true
        errorMessage = nil
        let shortcut = WebAppShortcut(htmlPath: classification.htmlPath, pathScope: classification.scope,
                                      scopeContext: classification.scopeContext, title: title,
                                      iconRef: .preset("category:" + category.rawValue), sourceSessionId: sourceSessionId)
        Task { @MainActor in
            await ChatStore.shared.saveWebAppShortcut(shortcut)
            UIApplication.shared.open(url, options: [:]) { _ in
                opening = false
                dismiss()
            }
        }
    }

    private func buildLauncherURL(classification: WebAppPathClassifier.Classified,
                                  title: String, category: LauncherCategory) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "senko.computer"
        components.path = "/launch.html"
        var query = [URLQueryItem(name: "icon", value: category.rawValue)]
        let path: String
        switch classification.scope {
        case .shared:
            path = "shared:" + classification.htmlPath
        case .mount:
            path = "mount:" + (classification.scopeContext ?? "") + "/" + classification.htmlPath
        case .sessionAttachment, .sessionWorkspace:
            query.append(URLQueryItem(name: "session", value: classification.scopeContext))
            path = (classification.scope == .sessionAttachment ? "attachments/" : "workspace/") + classification.htmlPath
        }
        query.append(URLQueryItem(name: "path", value: path))
        components.queryItems = query
        components.fragment = title
        return components.url
    }
}

enum LauncherCategory: String, CaseIterable, Hashable {
    case code, writing, research, analysis, creative, chat
    case math, translation, health, finance, travel, education
    case design, productivity, support, other

    var label: String {
        switch self {
        case .code: AppLocalized("Code")
        case .writing: AppLocalized("Writing")
        case .research: AppLocalized("Research")
        case .analysis: AppLocalized("Analysis")
        case .creative: AppLocalized("Creative")
        case .chat: AppLocalized("Chat")
        case .math: AppLocalized("Math")
        case .translation: AppLocalized("Translation")
        case .health: AppLocalized("Health")
        case .finance: AppLocalized("Finance")
        case .travel: AppLocalized("Travel")
        case .education: AppLocalized("Education")
        case .design: AppLocalized("Design")
        case .productivity: AppLocalized("Productivity")
        case .support: AppLocalized("Support")
        case .other: AppLocalized("Other")
        }
    }

    var symbol: String {
        switch self {
        case .code: "terminal.fill"
        case .writing: "doc.text.fill"
        case .research: "globe.americas.fill"
        case .analysis: "chart.pie.fill"
        case .creative: "paintbrush.pointed.fill"
        case .chat: "bubble.fill"
        case .math: "number.circle.fill"
        case .translation: "character.bubble"
        case .health: "heart.fill"
        case .finance: "banknote.fill"
        case .travel: "map.fill"
        case .education: "book.closed.fill"
        case .design: "paintpalette.fill"
        case .productivity: "calendar.badge.checkmark"
        case .support: "gearshape.fill"
        case .other: "square.grid.2x2.fill"
        }
    }
    var color: Color {
        switch self {
        case .code, .travel: .orange
        case .writing, .education: .blue
        case .research: .teal
        case .analysis: .indigo
        case .creative, .design: .pink
        case .chat: .green
        case .math: .purple
        case .translation: .cyan
        case .health: .red
        case .finance: .mint
        case .productivity: .yellow
        case .support: .brown
        case .other: .gray
        }
    }
}

private struct LauncherTilePreview: View {
    let category: LauncherCategory
    let title: String
    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: SenkoRadius.xl, style: .continuous)
                    // style: exception (Document and canvas content: the launcher page's Home Screen icon, drawn as it will look)
                    .fill(LinearGradient(colors: [Color(red: 0.78, green: 0.92, blue: 1), Color(red: 0.92, green: 0.85, blue: 1), Color(red: 1, green: 0.88, blue: 0.77)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().fill(category.color.opacity(0.2)).frame(width: 60, height: 60)
                // style: exception (Document and canvas content: the icon's category glyph at the size the launcher page draws it)
                Image(systemName: category.symbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(category.color)
            }.frame(width: 96, height: 96)
            Text(title).senkoType(.caption).lineLimit(1)
        }
    }
}
