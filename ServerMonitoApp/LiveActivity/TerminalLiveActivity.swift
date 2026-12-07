import Foundation
import ActivityKit

@MainActor
public final class TerminalLiveActivityManager {
    public static let shared = TerminalLiveActivityManager()
    private var currentActivity: Activity<TerminalSessionAttributes>?

    public func startOrUpdate(nodeName: String, panelName: String, statusText: String, count: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = TerminalSessionAttributes.ContentState(
            statusText: statusText,
            activeSessionsCount: count,
            updatedAt: Date()
        )
        if let existing = currentActivity {
            Task {
                await existing.update(ActivityContent(state: state, staleDate: nil))
            }
        } else {
            let attrs = TerminalSessionAttributes(nodeName: nodeName, panelName: panelName)
            currentActivity = try? Activity.request(
                attributes: attrs,
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
        }
    }

    public func endAll() {
        guard let existing = currentActivity else { return }
        currentActivity = nil
        Task {
            await existing.end(nil, dismissalPolicy: .immediate)
        }
    }
}
