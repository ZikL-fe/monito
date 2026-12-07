import SwiftUI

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

// MARK: - Cold-Start Skeleton Card (IMG_0146 before node list arrives)

struct GradientSkeletonPlaceholderCard: View {
    let index: Int
    let flagStyle: FlagStyle

    var body: some View {
        let palette = MonitoGradientPalette.palette(forIndex: index)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                RoundedRectangle(cornerRadius: flagStyle == .square ? 5 : 12, style: .continuous)
                    .fill(Color.white.opacity(0.14))
                    .frame(width: flagStyle == .square ? 30 : 24, height: 21)

                SkeletonShimmerPill(width: 112, height: 18, isDarkSurface: true)

                Spacer(minLength: 8)

                HStack(spacing: 10) {
                    VStack(spacing: 4) {
                        Text("↓").foregroundStyle(Color(hex: "#60A5FA"))
                        Text("↑").foregroundStyle(Color(hex: "#34D399"))
                    }
                    .font(.system(size: 11, weight: .bold))

                    VStack(alignment: .trailing, spacing: 5) {
                        SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                        SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                    }
                }
            }

            HStack(spacing: 12) {
                skeletonMetricLabel(icon: "gauge.with.dots.needle.bottom.50percent", title: "CPU", tint: Color(hex: "#60A5FA"))
                skeletonMetricLabel(icon: "square.stack.3d.up.fill", title: "内存", tint: Color(hex: "#34D399"))
                skeletonMetricLabel(icon: "internaldrive.fill", title: "磁盘", tint: Color(hex: "#38BDF8"))
            }

            VStack(spacing: 7) {
                skeletonStatRow(icon: "gauge.with.dots.needle.67percent", label: "负载")
                skeletonStatRow(icon: "clock", label: "运行时间")
                skeletonStatRow(icon: "arrow.up", label: "上传总量")
                skeletonStatRow(icon: "arrow.down", label: "下载总量")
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

    private func skeletonMetricLabel(icon: String, title: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 4)
            SkeletonShimmerPill(width: 28, height: 13, isDarkSurface: true)
        }
    }

    private func skeletonStatRow(icon: String, label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color(hex: "#93C5FD").opacity(0.85))
                .frame(width: 14)
            Text(label)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.72))
                .lineLimit(1)
            Spacer(minLength: 8)
            SkeletonShimmerPill(width: 104, height: 13, isDarkSurface: true)
        }
    }
}

// MARK: - 0. Rich Dark Gradient Card (Matches IMG_0145 & IMG_0146)

private struct GradientNodeCardView: View {
    let node: ServerNode
    let index: Int
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        let palette = MonitoGradientPalette.palette(forIndex: index)
        let isCompact = appearance.collapseCards

        VStack(alignment: .leading, spacing: isCompact ? 11 : 13) {
            // Header: Flag + Name (+ optional temp/offline) + Stacked ↓ / ↑ speeds
            HStack(alignment: .center, spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 24)

                HStack(spacing: 6) {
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
                        if isSkeleton {
                            SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                            SkeletonShimmerPill(width: 68, height: 13, isDarkSurface: true)
                        } else {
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
            HStack(spacing: 12) {
                GradientMetricBar(
                    icon: "gauge.with.dots.needle.bottom.50percent",
                    title: "CPU",
                    percent: node.metrics.cpuPercent,
                    iconTint: Color(hex: "#60A5FA"),
                    barTint: metricTint(for: node.metrics.cpuPercent, defaultColor: Color(hex: "#3B82F6")),
                    isSkeleton: isSkeleton
                )
                GradientMetricBar(
                    icon: "square.stack.3d.up.fill",
                    title: "内存",
                    percent: node.metrics.ramPercent,
                    iconTint: Color(hex: "#34D399"),
                    barTint: metricTint(for: node.metrics.ramPercent, defaultColor: Color(hex: "#34D399")),
                    isSkeleton: isSkeleton
                )
                GradientMetricBar(
                    icon: "internaldrive.fill",
                    title: "磁盘",
                    percent: node.metrics.diskPercent,
                    iconTint: Color(hex: "#38BDF8"),
                    barTint: diskTint(for: node.metrics.diskPercent),
                    isSkeleton: isSkeleton
                )
            }

            // Bottom section: 4 compact stat rows (hidden when 折叠卡片 is enabled)
            if !isCompact {
                VStack(spacing: 6.5) {
                    GradientStatRow(
                        icon: "gauge.with.dots.needle.67percent",
                        label: "负载",
                        value: String(format: "%.2f / %.2f / %.2f", node.metrics.load1, node.metrics.load5, node.metrics.load15),
                        isSkeleton: isSkeleton
                    )
                    GradientStatRow(
                        icon: "clock",
                        label: "运行时间",
                        value: Formatters.uptime(node.metrics.uptimeSeconds),
                        isSkeleton: isSkeleton
                    )
                    GradientStatRow(
                        icon: "arrow.up",
                        label: "上传总量",
                        value: Formatters.bytesCompact(node.metrics.totalUpBytes),
                        isSkeleton: isSkeleton
                    )
                    GradientStatRow(
                        icon: "arrow.down",
                        label: "下载总量",
                        value: Formatters.bytesCompact(node.metrics.totalDownBytes),
                        isSkeleton: isSkeleton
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

            if !isSkeleton {
                GeometryReader { geo in
                    let clamped = min(1, max(0, percent / 100.0))
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.14))
                        if clamped > 0 {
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
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header: Flag + Name + Temp/Group + Online Pill
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 26)
                VStack(alignment: .leading, spacing: 2) {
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
                }
                Spacer(minLength: 6)
                OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
            }

            // Three inline metric bars
            HStack(spacing: 12) {
                PosterMetricBar(
                    icon: "cpu",
                    title: "CPU",
                    valueText: String(format: "%.0f%%", node.metrics.cpuPercent),
                    progress: node.metrics.cpuPercent / 100.0,
                    tint: Color(hex: "#3B82F6"),
                    isSkeleton: isSkeleton
                )
                PosterMetricBar(
                    icon: "square.stack.3d.up",
                    title: "内存",
                    valueText: String(format: "%.0f%%", node.metrics.ramPercent),
                    progress: node.metrics.ramPercent / 100.0,
                    tint: Color(hex: "#F59E0B"),
                    isSkeleton: isSkeleton
                )
                PosterMetricBar(
                    icon: "internaldrive",
                    title: "磁盘",
                    valueText: String(format: "%.0f%%", node.metrics.diskPercent),
                    progress: node.metrics.diskPercent / 100.0,
                    tint: Color(hex: "#10B981"),
                    isSkeleton: isSkeleton
                )
            }

            if !appearance.collapseCards {
                // Footer: Speeds + Latency + Uptime
                HStack(spacing: 8) {
                    if isSkeleton {
                        SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: false)
                        Spacer(minLength: 4)
                        SkeletonShimmerPill(width: 60, height: 12, isDarkSurface: false)
                    } else {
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
        .monitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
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
            if !isSkeleton {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(tint.opacity(0.16))
                        Capsule()
                            .fill(tint)
                            .frame(width: geo.size.width * min(1, max(0, progress)))
                    }
                }
                .frame(height: 4.5)
            }
        }
    }
}

// MARK: - 2. Collapsed Compact Card Style

private struct CollapsedNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        HStack(spacing: 10) {
            FlagBadge(region: node.region, style: appearance.flagStyle, size: 24)
            Circle()
                .fill(node.isOnline ? Color(hex: "#16A34A") : Color.red)
                .frame(width: 7, height: 7)
            Text(node.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            if isSkeleton {
                SkeletonShimmerPill(width: 84, height: 14, isDarkSurface: false)
            } else {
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
        .monitoCard(cornerRadius: 16, isGlass: appearance.enableLiquidGlass)
    }
}

// MARK: - 3. Komari Glassmorphism Widget Style Card (with Latency)

private struct GlassWidgetNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 24)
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
            }

            HStack(spacing: 12) {
                RingGaugeView(progress: isSkeleton ? 0 : node.metrics.cpuPercent / 100.0, centerText: isSkeleton ? "…" : String(format: "%.0f%%", node.metrics.cpuPercent), tint: Color(hex: "#3B82F6"), lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: isSkeleton ? 0 : node.metrics.ramPercent / 100.0, centerText: isSkeleton ? "…" : String(format: "%.0f%%", node.metrics.ramPercent), tint: .purple, lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: isSkeleton ? 0 : node.metrics.diskPercent / 100.0, centerText: isSkeleton ? "…" : String(format: "%.0f%%", node.metrics.diskPercent), tint: Color(hex: "#10B981"), lineWidth: 5)
                    .frame(width: 44, height: 44)

                Spacer(minLength: 4)
                if isSkeleton {
                    VStack(alignment: .trailing, spacing: 6) {
                        SkeletonShimmerPill(width: 64, height: 11, isDarkSurface: false)
                        SkeletonShimmerPill(width: 64, height: 11, isDarkSurface: false)
                    }
                } else {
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
        .monitoCard(cornerRadius: 22, isGlass: true)
    }
}

// MARK: - 4. Segmented Plan & Expiry Card Style

private struct SegmentedNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState
    let isSkeleton: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 24)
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
            }
            .padding(14)

            Divider().opacity(0.4)

            HStack(spacing: 12) {
                PosterMetricBar(icon: "cpu", title: "CPU", valueText: String(format: "%.1f%%", node.metrics.cpuPercent), progress: node.metrics.cpuPercent / 100.0, tint: Color(hex: "#3B82F6"), isSkeleton: isSkeleton)
                PosterMetricBar(icon: "square.stack.3d.up", title: "内存", valueText: String(format: "%.0f%%", node.metrics.ramPercent), progress: node.metrics.ramPercent / 100.0, tint: .purple, isSkeleton: isSkeleton)
                PosterMetricBar(icon: "internaldrive", title: "磁盘", valueText: String(format: "%.0f%%", node.metrics.diskPercent), progress: node.metrics.diskPercent / 100.0, tint: Color(hex: "#10B981"), isSkeleton: isSkeleton)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            HStack(spacing: 6) {
                if isSkeleton {
                    SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: false)
                    Spacer()
                } else {
                    Text("↓ \(Formatters.speed(node.metrics.netDownBps))  ↑ \(Formatters.speed(node.metrics.netUpBps))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    if node.billing.trafficLimitBytes > 0 {
                        let used: Int64 = {
                            switch node.billing.trafficLimitType {
                            case .max: return max(node.metrics.totalUpBytes, node.metrics.totalDownBytes)
                            case .sum: return node.metrics.totalUpBytes + node.metrics.totalDownBytes
                            case .min: return min(node.metrics.totalUpBytes, node.metrics.totalDownBytes)
                            case .up: return node.metrics.totalUpBytes
                            case .down: return node.metrics.totalDownBytes
                            }
                        }()
                        Text("流量 \(Formatters.bytesCompact(used)) / \(Formatters.bytesCompact(node.billing.trafficLimitBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .monitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
    }
}
