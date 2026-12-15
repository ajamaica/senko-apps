import Foundation

/// Own a download across network suspension points. Presentation cancellation
/// is independent: the import owner deliberately starts an unstructured task.
@MainActor
final class SkillDownloadLifecycle {
    final class Request {
        let skill: Skill
        init(_ skill: Skill) { self.skill = skill }
        func matches(_ current: Skill) -> Bool {
            skill.importSource == current.importSource && skill.updatedAt == current.updatedAt
                && skill.installedAt == current.installedAt && skill.name == current.name
                && skill.description == current.description && skill.version == current.version
                && skill.body == current.body
        }
    }
    private var requests: [String: Request] = [:]

    func begin(_ skill: Skill) -> Request {
        let request = Request(skill)
        requests[skill.id] = request
        return request
    }
    func isCurrent(_ request: Request) -> Bool { requests[request.skill.id] === request }
    func finish(_ request: Request) {
        if isCurrent(request) { requests[request.skill.id] = nil }
    }
    func reconcile(_ skills: [Skill]) {
        let current = Dictionary(skills.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        requests = requests.filter { id, request in current[id].map(request.matches) ?? false }
    }
    func invalidateAll() { requests.removeAll() }
}
