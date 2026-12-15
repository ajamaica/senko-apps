import Foundation
import UIKit

private let logger = AppLogger(category: "AIChatVM")

/// Runs a reply's tool calls concurrently, at most
/// `AIChatViewModel.maxConcurrentTools` at a time, and returns the results in
/// tool-call order: Anthropic requires tool_result blocks to mirror the
/// tool_use order of the message they answer. Each call goes through
/// `executeSingleToolUse` (intent receipts, pre-checks, the tool itself).
@MainActor
struct ToolCallExecutor: ToolCallExecuting {
    let vm: AIChatViewModel

    func execute(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int,
                 tools: [AgentToolDefinition]) async -> ToolBatchResult {
        // [T-image-budget-double-count] Each batch gets the full image budget;
        // older images are trimmed from the history at the next iteration.
        let budget = AIChatViewModel.BatchImageBudget(initial: AIChatViewModel.kImageContextKeepCount)
        #if DEBUG
        traceBatch(calls, msgIdx: msgIdx)
        #endif
        // Reset once for the whole batch: the calls only read the stop flag,
        // and a reset inside one call would clear a stop meant for a sibling.
        vm.commandCancelledByUser = false

        let outcomes = await dispatch(calls, msgIdx: msgIdx, tools: tools, budget: budget)

        var batch = ToolBatchResult()
        for index in calls.indices {
            guard let outcome = outcomes[index] else { continue }
            batch.parts.append(outcome.resultPart)
            if let snapshot = outcome.snapshotEntry { batch.snapshots[outcome.toolId] = snapshot }
            if let item = outcome.snapshotItem { batch.snapshotItems.append(item) }
            if outcome.cancelled { batch.cancelled = true }
        }
        let stripped = await budget.strippedSoFar
        if stripped > 0 {
            batch.parts.append(.text(Self.imageBudgetReminder(stripped: stripped)))
        }
        return batch
    }

    static func imageBudgetReminder(stripped: Int) -> String {
        "<system-reminder>\(stripped) image(s) from read_image were replaced with text placeholders"
            + " because the context image limit (\(AIChatViewModel.kImageContextKeepCount)) was reached."
            + " Summarize your findings so far, then use read_image again"
            + " to view the remaining images in a new batch.</system-reminder>"
    }

    /// Starts each call once fewer than the cap are in flight; outcomes come
    /// back keyed by call index.
    private func dispatch(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int, tools: [AgentToolDefinition],
                          budget: AIChatViewModel.BatchImageBudget) async -> [Int: AIChatViewModel.ToolExecOutcome] {
        var outcomes: [Int: AIChatViewModel.ToolExecOutcome] = [:]
        // A host that needs its calls in order (Code: a checked command is the one that runs) gets them one at a time.
        let cap = vm.editorHost?.runsToolsOneAtATime == true ? 1 : AIChatViewModel.maxConcurrentTools
        await withTaskGroup(of: (Int, AIChatViewModel.ToolExecOutcome).self) { group in
            var inFlight = 0
            for (index, call) in calls.enumerated() {
                while inFlight >= cap, let (done, outcome) = await group.next() {
                    outcomes[done] = outcome
                    inFlight -= 1
                }
                logger.info("[ToolLifecycle] DISPATCHED toolId=\(call.id.prefix(20)) tool=\(call.name) sid=\(vm.sessionId?.prefix(8) ?? "nil") appState=\(UIApplication.shared.applicationState == .active ? "fg" : "bg") suspended=\(vm.streamingUIUpdatesSuspended) isProcessing=\(vm.isProcessing)")
                group.addTask { [weak vm] in
                    guard let vm else { return (index, Self.tornDownOutcome(call)) }
                    return (index, await vm.executeSingleToolUse(tu: call, msgIdx: msgIdx, tools: tools, batchBudget: budget))
                }
                inFlight += 1
            }
            for await (done, outcome) in group {
                outcomes[done] = outcome
            }
        }
        return outcomes
    }

    /// The view model went away mid-batch: a cancelled, paired result.
    nonisolated static func tornDownOutcome(_ call: TurnStreamResult.ToolEntry) -> AIChatViewModel.ToolExecOutcome {
        let text = "<system-reminder>The session was torn down before this tool could execute.</system-reminder>"
        return .init(toolId: call.id, toolName: call.name,
                     resultPart: .toolResult(id: call.id, name: call.name, content: text, isError: true),
                     snapshotEntry: nil, snapshotItem: nil, cancelled: true)
    }

    #if DEBUG
    /// [T-ios-concurrent-toolcall-dup-id] Every call's id and block, and any
    /// id carried by two blocks of the message.
    private func traceBatch(_ calls: [TurnStreamResult.ToolEntry], msgIdx: Int) {
        let inBounds = msgIdx >= 0 && msgIdx < vm.messages.count
        logger.info("[ConcurrentTools] BATCH START — entries=\(calls.count) msgIdx=\(msgIdx) blocks=\(inBounds ? vm.messages[msgIdx].blocks.count : -1)")
        for (index, call) in calls.enumerated() {
            logger.info("[ConcurrentTools]   DISPATCH [\(index)] tu.id=\(call.id) name=\(call.name) blockIdx=\(call.blockIdx)")
        }
        guard msgIdx < vm.messages.count else { return }
        let counts = vm.messages[msgIdx].blocks.compactMap(\.toolUseId).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let duplicates = counts.filter { $0.value > 1 }
        if !duplicates.isEmpty {
            logger.error("[ToolUseId] COLLISION! Duplicate toolUseId across blocks: \(duplicates)")
        }
    }
    #endif
}
