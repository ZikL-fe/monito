import Foundation

public struct ProcessInfoItem: Identifiable, Hashable, Codable, Sendable {
    public var id: Int { pid }
    public var pid: Int
    public var user: String
    public var name: String
    public var command: String
    public var cpuPercent: Double
    public var memoryPercent: Double
    public var memoryBytes: Int64
    public var status: String

    public init(
        pid: Int,
        user: String,
        name: String,
        command: String,
        cpuPercent: Double,
        memoryPercent: Double,
        memoryBytes: Int64,
        status: String = "R"
    ) {
        self.pid = pid
        self.user = user
        self.name = name
        self.command = command
        self.cpuPercent = cpuPercent
        self.memoryPercent = memoryPercent
        self.memoryBytes = memoryBytes
        self.status = status
    }
}

public enum ProcessSortField: String, CaseIterable, Identifiable, Sendable {
    case cpu
    case memory
    case pid
    case name

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: return "CPU %"
        case .memory: return "内存"
        case .pid: return "PID"
        case .name: return "名称"
        }
    }
}

public struct VnStatTrafficBucket: Identifiable, Hashable, Codable, Sendable {
    public var id: String { label }
    public var label: String
    public var rxBytes: Int64
    public var txBytes: Int64

    public var totalBytes: Int64 { rxBytes + txBytes }
}

public struct VnStatSummary: Hashable, Codable, Sendable {
    public var interfaceName: String
    public var isInstalled: Bool
    public var currentMonthRxBytes: Int64
    public var currentMonthTxBytes: Int64
    public var daily: [VnStatTrafficBucket]
    public var monthly: [VnStatTrafficBucket]
    public var monthlyQuotaBytes: Int64

    public var currentMonthTotalBytes: Int64 {
        currentMonthRxBytes + currentMonthTxBytes
    }
}
