import Foundation

/// Thresholds for the next context-management action, in tokens.
struct ContextPolicy {
    let offloadThreshold: Int
    let offloadTarget: Int
    let compactThreshold: Int

    /// Compaction is due while the reply still has room: `OutputTokenBudget`
    /// gives a request what the window has left after the prompt and an
    /// eighth of it more, so a threshold of window − reserve alone left that
    /// at the 1,024 floor well before compaction fired (from about 178K on a
    /// 200K window, and from 889K to 980K on a 1M one). The threshold is the
    /// lower of the reserve line and the largest prompt that still leaves
    /// `outputRoom`; offloading keeps its distance below it.
    ///
    /// Every window compacts. Windows under 64K used to have no auto-compact
    /// (and under 32K no compaction at all): an on-device model's 16K or a
    /// local server's 32K filled up and the chat could only be abandoned for
    /// a new one. Their lines follow the same rule with a reserve and an
    /// output room in proportion to the window.
    ///
    /// `outputCap` is the most the model can write in one reply, when known.
    /// Room is kept for no more than that: Apple's on-device model writes at
    /// most 1,024 tokens into an 8K window, and keeping 2,048 free put its
    /// compact line at 5,461, which one weather report on top of the prompt
    /// crossed. With 1,024 kept the line is 6,371.
    init(contextWindow: Int, outputCap: Int? = nil) {
        guard contextWindow > 0 else {
            (offloadThreshold, offloadTarget, compactThreshold) = (0, 0, 0)
            return
        }
        let reserve = Self.reserve(contextWindow: contextWindow)
        var room = Self.outputRoom(contextWindow: contextWindow)
        if let outputCap, outputCap > 0 { room = min(room, outputCap) }
        let line = min(contextWindow - reserve,
                       OutputTokenBudget.promptCeiling(window: contextWindow, output: room))
        offloadThreshold = line - reserve
        offloadTarget = line - reserve * 2
        compactThreshold = line
    }

    /// The distance kept from the window's end, and between the offload and
    /// compact lines: 20,000 from 128K, 10,000 from 64K, 5,000 from 32K, and
    /// an eighth of a smaller window.
    static func reserve(contextWindow: Int) -> Int {
        switch contextWindow {
        case ..<32_000: contextWindow / 8
        case ..<64_000: 5_000
        case ..<128_000: 10_000
        default: 20_000
        }
    }

    /// Output tokens a request keeps until compaction is due: 8,192, or
    /// 4,096 under 128K, where output caps are small too (the Senko gateway's
    /// is 4,096 on its 64K window), and never more than a quarter of the
    /// window (4,096 of an on-device model's 16K, 2,048 of 8K).
    static func outputRoom(contextWindow: Int) -> Int {
        contextWindow < 128_000 ? min(4_096, contextWindow / 4) : 8_192
    }

    /// Tokens the recent turns kept verbatim ahead of a compact summary may
    /// take: an eighth of the window, between 4,000 and 24,000 — or, under
    /// 32K, the bare eighth (1,000 at least), since 4,000 is a quarter of a
    /// 16K window. With the prompt, the tool schemas and a summary beside it,
    /// the compacted request then sits under the compact threshold.
    static func leadTokenBudget(contextWindow: Int) -> Int {
        contextWindow < 32_000 ? max(1_000, contextWindow / 8) : min(24_000, max(4_000, contextWindow / 8))
    }

    /// Characters one tool result may bring into the conversation: 15,000,
    /// or what an eighth of a small window holds (about 3.5 characters a
    /// token; 2,000 at least). At 15,000 a single result took over a quarter
    /// of a 16K window, and two of them reached its compact line.
    static func toolResultCharacters(contextWindow: Int) -> Int {
        guard contextWindow > 0 else { return 15_000 }
        return min(15_000, max(2_000, contextWindow * 7 / 16))
    }

    enum CheckResult {
        case ok
        case needsCompact
    }

    func check(estimatedTokens: Int) -> CheckResult {
        compactThreshold > 0 && estimatedTokens >= compactThreshold ? .needsCompact : .ok
    }

    func shouldOffload(estimatedTokens: Int) -> Bool {
        offloadThreshold > 0 && estimatedTokens >= offloadThreshold
    }
}

/// max_tokens for a request: the model's own output cap (or the provider's
/// default), never above 128K, and no more than the window has left after
/// the prompt and an eighth of it more — the prompt count is the previous
/// call's report or a character estimate, so it runs low — but at least
/// 1,024, unless the cap itself is smaller. Providers with small windows
/// refuse a request whose prompt and max_tokens together exceed it.
enum OutputTokenBudget {
    static let ceiling = 128_000

    /// `input` is called only when the window is known.
    static func maxTokens(modelCap: Int?, providerDefault: Int, window: Int, input: () -> Int) -> Int {
        let cap = min(ceiling, modelCap ?? providerDefault)
        guard window > 0 else { return cap }
        let prompt = input()
        return min(cap, max(window - prompt - prompt / 8, min(1024, cap)))
    }

    /// The largest prompt that still leaves `output` tokens under the rule
    /// above: prompt + prompt / 8 ≤ window − output. `ContextPolicy` compacts
    /// from here, so the budget does not sink to its floor first.
    static func promptCeiling(window: Int, output: Int) -> Int {
        max(0, (window - output) * 8 / 9)
    }
}
