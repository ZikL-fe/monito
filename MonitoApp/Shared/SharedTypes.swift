import Foundation
import SwiftUI

// MARK: - Shared Types (Used by both Monito App and MonitoWidgets)

public enum PanelType: String, Codable, CaseIterable, Identifiable, Sendable {
    case komari
    case nezhaV1
    case nezhaV0
    case nodeGet
    case dstatus
    case beszel
    case bandwagon
    case cfMonitor
    case jijian
    case ssh
    case demo

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .komari: return "Komari"
        case .nezhaV1: return "Nezha V1"
        case .nezhaV0: return "Nezha V0"
        case .nodeGet: return "NodeGet"
        case .dstatus: return "DStatus"
        case .beszel: return "Beszel"
        case .bandwagon: return "搬瓦工"
        case .cfMonitor: return "CF-Server-Monitor"
        case .jijian: return "极简探针"
        case .ssh: return "SSH 主机"
        case .demo: return "演示面板"
        }
    }

    public var subtitle: String {
        switch self {
        case .komari: return "轻量高颜值监控 · RPC2 / WebSocket / 终端 / 文件"
        case .nezhaV1: return "哪吒监控 V1 · WebSocket / WebSSH / Docker"
        case .nezhaV0: return "哪吒监控 V0 · 经典探针与实时监控"
        case .nodeGet: return "Rust 高性能探针 · JSON-RPC / 终端 / 文件"
        case .dstatus: return "分布式监控面板 · 文件网关与 SSH"
        case .beszel: return "PocketBase 轻量服务器与容器监控"
        case .bandwagon: return "KiwiVM VPS 管理与流量配额"
        case .cfMonitor: return "Cloudflare Workers + D1 无服务器探针"
        case .jijian: return "Jijian-Monitor · GitHub / 应急密码"
        case .ssh: return "独立 Linux / Windows SSH & SFTP 主机"
        case .demo: return "内置演示数据（离线体验全部功能）"
        }
    }

    public var symbolName: String {
        switch self {
        case .komari: return "sparkles.rectangle.stack"
        case .nezhaV1, .nezhaV0: return "shield.checkered"
        case .nodeGet: return "cpu.fill"
        case .dstatus: return "waveform.path.ecg"
        case .beszel: return "b.square.fill"
        case .bandwagon: return "server.rack"
        case .cfMonitor: return "cloud.bolt.fill"
        case .jijian: return "bolt.horizontal.circle.fill"
        case .ssh: return "terminal.fill"
        case .demo: return "play.rectangle.fill"
        }
    }

    public var accentHex: String {
        switch self {
        case .komari: return "#EC4899"
        case .nezhaV1, .nezhaV0: return "#2563EB"
        case .nodeGet: return "#F97316"
        case .dstatus: return "#4F46E5"
        case .beszel: return "#10B981"
        case .bandwagon: return "#111827"
        case .cfMonitor: return "#F59E0B"
        case .jijian: return "#0EA5E9"
        case .ssh: return "#1F2937"
        case .demo: return "#8B5CF6"
        }
    }

    public var supportsWidgets: Bool {
        switch self {
        case .komari, .nezhaV1, .nezhaV0, .dstatus, .cfMonitor, .jijian, .ssh, .demo:
            return true
        case .nodeGet, .beszel, .bandwagon:
            return true
        }
    }
}

public enum CardStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case gradient
    case full
    case collapsed
    case widgetGlass
    case segmented

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .gradient: return "渐变"
        case .full: return "完整展示"
        case .collapsed: return "折叠紧凑"
        case .widgetGlass: return "小组件毛玻璃"
        case .segmented: return "分段式卡片"
        }
    }
}

public enum FlagStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case square
    case circle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .square: return "方形"
        case .circle: return "圆形"
        }
    }
}

public enum FileViewMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case list
    case grid

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: return "列表视图"
        case .grid: return "网格视图"
        }
    }
}

public enum PingDisplayMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case swipe
    case list

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .swipe: return "左右切换"
        case .list: return "平铺列表"
        }
    }
}

public enum AppIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public enum AppLanguageMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case zhHans
    case en

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    public var locale: Locale? {
        switch self {
        case .system: return nil
        case .zhHans: return Locale(identifier: "zh-Hans")
        case .en: return Locale(identifier: "en")
        }
    }
}

public struct CustomHTTPHeader: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var value: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String, value: String, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.value = value
        self.isEnabled = isEnabled
    }
}

public enum AppThemeMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Widget Shared Snapshots

public struct WidgetNodeSnapshot: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var panelId: UUID
    public var panelName: String
    public var panelType: PanelType
    public var name: String
    public var region: String
    public var os: String
    public var isOnline: Bool
    public var cpuPercent: Double
    public var ramPercent: Double
    public var diskPercent: Double
    public var netDownBps: Int64
    public var netUpBps: Int64
    public var latencyMs: Int?
    public var uptimeSeconds: Int64
    public var updatedAt: Date

    public init(
        id: String,
        panelId: UUID,
        panelName: String,
        panelType: PanelType,
        name: String,
        region: String,
        os: String,
        isOnline: Bool,
        cpuPercent: Double,
        ramPercent: Double,
        diskPercent: Double,
        netDownBps: Int64,
        netUpBps: Int64,
        latencyMs: Int?,
        uptimeSeconds: Int64,
        updatedAt: Date
    ) {
        self.id = id
        self.panelId = panelId
        self.panelName = panelName
        self.panelType = panelType
        self.name = name
        self.region = region
        self.os = os
        self.isOnline = isOnline
        self.cpuPercent = cpuPercent
        self.ramPercent = ramPercent
        self.diskPercent = diskPercent
        self.netDownBps = netDownBps
        self.netUpBps = netUpBps
        self.latencyMs = latencyMs
        self.uptimeSeconds = uptimeSeconds
        self.updatedAt = updatedAt
    }
}

public struct WidgetPingLineSnapshot: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var nodeName: String
    public var taskName: String
    public var target: String
    public var latestMs: Int
    public var avgMs: Int
    public var lossPercent: Double
    public var updatedAt: Date

    public init(
        id: String,
        nodeName: String,
        taskName: String,
        target: String,
        latestMs: Int,
        avgMs: Int,
        lossPercent: Double,
        updatedAt: Date
    ) {
        self.id = id
        self.nodeName = nodeName
        self.taskName = taskName
        self.target = target
        self.latestMs = latestMs
        self.avgMs = avgMs
        self.lossPercent = lossPercent
        self.updatedAt = updatedAt
    }
}

public enum SharedContainer {
    public static let appGroupIdentifier = "group.com.monito.app"
    private static let nodesKey = "monito.widget.nodes.v1"
    private static let pingLinesKey = "monito.widget.pinglines.v1"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    public static func saveWidgetNodes(_ nodes: [WidgetNodeSnapshot]) {
        if let data = try? JSONEncoder().encode(nodes) {
            defaults.set(data, forKey: nodesKey)
        }
    }

    public static func loadWidgetNodes() -> [WidgetNodeSnapshot] {
        guard let data = defaults.data(forKey: nodesKey),
              let decoded = try? JSONDecoder().decode([WidgetNodeSnapshot].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func saveWidgetPingLines(_ lines: [WidgetPingLineSnapshot]) {
        if let data = try? JSONEncoder().encode(lines) {
            defaults.set(data, forKey: pingLinesKey)
        }
    }

    public static func loadWidgetPingLines() -> [WidgetPingLineSnapshot] {
        guard let data = defaults.data(forKey: pingLinesKey),
              let decoded = try? JSONDecoder().decode([WidgetPingLineSnapshot].self, from: data) else {
            return []
        }
        return decoded
    }
}

// MARK: - Formatting Helpers

public enum Formatters {
    public static func bytes(_ count: Int64) -> String {
        let absCount = Double(max(0, count))
        if absCount < 1024 { return "\(Int(absCount)) B" }
        let kb = absCount / 1024
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        let gb = mb / 1024
        if gb < 1024 { return String(format: "%.2f GB", gb) }
        let tb = gb / 1024
        return String(format: "%.2f TB", tb)
    }

    public static func bytesCompact(_ count: Int64) -> String {
        let absCount = Double(max(0, count))
        if absCount < 1024 { return "\(Int(absCount)) B" }
        let kb = absCount / 1024
        if kb < 1024 { return String(format: kb >= 10 ? "%.0f KB" : "%.1f KB", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: mb >= 10 ? "%.0f MB" : "%.1f MB", mb) }
        let gb = mb / 1024
        if gb < 1024 { return String(format: gb >= 10 ? "%.0f GB" : "%.1f GB", gb) }
        let tb = gb / 1024
        return String(format: tb >= 10 ? "%.0f TB" : "%.1f TB", tb)
    }

    public static func speedCompact(_ bytesPerSec: Int64) -> String {
        let val = Double(max(0, bytesPerSec))
        if val < 1024 { return "\(Int(val))B/s" }
        let kb = val / 1024
        if kb < 1024 { return String(format: kb >= 100 ? "%.0fKB/s" : "%.1fKB/s", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1fMB/s", mb) }
        let gb = mb / 1024
        return String(format: "%.1fGB/s", gb)
    }

    public static func speed(_ bytesPerSec: Int64) -> String {
        let val = Double(max(0, bytesPerSec))
        if val < 1024 { return "\(Int(val)) B/s" }
        let kb = val / 1024
        if kb < 1024 { return String(format: kb >= 100 ? "%.0f KB/s" : "%.1f KB/s", kb) }
        let mb = kb / 1024
        if mb < 1024 { return String(format: "%.1f MB/s", mb) }
        let gb = mb / 1024
        return String(format: "%.2f GB/s", gb)
    }

    public static func uptime(_ seconds: Int64) -> String {
        guard seconds > 0 else { return "0m" }
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(minutes)m"
        } else {
            return "\(minutes)m"
        }
    }

    public static func flagEmoji(for regionCode: String) -> String {
        let cleaned = regionCode
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        // If already contains regional indicator emoji, return directly
        if cleaned.unicodeScalars.contains(where: { $0.value >= 0x1F1E6 && $0.value <= 0x1F1FF }) {
            return cleaned
        }
        let map: [String: String] = [
            "UK": "GB", "EN": "GB", "ENGLAND": "GB",
            "USA": "US", "AMERICA": "US",
            "CHINA": "CN", "PRC": "CN",
            "HONG KONG": "HK", "HONGKONG": "HK",
            "TAIWAN": "TW", "JAPAN": "JP", "SINGAPORE": "SG",
            "GERMANY": "DE", "FRANCE": "FR", "NETHERLANDS": "NL",
            "KOREA": "KR", "RUSSIA": "RU", "CANADA": "CA",
            "AUSTRALIA": "AU"
        ]
        let iso = map[cleaned] ?? String(cleaned.prefix(2))
        guard iso.count == 2,
              iso.unicodeScalars.allSatisfy({ $0.value >= 65 && $0.value <= 90 }) else {
            return "🌐"
        }
        let base: UInt32 = 127397
        var scalars = String.UnicodeScalarView()
        for scalar in iso.unicodeScalars {
            if let regional = UnicodeScalar(base + scalar.value) {
                scalars.append(regional)
            }
        }
        return String(scalars)
    }
}
