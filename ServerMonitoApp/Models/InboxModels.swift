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
        remotePath: String = "/servermonito-sync.json",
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
    public var settingsVersion: Int = 2
    public var themeMode: AppThemeMode = .system
    public var cardStyle: CardStyle = .gradient
    public var flagStyle: FlagStyle = .square
    public var showAggregatedTraffic: Bool = true
    public var showCPUTemperature: Bool = true
    public var showPingAndLoss: Bool = true
    public var collapseCards: Bool = false
    public var fileViewMode: FileViewMode = .list
    public var pingDisplayMode: PingDisplayMode = .swipe
    public var appIconStyle: AppIconStyle = .light
    public var appLanguage: AppLanguageMode = .system
    public var enableLiquidGlass: Bool = true
    public var enableExpiryReminders: Bool = true
    public var expiryReminderDaysBefore: Int = 7
    public var expiryReminderDays: [Int] = [7, 3, 1, 0]
    public var expiryReminderTimeMinutes: Int = 540
    public var enableTrafficStatsCard: Bool = true
    public var vnstatEnabledNodeIDs: Set<String> = []
    public var enableiCloudSync: Bool = false
    public var enableWebDAVSync: Bool = false
    public var lastSyncedAt: Date? = nil
    public var includeCredentialsInSync: Bool = true
    public var requestTimeoutSeconds: Int = 30
    public var customHeaders: [CustomHTTPHeader] = []
    public var webhookReceiveToken: String = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    public init() {}

    public var enabledCustomHeaderDictionary: [String: String] {
        var result: [String: String] = [:]
        for header in customHeaders where header.isEnabled {
            let trimmedKey = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedValue = header.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                result[trimmedKey] = trimmedValue
            }
        }
        return result
    }

    public func isVnStatEnabled(for nodeID: String) -> Bool {
        vnstatEnabledNodeIDs.contains(nodeID)
    }

    private enum CodingKeys: String, CodingKey {
        case settingsVersion
        case themeMode
        case cardStyle
        case flagStyle
        case showAggregatedTraffic
        case showCPUTemperature
        case showPingAndLoss
        case collapseCards
        case fileViewMode
        case pingDisplayMode
        case appIconStyle
        case appLanguage
        case enableLiquidGlass
        case enableExpiryReminders
        case expiryReminderDaysBefore
        case expiryReminderDays
        case expiryReminderTimeMinutes
        case enableTrafficStatsCard
        case vnstatEnabledNodeIDs
        case enableiCloudSync
        case enableWebDAVSync
        case lastSyncedAt
        case includeCredentialsInSync
        case requestTimeoutSeconds
        case customHeaders
        case webhookReceiveToken
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .settingsVersion) ?? 1
        settingsVersion = max(2, decodedVersion)
        themeMode = try c.decodeIfPresent(AppThemeMode.self, forKey: .themeMode) ?? .system
        var resolvedCardStyle = try c.decodeIfPresent(CardStyle.self, forKey: .cardStyle) ?? .gradient
        var resolvedFlagStyle = try c.decodeIfPresent(FlagStyle.self, forKey: .flagStyle) ?? .square
        if decodedVersion < 2 {
            if resolvedCardStyle == .full {
                resolvedCardStyle = .gradient
            }
            if resolvedFlagStyle == .circle {
                resolvedFlagStyle = .square
            }
        }
        cardStyle = resolvedCardStyle
        flagStyle = resolvedFlagStyle
        showAggregatedTraffic = try c.decodeIfPresent(Bool.self, forKey: .showAggregatedTraffic) ?? true
        showCPUTemperature = try c.decodeIfPresent(Bool.self, forKey: .showCPUTemperature) ?? true
        showPingAndLoss = try c.decodeIfPresent(Bool.self, forKey: .showPingAndLoss) ?? true
        collapseCards = try c.decodeIfPresent(Bool.self, forKey: .collapseCards) ?? false
        fileViewMode = try c.decodeIfPresent(FileViewMode.self, forKey: .fileViewMode) ?? .list
        pingDisplayMode = try c.decodeIfPresent(PingDisplayMode.self, forKey: .pingDisplayMode) ?? .swipe
        appIconStyle = try c.decodeIfPresent(AppIconStyle.self, forKey: .appIconStyle) ?? .light
        appLanguage = try c.decodeIfPresent(AppLanguageMode.self, forKey: .appLanguage) ?? .system
        enableLiquidGlass = try c.decodeIfPresent(Bool.self, forKey: .enableLiquidGlass) ?? true
        enableExpiryReminders = try c.decodeIfPresent(Bool.self, forKey: .enableExpiryReminders) ?? true
        expiryReminderDaysBefore = try c.decodeIfPresent(Int.self, forKey: .expiryReminderDaysBefore) ?? 7
        expiryReminderDays = try c.decodeIfPresent([Int].self, forKey: .expiryReminderDays) ?? [7, 3, 1, 0]
        expiryReminderTimeMinutes = try c.decodeIfPresent(Int.self, forKey: .expiryReminderTimeMinutes) ?? 540
        enableTrafficStatsCard = try c.decodeIfPresent(Bool.self, forKey: .enableTrafficStatsCard) ?? true
        vnstatEnabledNodeIDs = try c.decodeIfPresent(Set<String>.self, forKey: .vnstatEnabledNodeIDs) ?? []
        enableiCloudSync = try c.decodeIfPresent(Bool.self, forKey: .enableiCloudSync) ?? false
        enableWebDAVSync = try c.decodeIfPresent(Bool.self, forKey: .enableWebDAVSync) ?? false
        lastSyncedAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        includeCredentialsInSync = try c.decodeIfPresent(Bool.self, forKey: .includeCredentialsInSync) ?? true
        let rawTimeout = try c.decodeIfPresent(Int.self, forKey: .requestTimeoutSeconds) ?? 30
        requestTimeoutSeconds = min(120, max(5, rawTimeout))
        customHeaders = try c.decodeIfPresent([CustomHTTPHeader].self, forKey: .customHeaders) ?? []
        webhookReceiveToken = try c.decodeIfPresent(String.self, forKey: .webhookReceiveToken)
            ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

public struct SyncSnapshotPayload: Codable, Sendable {
    public var exportedAt: Date
    public var appVersion: String
    public var panels: [PanelConfig]
    public var appearance: AppearanceSettings
    public var snippets: [TerminalSnippet]
    public var secretsByPanelID: [String: PanelSecrets]?
}
