import Foundation

public enum NodeOSKind: String, Codable, Hashable, Sendable {
    case linux
    case windows
    case macos
    case bsd
    case unknown

    public static func detect(from osString: String) -> NodeOSKind {
        let lower = osString.lowercased()
        if lower.contains("win") { return .windows }
        if lower.contains("mac") || lower.contains("darwin") { return .macos }
        if lower.contains("bsd") { return .bsd }
        if lower.isEmpty { return .unknown }
        return .linux
    }
}

public struct MetricSample: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID = UUID()
    public var timestamp: Date
    public var value: Double
    public var secondaryValue: Double?
    public var tertiaryValue: Double?

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        value: Double,
        secondaryValue: Double? = nil,
        tertiaryValue: Double? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.value = value
        self.secondaryValue = secondaryValue
        self.tertiaryValue = tertiaryValue
    }
}

public struct GPUDeviceMetric: Identifiable, Hashable, Codable, Sendable {
    public var id: String { name }
    public var name: String
    public var memoryTotalBytes: Int64
    public var memoryUsedBytes: Int64
    public var utilizationPercent: Double
    public var temperatureCelsius: Double

    public init(
        name: String,
        memoryTotalBytes: Int64,
        memoryUsedBytes: Int64,
        utilizationPercent: Double,
        temperatureCelsius: Double
    ) {
        self.name = name
        self.memoryTotalBytes = memoryTotalBytes
        self.memoryUsedBytes = memoryUsedBytes
        self.utilizationPercent = utilizationPercent
        self.temperatureCelsius = temperatureCelsius
    }
}

public struct NodeMetrics: Hashable, Codable, Sendable {
    public var cpuPercent: Double
    public var ramUsedBytes: Int64
    public var ramTotalBytes: Int64
    public var swapUsedBytes: Int64
    public var swapTotalBytes: Int64
    public var diskUsedBytes: Int64
    public var diskTotalBytes: Int64
    public var netUpBps: Int64
    public var netDownBps: Int64
    public var totalUpBytes: Int64
    public var totalDownBytes: Int64
    public var load1: Double
    public var load5: Double
    public var load15: Double
    public var tcpConnections: Int
    public var udpConnections: Int
    public var processCount: Int
    public var uptimeSeconds: Int64
    public var temperatureCelsius: Double?
    public var gpuAveragePercent: Double?
    public var gpus: [GPUDeviceMetric]
    public var latencyMs: Int?
    public var updatedAt: Date

    public var ramPercent: Double {
        guard ramTotalBytes > 0 else { return 0 }
        return min(100, max(0, Double(ramUsedBytes) / Double(ramTotalBytes) * 100.0))
    }

    public var swapPercent: Double {
        guard swapTotalBytes > 0 else { return 0 }
        return min(100, max(0, Double(swapUsedBytes) / Double(swapTotalBytes) * 100.0))
    }

    public var diskPercent: Double {
        guard diskTotalBytes > 0 else { return 0 }
        return min(100, max(0, Double(diskUsedBytes) / Double(diskTotalBytes) * 100.0))
    }

    public static let empty = NodeMetrics(
        cpuPercent: 0,
        ramUsedBytes: 0,
        ramTotalBytes: 0,
        swapUsedBytes: 0,
        swapTotalBytes: 0,
        diskUsedBytes: 0,
        diskTotalBytes: 0,
        netUpBps: 0,
        netDownBps: 0,
        totalUpBytes: 0,
        totalDownBytes: 0,
        load1: 0,
        load5: 0,
        load15: 0,
        tcpConnections: 0,
        udpConnections: 0,
        processCount: 0,
        uptimeSeconds: 0,
        temperatureCelsius: nil,
        gpuAveragePercent: nil,
        gpus: [],
        latencyMs: nil,
        updatedAt: Date()
    )
}

public struct PingPoint: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID = UUID()
    public var time: Date
    public var latencyMs: Int // -1 means packet loss

    public init(id: UUID = UUID(), time: Date, latencyMs: Int) {
        self.id = id
        self.time = time
        self.latencyMs = latencyMs
    }
}

public struct PingTaskSummary: Identifiable, Hashable, Codable, Sendable {
    public var id: Int
    public var name: String
    public var type: String // icmp / tcp / http
    public var target: String
    public var intervalSeconds: Int
    public var latestMs: Int
    public var avgMs: Int
    public var minMs: Int
    public var maxMs: Int
    public var p50Ms: Int?
    public var p99Ms: Int?
    public var lossPercent: Double
    public var history: [PingPoint]

    public init(
        id: Int,
        name: String,
        type: String,
        target: String,
        intervalSeconds: Int,
        latestMs: Int,
        avgMs: Int,
        minMs: Int,
        maxMs: Int,
        p50Ms: Int? = nil,
        p99Ms: Int? = nil,
        lossPercent: Double,
        history: [PingPoint] = []
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.target = target
        self.intervalSeconds = intervalSeconds
        self.latestMs = latestMs
        self.avgMs = avgMs
        self.minMs = minMs
        self.maxMs = maxMs
        self.p50Ms = p50Ms
        self.p99Ms = p99Ms
        self.lossPercent = lossPercent
        self.history = history
    }
}

public enum MetricTimeRange: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case realtime
    case hours6
    case hours12
    case day1
    case day30

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .realtime: return "实时"
        case .hours6: return "6h"
        case .hours12: return "12h"
        case .day1: return "1d"
        case .day30: return "30d"
        }
    }

    /// Number of historical hours for load queries (`nil` for `.realtime`).
    public var hours: Int? {
        switch self {
        case .realtime: return nil
        case .hours6: return 6
        case .hours12: return 12
        case .day1: return 24
        case .day30: return 720
        }
    }

    /// Number of hours for ping/latency queries (`1` for `.realtime`, matching `hours` otherwise).
    public var pingQueryHours: Int {
        hours ?? 1
    }

    /// Per-range cache TTL in seconds.
    public var cacheTTL: TimeInterval {
        switch self {
        case .realtime: return 0
        case .hours6: return 60
        case .hours12: return 120
        case .day1: return 180
        case .day30: return 600
        }
    }
}

public struct NodeHistorySnapshot: Hashable, Codable, Sendable {
    public var range: MetricTimeRange
    public var fetchedAt: Date
    public var cpuHistory: [MetricSample]
    public var ramHistory: [MetricSample]
    public var netHistory: [MetricSample]
    public var connHistory: [MetricSample]
    public var loadHistory: [MetricSample]
    public var pingTasks: [PingTaskSummary]

    public init(
        range: MetricTimeRange,
        fetchedAt: Date = Date(),
        cpuHistory: [MetricSample] = [],
        ramHistory: [MetricSample] = [],
        netHistory: [MetricSample] = [],
        connHistory: [MetricSample] = [],
        loadHistory: [MetricSample] = [],
        pingTasks: [PingTaskSummary] = []
    ) {
        self.range = range
        self.fetchedAt = fetchedAt
        self.cpuHistory = cpuHistory
        self.ramHistory = ramHistory
        self.netHistory = netHistory
        self.connHistory = connHistory
        self.loadHistory = loadHistory
        self.pingTasks = pingTasks
    }

    public var isEmpty: Bool {
        cpuHistory.isEmpty
            && ramHistory.isEmpty
            && netHistory.isEmpty
            && connHistory.isEmpty
            && loadHistory.isEmpty
            && pingTasks.isEmpty
    }
}

public enum TrafficLimitType: String, Codable, CaseIterable, Identifiable, Sendable {
    case max
    case sum
    case min
    case up
    case down

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .max: return "双向取最大 (max)"
        case .sum: return "双向之和 (sum)"
        case .min: return "双向取最小 (min)"
        case .up: return "仅上传 (up)"
        case .down: return "仅下载 (down)"
        }
    }
}

public struct BillingAndPlanConfig: Codable, Hashable, Sendable {
    public var startDate: Date?
    public var expiredAt: Date?
    public var autoRenewal: Bool
    public var billingCycleDays: Int
    public var price: Double
    public var currency: String
    public var bandwidth: String
    public var trafficLimitBytes: Int64
    public var trafficLimitType: TrafficLimitType
    public var hasPublicIPv4: Bool
    public var hasPublicIPv6: Bool
    public var networkRoutes: [String]
    public var extraTags: [String]
    public var publicRemarkRaw: String
    public var adminRemark: String

    public init(
        startDate: Date? = nil,
        expiredAt: Date? = nil,
        autoRenewal: Bool = false,
        billingCycleDays: Int = 30,
        price: Double = 0,
        currency: String = "USD",
        bandwidth: String = "",
        trafficLimitBytes: Int64 = 0,
        trafficLimitType: TrafficLimitType = .max,
        hasPublicIPv4: Bool = true,
        hasPublicIPv6: Bool = false,
        networkRoutes: [String] = [],
        extraTags: [String] = [],
        publicRemarkRaw: String = "",
        adminRemark: String = ""
    ) {
        self.startDate = startDate
        self.expiredAt = expiredAt
        self.autoRenewal = autoRenewal
        self.billingCycleDays = billingCycleDays
        self.price = price
        self.currency = currency
        self.bandwidth = bandwidth
        self.trafficLimitBytes = trafficLimitBytes
        self.trafficLimitType = trafficLimitType
        self.hasPublicIPv4 = hasPublicIPv4
        self.hasPublicIPv6 = hasPublicIPv6
        self.networkRoutes = networkRoutes
        self.extraTags = extraTags
        self.publicRemarkRaw = publicRemarkRaw
        self.adminRemark = adminRemark
    }

    public func remainingDays(from now: Date = Date()) -> Int? {
        guard let expiredAt else { return nil }
        let effectiveExpiry = nextEffectiveExpiry(from: now) ?? expiredAt
        let components = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now), to: Calendar.current.startOfDay(for: effectiveExpiry))
        return components.day
    }

    public func nextEffectiveExpiry(from now: Date = Date()) -> Date? {
        guard var expiry = expiredAt else { return nil }
        if autoRenewal && billingCycleDays > 0 {
            while expiry < now {
                guard let next = Calendar.current.date(byAdding: .day, value: billingCycleDays, to: expiry) else { break }
                expiry = next
            }
        }
        return expiry
    }
}

public struct ServerNode: Identifiable, Hashable, Codable, Sendable {
    public var id: String // Composite "<panelId>:<nodeUUID>" or UUID
    public var panelId: UUID
    public var panelType: PanelType
    public var panelName: String
    public var remoteID: String // UUID or numeric ID in panel
    public var name: String
    public var region: String
    public var group: String
    public var tags: [String]
    public var weight: Int
    public var isOnline: Bool
    public var isHidden: Bool
    public var cpuName: String
    public var cpuCores: Int
    public var arch: String
    public var os: String
    public var kernelVersion: String
    public var virtualization: String
    public var ipv4: String
    public var ipv6: String
    public var version: String
    public var osKind: NodeOSKind
    public var metrics: NodeMetrics
    public var billing: BillingAndPlanConfig
    public var cpuHistory: [MetricSample]
    public var ramHistory: [MetricSample]
    public var netHistory: [MetricSample] // value = downBps, secondaryValue = upBps
    public var connHistory: [MetricSample] // value = tcp, secondaryValue = udp, tertiaryValue = process
    public var pingTasks: [PingTaskSummary]
    public var capabilities: NodeCapabilities

    public var cpuVendorLabel: String {
        let lower = cpuName.lowercased()
        if lower.contains("intel") { return "intel" }
        if lower.contains("amd") || lower.contains("epyc") || lower.contains("ryzen") { return "AMD" }
        if lower.contains("apple") { return "Apple" }
        if lower.contains("arm") || lower.contains("ampere") || lower.contains("neoverse") { return "ARM" }
        return arch
    }
}

public struct NodeCapabilities: Hashable, Codable, Sendable {
    public var supportsTerminal: Bool
    public var supportsFiles: Bool
    public var supportsDocker: Bool
    public var supportsProcesses: Bool
    public var supportsVnStat: Bool
    public var supportsConfigEdit: Bool
    public var supportsPingTasks: Bool
    public var supportsPowerControl: Bool

    public static let full = NodeCapabilities(
        supportsTerminal: true,
        supportsFiles: true,
        supportsDocker: true,
        supportsProcesses: true,
        supportsVnStat: true,
        supportsConfigEdit: true,
        supportsPingTasks: true,
        supportsPowerControl: false
    )

    public static let readOnlyMonitor = NodeCapabilities(
        supportsTerminal: false,
        supportsFiles: false,
        supportsDocker: false,
        supportsProcesses: false,
        supportsVnStat: false,
        supportsConfigEdit: false,
        supportsPingTasks: true,
        supportsPowerControl: false
    )
}

public enum NodeOrderHelper {
    /// Builds a deterministic Komari-compatible weight map (`uuid -> 0, 1, 2, ...`) ascending.
    public static func sequentialWeights(forRemoteIDs remoteIDs: [String]) -> [String: Int] {
        var weights: [String: Int] = [:]
        var nextWeight = 0
        for rawID in remoteIDs {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, weights[trimmed] == nil else { continue }
            weights[trimmed] = nextWeight
            nextWeight += 1
        }
        return weights
    }

    /// Sorts nodes ascending by weight (matching Komari's `a.weight - b.weight`), with name and ID tie-breakers.
    public static func sortByWeight(_ nodes: [ServerNode]) -> [ServerNode] {
        nodes.sorted { lhs, rhs in
            if lhs.weight != rhs.weight { return lhs.weight < rhs.weight }
            let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
            return lhs.id < rhs.id
        }
    }
}
