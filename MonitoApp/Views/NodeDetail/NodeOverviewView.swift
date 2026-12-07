import SwiftUI
import Charts

struct NodeOverviewView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let node: ServerNode

    @State private var showAllPingGroups = false
    @State private var activeToolSheet: ToolSheet?

    enum ToolSheet: String, Identifiable {
        case vnstat
        case processes
        case docker
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                hardwareSummaryCard
                metricGrid2x2
                networkRateChartCard

                if !node.pingTasks.isEmpty {
                    networkQualitySection
                }

                managementToolsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 86)
        }
        .sheet(item: $activeToolSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .vnstat:
                    VnStatTrafficView(node: node)
                case .processes:
                    ProcessManagerView(node: node)
                case .docker:
                    DockerManagerView(node: node)
                }
            }
        }
    }

    // MARK: - 1. Hardware & System Summary Card (Poster 1)

    private var hardwareSummaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appState.appearance.flagStyle, size: 30)
                Text(node.name)
                    .font(.title3.weight(.bold))
                Spacer()
                OnlineStatusPill(isOnline: node.isOnline)
            }

            InfoFieldRow(icon: "cpu", label: "CPU", value: node.cpuName)

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                InfoFieldRow(icon: "server.rack", label: "操作系统", value: node.os, customIcon: AnyView(OSDistroBadge(osName: node.os)))
                InfoFieldRow(icon: "number", label: "架构", value: node.arch)
                InfoFieldRow(icon: "gauge.with.dots.needle.33percent", label: "负载", value: String(format: "%.2f / %.2f / %.2f", node.metrics.load1, node.metrics.load5, node.metrics.load15))
                InfoFieldRow(icon: "clock", label: "运行时间", value: Formatters.uptime(node.metrics.uptimeSeconds))
                InfoFieldRow(
                    icon: "square.stack.3d.up",
                    label: "内存大小",
                    value: Formatters.bytes(node.metrics.ramTotalBytes),
                    trailingNote: node.metrics.swapTotalBytes > 0 ? "虚拟 \(Formatters.bytes(node.metrics.swapTotalBytes))" : nil
                )
                InfoFieldRow(icon: "internaldrive", label: "硬盘大小", value: Formatters.bytes(node.metrics.diskTotalBytes))
                InfoFieldRow(icon: "arrow.up.circle", label: "上传总量", value: Formatters.bytes(node.metrics.totalUpBytes), iconColor: .green)
                InfoFieldRow(icon: "arrow.down.circle", label: "下载总量", value: Formatters.bytes(node.metrics.totalDownBytes), iconColor: .blue)
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 24, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 2. 2x2 Metric Cards with Charts (Poster 1)

    private var metricGrid2x2: some View {
        let cols = horizontalSizeClass == .regular
            ? [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

        return LazyVGrid(columns: cols, spacing: 12) {
            // CPU Sparkline Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("CPU", systemImage: "cpu")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let temp = node.metrics.temperatureCelsius, appState.appearance.showCPUTemperature, temp > 0 {
                        Text(String(format: "%.0f°C", temp))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                HStack(alignment: .lastTextBaseline) {
                    Text(String(format: "%.1f%%", node.metrics.cpuPercent))
                        .font(.title2.weight(.bold).monospacedDigit())
                    Spacer()
                    Text(node.cpuVendorLabel)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.blue)
                }
                SparklineView(samples: node.cpuHistory.isEmpty ? [MetricSample(timestamp: Date(), value: node.metrics.cpuPercent)] : node.cpuHistory, color: .blue, maxY: 100)
                    .frame(height: 36)
            }
            .padding(14)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

            // Disk Ring Card
            VStack(alignment: .leading, spacing: 8) {
                Label("磁盘", systemImage: "internaldrive")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "%.0f%%", node.metrics.diskPercent))
                            .font(.title2.weight(.bold).monospacedDigit())
                        Text("\(Formatters.bytes(node.metrics.diskUsedBytes)) / \(Formatters.bytes(node.metrics.diskTotalBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    RingGaugeView(
                        progress: node.metrics.diskPercent / 100.0,
                        centerText: String(format: "%.0f", node.metrics.diskPercent),
                        tint: Color(hex: "#10B981"),
                        lineWidth: 6
                    )
                    .frame(width: 52, height: 52)
                }
            }
            .padding(14)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

            // Memory + Swap Sparkline Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("内存", systemImage: "square.stack.3d.up")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if node.metrics.swapTotalBytes > 0 {
                        Text(String(format: "虚拟 %.1f%%", node.metrics.swapPercent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Text(String(format: "%.1f%%", node.metrics.ramPercent))
                    .font(.title2.weight(.bold).monospacedDigit())
                DualSparklineView(
                    samples: node.ramHistory.isEmpty ? [MetricSample(timestamp: Date(), value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent)] : node.ramHistory,
                    primaryColor: .purple,
                    secondaryColor: .orange,
                    maxY: 100
                )
                .frame(height: 36)
            }
            .padding(14)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

            // Connections & Processes Card
            VStack(alignment: .leading, spacing: 8) {
                Label("连接与进程", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(node.metrics.tcpConnections)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("TCP", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(node.metrics.udpConnections)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("UDP", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.red)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(node.metrics.processCount)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("进程", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.green)
                    }
                }
                SparklineView(
                    samples: node.connHistory.isEmpty ? [MetricSample(timestamp: Date(), value: Double(node.metrics.tcpConnections))] : node.connHistory,
                    color: .green,
                    maxY: nil
                )
                .frame(height: 28)
            }
            .padding(14)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
        }
    }

    // MARK: - 3. Upload / Download Speed Chart (Poster 1)

    private var networkRateChartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("上传下载速率", systemImage: "waveform.path.ecg")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                HStack(spacing: 10) {
                    Label("下载 \(Formatters.speed(node.metrics.netDownBps))", systemImage: "circle.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.blue)
                    Label("上传 \(Formatters.speed(node.metrics.netUpBps))", systemImage: "circle.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.green)
                }
            }

            let samples = node.netHistory.isEmpty
                ? [MetricSample(timestamp: Date(), value: Double(node.metrics.netDownBps), secondaryValue: Double(node.metrics.netUpBps))]
                : node.netHistory

            Chart {
                ForEach(samples) { s in
                    LineMark(
                        x: .value("Time", s.timestamp),
                        y: .value("Download", s.value),
                        series: .value("Series", "下载")
                    )
                    .foregroundStyle(.blue)
                    .interpolationMethod(.catmullRom)

                    if let up = s.secondaryValue {
                        LineMark(
                            x: .value("Time", s.timestamp),
                            y: .value("Upload", up),
                            series: .value("Series", "上传")
                        )
                        .foregroundStyle(.green)
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(Formatters.speed(Int64(v)))
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartXAxis(.hidden)
            .frame(height: 150)
        }
        .padding(16)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 4. Network Quality / Ping Section (v1.2.2 Swipe or Expand)

    private var networkQualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("网络质量", systemImage: "network")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(showAllPingGroups ? "滑动展示" : "全部展示") {
                    withAnimation { showAllPingGroups.toggle() }
                }
                .font(.caption.weight(.medium))
            }

            if showAllPingGroups {
                VStack(spacing: 10) {
                    ForEach(node.pingTasks) { task in
                        PingTaskCard(task: task)
                    }
                }
            } else {
                TabView {
                    ForEach(node.pingTasks) { task in
                        PingTaskCard(task: task)
                            .padding(.horizontal, 2)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))
                .frame(height: 185)
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 5. Advanced Management Tools (vnStat / Processes / Docker)

    private var managementToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("远程运维工具")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                if node.capabilities.supportsVnStat {
                    ToolActionButton(title: "流量统计", subtitle: "vnStat", icon: "chart.bar.xaxis", color: .blue) {
                        activeToolSheet = .vnstat
                    }
                }
                if node.capabilities.supportsProcesses {
                    ToolActionButton(title: "进程管理", subtitle: "\(node.metrics.processCount) 运行中", icon: "list.bullet.rectangle", color: .purple) {
                        activeToolSheet = .processes
                    }
                }
                if node.capabilities.supportsDocker && node.osKind != .windows {
                    ToolActionButton(title: "Docker", subtitle: "容器 / Compose", icon: "shippingbox.fill", color: .cyan) {
                        activeToolSheet = .docker
                    }
                }
            }
        }
        .padding(16)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }
}

// MARK: - Helper Subviews

private struct InfoFieldRow: View {
    let icon: String
    let label: String
    let value: String
    var trailingNote: String? = nil
    var iconColor: Color = .blue
    var customIcon: AnyView? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let customIcon {
                customIcon
                    .frame(width: 22)
            } else {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                    .frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if let trailingNote {
                        Text(trailingNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemGroupedBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

private struct SparklineView: View {
    let samples: [MetricSample]
    let color: Color
    let maxY: Double?

    var body: some View {
        Chart(samples) { s in
            LineMark(
                x: .value("T", s.timestamp),
                y: .value("V", s.value)
            )
            .foregroundStyle(color)
            .interpolationMethod(.catmullRom)
            AreaMark(
                x: .value("T", s.timestamp),
                y: .value("V", s.value)
            )
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.01)], startPoint: .top, endPoint: .bottom))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .if(maxY != nil) { view in
            view.chartYScale(domain: 0...(maxY ?? 100))
        }
    }
}

private struct DualSparklineView: View {
    let samples: [MetricSample]
    let primaryColor: Color
    let secondaryColor: Color
    let maxY: Double

    var body: some View {
        Chart {
            ForEach(samples) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("P", s.value), series: .value("S", "1"))
                    .foregroundStyle(primaryColor)
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("S", sec), series: .value("S", "2"))
                        .foregroundStyle(secondaryColor)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...maxY)
    }
}

private struct PingTaskCard: View {
    let task: PingTaskSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.subheadline.weight(.semibold))
                    Text("\(task.type.uppercased()) · \(task.target)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(task.latestMs >= 0 ? "\(task.latestMs) ms" : "超时")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(task.latestMs < 120 ? .green : .orange)
                    Text(String(format: "平均 %dms · 丢包 %.1f%%", task.avgMs, task.lossPercent))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !task.history.isEmpty {
                Chart(task.history.filter { $0.latencyMs >= 0 }) { pt in
                    LineMark(x: .value("T", pt.time), y: .value("ms", pt.latencyMs))
                        .foregroundStyle(.blue)
                        .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.automatic)
                .frame(height: 85)
            }
        }
        .padding(12)
        .background(Color(.tertiarySystemGroupedBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ToolActionButton: View {
    let title: String
    let subtitle: String
    let icon: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private extension View {
    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}
