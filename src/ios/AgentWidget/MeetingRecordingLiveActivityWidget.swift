import ActivityKit
import SwiftUI
import WidgetKit

/// Lock Screen / Dynamic Island for a meeting that keeps recording while Senko
/// is in the background.
struct MeetingRecordingLiveActivityWidget: Widget {
    private static let ember = Color(red: 1, green: 0.67, blue: 0.46)
    private static let ink = Color(red: 0.96, green: 0.94, blue: 0.89)
    private static let secondary = Color(red: 0.77, green: 0.74, blue: 0.68)
    private static let background = Color(red: 0.13, green: 0.12, blue: 0.10)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MeetingRecordingAttributes.self) { context in
            MeetingRecordingContent {
                // CarPlay and the Watch Smart Stack: the title and the timer, nothing to tap.
                HStack(spacing: 10) {
                    Image(systemName: "waveform").font(.title3).foregroundStyle(Self.ember).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        title(context.attributes)
                        status(context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } banner: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        title(context.attributes)
                        status(context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if context.state.recording { stopButton }
                }
                .padding(16)
            }
            .activityBackgroundTint(Self.background)
            .activitySystemActionForegroundColor(Self.ember)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "waveform").font(.title3).foregroundStyle(Self.ember)
                        .padding(.leading, 4).accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.recording { stopButton }
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        title(context.attributes)
                        status(context.state)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } compactLeading: {
                Image(systemName: "waveform").foregroundStyle(Self.ember).accessibilityHidden(true)
            } compactTrailing: {
                if context.state.recording {
                    Text(context.state.startedAt, style: .timer)
                        .monospacedDigit().foregroundStyle(Self.ember)
                        .frame(maxWidth: 56)
                } else {
                    Image(systemName: "checkmark").foregroundStyle(Self.ember)
                        .accessibilityLabel(SharedLanguage.localized("Recording stopped"))
                }
            } minimal: {
                Image(systemName: "waveform").foregroundStyle(Self.ember)
                    .accessibilityLabel(SharedLanguage.localized("Recording meeting"))
            }
            .keylineTint(Self.ember)
        }
        .supplementalActivityFamilies([.small])
    }

    private func title(_ attributes: MeetingRecordingAttributes) -> some View {
        Text(attributes.meetingTitle.isEmpty ? SharedLanguage.localized("Meeting notes") : attributes.meetingTitle)
            .font(.headline).foregroundStyle(Self.ink).lineLimit(1)
            .writingDirection(strategy: .contentBased) // the user's meeting title reads in its own direction
            .privacySensitive()
    }

    private func status(_ state: MeetingRecordingAttributes.ContentState) -> some View {
        HStack(spacing: 6) {
            if state.recording {
                Circle().fill(Self.ember).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(SharedLanguage.localized("Recording"))
                Text(state.startedAt, style: .timer).monospacedDigit()
            } else {
                Text(SharedLanguage.localized("Recording stopped · transcript saved"))
            }
        }
        .font(.subheadline).foregroundStyle(Self.secondary).lineLimit(1)
    }

    private var stopButton: some View {
        Button(intent: StopMeetingRecordingIntent()) {
            Image(systemName: "stop.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Self.ember)
                .frame(width: 44, height: 44)
                .background(Self.ember.opacity(0.15), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SharedLanguage.localized("Stop recording"))
    }
}

/// Picks the small card (CarPlay, Watch Smart Stack) or the Lock Screen banner.
private struct MeetingRecordingContent<Small: View, Banner: View>: View {
    @ViewBuilder let small: Small
    @ViewBuilder let banner: Banner
    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small: small
        default: banner
        }
    }
}
