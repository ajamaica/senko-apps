#if !targetEnvironment(macCatalyst)
import ActivityKit
#endif
import Foundation
import UIKit

/// The only place that talks to ActivityKit. The manager sees activities as
/// opaque ids, so tests can swap in a recording fake and the availability
/// probe can swap in `UnavailableLiveActivityHost` when ActivityKit must not
/// be touched at all.
@MainActor
protocol LiveActivityHost: AnyObject {
    /// User/system permission (`ActivityAuthorizationInfo().areActivitiesEnabled`).
    var areActivitiesEnabled: Bool { get }
    /// Ids of every agent activity the system currently lists, oldest first.
    func listedActivityIDs() -> [String]
    /// Requests a new activity (no push token) and returns its id.
    func request(startDate: Date, state: AgentActivityAttributes.ContentState) throws -> String
    func update(id: String, state: AgentActivityAttributes.ContentState)
    /// Ends the activity at once, replacing its content with `state`.
    func endImmediately(id: String, state: AgentActivityAttributes.ContentState)
}

/// Used when the availability probe fails: never loads ActivityKit metadata.
@MainActor
final class UnavailableLiveActivityHost: LiveActivityHost {
    struct Unavailable: Error {}
    var areActivitiesEnabled: Bool { false }
    func listedActivityIDs() -> [String] { [] }
    func request(startDate: Date, state: AgentActivityAttributes.ContentState) throws -> String { throw Unavailable() }
    func update(id: String, state: AgentActivityAttributes.ContentState) {}
    func endImmediately(id: String, state: AgentActivityAttributes.ContentState) {}
}

#if !targetEnvironment(macCatalyst)
/// Real ActivityKit. Only constructed after `LiveActivityAvailability.isSupported`.
@MainActor
final class SystemLiveActivityHost: LiveActivityHost {
    private typealias AgentActivity = Activity<AgentActivityAttributes>

    /// Activities this process requested, by id. A just-requested activity
    /// can take a moment to appear in `Activity.activities`; holding the
    /// returned object lets an update or end reach it during that gap.
    private var requested: [String: AgentActivity] = [:]

    var areActivitiesEnabled: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    func listedActivityIDs() -> [String] {
        // Forget held activities the system has already ended or dismissed.
        requested = requested.filter { _, activity in
            switch activity.activityState {
            case .ended, .dismissed: return false
            default: return true
            }
        }
        return AgentActivity.activities.map(\.id)
    }

    func request(startDate: Date, state: AgentActivityAttributes.ContentState) throws -> String {
        let activity = try AgentActivity.request(
            attributes: AgentActivityAttributes(startDate: startDate),
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil
        )
        requested[activity.id] = activity
        return activity.id
    }

    func update(id: String, state: AgentActivityAttributes.ContentState) {
        guard let activity = find(id) else { return }
        Task { await activity.update(ActivityContent(state: state, staleDate: nil)) }
    }

    func endImmediately(id: String, state: AgentActivityAttributes.ContentState) {
        guard let activity = find(id) else { return }
        requested[id] = nil
        Task { await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate) }
    }

    private func find(_ id: String) -> AgentActivity? {
        requested[id] ?? AgentActivity.activities.first { $0.id == id }
    }
}
#else
typealias SystemLiveActivityHost = UnavailableLiveActivityHost
#endif

/// Decides once per process whether Live Activities may be used at all.
///
/// ActivityKit is weak-linked. Instantiating the generic `Activity` metadata
/// on a system where the framework is missing or incomplete crashed older
/// iPadOS builds, so every ActivityKit touch sits behind this probe: the
/// platform must qualify, the framework binary must load, and the `Activity`
/// class descriptor must resolve.
enum LiveActivityAvailability {
    static let isSupported: Bool = evaluate()

    /// Mangled nominal type descriptor of `ActivityKit.Activity`.
    static let activityTypeDescriptorSymbol = "$s11ActivityKit0A0CMn"
    static let frameworkPath = "/System/Library/Frameworks/ActivityKit.framework/ActivityKit"

    private static func evaluate() -> Bool {
        #if targetEnvironment(macCatalyst)
        return false
        #else
        let info = ProcessInfo.processInfo
        if info.isMacCatalystApp || info.isiOSAppOnMac { return false }
        guard info.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 16, minorVersion: 2, patchVersion: 0)) else {
            return false
        }
        if isPad, !info.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 17, minorVersion: 0, patchVersion: 0)) {
            return false
        }
        guard let handle = dlopen(frameworkPath, RTLD_LAZY | RTLD_NOLOAD) ?? dlopen(frameworkPath, RTLD_LAZY) else {
            return false
        }
        return dlsym(handle, activityTypeDescriptorSymbol) != nil
        #endif
    }

    /// Reads the idiom without touching `UIDevice` off the main thread.
    private static var isPad: Bool {
        var size = 0
        sysctlbyname("hw.machine", nil, &size, nil, 0)
        var machine = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.machine", &machine, &size, nil, 0)
        let model = String(cString: machine)
        if model.hasPrefix("iPad") { return true }
        // Simulator reports the host machine; fall back to the simulated model.
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated.hasPrefix("iPad")
        }
        return false
    }
}
