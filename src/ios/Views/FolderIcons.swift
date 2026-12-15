import SwiftUI

/// One glyph of a folder's composed icon: a symbol and its colour.
struct FolderGlyph: Equatable {
    var systemName: String
    var color: Color
}

/// The symbol and colour a session's category shows in lists and in its
/// folder's icon. Unknown and missing categories look like a chat, in gray.
func sessionCategoryIcon(for category: String?) -> (systemName: String, color: Color) {
    category.flatMap { SessionCategoryIcons.byCategory[$0] } ?? ("bubble.fill", .gray)
}

private enum SessionCategoryIcons {
    static let byCategory: [String: (systemName: String, color: Color)] = [
        "code": ("terminal.fill", .orange),
        "writing": ("doc.text.fill", .blue),
        "research": ("globe.americas.fill", .teal),
        "analysis": ("chart.pie.fill", .indigo),
        "creative": ("paintbrush.pointed.fill", .pink),
        "chat": ("bubble.fill", .green),
        "math": ("number.circle.fill", .purple),
        "translation": ("character.bubble", .cyan),
        "health": ("heart.fill", .red),
        "finance": ("banknote.fill", .mint),
        "travel": ("map.fill", .orange),
        "education": ("book.closed.fill", .blue),
        "design": ("paintpalette.fill", .pink),
        "productivity": ("calendar.badge.checkmark", .yellow),
        "support": ("gearshape.fill", .brown),
        "other": ("square.grid.2x2.fill", .gray),
    ]
}

/// The "grouped list" mark: two rounded squares (as rings, so the whole
/// mark is one even-odd fill) beside four list bars, on a 1024-unit grid.
struct GroupGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 1024
        var path = Path()
        for top in [139.6, 511.9] as [CGFloat] {
            let outer = CGRect(x: 139.6 * unit, y: top * unit, width: 325.8 * unit, height: 325.8 * unit)
            path.addRoundedRect(in: outer, cornerSize: CGSize(width: 93 * unit, height: 93 * unit), style: .continuous)
            path.addRoundedRect(in: outer.insetBy(dx: 46.5 * unit, dy: 46.5 * unit),
                                cornerSize: CGSize(width: 46.5 * unit, height: 46.5 * unit), style: .continuous)
        }
        for middle in [209.5, 395.6, 581.8, 768.0] as [CGFloat] {
            let bar = CGRect(x: 558.5 * unit, y: (middle - 23.27) * unit, width: 325.8 * unit, height: 46.5 * unit)
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: 23.27 * unit, height: 23.27 * unit))
        }
        return path
    }
}

/// A folder's icon: the grouped-list mark on a circle the size of a session
/// icon, both in the newest member's category colour (gray when empty). The
/// circle is tinted more strongly than a session's so the two read apart.
struct FolderComposedIcon: View {
    let glyphs: [FolderGlyph]
    var diameter: CGFloat

    var body: some View {
        let tint = glyphs.first?.color ?? .gray
        ZStack {
            Circle().fill(tint.opacity(0.28))
            GroupGlyphShape()
                .fill(tint, style: FillStyle(eoFill: true))
                .frame(width: diameter * 0.56, height: diameter * 0.56)
        }
        .frame(width: diameter, height: diameter)
    }
}
