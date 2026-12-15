import SwiftUI
import UIKit

/// The whole text of a failed reply. The footer's banner clips it to two lines.
struct FullErrorSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(verbatim: text)
                    .senkoType(.body)
                    .foregroundStyle(ChatColors.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .background(ChatColors.background)
            .navigationTitle(AppLocalized("What went wrong"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(ChatColors.background, for: .navigationBar)
            // Not in the toolbar, which would drop the titles.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 12) {
                    Button { dismiss() } label: {
                        Label(AppLocalized("Close"), systemImage: "xmark").labelStyle(.titleAndIcon)
                    }
                    Button { UIPasteboard.general.string = text } label: {
                        Label(AppLocalized("Copy"), systemImage: "doc.on.doc").labelStyle(.titleAndIcon)
                    }
                }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(ChatColors.background)
            }
        }
        .presentationDetents([.medium, .large])
    }
}
