import SwiftUI

struct NodeCardRouterView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

    var body: some View {
        switch appearance.cardStyle {
        case .full:
            FullNodeCardView(node: node, appearance: appearance, connectionState: connectionState)
        case .collapsed:
            CollapsedNodeCardView(node: node, appearance: appearance, connectionState: connectionState)
        case .widgetGlass:
            GlassWidgetNodeCardView(node: node, appearance: appearance, connectionState: connectionState)
        case .segmented:
            SegmentedNodeCardView(node: node, appearance: appearance, connectionState: connectionState)
        }
    }
}

// MARK: - 1. Full Card Style (Matches App Store Poster 1 & 2 Node List)

private struct FullNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Header: Flag + Name + Temp/Group + Online Pill
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(node.name)
                            .font(.headline.weight(.bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        if let temp = node.metrics.temperatureCelsius, appearance.showCPUTemperature, temp > 0 {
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

            // Three inline metric bars matching Poster 1 & 2 right/left preview
            HStack(spacing: 12) {
                PosterMetricBar(
                    icon: "cpu",
                    title: "CPU",
                    valueText: String(format: "%.0f%%", node.metrics.cpuPercent),
                    progress: node.metrics.cpuPercent / 100.0,
                    tint: Color(hex: "#3B82F6")
                )
                PosterMetricBar(
                    icon: "square.stack.3d.up",
                    title: "内存",
                    valueText: String(format: "%.0f%%", node.metrics.ramPercent),
                    progress: node.metrics.ramPercent / 100.0,
                    tint: Color(hex: "#F59E0B")
                )
                PosterMetricBar(
                    icon: "internaldrive",
                    title: "磁盘",
                    valueText: String(format: "%.0f%%", node.metrics.diskPercent),
                    progress: node.metrics.diskPercent / 100.0,
                    tint: Color(hex: "#10B981")
                )
            }

            // Footer: Speeds + Latency + Uptime
            HStack(spacing: 8) {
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
                Text(valueText)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
            }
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

// MARK: - 2. Collapsed Compact Card Style

private struct CollapsedNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 26)
                Text(node.name)
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if let ms = node.metrics.latencyMs, ms >= 0 {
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
                RingGaugeView(progress: node.metrics.cpuPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.cpuPercent), tint: Color(hex: "#3B82F6"), lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: node.metrics.ramPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.ramPercent), tint: .purple, lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: node.metrics.diskPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.diskPercent), tint: Color(hex: "#10B981"), lineWidth: 5)
                    .frame(width: 44, height: 44)

                Spacer(minLength: 4)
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
                    Text("总 \(Formatters.bytes(node.metrics.totalUpBytes + node.metrics.totalDownBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 22, isGlass: true)
    }
}

// MARK: - 4. Segmented Plan & Expiry Card Style (v1.2.4)

private struct SegmentedNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 26)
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
                PosterMetricBar(icon: "cpu", title: "CPU", valueText: String(format: "%.1f%%", node.metrics.cpuPercent), progress: node.metrics.cpuPercent / 100.0, tint: Color(hex: "#3B82F6"))
                PosterMetricBar(icon: "square.stack.3d.up", title: "内存", valueText: String(format: "%.0f%%", node.metrics.ramPercent), progress: node.metrics.ramPercent / 100.0, tint: .purple)
                PosterMetricBar(icon: "internaldrive", title: "磁盘", valueText: String(format: "%.0f%%", node.metrics.diskPercent), progress: node.metrics.diskPercent / 100.0, tint: Color(hex: "#10B981"))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            HStack(spacing: 6) {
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
                    Text("流量 \(Formatters.bytes(used)) / \(Formatters.bytes(node.billing.trafficLimitBytes))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .monitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
    }
}
