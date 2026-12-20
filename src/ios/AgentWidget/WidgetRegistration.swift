import WidgetKit
import SwiftUI

/// Keep gallery and control registration stable for existing widget selections.
@main struct AgentWidgetBundle: WidgetBundle {
    var body: some Widget {
        SenkoTasksWidget()
        SenkoArtifactsWidget()
        SenkoPinnedCardWidget()
        SenkoLockScreenWidget(voice: false)
        SenkoLockScreenWidget(voice: true)
        SenkoAskControl()
        SenkoVoiceChatControl()
        SenkoStopTaskControl()
        if #available(iOS 16.2, *) {
            AgentLiveActivityWidget()
            MeetingRecordingLiveActivityWidget()
        }
    }
}
