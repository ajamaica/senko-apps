import Foundation

/// How much of a ribbon tab's row fits beside its More (⋯) menu (plan ruling 7; SPEC "Wide
/// layout, ribbon, shortcuts and pointer" 5). Pinned by ribbon/cases.json. Android mirror:
/// office/core/OfficeRibbonFit.kt.
enum OfficeRibbonFit {
    /// Between two items of a group.
    static let itemSpacing = 4.0
    /// Between two groups (their divider included), and before More.
    static let groupGap = 17.0
    static let moreWidth = 44.0

    /// The first `groups` whole groups show; when `groups` is 0, the first `items` items of
    /// group 0 show. Everything else is in More, which shows when `more`.
    struct Fit: Equatable {
        var groups: Int
        var items: Int
        var more: Bool
    }

    /// `groups` holds each group's item widths, in order, points or dp.
    static func fit(_ groups: [[Double]], available: Double) -> Fit {
        // row(k): the first k groups with the gaps between them.
        var rows = [0.0]
        for (index, group) in groups.enumerated() {
            rows.append(rows[index] + (index > 0 ? groupGap : 0) + width(group))
        }
        if rows[groups.count] <= available { return Fit(groups: groups.count, items: 0, more: false) }
        if let k = (1..<groups.count + 1).last(where: { rows[$0] + groupGap + moreWidth <= available }) {
            return Fit(groups: k, items: 0, more: true)
        }
        let first = groups.first ?? []
        let items = (0...first.count).last { m in
            m == 0 || width(Array(first.prefix(m))) + groupGap + moreWidth <= available
        } ?? 0
        return Fit(groups: 0, items: items, more: true)
    }

    /// Σ items + spacing × (n − 1).
    private static func width(_ items: [Double]) -> Double {
        items.reduce(0, +) + itemSpacing * Double(max(0, items.count - 1))
    }
}
