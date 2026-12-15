import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Lock Screen, Dynamic Island, CarPlay and the Watch Smart Stack for running agent
/// tasks. The decisions live in `AgentActivityPresentation`; this file only draws them.
struct AgentLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AgentActivityAttributes.self) { context in
            ActivityContent(shown: presentation(context), startDate: context.attributes.startDate)
                .activityBackgroundTint(AgentActivityStyle.background)
                .activitySystemActionForegroundColor(AgentActivityStyle.ember)
        } dynamicIsland: { context in
            let shown = presentation(context)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    ActivityIdentity(name: shown.name).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ActivityElapsed(elapsed: shown.elapsed, startDate: context.attributes.startDate)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ActivityTask(shown: shown, density: .compact)
                }
            } compactLeading: {
                ActivityMark(size: 18)
            } compactTrailing: {
                ActivityIndicator(shown: shown)
            } minimal: {
                ActivityMark(size: 16)
            }
            .keylineTint(AgentActivityStyle.ember)
        }
        // CarPlay and the Watch Smart Stack show the small family. Without it they
        // fall back to the Dynamic Island's two compact views: a mark and a spinner.
        .supplementalActivityFamilies([.small])
    }

    private func presentation(_ context: ActivityViewContext<AgentActivityAttributes>) -> AgentActivityPresentation {
        AgentActivityPresentation(startDate: context.attributes.startDate, state: context.state, isStale: context.isStale)
    }
}

/// The Lock Screen banner, or the small card CarPlay and the Watch show.
private struct ActivityContent: View {
    let shown: AgentActivityPresentation
    let startDate: Date
    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small:
            ActivityGlance(shown: shown, startDate: startDate)
        default:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    ActivityIdentity(name: shown.name)
                    Spacer(minLength: 8)
                    ActivityElapsed(elapsed: shown.elapsed, startDate: startDate)
                }
                ActivityTask(shown: shown, density: .roomy)
            }
            .padding(16)
        }
    }
}

/// Read at a glance from the driver's seat or the wrist: the task, what Senko is
/// doing, and whether it is still running. Two lines, large type, nothing to tap.
private struct ActivityGlance: View {
    let shown: AgentActivityPresentation
    let startDate: Date

    /// A CarPlay card has room for the timer. A Watch card does not: there the
    /// timer would leave the title four letters.
    private static let widthForTimer: CGFloat = 250

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // The ideal width is pinned: left to its text, the row would never "fit".
            row(showsTimer: true).frame(minWidth: Self.widthForTimer, idealWidth: Self.widthForTimer, maxWidth: .infinity)
            row(showsTimer: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(showsTimer: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            ActivityMark(size: 26, decorative: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(shown.title ?? shown.name)
                    .font(.headline)
                    .foregroundStyle(AgentActivityStyle.ink)
                    .lineLimit(1)
                    .writingDirection(strategy: .contentBased)
                    .privacySensitive(shown.title != nil && shown.marksTextPrivate)
                HStack(spacing: 5) {
                    // Finished already shows a checkmark at the end of the row.
                    if let symbol = shown.symbol, shown.indicator != .finished {
                        Image(systemName: symbol)
                            .foregroundStyle(AgentActivityStyle.ember)
                            .accessibilityHidden(true)
                    }
                    Text(shown.status)
                        .foregroundStyle(AgentActivityStyle.secondary)
                        .lineLimit(1)
                        .writingDirection(strategy: .contentBased)
                        .privacySensitive(shown.marksTextPrivate)
                }
                .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing(showsTimer: showsTimer)
        }
    }

    /// Running: how long, where there is room. Otherwise: finished, waiting for
    /// an update, or how many tasks are running.
    @ViewBuilder private func trailing(showsTimer: Bool) -> some View {
        switch (shown.indicator, shown.elapsed) {
        case (.working, .live):
            if showsTimer {
                Text(startDate, style: .timer)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(AgentActivityStyle.ember)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 58, alignment: .trailing)
            }
        case (.working, _):
            EmptyView()
        case (.tasks(let count), _):
            Text("\(count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(AgentActivityStyle.ember)
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(AgentActivityStyle.ember.opacity(0.18), in: Capsule())
                .accessibilityLabel(shown.indicatorLabel)
        default:
            ActivityIndicator(shown: shown).font(.headline)
        }
    }
}

/// Fixed colours: a Live Activity has no app theme.
enum AgentActivityStyle {
    static let ember = Color(red: 1, green: 0.67, blue: 0.46)
    static let ink = Color(red: 0.96, green: 0.94, blue: 0.89)
    static let secondary = Color(red: 0.77, green: 0.74, blue: 0.68)
    static let background = Color(red: 0.13, green: 0.12, blue: 0.10)
}

private struct ActivityMark: View {
    let size: CGFloat
    /// Next to the name, the mark is decoration; alone, it names Senko.
    var decorative = false

    var body: some View {
        Image("SenkoMark")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityLabel(SharedLanguage.localized("Senko"))
            .accessibilityHidden(decorative)
    }
}

private struct ActivityIdentity: View {
    let name: String

    var body: some View {
        HStack(spacing: 6) {
            ActivityMark(size: 20, decorative: true)
            Text(name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AgentActivityStyle.ink)
                .lineLimit(1)
        }
    }
}

private struct ActivityElapsed: View {
    let elapsed: AgentActivityPresentation.Elapsed
    let startDate: Date

    var body: some View {
        switch elapsed {
        case .total(let text):
            Text(text)
                .font(.caption.monospacedDigit())
                .foregroundStyle(AgentActivityStyle.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(AgentActivityStyle.ember.opacity(0.15), in: Capsule())
        case .live:
            Text(startDate, style: .timer)
                .font(.caption.monospacedDigit())
                .foregroundStyle(AgentActivityStyle.secondary)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 64, alignment: .trailing)
        case .hidden:
            EmptyView()
        }
    }
}

private struct ActivityTask: View {
    enum Density { case roomy, compact }

    let shown: AgentActivityPresentation
    let density: Density

    private var isCompact: Bool { density == .compact }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: isCompact ? 2 : 4) {
                if let title = shown.title {
                    Text(title)
                        .font(isCompact ? .subheadline.weight(.semibold) : .headline)
                        .foregroundStyle(AgentActivityStyle.ink)
                        .lineLimit(1)
                        // The chat's own words read in their own direction (the app's readsInOwnDirection).
                        .writingDirection(strategy: .contentBased)
                        .privacySensitive(shown.marksTextPrivate)
                }
                HStack(spacing: 6) {
                    if let symbol = shown.symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(AgentActivityStyle.ember)
                            .accessibilityHidden(true)
                    }
                    Text(shown.status)
                        .foregroundStyle(AgentActivityStyle.secondary)
                        .lineLimit(isCompact ? 1 : 2)
                        .writingDirection(strategy: .contentBased)
                        .multilineTextAlignment(strategy: .writingDirectionBased)
                        .privacySensitive(shown.marksTextPrivate)
                }
                .font(isCompact ? .caption : .subheadline)
                if let tasks = shown.tasksLine {
                    Text(tasks)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(AgentActivityStyle.ember)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if shown.showsAudio {
                Button(intent: AudioTogglePlaybackIntent()) {
                    Image(systemName: shown.audioIsPlaying ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(AgentActivityStyle.ember)
                        .frame(width: 44, height: 44)
                        .background(AgentActivityStyle.ember.opacity(0.15), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shown.audioLabel)
            }
        }
    }
}

private struct ActivityIndicator: View {
    let shown: AgentActivityPresentation

    var body: some View {
        Group {
            switch shown.indicator {
            case .finished:
                Image(systemName: "checkmark").foregroundStyle(AgentActivityStyle.ember)
            case .stale:
                Image(systemName: "clock").foregroundStyle(AgentActivityStyle.secondary)
            case .tasks(let count):
                Text("\(count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(AgentActivityStyle.ember)
            case .working:
                ProgressView().progressViewStyle(.circular).tint(AgentActivityStyle.ember)
            }
        }
        .accessibilityLabel(shown.indicatorLabel)
    }
}
