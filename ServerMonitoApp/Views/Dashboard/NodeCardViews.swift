import SwiftUI

enum TrafficQuotaStatus: Equatable, Sendable {
    case normal
    case warning
    case critical
    case exceeded
}

struct TrafficQuotaMetrics: Equatable, Sendable {
    let usedBytes: Int64
    let limitBytes: Int64
    let rawRatio: Double
    let clampedProgress: Double
    let percent: Double
    let isExceeded: Bool
    let status: TrafficQuotaStatus

    init(metrics: NodeMetrics, billing: BillingAndPlanConfig) {
        let up = max(0, metrics.totalUpBytes)
        let down = max(0, metrics.totalDownBytes)
        let used: Int64
        switch billing.trafficLimitType {
        case .max:
            used = max(up, down)
        case .sum:
            let (sum, overflow) = up.addingReportingOverflow(down)
            used = overflow ? Int64.max : sum
        case .min:
            used = min(up, down)
        case .up:
            used = up
        case .down:
            used = down
        }

        let limit = max(1, billing.trafficLimitBytes)
        let raw = max(0.0, Double(used) / Double(limit))
        let pct = raw * 100.0
        let exceeded = billing.trafficLimitBytes > 0 && used > billing.trafficLimitBytes

        self.usedBytes = used
        self.limitBytes = limit
        self.rawRatio = raw
        self.clampedProgress = min(1.0, raw)
        self.percent = pct
        self.isExceeded = exceeded

        if exceeded {
            self.status = .exceeded
        } else if pct >= 90.0 {
            self.status = .critical
        } else if pct >= 75.0 {
            self.status = .warning
        } else {
            self.status = .normal
        }
    }

    var percentText: String {
        String(format: "%.1f%%", percent)
    }

    var overageBytes: Int64 {
        max(0, usedBytes - limitBytes)
    }

    var statusBadgeTitle: String? {
        switch status {
        case .normal: return nil
        case .warning: return "接近上限"
        case .critical: return "即将耗尽"
        case .exceeded: return "已超额"
        }
    }

    var accentColor: Color {
        switch status {
        case .normal: return Color(hex: "#3B82F6")
        case .warning: return Color(hex: "#F59E0B")
        case .critical, .exceeded: return Color(hex: "#EF4444")
        }
    }

    var darkSurfaceAccentColor: Color {
        switch status {
        case .normal: return Color(hex: "#60A5FA")
        case .warning: return Color(hex: "#FBBF24")
        case .critical, .exceeded: return Color(hex: "#F87171")
        }
    }

    var gradientColors: [Color] {
        switch status {
        case .normal: return [Color(hex: "#38BDF8"), Color(hex: "#2563EB")]
        case .warning: return [Color(hex: "#FBBF24"), Color(hex: "#F59E0B")]
        case .critical: return [Color(hex: "#F87171"), Color(hex: "#EF4444")]
        case .exceeded: return [Color(hex: "#F87171"), Color(hex: "#DC2626")]
        }
    }
}

struct TrafficProgressBarView: View {
    let quota: TrafficQuotaMetrics
    var trackColor: Color = Color.primary.opacity(0.08)
    var height: CGFloat = 7
    var minFillWidth: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                if quota.clampedProgress > 0 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: quota.gradientColors,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: min(geo.size.width, max(minFillWidth, geo.size.width * quota.clampedProgress)))
                }
            }
        }
        .frame(height: height)
    }
}

struct NodeCardRouterView: View {
    let node: ServerNode
    var index: Int = 0
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    var hasInitialTelemetry: Bool = true

    private var isAwaitingTelemetry: Bool {
        let m = node.metrics
        let allZero = m.ramTotalBytes == 0
            && m.diskTotalBytes == 0
            && m.uptimeSeconds == 0
            && m.cpuPercent == 0
            && m.netDownBps == 0
            && m.netUpBps == 0
            && m.totalUpBytes == 0
            && m.totalDownBytes == 0
        if !node.isOnline { return false }
        if !hasInitialTelemetry && allZero { return true }
        if allZero && (connectionState == .idle || connectionState == .connecting || connectionState == .reconnecting) {
            return true
        }
        return false
    }

    var body: some View {
        switch appearance.cardStyle {
        case .gradient:
            GradientNodeCardView(
                node: node,
                index: index,
                appearance: appearance,
                connectionState: connectionState,
                isSkeleton: isAwaitingTelemetry
            )
        case .full:
            FullNodeCardView(
                node: node,
                appearance: appearance,
                connectionState: connectionState,
                isSkeleton: isAwaitingTelemetry
            )
        case .collapsed:
            CollapsedNodeCardView(
                node: node,
                appearance: appearance,
                connectionState: connectionState,
                isSkeleton: isAwaitingTelemetry
            )
        case .widgetGlass:
            GlassWidgetNodeCardView(
                node: node,
                appearance: appearance,
                connectionState: connectionState,
                isSkeleton: isAwaitingTelemetry
            )
        case .segmented:
            SegmentedNodeCardView(
                node: node,
                appearance: appearance,
                connectionState: connectionState,
                isSkeleton: isAwaitingTelemetry
            )
        }
    }
}

struct SkeletonNodeCardRouterView: View {
    let index: Int
    let appearance: AppearanceSettings

    var body: some View {
        switch appearance.cardStyle {
        case .gradient:
            GradientNodeCardView(
                node: nil,
                index: index,
                appearance: appearance,
                connectionState: .connecting,
                isSkeleton: true
            )
        case .full:
            FullNodeCardView(
                node: nil,
                appearance: appearance,
                connectionState: .connecting,
                isSkeleton: true
            )
        case .collapsed:
            CollapsedNodeCardView(
                node: nil,
                appearance: appearance,
                connectionState: .connecting,
                isSkeleton: true
            )
        case .widgetGlass:
            GlassWidgetNodeCardView(
                node: nil,
                appearance: appearance,
                connectionState: .connecting,
                isSkeleton: true
            )
        case .segmented:
            SegmentedNodeCardView(
                node: nil,
                appearance: appearance,
                connectionState: .connecting,
                isSkeleton: true
            )
        }
    }
}

// MARK: - 0. Rich Dark Gradient Card (Matches IMG_0145 & IMG_0146)

private struct GradientNodeCardView: View {
    let node: ServerNode?
    let index: Int
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        let palette = ServerMonitoGradientPalette.palette(forIndex: index)
        let isCompact = appearance.collapseCards

        VStack(alignment: .leading, spacing: isCompact ? 11 : 13) {
            // Header: Flag + Name (+ optional temp/offline) + Stacked ↓ / ↑ speeds
            HStack(alignment: .center, spacing: 10) {
                if let node {
                    RealFlagIconView(region: node.region, style: appearance.flagStyle, size: 24)
                } else {
                    RoundedRectangle(cornerRadius: appearance.flagStyle == .square ? 5 : 12, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .frame(width: appearance.flagStyle == .square ? 30 : 24, height: appearance.flagStyle == .square ? 22 : 24)
                }

                HStack(spacing: 6) {
                    if let node {
                        Text(node.name)
                            .font(.system(size: 19, weight: .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        if !node.isOnline {
                            Text("离线")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color(hex: "#FCA5A5"))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.28), in: Capsule())
                        } else if connectionState.isExpiredOrFailed {
                            Circle()
                                .fill(Color.orange)
                                .frame(width: 6, height: 6)
                        } else if let temp = node.metrics.temperatureCelsius, appearance.showCPUTemperature, temp > 0, !isSkeleton {
                            Text(String(format: "%.0f°", temp))
                                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: "#FDBA74"))
                                .lineLimit(1)
                                .fixedSize()
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.22), in: Capsule())
                        }
                    } else {
                        SkeletonShimmerPill(width: 112, height: 18, isDarkSurface: true)
                    }
                }

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    VStack(spacing: 3) {
                        Text("↓")
                            .foregroundStyle(Color(hex: "#60A5FA"))
                        Text("↑")
                            .foregroundStyle(Color(hex: "#34D399"))
                    }
                    .font(.system(size: 11, weight: .bold))

                    VStack(alignment: .trailing, spacing: 3) {
                        if isSkeleton || node == nil {
                            SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                            SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                        } else if let node {
                            Text(Formatters.speed(node.metrics.netDownBps))
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text(Formatters.speed(node.metrics.netUpBps))
                                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.95))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .frame(minWidth: 68, alignment: .trailing)
                }
            }

            // Middle row: 3 horizontal compact metric bars (CPU, 内存, 磁盘)
            let cpuPercent = node?.metrics.cpuPercent ?? 0
            let ramPercent = node?.metrics.ramPercent ?? 0
            let diskPercent = node?.metrics.diskPercent ?? 0
            HStack(spacing: 12) {
                GradientMetricBar(
                    icon: "gauge.with.dots.needle.bottom.50percent",
                    title: "CPU",
                    percent: cpuPercent,
                    iconTint: Color(hex: "#60A5FA"),
                    barTint: metricTint(for: cpuPercent, defaultColor: Color(hex: "#3B82F6")),
                    isSkeleton: isSkeleton
                )
                GradientMetricBar(
                    icon: "square.stack.3d.up.fill",
                    title: "内存",
                    percent: ramPercent,
                    iconTint: Color(hex: "#34D399"),
                    barTint: metricTint(for: ramPercent, defaultColor: Color(hex: "#34D399")),
                    isSkeleton: isSkeleton
                )
                GradientMetricBar(
                    icon: "internaldrive.fill",
                    title: "磁盘",
                    percent: diskPercent,
                    iconTint: Color(hex: "#38BDF8"),
                    barTint: diskTint(for: diskPercent),
                    isSkeleton: isSkeleton
                )
            }

            // Bottom section: 4 compact stat rows (hidden when 折叠卡片 is enabled)
            if !isCompact {
                VStack(spacing: 6.5) {
                    GradientStatRow(
                        icon: "gauge.with.dots.needle.67percent",
                        label: "负载",
                        value: node.map { String(format: "%.2f / %.2f / %.2f", $0.metrics.load1, $0.metrics.load5, $0.metrics.load15) } ?? "",
                        isSkeleton: isSkeleton || node == nil
                    )
                    GradientStatRow(
                        icon: "clock",
                        label: "运行时间",
                        value: node.map { Formatters.uptime($0.metrics.uptimeSeconds) } ?? "",
                        isSkeleton: isSkeleton || node == nil
                    )
                    GradientStatRow(
                        icon: "arrow.up",
                        label: "上传总量",
                        value: node.map { Formatters.bytesCompact($0.metrics.totalUpBytes) } ?? "",
                        isSkeleton: isSkeleton || node == nil
                    )
                    GradientStatRow(
                        icon: "arrow.down",
                        label: "下载总量",
                        value: node.map { Formatters.bytesCompact($0.metrics.totalDownBytes) } ?? "",
                        isSkeleton: isSkeleton || node == nil
                    )
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.topLeading, palette.bottomTrailing],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(palette.border, lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
    }

    private func metricTint(for percent: Double, defaultColor: Color) -> Color {
        if percent >= 90 { return Color(hex: "#EF4444") }
        if percent >= 75 { return Color(hex: "#F59E0B") }
        return defaultColor
    }

    private func diskTint(for percent: Double) -> Color {
        if percent >= 90 { return Color(hex: "#EF4444") }
        if percent >= 60 { return Color(hex: "#F59E0B") }
        return Color(hex: "#34D399")
    }
}

private struct GradientMetricBar: View {
    let icon: String
    let title: String
    let percent: Double
    let iconTint: Color
    let barTint: Color
    let isSkeleton: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(iconTint)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                if isSkeleton {
                    SkeletonShimmerPill(width: 28, height: 13, isDarkSurface: true)
                } else {
                    Text(String(format: "%.0f%%", percent))
                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }
            }

            GeometryReader { geo in
                let clamped = min(1, max(0, percent / 100.0))
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(isSkeleton ? 0.07 : 0.14))
                    if !isSkeleton && clamped > 0 {
                        Capsule()
                            .fill(barTint)
                            .frame(width: max(4, geo.size.width * clamped))
                    }
                }
            }
            .frame(height: 3.5)
        }
    }
}

private struct GradientStatRow: View {
    let icon: String
    let label: String
    let value: String
    let isSkeleton: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color(hex: "#93C5FD").opacity(0.9))
                .frame(width: 14)
            Text(label)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 8)
            if isSkeleton {
                SkeletonShimmerPill(width: 104, height: 13, isDarkSurface: true)
            } else {
                Text(value)
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }
}

// MARK: - 1. Full Card Style (Light / System Adaptive)

private struct FullNodeCardView: View {
    let node: ServerNode?
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header: Flag + Name + Temp/Group + Online Pill
            HStack(spacing: 10) {
                if let node {
                    RealFlagIconView(region: node.region, style: appearance.flagStyle, size: 26)
                } else {
                    RoundedRectangle(cornerRadius: appearance.flagStyle == .square ? 5 : 13, style: .continuous)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: appearance.flagStyle == .square ? 33 : 26, height: appearance.flagStyle == .square ? 24 : 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let node {
                        HStack(spacing: 6) {
                            Text(node.name)
                                .font(.headline.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if let temp = node.metrics.temperatureCelsius, appearance.showCPUTemperature, temp > 0, !isSkeleton {
                                Text(String(format: "%.0f°C", temp))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.orange)
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.12), in: Capsule())
                            }
                        }
                        HStack(spacing: 5) {
                            RealOSIconView(osName: node.os, osKind: node.osKind, size: 12, monochromeTint: .secondary)
                            Text(node.os)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if !node.group.isEmpty {
                                Text("· \(node.group)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        SkeletonShimmerPill(width: 110, height: 15, isDarkSurface: false)
                        SkeletonShimmerPill(width: 72, height: 10, isDarkSurface: false)
                    }
                }
                Spacer(minLength: 6)
                if let node {
                    OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
                } else {
                    SkeletonShimmerPill(width: 48, height: 22, isDarkSurface: false)
                }
            }

            // Three inline metric bars
            HStack(spacing: 12) {
                PosterMetricBar(
                    icon: "cpu",
                    title: "CPU",
                    valueText: String(format: "%.0f%%", node?.metrics.cpuPercent ?? 0),
                    progress: (node?.metrics.cpuPercent ?? 0) / 100.0,
                    tint: Color(hex: "#3B82F6"),
                    isSkeleton: isSkeleton || node == nil
                )
                PosterMetricBar(
                    icon: "square.stack.3d.up",
                    title: "内存",
                    valueText: String(format: "%.0f%%", node?.metrics.ramPercent ?? 0),
                    progress: (node?.metrics.ramPercent ?? 0) / 100.0,
                    tint: Color(hex: "#F59E0B"),
                    isSkeleton: isSkeleton || node == nil
                )
                PosterMetricBar(
                    icon: "internaldrive",
                    title: "磁盘",
                    valueText: String(format: "%.0f%%", node?.metrics.diskPercent ?? 0),
                    progress: (node?.metrics.diskPercent ?? 0) / 100.0,
                    tint: Color(hex: "#10B981"),
                    isSkeleton: isSkeleton || node == nil
                )
            }

            if !appearance.collapseCards {
                // Footer: Speeds + Latency + Uptime
                HStack(spacing: 8) {
                    if isSkeleton || node == nil {
                        SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: false)
                        Spacer(minLength: 4)
                        SkeletonShimmerPill(width: 60, height: 12, isDarkSurface: false)
                    } else if let node {
                        HStack(spacing: 8) {
                            Text("↓ \(Formatters.speed(node.metrics.netDownBps))")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(Color(hex: "#3B82F6"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                            Text("↑ \(Formatters.speed(node.metrics.netUpBps))")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(Color(hex: "#10B981"))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        Spacer(minLength: 4)
                        if let ms = node.metrics.latencyMs, ms >= 0 {
                            Text("\(ms) ms")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(ms < 100 ? Color(hex: "#16A34A") : (ms < 220 ? .orange : .red))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Text(Formatters.uptime(node.metrics.uptimeSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
        }
        .padding(16)
        .serverMonitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
    }
}

private struct PosterMetricBar: View {
    let icon: String
    let title: String
    let valueText: String
    let progress: Double
    let tint: Color
    var isSkeleton: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Spacer(minLength: 2)
                if isSkeleton {
                    SkeletonShimmerPill(width: 26, height: 11, isDarkSurface: false)
                } else {
                    Text(valueText)
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .layoutPriority(1)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(tint.opacity(isSkeleton ? 0.08 : 0.16))
                    if !isSkeleton {
                        Capsule()
                            .fill(tint)
                            .frame(width: geo.size.width * min(1, max(0, progress)))
                    }
                }
            }
            .frame(height: 4.5)
        }
    }
}

// MARK: - 2. Collapsed Compact Card Style

private struct CollapsedNodeCardView: View {
    let node: ServerNode?
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let node {
                RealFlagIconView(region: node.region, style: appearance.flagStyle, size: 24)
                Circle()
                    .fill(node.isOnline ? Color(hex: "#16A34A") : Color.red)
                    .frame(width: 7, height: 7)
                Text(node.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                SkeletonShimmerPill(width: 24, height: 18, isDarkSurface: false)
                SkeletonShimmerPill(width: 100, height: 14, isDarkSurface: false)
            }
            Spacer(minLength: 4)
            if isSkeleton || node == nil {
                SkeletonShimmerPill(width: 84, height: 14, isDarkSurface: false)
            } else if let node {
                Text(String(format: "C %.0f%%", node.metrics.cpuPercent))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color(hex: "#3B82F6"))
                    .lineLimit(1)
                    .fixedSize()
                Text(String(format: "M %.0f%%", node.metrics.ramPercent))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                    .fixedSize()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("↓ \(Formatters.speed(node.metrics.netDownBps))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text("↑ \(Formatters.speed(node.metrics.netUpBps))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .serverMonitoCard(cornerRadius: 16, isGlass: appearance.enableLiquidGlass)
    }
}

// MARK: - 3. Komari Glassmorphism Widget Style Card (with Latency)

private struct GlassWidgetNodeCardView: View {
    let node: ServerNode?
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let node {
                    RealFlagIconView(region: node.region, style: appearance.flagStyle, size: 24)
                    Text(node.name)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 6)
                    if let ms = node.metrics.latencyMs, ms >= 0, !isSkeleton {
                        HStack(spacing: 4) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text("\(ms)ms")
                        }
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(hex: "#3B82F6"))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.1), in: Capsule())
                    }
                    OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
                } else {
                    SkeletonShimmerPill(width: 28, height: 20, isDarkSurface: false)
                    SkeletonShimmerPill(width: 110, height: 16, isDarkSurface: false)
                    Spacer(minLength: 6)
                    SkeletonShimmerPill(width: 48, height: 22, isDarkSurface: false)
                }
            }

            HStack(spacing: 12) {
                let cpu = node?.metrics.cpuPercent ?? 0
                let ram = node?.metrics.ramPercent ?? 0
                let disk = node?.metrics.diskPercent ?? 0
                RingGaugeView(progress: (isSkeleton || node == nil) ? 0 : cpu / 100.0, centerText: (isSkeleton || node == nil) ? "…" : String(format: "%.0f%%", cpu), tint: Color(hex: "#3B82F6"), lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: (isSkeleton || node == nil) ? 0 : ram / 100.0, centerText: (isSkeleton || node == nil) ? "…" : String(format: "%.0f%%", ram), tint: .purple, lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: (isSkeleton || node == nil) ? 0 : disk / 100.0, centerText: (isSkeleton || node == nil) ? "…" : String(format: "%.0f%%", disk), tint: Color(hex: "#10B981"), lineWidth: 5)
                    .frame(width: 44, height: 44)

                Spacer(minLength: 4)
                if isSkeleton || node == nil {
                    VStack(alignment: .trailing, spacing: 6) {
                        SkeletonShimmerPill(width: 64, height: 11, isDarkSurface: false)
                        SkeletonShimmerPill(width: 64, height: 11, isDarkSurface: false)
                    }
                } else if let node {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("↓ \(Formatters.speed(node.metrics.netDownBps))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color(hex: "#3B82F6"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("↑ \(Formatters.speed(node.metrics.netUpBps))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(Color(hex: "#10B981"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("总 \(Formatters.bytesCompact(node.metrics.totalUpBytes + node.metrics.totalDownBytes))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
        }
        .padding(16)
        .serverMonitoCard(cornerRadius: 22, isGlass: true)
    }
}

// MARK: - 4. Segmented Plan & Expiry Card Style

private struct SegmentedNodeCardView: View {
    let node: ServerNode?
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if let node {
                    RealFlagIconView(region: node.region, style: appearance.flagStyle, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(node.name)
                            .font(.headline.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        HStack(spacing: 6) {
                            if node.billing.price > 0 {
                                Text(String(format: "%.2f %@", node.billing.price, node.billing.currency))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize()
                            }
                            if let days = node.billing.remainingDays() {
                                Text(days >= 0 ? "剩余 \(days) 天" : "已过期 \(-days) 天")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(days <= 7 ? .orange : Color(hex: "#16A34A"))
                                    .lineLimit(1)
                                    .fixedSize()
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background((days <= 7 ? Color.orange : Color.green).opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    Spacer(minLength: 6)
                    OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
                } else {
                    SkeletonShimmerPill(width: 28, height: 20, isDarkSurface: false)
                    SkeletonShimmerPill(width: 110, height: 16, isDarkSurface: false)
                    Spacer(minLength: 6)
                    SkeletonShimmerPill(width: 48, height: 22, isDarkSurface: false)
                }
            }
            .padding(14)

            Divider().opacity(0.4)

            HStack(spacing: 12) {
                PosterMetricBar(icon: "cpu", title: "CPU", valueText: String(format: "%.1f%%", node?.metrics.cpuPercent ?? 0), progress: (node?.metrics.cpuPercent ?? 0) / 100.0, tint: Color(hex: "#3B82F6"), isSkeleton: isSkeleton || node == nil)
                PosterMetricBar(icon: "square.stack.3d.up", title: "内存", valueText: String(format: "%.0f%%", node?.metrics.ramPercent ?? 0), progress: (node?.metrics.ramPercent ?? 0) / 100.0, tint: .purple, isSkeleton: isSkeleton || node == nil)
                PosterMetricBar(icon: "internaldrive", title: "磁盘", valueText: String(format: "%.0f%%", node?.metrics.diskPercent ?? 0), progress: (node?.metrics.diskPercent ?? 0) / 100.0, tint: Color(hex: "#10B981"), isSkeleton: isSkeleton || node == nil)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            let quota: TrafficQuotaMetrics? = (!isSkeleton && (node?.billing.trafficLimitBytes ?? 0) > 0)
                ? node.map { TrafficQuotaMetrics(metrics: $0.metrics, billing: $0.billing) }
                : nil

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if isSkeleton || node == nil {
                        SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: false)
                        Spacer()
                    } else if let node {
                        Text("↓ \(Formatters.speed(node.metrics.netDownBps))  ↑ \(Formatters.speed(node.metrics.netUpBps))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        if let quota {
                            let trafficText = quota.isExceeded
                                ? "流量 \(Formatters.bytesCompact(quota.usedBytes)) / \(Formatters.bytesCompact(quota.limitBytes)) · 超额 \(quota.percentText)"
                                : "流量 \(Formatters.bytesCompact(quota.usedBytes)) / \(Formatters.bytesCompact(quota.limitBytes)) (\(quota.percentText))"
                            Text(trafficText)
                                .font(.caption2.weight(quota.status == .normal ? .regular : .semibold).monospacedDigit())
                                .foregroundStyle(quota.status == .normal ? Color.secondary : quota.accentColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.68)
                        }
                    }
                }

                if let quota {
                    TrafficProgressBarView(quota: quota, height: 3, minFillWidth: 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .serverMonitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
    }
}
