import Foundation

public struct TerminalSnippet: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var command: String
    public var category: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        command: String,
        category: String = "常用运维",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.command = command
        self.category = category
        self.createdAt = createdAt
    }

    public static let defaults: [TerminalSnippet] = [
        TerminalSnippet(title: "安装 vnStat 流量统计", command: "curl -fsSL https://get.vnstat.io | sh || (apt-get update && apt-get install -y vnstat) || yum install -y vnstat", category: "监控"),
        TerminalSnippet(title: "查看系统负载与内存", command: "uptime && free -h && df -h", category: "系统"),
        TerminalSnippet(title: "Docker 容器列表", command: "docker ps -a --format 'table {{.Names}}\\t{{.Status}}\\t{{.Ports}}'", category: "Docker"),
        TerminalSnippet(title: "监听端口检查", command: "ss -tulnp || netstat -tulnp", category: "网络"),
        TerminalSnippet(title: "测试 1.1.1.1 延迟", command: "ping -c 4 1.1.1.1", category: "网络")
    ]
}

public struct InboxNotification: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var body: String
    public var source: String // expiry / webhook / connection / system
    public var nodeID: String?
    public var isRead: Bool
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        body: String,
        source: String,
        nodeID: String? = nil,
        isRead: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.source = source
        self.nodeID = nodeID
        self.isRead = isRead
        self.createdAt = createdAt
    }
}

public struct WebDAVSyncTarget: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var endpointURL: String
    public var username: String
    public var remotePath: String
    public var isEnabled: Bool
    public var lastSyncedAt: Date?

    public init(
        id: UUID = UUID(),
        name: String = "默认 WebDAV",
        endpointURL: String = "",
        username: String = "",
        remotePath: String = "/monito-sync.json",
        isEnabled: Bool = true,
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.endpointURL = endpointURL
        self.username = username
        self.remotePath = remotePath
        self.isEnabled = isEnabled
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct AppearanceSettings: Codable, Hashable, Sendable {
    public var themeMode: AppThemeMode = .system
    public var cardStyle: CardStyle = .full
    public var flagStyle: FlagStyle = .circle
    public var showAggregatedTraffic: Bool = true
    public var showCPUTemperature: Bool = true
    public var enableLiquidGlass: Bool = true
    public var enableExpiryReminders: Bool = true
    public var expiryReminderDaysBefore: Int = 7
    public var enableiCloudSync: Bool = false
    public var includeCredentialsInSync: Bool = true
    public var webhookReceiveToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    public init() {}
}

public struct SyncSnapshotPayload: Codable, Sendable {
    public var exportedAt: Date
    public var appVersion: String
    public var panels: [PanelConfig]
    public var appearance: AppearanceSettings
    public var snippets: [TerminalSnippet]
    public var secretsByPanelID: [String: PanelSecrets]?
}
