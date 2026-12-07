import SwiftUI
import Charts

// MARK: - 1. vnStat Traffic Statistics View (v1.2.4)

struct VnStatTrafficView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let node: ServerNode
    @State private var summary: VnStatSummary?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var chartMode: Int = 0 // 0 = Daily, 1 = Monthly
    @State private var isInstalling = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if isLoading {
                    ProgressView("正在读取 vnStat 流量数据...")
                        .padding(.top, 40)
                } else if let errorMessage {
                    ContentUnavailableView("无法获取流量统计", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                } else if let summary {
                    if !summary.isInstalled {
                        VStack(spacing: 12) {
                            Image(systemName: "chart.bar.doc.horizontal")
                                .font(.system(size: 40))
                                .foregroundStyle(.blue)
                            Text("未检测到 vnStat")
                                .font(.headline)
                            Text("安装 vnStat 后可按天/按月精准统计服务器进出口流量。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                Task { await installVnStat() }
                            } label: {
                                if isInstalling {
                                    ProgressView()
                                } else {
                                    Label("一键安装 vnStat", systemImage: "arrow.down.circle.fill")
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(isInstalling)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .serverMonitoCard()
                    } else {
                        // Monthly Summary Card
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("网卡: \(summary.interfaceName)", systemImage: "network")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("本月合计 \(Formatters.bytes(summary.currentMonthTotalBytes))")
                                    .font(.subheadline.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.blue)
                            }
                            HStack(spacing: 16) {
                                Label("下载 \(Formatters.bytes(summary.currentMonthRxBytes))", systemImage: "arrow.down.circle.fill")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.blue)
                                Label("上传 \(Formatters.bytes(summary.currentMonthTxBytes))", systemImage: "arrow.up.circle.fill")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.green)
                            }
                            if summary.monthlyQuotaBytes > 0 {
                                let ratio = min(1.0, Double(summary.currentMonthTotalBytes) / Double(summary.monthlyQuotaBytes))
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text("月流量配额")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer()
                                        Text("\(Formatters.bytes(summary.currentMonthTotalBytes)) / \(Formatters.bytes(summary.monthlyQuotaBytes))")
                                            .font(.caption.monospacedDigit())
                                    }
                                    ProgressView(value: ratio)
                                        .tint(ratio > 0.85 ? .red : .blue)
                                }
                            }
                        }
                        .padding(16)
                        .serverMonitoCard()

                        // Daily / Monthly Chart
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("统计维度", selection: $chartMode) {
                                Text("按天").tag(0)
                                Text("按月").tag(1)
                            }
                            .pickerStyle(.segmented)

                            let buckets = chartMode == 0 ? summary.daily : summary.monthly
                            if buckets.isEmpty {
                                Text("暂无周期统计记录")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, minHeight: 160)
                            } else {
                                Chart(buckets) { item in
                                    BarMark(
                                        x: .value("日期", item.label),
                                        y: .value("下载", item.rxBytes)
                                    )
                                    .foregroundStyle(.blue)

                                    BarMark(
                                        x: .value("日期", item.label),
                                        y: .value("上传", item.txBytes)
                                    )
                                    .foregroundStyle(.green)
                                }
                                .chartYAxis {
                                    AxisMarks(position: .leading) { val in
                                        AxisGridLine()
                                        AxisValueLabel {
                                            if let b = val.as(Int64.self) {
                                                Text(Formatters.bytes(b)).font(.caption2)
                                            }
                                        }
                                    }
                                }
                                .frame(height: 220)
                            }
                        }
                        .padding(16)
                        .serverMonitoCard()
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("流量统计 (vnStat)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("关闭") { dismiss() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            errorMessage = "未找到所属面板配置"
            return
        }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            summary = try await adapter.fetchVnStat(node: node, secrets: secrets)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func installVnStat() async {
        isInstalling = true
        defer { isInstalling = false }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else { return }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        let installCmd = "apt-get update && apt-get install -y vnstat || yum install -y epel-release && yum install -y vnstat || apk add vnstat; systemctl enable --now vnstat || true"
        _ = try? await adapter.executeCommand(node: node, command: installCmd, secrets: secrets)
        await load()
    }
}

// MARK: - 2. Process Manager View (v1.2.2 + Windows v1.2.4)

struct ProcessManagerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let node: ServerNode
    var initialSortField: ProcessSortField = .cpu
    @State private var processes: [ProcessInfoItem] = []
    @State private var searchText = ""
    @State private var sortField: ProcessSortField = .cpu
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(node: ServerNode, initialSortField: ProcessSortField = .cpu) {
        self.node = node
        self.initialSortField = initialSortField
        _sortField = State(initialValue: initialSortField)
    }

    private var filtered: [ProcessInfoItem] {
        var list = processes
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q) || $0.command.lowercased().contains(q) || $0.user.lowercased().contains(q) || "\($0.pid)".contains(q)
            }
        }
        switch sortField {
        case .cpu: return list.sorted { $0.cpuPercent > $1.cpuPercent }
        case .memory: return list.sorted { $0.memoryBytes > $1.memoryBytes }
        case .pid: return list.sorted { $0.pid < $1.pid }
        case .name: return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    var body: some View {
        List {
            if isLoading {
                ProgressView("正在加载进程列表...")
            } else if let errorMessage {
                Text(errorMessage).foregroundStyle(.red)
            } else {
                ForEach(filtered) { proc in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(proc.name)
                                .font(.headline)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Text("PID \(proc.pid)")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                            Spacer(minLength: 6)
                            Text(String(format: "%.1f%% CPU", proc.cpuPercent))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.blue)
                                .lineLimit(1)
                                .fixedSize()
                            Text(Formatters.bytes(proc.memoryBytes))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.purple)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Text(proc.command)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        HStack {
                            Text("用户: \(proc.user)")
                            Spacer()
                            Text("状态: \(proc.status)")
                        }
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            Task { await terminate(pid: proc.pid) }
                        } label: {
                            Label("结束", systemImage: "xmark.octagon")
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "搜索进程名、PID、命令...")
        .navigationTitle("进程管理 (\(filtered.count))")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("关闭") { dismiss() }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Menu {
                    ForEach(ProcessSortField.allCases) { field in
                        Button {
                            sortField = field
                        } label: {
                            Label(field.title, systemImage: sortField == field ? "checkmark" : "")
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            errorMessage = "未找到所属面板配置"
            return
        }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            processes = try await adapter.fetchProcesses(node: node, secrets: secrets)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func terminate(pid: Int) async {
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else { return }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        try? await adapter.killProcess(node: node, pid: pid, secrets: secrets)
        await load()
    }
}

// MARK: - 3. Docker Manager View (v1.2.1)

struct DockerManagerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    enum DockerSection: String, CaseIterable, Identifiable {
        case containers = "容器"
        case images = "镜像"
        case volumes = "卷"
        case networks = "网络"
        case compose = "Compose"
        var id: String { rawValue }
    }

    let node: ServerNode
    var isEmbeddedInTab: Bool = false
    @State private var section: DockerSection = .containers
    @State private var overview: DockerOverview?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var logsText: String?
    @State private var logsTitle: String = ""

    private var supportsDocker: Bool {
        node.capabilities.supportsDocker && node.osKind != .windows
    }

    var body: some View {
        Group {
            if isEmbeddedInTab {
                dockerContent
            } else {
                dockerContent
                    .navigationTitle("Docker 管理")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("关闭") { dismiss() }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button { Task { await load() } } label: { Image(systemName: "arrow.clockwise") }
                        }
                    }
            }
        }
        .sheet(isPresented: Binding(get: { logsText != nil }, set: { if !$0 { logsText = nil } })) {
            NavigationStack {
                ScrollView {
                    Text(logsText ?? "")
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .textSelection(.enabled)
                }
                .navigationTitle(logsTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") { logsText = nil }
                    }
                }
            }
        }
        .task(id: node.id) {
            if supportsDocker {
                await load()
            } else {
                isLoading = false
            }
        }
    }

    private var dockerContent: some View {
        VStack(spacing: 0) {
            if isEmbeddedInTab {
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "shippingbox.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(hex: "#06B6D4"))
                        Text("Docker 容器")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let overview {
                            Text(overview.isServiceRunning ? "运行中 v\(overview.daemonVersion)" : "未运行")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(overview.isServiceRunning ? Color(hex: "#16A34A") : .red)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background((overview.isServiceRunning ? Color(hex: "#16A34A") : Color.red).opacity(0.12), in: Capsule())
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .serverMonitoPillGlass()

                    Spacer(minLength: 6)

                    if supportsDocker {
                        Button {
                            Task { await load() }
                        } label: {
                            Group {
                                if isLoading {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .frame(width: 36, height: 36)
                            .serverMonitoPillGlass()
                        }
                        .disabled(isLoading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 6)
            }

            if !supportsDocker {
                ContentUnavailableView(
                    "当前节点不支持容器管理",
                    systemImage: "shippingbox",
                    description: Text(node.osKind == .windows ? "Windows 节点暂未开启远程 Docker 容器管理。" : "当前面板或节点未开启远程命令执行权限。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Picker("Docker 模块", selection: $section) {
                    ForEach(DockerSection.allCases) { sec in
                        Text(sec.rawValue).tag(sec)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if isLoading && overview == nil {
                    Spacer()
                    ProgressView("正在读取 Docker 状态...")
                    Spacer()
                } else if let errorMessage {
                    VStack(spacing: 12) {
                        ContentUnavailableView("无法读取 Docker", systemImage: "shippingbox", description: Text(errorMessage))
                        Button("重试") {
                            Task { await load() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let overview {
                    List {
                        if !isEmbeddedInTab {
                            SwiftUI.Section {
                                HStack {
                                    Label("Docker 服务", systemImage: "shippingbox.fill")
                                    Spacer()
                                    Text(overview.isServiceRunning ? "运行中 v\(overview.daemonVersion)" : "未运行")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(overview.isServiceRunning ? .green : .red)
                                        .lineLimit(1)
                                }
                            }
                        }

                        switch section {
                        case .containers:
                            if overview.containers.isEmpty {
                                Text("暂无容器")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(overview.containers) { c in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack(spacing: 8) {
                                            Circle().fill(c.isRunning ? .green : .gray).frame(width: 8, height: 8)
                                            Text(c.name)
                                                .font(.headline)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            Spacer(minLength: 6)
                                            Text(c.state)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .fixedSize()
                                        }
                                        Text(c.image)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                        if !c.ports.isEmpty {
                                            Text(c.ports)
                                                .font(.caption2)
                                                .foregroundStyle(.blue)
                                                .lineLimit(2)
                                        }
                                        Text(c.status)
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)

                                        HStack(spacing: 8) {
                                            if c.isRunning {
                                                Button("停止") { Task { await act(c.id, .stop) } }.buttonStyle(.bordered).controlSize(.mini)
                                                Button("重启") { Task { await act(c.id, .restart) } }.buttonStyle(.bordered).controlSize(.mini)
                                            } else {
                                                Button("启动") { Task { await act(c.id, .start) } }.buttonStyle(.borderedProminent).controlSize(.mini)
                                            }
                                            Button("日志") { Task { await viewLogs(c) } }.buttonStyle(.bordered).controlSize(.mini)
                                        }
                                        .padding(.top, 2)
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        case .images:
                            ForEach(overview.images) { img in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(img.fullName).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                                        Text("\(img.id) · \(img.createdSince)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text(img.size).font(.caption.monospacedDigit()).lineLimit(1).fixedSize()
                                }
                            }
                        case .volumes:
                            ForEach(overview.volumes) { vol in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(vol.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text("\(vol.driver) · \(vol.mountpoint)").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        case .networks:
                            ForEach(overview.networks) { net in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(net.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text("\(net.driver) · \(net.scope)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    Text(String(net.id.prefix(12))).font(.caption2.monospaced()).lineLimit(1).fixedSize()
                                }
                            }
                        case .compose:
                            ForEach(overview.composeProjects) { proj in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(proj.name).font(.headline).lineLimit(1)
                                        Spacer(minLength: 6)
                                        Text(proj.status).font(.caption).foregroundStyle(.green).lineLimit(1).fixedSize()
                                    }
                                    Text(proj.configFiles).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                    .scrollContentBackground(isEmbeddedInTab ? .hidden : .automatic)
                    .contentMargins(.bottom, isEmbeddedInTab ? 90 : 16, for: .scrollContent)
                }
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            errorMessage = "未找到所属面板配置"
            return
        }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            overview = try await adapter.fetchDockerOverview(node: node, secrets: secrets)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func act(_ id: String, _ action: DockerContainerAction) async {
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else { return }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        try? await adapter.performDockerAction(node: node, containerID: id, action: action, secrets: secrets)
        await load()
    }

    private func viewLogs(_ container: DockerContainerInfo) async {
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else { return }
        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        logsTitle = "\(container.name) 日志"
        logsText = (try? await adapter.fetchDockerLogs(node: node, containerID: container.id, tail: 200, secrets: secrets)) ?? "无法获取日志"
    }
}
