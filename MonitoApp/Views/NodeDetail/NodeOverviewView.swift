import SwiftUI
import Charts

struct NodeOverviewView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    let node: ServerNode
    var isLoadingDetail: Bool = false
    var topInsetPadding: CGFloat = 6
    var onRefresh: () async -> Void = {}

    @State private var selectedPingIndex: Int = 0
    @State private var processSortTab: ProcessSortTab = .cpu
    @State private var processes: [ProcessInfoItem] = []
    @State private var isLoadingProcesses: Bool = false
    @State private var hasAttemptedProcessLoad: Bool = false
    @State private var processLoadError: String?
    @State private var activeToolSheet: ToolSheet?

    enum ProcessSortTab: String, CaseIterable, Identifiable {
        case cpu = "CPU"
        case mem = "MEM"
        var id: String { rawValue }
    }

    enum ToolSheet: String, Identifiable {
        case vnstat
        case processes
        var id: String { rawValue }
    }

    /// Matches IMG_0150 / IMG_0151 dark navy gradient cards when `.gradient` card style or dark mode is active.
    private var isDarkCardSurface: Bool {
        appState.appearance.cardStyle == .gradient || colorScheme == .dark
    }

    private var cardPrimaryText: Color {
        isDarkCardSurface ? .white : .primary
    }

    private var cardSecondaryText: Color {
        isDarkCardSurface ? Color.white.opacity(0.60) : .secondary
    }

    private var sortedTopProcesses: [ProcessInfoItem] {
        let sorted: [ProcessInfoItem]
        switch processSortTab {
        case .cpu:
            sorted = processes.sorted { $0.cpuPercent > $1.cpuPercent }
        case .mem:
            sorted = processes.sorted { $0.memoryBytes > $1.memoryBytes }
        }
        return Array(sorted.prefix(5))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                hardwareSummaryCard

                if node.billing.trafficLimitBytes > 0 {
                    trafficQuotaCard
                }

                if appState.appearance.showPingAndLoss {
                    pingLatencyLossCard
                }
                metricGrid2x2
                networkRateChartCard
                inlineProcessesCard

                if node.capabilities.supportsVnStat && appState.appearance.enableTrafficStatsCard {
                    vnStatQuickCard
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, topInsetPadding)
            .padding(.bottom, 24)
        }
        .refreshable {
            await onRefresh()
            await loadProcesses(showSkeleton: false)
        }
        .task(id: "\(node.id)-\(node.isOnline)") {
            await loadProcesses(showSkeleton: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                await loadProcesses(showSkeleton: false)
            }
        }
        .onChange(of: node.pingTasks.count) { _, newCount in
            if newCount == 0 {
                selectedPingIndex = 0
            } else if selectedPingIndex >= newCount {
                selectedPingIndex = newCount - 1
            }
        }
        .sheet(item: $activeToolSheet) { sheet in
            NavigationStack {
                switch sheet {
                case .vnstat:
                    VnStatTrafficView(node: node)
                case .processes:
                    ProcessManagerView(
                        node: node,
                        initialSortField: processSortTab == .cpu ? .cpu : .memory
                    )
                }
            }
        }
    }

    // MARK: - 1. Hardware & System Summary Card (IMG_0150)

    private var hardwareSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                RealFlagIconView(region: node.region, style: appState.appearance.flagStyle, size: 30)
                Text(node.name)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                DetailOnlinePill(isOnline: node.isOnline, isDarkSurface: isDarkCardSurface)
            }
            .padding(.bottom, 2)

            InfoSubPill(
                icon: "cpu",
                label: "CPU",
                value: node.cpuName,
                iconColor: Color(hex: "#38BDF8"),
                isDarkSurface: isDarkCardSurface,
                allowShrink: false
            )

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                InfoSubPill(
                    icon: "server.rack",
                    label: "操作系统",
                    value: node.os,
                    customIcon: AnyView(
                        RealOSIconView(
                            osName: node.os,
                            osKind: node.osKind,
                            size: 17,
                            monochromeTint: cardPrimaryText
                        )
                    ),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "number.square",
                    label: "架构",
                    value: node.arch,
                    iconColor: Color(hex: "#38BDF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "gauge.with.dots.needle.33percent",
                    label: "负载",
                    value: String(format: "%.2f / %.2f / %.2f", node.metrics.load1, node.metrics.load5, node.metrics.load15),
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "clock",
                    label: "运行时间",
                    value: Formatters.uptime(node.metrics.uptimeSeconds),
                    iconColor: Color(hex: "#818CF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "square.stack.3d.up",
                    label: "内存大小",
                    value: Formatters.bytes(node.metrics.ramTotalBytes),
                    trailingNote: node.metrics.swapTotalBytes > 0 ? "虚拟 \(Formatters.bytes(node.metrics.swapTotalBytes))" : nil,
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "internaldrive",
                    label: "硬盘大小",
                    value: Formatters.bytes(node.metrics.diskTotalBytes),
                    iconColor: Color(hex: "#818CF8"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "arrow.up.circle",
                    label: "上传总量",
                    value: Formatters.bytes(node.metrics.totalUpBytes),
                    iconColor: Color(hex: "#34D399"),
                    isDarkSurface: isDarkCardSurface
                )
                InfoSubPill(
                    icon: "arrow.down.circle",
                    label: "下载总量",
                    value: Formatters.bytes(node.metrics.totalDownBytes),
                    iconColor: Color(hex: "#60A5FA"),
                    isDarkSurface: isDarkCardSurface
                )
            }
        }
        .padding(14)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 2. Inline Traffic Quota Card (IMG_0150)

    private var trafficQuotaCard: some View {
        let quota = TrafficQuotaMetrics(metrics: node.metrics, billing: node.billing)
        let iconTint = isDarkCardSurface ? quota.darkSurfaceAccentColor : quota.accentColor
        let percentForeground: Color = {
            switch quota.status {
            case .normal: return cardPrimaryText
            case .warning, .critical, .exceeded: return iconTint
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: quota.isExceeded ? "exclamationmark.triangle.fill" : "chart.pie.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(iconTint)
                    .frame(width: 24, height: 24)
                    .background(quota.accentColor.opacity(0.16), in: Circle())
                Text("流量")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                if let badgeTitle = quota.statusBadgeTitle {
                    Text(badgeTitle)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(iconTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(quota.accentColor.opacity(0.18), in: Capsule())
                        .lineLimit(1)
                        .fixedSize()
                }
                Spacer(minLength: 8)
                Text(quota.percentText)
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(percentForeground)
                    .lineLimit(1)
                    .fixedSize()
            }

            TrafficProgressBarView(
                quota: quota,
                trackColor: isDarkCardSurface ? Color.white.opacity(0.12) : Color.primary.opacity(0.08),
                height: 7,
                minFillWidth: 6
            )

            HStack {
                Text("\(Formatters.bytes(quota.usedBytes)) / \(Formatters.bytes(quota.limitBytes))")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                if quota.isExceeded {
                    Text("超出 \(Formatters.bytes(quota.overageBytes))")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(iconTint)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .padding(14)
        .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 3. Ping Latency & Loss Card (IMG_0150: 20 Ticks + 1/N Swipeable)

    private var pingLatencyLossCard: some View {
        VStack(spacing: 8) {
            if isLoadingDetail && node.pingTasks.isEmpty {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: isDarkCardSurface)
                        HStack(spacing: 3) {
                            ForEach(0..<20, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(isDarkCardSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.08))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 18)
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        SkeletonShimmerPill(width: 110, height: 12, isDarkSurface: isDarkCardSurface)
                        HStack(spacing: 3) {
                            ForEach(0..<20, id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(isDarkCardSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.08))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 18)
                            }
                        }
                    }
                }
            } else if node.pingTasks.isEmpty {
                if let ms = node.metrics.latencyMs, ms >= 0 {
                    let fallbackTask = PingTaskSummary(
                        id: 0,
                        name: node.region.isEmpty ? "默认" : node.region,
                        type: "icmp",
                        target: "",
                        intervalSeconds: 60,
                        latestMs: ms,
                        avgMs: ms,
                        minMs: ms,
                        maxMs: ms,
                        lossPercent: 0,
                        history: [PingPoint(time: node.metrics.updatedAt, latencyMs: ms)]
                    )
                    PingTaskTicksRow(task: fallbackTask, isDarkSurface: isDarkCardSurface)
                    Text("1/1")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.caption)
                            .foregroundStyle(cardSecondaryText)
                        Text("暂无延迟探测任务（在面板后台添加 Ping 任务后自动展示）")
                            .font(.caption)
                            .foregroundStyle(cardSecondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                }
            } else if appState.appearance.pingDisplayMode == .list && node.pingTasks.count > 1 {
                VStack(spacing: 12) {
                    ForEach(Array(node.pingTasks.enumerated()), id: \.element.id) { index, task in
                        PingTaskTicksRow(task: task, isDarkSurface: isDarkCardSurface)
                        if index < node.pingTasks.count - 1 {
                            Divider()
                                .overlay(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.06))
                        }
                    }
                }
            } else {
                TabView(selection: $selectedPingIndex) {
                    ForEach(Array(node.pingTasks.enumerated()), id: \.element.id) { index, task in
                        PingTaskTicksRow(task: task, isDarkSurface: isDarkCardSurface)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 52)

                HStack(spacing: 12) {
                    if node.pingTasks.count > 1 {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                selectedPingIndex = (selectedPingIndex - 1 + node.pingTasks.count) % node.pingTasks.count
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(cardSecondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }

                    Text("\(min(selectedPingIndex + 1, node.pingTasks.count))/\(node.pingTasks.count)")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .fixedSize()

                    if node.pingTasks.count > 1 {
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                selectedPingIndex = (selectedPingIndex + 1) % node.pingTasks.count
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(cardSecondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 4. 2x2 Metric Grid (IMG_0150)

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
                        .foregroundStyle(Color(hex: "#38BDF8"))
                    Text("CPU")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let temp = node.metrics.temperatureCelsius, appState.appearance.showCPUTemperature, temp > 0 {
                        Text(String(format: "%.0f°C", temp))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.horizontal, 14)

                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(String(format: "%.1f%%", node.metrics.cpuPercent))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Spacer(minLength: 4)
                    Text(vendorShortName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isDarkCardSurface ? Color(hex: "#94A3B8") : Color(hex: "#0284C7"))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (isDarkCardSurface ? Color.white.opacity(0.08) : Color(hex: "#0284C7").opacity(0.10)),
                            in: Capsule()
                        )
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 14)

                Spacer(minLength: 0)

                // Slim live progress bar + sparkline
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(isDarkCardSurface ? Color.white.opacity(0.10) : Color.primary.opacity(0.08))
                        Capsule()
                            .fill(Color(hex: "#3B82F6"))
                            .frame(width: max(4, geo.size.width * min(1, max(0, node.metrics.cpuPercent / 100.0))))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 14)

                SparklineView(
                    samples: Self.chartSamples(node.cpuHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.cpuPercent)]),
                    color: Color(hex: "#3B82F6"),
                    maxY: 100
                )
                .frame(height: 28)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            // Disk Ring Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "internaldrive")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#34D399"))
                    Text("磁盘")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "%.0f%%", node.metrics.diskPercent))
                            .font(.title2.weight(.bold).monospacedDigit())
                            .foregroundStyle(cardPrimaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("\(Formatters.bytes(node.metrics.diskUsedBytes)) / \(Formatters.bytes(node.metrics.diskTotalBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(cardSecondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .allowsTightening(true)
                    }
                    Spacer(minLength: 4)
                    RingGaugeView(
                        progress: node.metrics.diskPercent / 100.0,
                        centerText: String(format: "%.0f", node.metrics.diskPercent),
                        tint: Color(hex: "#34D399"),
                        lineWidth: 6.5
                    )
                    .foregroundStyle(cardPrimaryText)
                    .frame(width: 50, height: 50)
                    .fixedSize()
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)

            // Memory + Swap Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#60A5FA"))
                    Text("内存")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    if node.metrics.swapTotalBytes > 0 {
                        Text(String(format: "虚拟 %.1f%%", node.metrics.swapPercent))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(cardSecondaryText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
                .padding(.horizontal, 14)

                Text(String(format: "%.1f%%", node.metrics.ramPercent))
                    .font(.title2.weight(.bold).monospacedDigit())
                    .foregroundStyle(cardPrimaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 14)

                Spacer(minLength: 0)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(isDarkCardSurface ? Color.white.opacity(0.10) : Color.primary.opacity(0.08))
                        Capsule()
                            .fill(Color(hex: "#8B5CF6"))
                            .frame(width: max(4, geo.size.width * min(1, max(0, node.metrics.ramPercent / 100.0))))
                    }
                }
                .frame(height: 3)
                .padding(.horizontal, 14)

                DualSparklineView(
                    samples: Self.chartSamples(node.ramHistory, fallback: [MetricSample(timestamp: Date(), value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent)]),
                    primaryColor: Color(hex: "#A78BFA"),
                    secondaryColor: Color(hex: "#F59E0B"),
                    maxY: 100
                )
                .frame(height: 28)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

            // Connections & Processes Card
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption2)
                        .foregroundStyle(Color(hex: "#60A5FA"))
                    Text("连接与进程")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)

                HStack(spacing: 6) {
                    ConnectionStatColumn(
                        count: node.metrics.tcpConnections,
                        label: "TCP",
                        dotColor: Color(hex: "#F59E0B"),
                        valueColor: cardPrimaryText,
                        labelColor: cardSecondaryText
                    )
                    ConnectionStatColumn(
                        count: node.metrics.udpConnections,
                        label: "UDP",
                        dotColor: Color(hex: "#F87171"),
                        valueColor: cardPrimaryText,
                        labelColor: cardSecondaryText
                    )
                    ConnectionStatColumn(
                        count: node.metrics.processCount,
                        label: "进程",
                        dotColor: Color(hex: "#34D399"),
                        valueColor: cardPrimaryText,
                        labelColor: cardSecondaryText
                    )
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
                    secondaryColor: Color(hex: "#F87171"),
                    tertiaryColor: Color(hex: "#34D399")
                )
                .frame(height: 28)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .frame(maxWidth: .infinity, minHeight: 118, maxHeight: .infinity, alignment: .topLeading)
            .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private var vendorShortName: String {
        let lower = node.cpuName.lowercased()
        if lower.contains("intel") { return "intel." }
        if lower.contains("amd") || lower.contains("epyc") || lower.contains("ryzen") { return "AMD" }
        if lower.contains("apple") { return "Apple" }
        if lower.contains("arm") || lower.contains("ampere") || lower.contains("neoverse") { return "ARM" }
        return node.arch
    }

    // MARK: - 5. Live Upload / Download Speed Chart (IMG_0151)

    struct NetSpeedChartSample: Identifiable, Equatable {
        let timestamp: Date
        let down: Double
        let up: Double
        var id: Date { timestamp }
    }

    private var networkRateChartCard: some View {
        let samples = Self.normalizedNetSamples(
            node.netHistory,
            currentDown: node.metrics.netDownBps,
            currentUp: node.metrics.netUpBps,
            fallbackTimestamp: node.metrics.updatedAt
        )
        let peakRate = samples.map { max($0.down, $0.up) }.max() ?? 0
        let chartCeiling = Self.niceSpeedCeiling(for: peakRate)
        let yMarks: [Double] = [
            chartCeiling * 0.25,
            chartCeiling * 0.50,
            chartCeiling * 0.75,
            chartCeiling
        ]
        let minDate = samples.first?.timestamp ?? node.metrics.updatedAt
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(2.5)
        let xDomain: ClosedRange<Date> = minDate < maxDate
            ? minDate...maxDate
            : minDate...minDate.addingTimeInterval(2.5)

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
                RuleMark(y: .value("Base", 0))
                    .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
                    .lineStyle(StrokeStyle(lineWidth: 0.6))

                ForEach(samples) { s in
                    AreaMark(
                        x: .value("Time", s.timestamp),
                        yStart: .value("Zero", 0),
                        yEnd: .value("Download", s.down),
                        series: .value("Series", "下载")
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: "#60A5FA").opacity(0.24), Color(hex: "#60A5FA").opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.linear)

                    LineMark(
                        x: .value("Time", s.timestamp),
                        y: .value("Download", s.down),
                        series: .value("Series", "下载")
                    )
                    .foregroundStyle(Color(hex: "#60A5FA"))
                    .lineStyle(StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)

                    AreaMark(
                        x: .value("Time", s.timestamp),
                        yStart: .value("Zero", 0),
                        yEnd: .value("Upload", s.up),
                        series: .value("Series", "上传")
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: "#34D399").opacity(0.18), Color(hex: "#34D399").opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.linear)

                    LineMark(
                        x: .value("Time", s.timestamp),
                        y: .value("Upload", s.up),
                        series: .value("Series", "上传")
                    )
                    .foregroundStyle(Color(hex: "#34D399"))
                    .lineStyle(StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                }
            }
            .chartLegend(.hidden)
            .chartXScale(domain: xDomain)
            .chartYScale(domain: 0...(chartCeiling * 1.14))
            .chartYAxis {
                AxisMarks(preset: .inset, position: .leading, values: yMarks) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 3]))
                        .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.11) : Color.primary.opacity(0.09))
                    AxisValueLabel(verticalSpacing: 3) {
                        if let v = value.as(Double.self) {
                            Text(Formatters.speed(Int64(v.rounded())))
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle(cardSecondaryText)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }
            }
            .chartXAxis(.hidden)
            .chartPlotStyle { plotArea in
                plotArea.clipped()
            }
            .transaction { $0.animation = nil }
            .frame(height: 174)
        }
        .padding(14)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    private var networkRateTitle: some View {
        HStack(spacing: 7) {
            Image(systemName: "waveform.path.ecg")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color(hex: "#60A5FA"))
                .frame(width: 26, height: 26)
                .background(Color(hex: "#3B82F6").opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text("上传下载速率")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(cardPrimaryText)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var networkSpeedLegend: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: "#60A5FA"))
                    .frame(width: 6, height: 6)
                Text("下载 \(Formatters.speed(node.metrics.netDownBps))")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.86) : Color(hex: "#3B82F6"))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 4) {
                Circle()
                    .fill(Color(hex: "#34D399"))
                    .frame(width: 6, height: 6)
                Text("上传 \(Formatters.speed(node.metrics.netUpBps))")
                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(isDarkCardSurface ? Color.white.opacity(0.86) : Color(hex: "#10B981"))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    // MARK: - 6. Inline Process Card (IMG_0151: CPU|MEM Toggle + 全部 + Top 5 / Skeletons)

    private var inlineProcessesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "list.bullet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: "#60A5FA"))
                        .frame(width: 26, height: 26)
                        .background(Color(hex: "#3B82F6").opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("进程")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                // Segmented CPU | MEM toggle pill matching IMG_0151
                HStack(spacing: 2) {
                    ForEach(ProcessSortTab.allCases) { tab in
                        let isSelected = processSortTab == tab
                        Button {
                            withAnimation(.snappy(duration: 0.18)) {
                                processSortTab = tab
                            }
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(
                                    isSelected
                                        ? (isDarkCardSurface ? Color(hex: "#0F172A") : Color.white)
                                        : cardSecondaryText
                                )
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(
                                    isSelected
                                        ? (isDarkCardSurface ? Color.white : Color.blue)
                                        : Color.clear,
                                    in: Capsule()
                                )
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(
                    isDarkCardSurface ? Color.white.opacity(0.14) : Color.primary.opacity(0.08),
                    in: Capsule()
                )

                if node.capabilities.supportsProcesses {
                    Button {
                        activeToolSheet = .processes
                    } label: {
                        Text("全部")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Color(hex: "#60A5FA"))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .buttonStyle(.plain)
                }
            }

            if !node.capabilities.supportsProcesses {
                Text("当前面板暂不支持远程进程列表读取")
                    .font(.caption)
                    .foregroundStyle(cardSecondaryText)
                    .padding(.vertical, 8)
            } else if !hasAttemptedProcessLoad || (isLoadingProcesses && processes.isEmpty) {
                VStack(spacing: 14) {
                    ForEach(0..<5, id: \.self) { _ in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 6) {
                                SkeletonShimmerPill(width: 135, height: 11, isDarkSurface: isDarkCardSurface)
                                SkeletonShimmerPill(width: 110, height: 9, isDarkSurface: isDarkCardSurface)
                            }
                            Spacer(minLength: 8)
                            SkeletonShimmerPill(width: 52, height: 12, isDarkSurface: isDarkCardSurface)
                            SkeletonShimmerPill(width: 44, height: 12, isDarkSurface: isDarkCardSurface)
                            SkeletonShimmerPill(width: 48, height: 12, isDarkSurface: isDarkCardSurface)
                        }
                    }
                }
                .padding(.vertical, 4)
            } else if let processLoadError, processes.isEmpty {
                HStack(spacing: 8) {
                    Text(processLoadError)
                        .font(.caption)
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    Button("重试") {
                        Task { await loadProcesses(showSkeleton: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: "#60A5FA"))
                    .fixedSize()
                }
                .padding(.vertical, 6)
            } else if sortedTopProcesses.isEmpty {
                HStack {
                    Text("暂无进程数据")
                        .font(.caption)
                        .foregroundStyle(cardSecondaryText)
                    Spacer()
                    Button("刷新") {
                        Task { await loadProcesses(showSkeleton: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(hex: "#60A5FA"))
                }
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 10) {
                    ForEach(sortedTopProcesses) { proc in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(proc.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(cardPrimaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Text(proc.command.isEmpty ? proc.user : proc.command)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(cardSecondaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 6)

                            Text("\(proc.pid)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(cardSecondaryText)
                                .frame(minWidth: 36, alignment: .trailing)
                                .lineLimit(1)

                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: "#60A5FA"))
                                .frame(minWidth: 44, alignment: .trailing)
                                .lineLimit(1)

                            Text(Formatters.bytes(proc.memoryBytes))
                                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color(hex: "#34D399"))
                                .frame(minWidth: 54, alignment: .trailing)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(14)
        .nodeDetailCard(cornerRadius: 22, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - 7. Optional vnStat Quick Entry

    private var vnStatQuickCard: some View {
        Button {
            activeToolSheet = .vnstat
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.xaxis")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(hex: "#60A5FA"))
                    .frame(width: 28, height: 28)
                    .background(Color(hex: "#3B82F6").opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("流量统计 (vnStat)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cardPrimaryText)
                        .lineLimit(1)
                    Text("查看按天 / 按月接口流量报表")
                        .font(.caption2)
                        .foregroundStyle(cardSecondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(cardSecondaryText)
            }
            .padding(14)
            .nodeDetailCard(cornerRadius: 20, isDarkSurface: isDarkCardSurface, isGlass: appState.appearance.enableLiquidGlass)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Loaders & Helpers

    private func loadProcesses(showSkeleton: Bool) async {
        guard node.capabilities.supportsProcesses else {
            hasAttemptedProcessLoad = true
            return
        }
        guard node.isOnline else {
            hasAttemptedProcessLoad = true
            processLoadError = "节点离线，无法获取进程列表"
            return
        }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            hasAttemptedProcessLoad = true
            return
        }
        if showSkeleton { isLoadingProcesses = true }
        defer {
            isLoadingProcesses = false
            hasAttemptedProcessLoad = true
        }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            let list = try await adapter.fetchProcesses(node: node, secrets: secrets)
            processes = list
            processLoadError = nil
        } catch {
            if processes.isEmpty {
                processLoadError = "无法读取进程（需管理员权限或支持远程命令）"
            }
        }
    }

    static func normalizedNetSamples(
        _ raw: [MetricSample],
        currentDown: Int64,
        currentUp: Int64,
        fallbackTimestamp: Date = Date(),
        maxPoints: Int = KomariAdapter.realtimeHistoryLimit
    ) -> [NetSpeedChartSample] {
        let sorted = KomariAdapter.deduplicatedSortedFIFO(raw, maxCount: max(1, maxPoints))
        if sorted.isEmpty {
            let d = Double(max(0, currentDown))
            let u = Double(max(0, currentUp))
            return [
                NetSpeedChartSample(timestamp: fallbackTimestamp.addingTimeInterval(-2.5), down: d, up: u),
                NetSpeedChartSample(timestamp: fallbackTimestamp, down: d, up: u)
            ]
        }
        if sorted.count == 1, let only = sorted.first {
            let d = max(0, only.value)
            let u = max(0, only.secondaryValue ?? 0)
            return [
                NetSpeedChartSample(timestamp: only.timestamp.addingTimeInterval(-2.5), down: d, up: u),
                NetSpeedChartSample(timestamp: only.timestamp, down: d, up: u)
            ]
        }
        return sorted.map { sample in
            NetSpeedChartSample(
                timestamp: sample.timestamp,
                down: max(0, sample.value),
                up: max(0, sample.secondaryValue ?? 0)
            )
        }
    }

    static func niceSpeedCeiling(for peakRate: Double) -> Double {
        let target = max(4096.0, peakRate * 1.15)
        var unit = 1024.0 // 1 KB/s
        while target > unit * 1024.0 {
            unit *= 1024.0
        }
        let normalized = target / unit
        let niceFactors: [Double] = [1, 1.2, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10, 12, 16, 20, 25, 32, 40, 50, 64, 80, 100, 128, 160, 200, 256, 320, 400, 512, 640, 800, 1024]
        let chosen = niceFactors.first(where: { $0 >= normalized }) ?? ceil(normalized)
        return chosen * unit
    }

    private static func chartSamples(_ raw: [MetricSample], fallback: [MetricSample]) -> [MetricSample] {
        let base = KomariAdapter.deduplicatedSortedFIFO(raw.isEmpty ? fallback : raw, maxCount: KomariAdapter.realtimeHistoryLimit)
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

// MARK: - Ping 20-Tick Pair Row (IMG_0150)

private struct PingTaskTicksRow: View {
    let task: PingTaskSummary
    let isDarkSurface: Bool

    private let tickCount = 20

    private var recentSlots: [PingPoint?] {
        var sorted = task.history.sorted { $0.time < $1.time }
        if sorted.isEmpty && (task.latestMs >= 0 || task.lossPercent > 0) {
            sorted = [PingPoint(time: Date(), latencyMs: task.latestMs)]
        }
        let tail = Array(sorted.suffix(tickCount))
        if tail.count >= tickCount {
            return tail.map { Optional($0) }
        }
        let missing = Array(repeating: Optional<PingPoint>.none, count: tickCount - tail.count)
        return missing + tail.map { Optional($0) }
    }

    private var latencyColor: Color {
        if task.latestMs < 0 { return Color(hex: "#EF4444") }
        if task.latestMs < 120 { return Color(hex: "#22C55E") }
        if task.latestMs < 220 { return Color(hex: "#F59E0B") }
        return Color(hex: "#EF4444")
    }

    private var lossColor: Color {
        if task.lossPercent <= 0.01 { return Color(hex: "#22C55E") }
        if task.lossPercent < 5.0 { return Color(hex: "#F59E0B") }
        return Color(hex: "#EF4444")
    }

    var body: some View {
        let slots = recentSlots
        let mutedTick = isDarkSurface ? Color.white.opacity(0.24) : Color.primary.opacity(0.14)
        let secondaryColor = isDarkSurface ? Color.white.opacity(0.62) : Color.secondary

        HStack(spacing: 14) {
            // Latency 20-bar ticks
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("延迟(\(task.name))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Spacer(minLength: 4)
                    Text(task.latestMs >= 0 ? "\(task.latestMs) ms" : "超时")
                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(latencyColor)
                        .lineLimit(1)
                        .fixedSize()
                }

                HStack(spacing: 3) {
                    ForEach(0..<tickCount, id: \.self) { idx in
                        let point = slots[idx]
                        let color: Color = {
                            guard let point else { return mutedTick }
                            if point.latencyMs < 0 { return Color(hex: "#EF4444") }
                            if point.latencyMs >= 220 { return Color(hex: "#F59E0B") }
                            return Color(hex: "#22C55E")
                        }()
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(color)
                            .frame(maxWidth: .infinity)
                            .frame(height: 19)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            // Packet Loss 20-bar ticks
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("丢包(\(task.name))")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(secondaryColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                    Spacer(minLength: 4)
                    Text(String(format: "%.1f%%", task.lossPercent))
                        .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(lossColor)
                        .lineLimit(1)
                        .fixedSize()
                }

                HStack(spacing: 3) {
                    ForEach(0..<tickCount, id: \.self) { idx in
                        let point = slots[idx]
                        let color: Color = {
                            guard let point else { return mutedTick }
                            if point.latencyMs < 0 { return Color(hex: "#EF4444") }
                            return Color(hex: "#22C55E").opacity(0.68)
                        }()
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(color)
                            .frame(maxWidth: .infinity)
                            .frame(height: 19)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Helper Subviews

private struct DetailOnlinePill: View {
    let isOnline: Bool
    let isDarkSurface: Bool

    var body: some View {
        let tint = isOnline ? Color(hex: "#34D399") : Color(hex: "#F87171")
        HStack(spacing: 5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(isOnline ? "在线" : "离线")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(tint.opacity(isDarkSurface ? 0.18 : 0.12), in: Capsule())
    }
}

private struct ConnectionStatColumn: View {
    let count: Int
    let label: String
    let dotColor: Color
    let valueColor: Color
    let labelColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(count)")
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            HStack(spacing: 3) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 5, height: 5)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InfoSubPill: View {
    let icon: String
    let label: String
    let value: String
    var trailingNote: String? = nil
    var iconColor: Color = .blue
    var customIcon: AnyView? = nil
    var isDarkSurface: Bool = true
    var allowShrink: Bool = true

    var body: some View {
        HStack(spacing: 7) {
            if let customIcon {
                customIcon
                    .frame(width: 18)
            } else {
                Image(systemName: icon)
                    .font(.caption)
                    .foregroundStyle(iconColor)
                    .frame(width: 18)
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(label)
                    .font(.system(size: 10))
                    .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : .secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isDarkSurface ? Color.white : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .minimumScaleFactor(allowShrink ? 0.7 : 0.92)
                        .allowsTightening(true)
                    if let trailingNote {
                        Spacer(minLength: 2)
                        Text(trailingNote)
                            .font(.system(size: 10))
                            .foregroundStyle(isDarkSurface ? Color.white.opacity(0.58) : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.68)
                            .allowsTightening(true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isDarkSurface ? Color.white.opacity(0.055) : Color(hex: "#F5F7FA"))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDarkSurface ? Color.white.opacity(0.08) : Color.primary.opacity(0.05),
                            lineWidth: 0.7
                        )
                )
        )
    }
}

private struct SparklineView: View {
    let samples: [MetricSample]
    let color: Color
    let maxY: Double?

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart(samples, id: \.timestamp) { s in
            AreaMark(
                x: .value("T", s.timestamp),
                yStart: .value("Zero", 0),
                yEnd: .value("V", max(0, s.value))
            )
            .foregroundStyle(LinearGradient(colors: [color.opacity(0.22), color.opacity(0.0)], startPoint: .top, endPoint: .bottom))
            .interpolationMethod(.linear)
            LineMark(
                x: .value("T", s.timestamp),
                y: .value("V", max(0, s.value))
            )
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.linear)
        }
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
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

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart {
            ForEach(samples, id: \.timestamp) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("P", max(0, s.value)), series: .value("S", "1"))
                    .foregroundStyle(primaryColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("S", max(0, sec)), series: .value("S", "2"))
                        .foregroundStyle(secondaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...maxY)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
    }
}

private struct TriSparklineView: View {
    let samples: [MetricSample]
    let primaryColor: Color
    let secondaryColor: Color
    let tertiaryColor: Color

    private var xDomain: ClosedRange<Date> {
        let minDate = samples.first?.timestamp ?? Date()
        let maxDate = samples.last?.timestamp ?? minDate.addingTimeInterval(5)
        return minDate < maxDate ? minDate...maxDate : minDate...minDate.addingTimeInterval(5)
    }

    var body: some View {
        Chart {
            ForEach(samples, id: \.timestamp) { s in
                LineMark(x: .value("T", s.timestamp), y: .value("V1", max(0, s.value)), series: .value("S", "TCP"))
                    .foregroundStyle(primaryColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.linear)
                if let sec = s.secondaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V2", max(0, sec)), series: .value("S", "UDP"))
                        .foregroundStyle(secondaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
                if let ter = s.tertiaryValue {
                    LineMark(x: .value("T", s.timestamp), y: .value("V3", max(0, ter)), series: .value("S", "Proc"))
                        .foregroundStyle(tertiaryColor)
                        .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.linear)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: xDomain)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartPlotStyle { $0.clipped() }
        .transaction { $0.animation = nil }
    }
}

private struct NodeDetailCardSurface: ViewModifier {
    var cornerRadius: CGFloat = 22
    var isDarkSurface: Bool
    var isGlass: Bool

    func body(content: Content) -> some View {
        if isDarkSurface {
            content
                .background(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: "#162134"), Color(hex: "#0D1524")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.085), lineWidth: 0.8)
                        )
                        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
                )
        } else {
            content
                .monitoCard(cornerRadius: cornerRadius, isGlass: isGlass)
        }
    }
}

private extension View {
    func nodeDetailCard(cornerRadius: CGFloat = 22, isDarkSurface: Bool, isGlass: Bool) -> some View {
        modifier(NodeDetailCardSurface(cornerRadius: cornerRadius, isDarkSurface: isDarkSurface, isGlass: isGlass))
    }

    @ViewBuilder
    func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
        if condition {
            transform(self)
        } else {
            self
        }
    }
}
