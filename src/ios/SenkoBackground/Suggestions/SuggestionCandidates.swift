import Foundation

/// Which tasks the planner may offer, from what the scheduler gathered. Pure, so the filters can be tested.
enum SuggestionCandidates {
    /// Tasks to offer as a routine: used in the recent window, able to run unattended, still present
    /// (`taskPrompts` maps each existing task id to its prompt), not already a routine with the same prompt,
    /// and with their access granted.
    static func routines(recentUses: [String: [Date]], taskPrompts: [String: String], routinePrompts: Set<String>,
                         granted: (TaskAccess) -> Bool) -> Set<String> {
        Set(recentUses.filter { !$0.value.isEmpty }.keys.filter { id in
            guard SuggestionTaskFacts.unattended(id), let prompt = taskPrompts[id] else { return false }
            return !routinePrompts.contains(prompt) && granted(SuggestionTaskFacts.access(for: id))
        })
    }
}
