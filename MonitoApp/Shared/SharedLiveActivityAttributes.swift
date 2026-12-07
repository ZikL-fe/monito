import Foundation
import ActivityKit

public struct TerminalSessionAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var statusText: String
        public var activeSessionsCount: Int
        public var updatedAt: Date

        public init(statusText: String, activeSessionsCount: Int, updatedAt: Date) {
            self.statusText = statusText
            self.activeSessionsCount = activeSessionsCount
            self.updatedAt = updatedAt
        }
    }

    public var nodeName: String
    public var panelName: String

    public init(nodeName: String, panelName: String) {
        self.nodeName = nodeName
        self.panelName = panelName
    }
}
