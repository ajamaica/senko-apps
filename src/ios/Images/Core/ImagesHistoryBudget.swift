import Foundation

/// ABI v1 lacks history queries. Track a conservative lower bound on available
/// native undo states using its published 32-state / 64-MiB policy. Every tile is
/// counted as distinct, so sharing can leave more native history than advertised,
/// never less. This policy belongs to this adapter version, not the project model.
struct ImagesHistoryBudget: Sendable {
    private(set) var undo: [Int] = []
    private(set) var redo: [Int] = []
    static func bytes(width: Int, height: Int) -> Int {
        ((width + 255) / 256) * ((height + 255) / 256) * 256 * 256 * 4
    }
    mutating func record(_ operation: ImagesOperation, before: Int, after: Int) {
        switch operation {
        case .undo:
            if !undo.isEmpty { undo.removeLast(); redo.append(before) }
        case .redo:
            if !redo.isEmpty { redo.removeLast(); undo.append(before) }
        default:
            undo.append(before)
            redo.removeAll()
            while undo.count > 32 { undo.removeFirst() }
        }
        // Upstream always keeps its newest undo state, even over budget.
        while undo.count > 1 && undo.reduce(after, +) + redo.reduce(0, +) > 64 * 1024 * 1024 {
            undo.removeFirst()
        }
    }
}
