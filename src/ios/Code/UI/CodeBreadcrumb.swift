import SwiftUI

/// The active tab's path as folder segments and the file. A segment shows the tree at that folder (the file's segment
/// at the file). Android twin: code/ui/CodeBreadcrumb.kt.
struct CodeBreadcrumb: View {
    let path: String
    /// Shows `path`'s prefix (a folder, or the file itself) in the tree.
    let reveal: (String) -> Void

    private var parts: [String] { path.split(separator: "/").map(String.init) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    if index > 0 {
                        Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .medium)
                            .foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                    }
                    let last = index == parts.count - 1
                    Button { reveal(parts[...index].joined(separator: "/")) } label: {
                        Label { Text(verbatim: part) } icon: { Image(systemName: last ? "doc" : "folder") }
                            .labelStyle(.titleAndIcon)
                            .senkoType(.footnote, emphasis: last)
                            .foregroundStyle(last ? SenkoColor.ink : SenkoColor.secondary)
                            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("code.breadcrumb.\(index)")
                }
            }
            .padding(.horizontal, 10)
        }
        .frame(height: 40)
        .background(SenkoColor.paper)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Path"))
        .accessibilityIdentifier("code.breadcrumb")
    }
}
