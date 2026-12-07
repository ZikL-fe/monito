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
            VStack(spacing: 12) {
                hardwareSummaryCard
                metricGrid2x2
                networkRateChartCard

                if !node.pingTasks.isEmpty {
                    networkQualitySection
                }

                managementToolsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 92)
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

    // MARK: - 1. Hardware & System Summary Card (Exact OVH Poster 1 Layout)

    private var hardwareSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                FlagBadge(region: node.region, style: appState.appearance.flagStyle, size: 30)
                Text(node.name)
                    .font(.title3.weight(.bold))
                Spacer()
                OnlineStatusPill(isOnline: node.isOnline)
            }
            .padding(.bottom, 2)

            InfoSubPill(icon: "cpu", label: "CPU", value: node.cpuName, iconColor: Color(hex: "#6366F1"))

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                InfoSubPill(icon: "server.rack", label: "操作系统", value: node.os, customIcon: AnyView(OSDistroBadge(osName: node.os)))
                InfoSubPill(icon: "number.square", label: "架构", value: node.arch, iconColor: Color(hex: "#38BDF8"))
                InfoSubPill(icon: "gauge.with.dots.needle.33percent", label: "负载", value: String(format: "%.2f / %.2f / %.2f", node.metrics.load1, node.metrics.load5, node.metrics.load15), iconColor: Color(hex: "#60A5FA"))
                InfoSubPill(icon: "clock", label: "运行时间", value: Formatters.uptime(node.metrics.uptimeSeconds), iconColor: Color(hex: "#6366F1"))
                InfoSubPill(
                    icon: "square.stack.3d.up",
                    label: "内存大小",
                    value: Formatters.bytes(node.metrics.ramTotalBytes),
                    trailingNote: node.metrics.swapTotalBytes > 0 ? "虚拟 \(Formatters.bytes(node.metrics.swapTotalBytes))" : nil,
                    iconColor: Color(hex: "#818CF8")
                )
                InfoSubPill(icon: "internaldrive", label: "硬盘大小", value: Formatters.bytes(node.metrics.diskTotalBytes), iconColor: Color(hex: "#6366F1"))
                InfoSubPill(icon: "arrow.up.circle", label: "上传总量", value: Formatters.bytes(node.metrics.totalUpBytes), iconColor: Color(hex: "#10B981"))
                InfoSubPill(icon: "arrow.down.circle", label: "下载总量", value: Formatters.bytes(node.metrics.totalDownBytes), iconColor: Color(hex: "#3B82F6"))
            }
        }
        .padding(14)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 2. 2x2 Metric Cards (Exact Poster 1 Layout)

    private var metricGrid2x2: some View {
        let cols = horizontalSizeClass == .regular
            ? [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

        return LazyVGrid(columns: cols, spacing: 10) {
            // CPU Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "cpu")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#6366F1"))
                    Text("CPU")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let temp = node.metrics.temperatureCelsius, appState.appearance.showCPUTemperature, temp > 0 {
                        Text(String(format: "%.0f°C", temp))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                }
                .padding(.horizontal, 14)

                HStack(alignment: .lastTextBaseline) {
                    Text(String(format: "%.1f%%", node.metrics.cpuPercent))
                        .font(.title2.weight(.bold).monospacedDigit())
                    Spacer()
                    Text(vendorShortName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(hex: "#0284C7"))
                }
                .padding(.horizontal, 14)

                SparklineView(samples: node.cpuHistory.isEmpty ? [MetricSample(timestamp: Date(), value: node.metrics.cpuPercent)] : node.cpuHistory, color: Color(hex: "#3B82F6"), maxY: 100)
                    .frame(height: 36)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            // Disk Ring Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#10B981"))
                    Text("磁盘")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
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
                        lineWidth: 6.5
                    )
                    .frame(width: 52, height: 52)
                }
            }
            .padding(14)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

            // Memory + Swap Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#8B5CF6"))
                    Text("内存")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if node.metrics.swapTotalBytes > 0 {
                        Text(String(format: "虚拟 %.1f%%", node.metrics.swapPercent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 14)

                Text(String(format: "%.1f%%", node.metrics.ramPercent))
                    .font(.title2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 14)

                DualSparklineView(
                    samples: node.ramHistory.isEmpty ? [MetricSample(timestamp: Date(), value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent)] : node.ramHistory,
                    primaryColor: Color(hex: "#8B5CF6"),
                    secondaryColor: Color(hex: "#F59E0B"),
                    maxY: 100
                )
                .frame(height: 36)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            // Connections & Processes Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#818CF8"))
                    Text("连接与进程")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(node.metrics.tcpConnections)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("TCP", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color(hex: "#F59E0B"))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(node.metrics.udpConnections)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("UDP", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color(hex: "#EF4444"))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(node.metrics.processCount)")
                            .font(.headline.weight(.bold).monospacedDigit())
                        Label("进程", systemImage: "circle.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Color(hex: "#10B981"))
                    }
                }
                .padding(.horizontal, 14)

                SparklineView(
                    samples: node.connHistory.isEmpty ? [MetricSample(timestamp: Date(), value: Double(node.metrics.tcpConnections))] : node.connHistory,
                    color: Color(hex: "#10B981"),
                    maxY: nil
                )
                .frame(height: 30)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var vendorShortName: String {
        let lower = node.cpuName.lowercased()
        if lower.contains("intel") { return "intel." }
        if lower.contains("amd") || lower.contains("epyc") || lower.contains("ryzen") { return "AMD" }
        if lower.contains("apple") { return "Apple" }
        return node.arch
    }

    // MARK: - 3. Upload / Download Speed Chart (Poster 1 Bottom)

    private var networkRateChartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#6366F1"))
                        .frame(width: 26, height: 26)
                        .background(Color(hex: "#6366F1").opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("上传下载速率")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                HStack(spacing: 10) {
                    Label("下载 \(Formatters.speed(node.metrics.netDownBps))", systemImage: "circle.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color(hex: "#3B82F6"))
                    Label("上传 \(Formatters.speed(node.metrics.netUpBps))", systemImage: "circle.fill")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color(hex: "#10B981"))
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
                    .foregroundStyle(Color(hex: "#3B82F6"))
                    .interpolationMethod(.catmullRom)

                    if let up = s.secondaryValue {
                        LineMark(
                            x: .value("Time", s.timestamp),
                            y: .value("Upload", up),
                            series: .value("Series", "上传")
                        )
                        .foregroundStyle(Color(hex: "#10B981"))
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(Formatters.speed(Int64(v)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .chartXAxis(.hidden)
            .frame(height: 155)
        }
        .padding(14)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 4. Network Quality / Ping Section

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
        .padding(14)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 5. Advanced Management Tools (vnStat / Processes / Docker)

    private var managementToolsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("远程运维工具")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                if node.capabilities.supportsVnStat {
                    ToolActionButton(title: "流量统计", subtitle: "vnStat", icon: "chart.bar.xaxis", color: Color(hex: "#3B82F6")) {
                        activeToolSheet = .vnstat
                    }
                }
                if node.capabilities.supportsProcesses {
                    ToolActionButton(title: "进程管理", subtitle: "\(node.metrics.processCount) 运行中", icon: "list.bullet.rectangle", color: Color(hex: "#8B5CF6")) {
                        activeToolSheet = .processes
                    }
                }
                if node.capabilities.supportsDocker && node.osKind != .windows {
                    ToolActionButton(title: "Docker", subtitle: "容器 / Compose", icon: "shippingbox.fill", color: Color(hex: "#06B6D4")) {
                        activeToolSheet = .docker
                    }
                }
            }
        }
        .padding(14)
        .monitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
    }
}

// MARK: - Helper Subviews

private struct InfoSubPill: View {
    @Environment(\.colorScheme) private var colorScheme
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
                    .frame(width: 20)
            } else {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                    .frame(width: 20)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    if let trailingNote {
                        Spacer(minLength: 2)
                        Text(trailingNote)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colorScheme == .dark ? Color(.tertiarySystemGroupedBackground) : Color(hex: "#F8F9FB"))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.04), lineWidth: 0.7)
                )
        )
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
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.18), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))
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
                        .foregroundStyle(task.latestMs < 120 ? Color(hex: "#16A34A") : .orange)
                    Text(String(format: "平均 %dms · 丢包 %.1f%%", task.avgMs, task.lossPercent))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !task.history.isEmpty {
                Chart(task.history.filter { $0.latencyMs >= 0 }) { pt in
                    LineMark(x: .value("T", pt.time), y: .value("ms", pt.latencyMs))
                        .foregroundStyle(Color(hex: "#3B82F6"))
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
