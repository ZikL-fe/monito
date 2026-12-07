import SwiftUI
import Charts

struct NodeOverviewView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let node: ServerNode
    var isLoadingDetail: Bool = false
    var onRefresh: () async -> Void = {}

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
                networkQualitySection
                managementToolsSection
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 92)
        }
        .refreshable {
            await onRefresh()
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
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                OnlineStatusPill(isOnline: node.isOnline)
            }
            .padding(.bottom, 2)

            InfoSubPill(icon: "cpu", label: "CPU", value: node.cpuName, iconColor: Color(hex: "#6366F1"), allowShrink: false)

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
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let temp = node.metrics.temperatureCelsius, appState.appearance.showCPUTemperature, temp > 0 {
                        Text(String(format: "%.0f°C", temp))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 14)

                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f%%", node.metrics.cpuPercent))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(vendorShortName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(hex: "#0284C7"))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .padding(.horizontal, 14)

                Spacer(minLength: 0)

                SparklineView(
                    samples: Self.chartSamples(node.cpuHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.cpuPercent)]),
                    color: Color(hex: "#3B82F6"),
                    maxY: 100
                )
                .frame(height: 36)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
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
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "%.0f%%", node.metrics.diskPercent))
                            .font(.title2.weight(.bold).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("\(Formatters.bytes(node.metrics.diskUsedBytes)) / \(Formatters.bytes(node.metrics.diskTotalBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .allowsTightening(true)
                    }
                    Spacer(minLength: 4)
                    RingGaugeView(
                        progress: node.metrics.diskPercent / 100.0,
                        centerText: String(format: "%.0f", node.metrics.diskPercent),
                        tint: Color(hex: "#10B981"),
                        lineWidth: 6.5
                    )
                    .frame(width: 50, height: 50)
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
            .monitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

            // Memory + Swap Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#8B5CF6"))
                    Text("内存")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    if node.metrics.swapTotalBytes > 0 {
                        Text(String(format: "虚拟 %.1f%%", node.metrics.swapPercent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.horizontal, 14)

                Text(String(format: "%.1f%%", node.metrics.ramPercent))
                    .font(.title2.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 14)

                Spacer(minLength: 0)

                DualSparklineView(
                    samples: Self.chartSamples(node.ramHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent)]),
                    primaryColor: Color(hex: "#8B5CF6"),
                    secondaryColor: Color(hex: "#F59E0B"),
                    maxY: 100
                )
                .frame(height: 36)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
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
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    ConnectionStatColumn(count: node.metrics.tcpConnections, label: "TCP", dotColor: Color(hex: "#F59E0B"))
                    ConnectionStatColumn(count: node.metrics.udpConnections, label: "UDP", dotColor: Color(hex: "#EF4444"))
                    ConnectionStatColumn(count: node.metrics.processCount, label: "进程", dotColor: Color(hex: "#10B981"))
                }
                .padding(.horizontal, 14)

                Spacer(minLength: 0)

                TriSparklineView(
                    samples: Self.chartSamples(
                        node.connHistory,
                        fallback: [MetricSample(
                            timestamp: Date(),
                            value: Double(node.metrics.tcpConnections),
                            secondaryValue: Double(node.metrics.udpConnections),
                            tertiaryValue: Double(node.metrics.processCount)
                        )]
                    ),
                    primaryColor: Color(hex: "#F59E0B"),
                    secondaryColor: Color(hex: "#EF4444"),
                    tertiaryColor: Color(hex: "#10B981")
                )
                .frame(height: 30)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 112, maxHeight: .infinity, alignment: .topLeading)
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
        let rawSamples = Self.chartSamples(
            node.netHistory,
            fallback: [MetricSample(timestamp: Date(), value: Double(node.metrics.netDownBps), secondaryValue: Double(node.metrics.netUpBps))]
        )
        let maxSpeed = max(
            1024.0,
            rawSamples.map { max($0.value, $0.secondaryValue ?? 0) }.max() ?? 1024.0
        )

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    networkRateTitle
                    Spacer(minLength: 6)
                    networkSpeedLegend
                }

                VStack(alignment: .leading, spacing: 6) {
                    networkRateTitle
                    networkSpeedLegend
                }
            }

            Chart {
                ForEach(rawSamples) { s in
                    LineMark(
                        x: .value("Time", s.timestamp),
                        y: .value("Download", s.value),
                        series: .value("Series", "下载")
                    )
                    .foregroundStyle(Color(hex: "#3B82F6"))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.catmullRom)

                    if let up = s.secondaryValue {
                        LineMark(
                            x: .value("Time", s.timestamp),
                            y: .value("Upload", up),
                            series: .value("Series", "上传")
                        )
                        .foregroundStyle(Color(hex: "#10B981"))
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.catmullRom)
                    }
                }
            }
            .chartYScale(domain: 0...(maxSpeed * 1.15))
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(Formatters.speed(Int64(v)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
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

    private var networkRateTitle: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform.path.ecg")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(hex: "#6366F1"))
                .frame(width: 24, height: 24)
                .background(Color(hex: "#6366F1").opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text("上传下载速率")
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var networkSpeedLegend: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: "#3B82F6"))
                    .frame(width: 6, height: 6)
                Text("下载 \(Formatters.speed(node.metrics.netDownBps))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(hex: "#3B82F6"))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: "#10B981"))
                    .frame(width: 6, height: 6)
                Text("上传 \(Formatters.speed(node.metrics.netUpBps))")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color(hex: "#10B981"))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    // MARK: - 4. Network Quality / Ping Section

    private var networkQualitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#10B981"))
                        .frame(width: 24, height: 24)
                        .background(Color(hex: "#10B981").opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    Text("网络延迟检测")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }

                if !node.pingTasks.isEmpty {
                    Text("\(node.pingTasks.count) 线路")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color(.tertiarySystemFill), in: Capsule())
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if node.pingTasks.count > 1 {
                    Button(showAllPingGroups ? "滑动展示" : "全部展示") {
                        withAnimation { showAllPingGroups.toggle() }
                    }
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .fixedSize()
                }
            }

            if isLoadingDetail && node.pingTasks.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在获取延迟检测数据...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 10)
            } else if node.pingTasks.isEmpty {
                if let ms = node.metrics.latencyMs, ms >= 0 {
                    HStack {
                        Text("当前检测延迟")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text("\(ms) ms")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(ms < 120 ? Color(hex: "#16A34A") : .orange)
                            .lineLimit(1)
                    }
                    .padding(12)
                    .background(Color(.tertiarySystemGroupedBackground).opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Text("暂无延迟探测任务（在面板后台添加 Ping 检测任务后将在此展示延迟与丢包率）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            } else {
                // Quick overview chips for all Ping lines
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(node.pingTasks) { task in
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(task.latestMs < 0 ? Color.red : (task.latestMs < 120 ? Color(hex: "#16A34A") : .orange))
                                    .frame(width: 6, height: 6)
                                Text(task.name)
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(task.latestMs >= 0 ? "\(task.latestMs)ms" : "超时")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(task.latestMs < 0 ? Color.red : (task.latestMs < 120 ? Color(hex: "#16A34A") : .orange))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.tertiarySystemGroupedBackground).opacity(0.8), in: Capsule())
                        }
                    }
                }

                if node.pingTasks.count == 1, let singleTask = node.pingTasks.first {
                    PingTaskCard(task: singleTask)
                } else if showAllPingGroups {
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
                                .padding(.bottom, 24)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .automatic))
                    .frame(height: 210)
                }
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
                .lineLimit(1)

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

    private static func chartSamples(_ raw: [MetricSample], fallback: [MetricSample]) -> [MetricSample] {
        let base = (raw.isEmpty ? fallback : raw).sorted { $0.timestamp < $1.timestamp }
        if base.count == 1, let only = base.first {
            let earlier = MetricSample(
                timestamp: only.timestamp.addingTimeInterval(-5),
                value: only.value,
                secondaryValue: only.secondaryValue,
                tertiaryValue: only.tertiaryValue
            )
            return [earlier, only]
        }
        return base
    }
}

// MARK: - Helper Subviews

private struct ConnectionStatColumn: View {
    let count: Int
    let label: String
    let dotColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)")
                .font(.headline.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            HStack(spacing: 3) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(dotColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InfoSubPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let icon: String
    let label: String
    let value: String
    var trailingNote: String? = nil
    var iconColor: Color = .blue
    var customIcon: AnyView? = nil
    var allowShrink: Bool = true

    var body: some View {
        HStack(spacing: 6) {
            if let customIcon {
                customIcon
                    .frame(width: 18)
            } else {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(allowShrink ? 0.68 : 0.95)
                        .allowsTightening(true)
                    if let trailingNote {
                        Spacer(minLength: 2)
                        Text(trailingNote)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                            .allowsTightening(true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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

private struct TriSparklineView: View {
    let samples: [MetricSample]
    let primaryColor: Color
    let secondaryColor: Color
    let tertiaryColor: Color

    var body: some View {
        Chart {
            ForEach(samples) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("V1", s.value), series: .value("S", "TCP"))
                    .foregroundStyle(primaryColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.4))
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V2", sec), series: .value("S", "UDP"))
                        .foregroundStyle(secondaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                }
                if let ter = s.tertiaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V3", ter), series: .value("S", "Proc"))
                        .foregroundStyle(tertiaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
    }
}

private struct PingTaskCard: View {
    let task: PingTaskSummary

    private var validHistory: [PingPoint] {
        let sorted = task.history.filter { $0.latencyMs >= 0 }.sorted { $0.time < $1.time }
        if sorted.count == 1, let only = sorted.first {
            return [PingPoint(time: only.time.addingTimeInterval(-60), latencyMs: only.latencyMs), only]
        }
        guard sorted.count > 90 else { return sorted }
        let step = Double(sorted.count - 1) / 89.0
        return (0..<90).map { i in
            sorted[min(sorted.count - 1, Int(round(Double(i) * step)))]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    let subtitle = task.target.isEmpty ? task.type.uppercased() : "\(task.type.uppercased()) · \(task.target)"
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(task.latestMs >= 0 ? "\(task.latestMs) ms" : "超时")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(task.latestMs < 0 ? Color.red : (task.latestMs < 120 ? Color(hex: "#16A34A") : .orange))
                        .lineLimit(1)
                        .fixedSize()
                    Text(String(format: "平均 %dms · 丢包 %.1f%%", task.avgMs, task.lossPercent))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }

            if !validHistory.isEmpty {
                Chart(validHistory) { pt in
                    AreaMark(x: .value("T", pt.time), y: .value("ms", pt.latencyMs))
                        .foregroundStyle(LinearGradient(colors: [Color(hex: "#3B82F6").opacity(0.15), Color(hex: "#3B82F6").opacity(0.0)], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("T", pt.time), y: .value("ms", pt.latencyMs))
                        .foregroundStyle(Color(hex: "#3B82F6"))
                        .lineStyle(StrokeStyle(lineWidth: 1.8))
                        .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.4))
                        AxisValueLabel {
                            if let v = value.as(Int.self) {
                                Text("\(v)ms")
                                    .font(.system(size: 9).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    }
                }
                .frame(height: 92)
            } else {
                HStack {
                    Spacer()
                    let emptyHint: String = {
                        if !task.history.isEmpty {
                            return "近期探测全部超时（丢包 100%）"
                        } else if task.latestMs >= 0 || task.maxMs > 0 {
                            return "最小 \(task.minMs)ms · 最大 \(task.maxMs)ms"
                        } else {
                            return "暂无近期延迟历史曲线"
                        }
                    }()
                    Text(emptyHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                }
                .frame(height: 70)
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
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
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
