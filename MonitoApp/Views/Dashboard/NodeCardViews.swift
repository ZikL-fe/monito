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

// MARK: - 1. Full Card Style (Screenshot 1 & 2)

private struct FullNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(node.name)
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                        if let temp = node.metrics.temperatureCelsius, appearance.showCPUTemperature, temp > 0 {
                            Text(String(format: "%.0f°C", temp))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.12), in: Capsule())
                        }
                    }
                    HStack(spacing: 6) {
                        Text(node.os)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !node.group.isEmpty {
                            Text("· \(node.group)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
                OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
            }

            HStack(spacing: 10) {
                MetricMiniBar(title: "CPU", valueText: String(format: "%.1f%%", node.metrics.cpuPercent), progress: node.metrics.cpuPercent / 100.0, tint: .blue)
                MetricMiniBar(title: "内存", valueText: String(format: "%.0f%%", node.metrics.ramPercent), progress: node.metrics.ramPercent / 100.0, tint: .purple)
                MetricMiniBar(title: "磁盘", valueText: String(format: "%.0f%%", node.metrics.diskPercent), progress: node.metrics.diskPercent / 100.0, tint: .green)
            }

            HStack {
                HStack(spacing: 10) {
                    Label(Formatters.speed(node.metrics.netDownBps), systemImage: "arrow.down")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.blue)
                        .monospacedDigit()
                    Label(Formatters.speed(node.metrics.netUpBps), systemImage: "arrow.up")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                        .monospacedDigit()
                }
                Spacer()
                if let ms = node.metrics.latencyMs, ms > 0 {
                    Text("\(ms) ms")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ms < 100 ? .green : (ms < 220 ? .orange : .red))
                        .monospacedDigit()
                }
                Text("运行 \(Formatters.uptime(node.metrics.uptimeSeconds))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 22, isGlass: appearance.enableLiquidGlass)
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
                .fill(node.isOnline ? Color.green : Color.red)
                .frame(width: 7, height: 7)
            Text(node.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer()
            Text(String(format: "C %.0f%%", node.metrics.cpuPercent))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.blue)
            Text(String(format: "M %.0f%%", node.metrics.ramPercent))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.purple)
            VStack(alignment: .trailing, spacing: 1) {
                Text("↓ \(Formatters.speed(node.metrics.netDownBps))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text("↑ \(Formatters.speed(node.metrics.netUpBps))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 26)
                Text(node.name)
                    .font(.headline)
                Spacer()
                if let ms = node.metrics.latencyMs, ms > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                        Text("\(ms)ms")
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.blue.opacity(0.12), in: Capsule())
                }
                OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
            }

            HStack(spacing: 12) {
                RingGaugeView(progress: node.metrics.cpuPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.cpuPercent), tint: .blue, lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: node.metrics.ramPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.ramPercent), tint: .purple, lineWidth: 5)
                    .frame(width: 44, height: 44)
                RingGaugeView(progress: node.metrics.diskPercent / 100.0, centerText: String(format: "%.0f%%", node.metrics.diskPercent), tint: .green, lineWidth: 5)
                    .frame(width: 44, height: 44)

                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("↓ \(Formatters.speed(node.metrics.netDownBps))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.blue)
                    Text("↑ \(Formatters.speed(node.metrics.netUpBps))")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.green)
                    Text("总 \(Formatters.bytes(node.metrics.totalUpBytes + node.metrics.totalDownBytes))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 24, isGlass: true)
    }
}

// MARK: - 4. Segmented Plan & Expiry Card Style (v1.2.4)

private struct SegmentedNodeCardView: View {
    let node: ServerNode
    let appearance: AppearanceSettings
    let connectionState: ConnectionState

    var body: some View {
        VStack(spacing: 0) {
            // Segment 1: Header & Plan Badges
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appearance.flagStyle, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name)
                        .font(.headline)
                    HStack(spacing: 6) {
                        if node.billing.price > 0 {
                            Text(String(format: "%.2f %@", node.billing.price, node.billing.currency))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        if let days = node.billing.remainingDays() {
                            Text(days >= 0 ? "剩余 \(days) 天" : "已过期 \(-days) 天")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(days <= 7 ? .orange : .green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background((days <= 7 ? Color.orange : Color.green).opacity(0.12), in: Capsule())
                        }
                    }
                }
                Spacer()
                OnlineStatusPill(isOnline: node.isOnline, isExpired: connectionState.isExpiredOrFailed)
            }
            .padding(14)

            Divider().opacity(0.4)

            // Segment 2: Metrics
            HStack(spacing: 10) {
                MetricMiniBar(title: "CPU", valueText: String(format: "%.1f%%", node.metrics.cpuPercent), progress: node.metrics.cpuPercent / 100.0, tint: .blue)
                MetricMiniBar(title: "内存", valueText: String(format: "%.0f%%", node.metrics.ramPercent), progress: node.metrics.ramPercent / 100.0, tint: .purple)
                MetricMiniBar(title: "磁盘", valueText: String(format: "%.0f%%", node.metrics.diskPercent), progress: node.metrics.diskPercent / 100.0, tint: .green)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            // Segment 3: Traffic & Quota
            HStack {
                Text("↓ \(Formatters.speed(node.metrics.netDownBps))  ↑ \(Formatters.speed(node.metrics.netUpBps))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                if node.billing.trafficLimitBytes > 0 {
                    let used = max(node.metrics.totalUpBytes, node.metrics.totalDownBytes)
                    Text("流量 \(Formatters.bytes(used)) / \(Formatters.bytes(node.billing.trafficLimitBytes))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .monitoCard(cornerRadius: 20, isGlass: appearance.enableLiquidGlass)
    }
}

private struct MetricMiniBar: View {
    let title: String
    let valueText: String
    let progress: Double
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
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
            .frame(height: 5)
        }
    }
}
