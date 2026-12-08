import SwiftUI

enum DashboardRootTab: Hashable {
    case nodes
    case settings
}

private struct CloudflareChallengeTarget: Identifiable {
    let id: UUID
    let panel: PanelConfig
    let url: URL
}

struct RootDashboardView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var activeTab: DashboardRootTab = .nodes
    @State private var isShowingAddPanel = false
    @State private var isShowingInbox = false
    @State private var isShowingSearch = false
    @State private var isShowingSortSheet = false
    @State private var sortBannerMessage: String?
    @State private var sortBannerDismissTask: Task<Void, Never>?
    @State private var selectedNode: ServerNode?
    @State private var cloudflareTarget: CloudflareChallengeTarget?

    var body: some View {
        NavigationStack {
            TabView(selection: $activeTab) {
                nodesTabContent
                    .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
                    .overlay(alignment: .bottomTrailing) {
                        if !appState.terminalSessions.isEmpty {
                            floatingTerminalPill
                                .padding(.trailing, 18)
                                .padding(.bottom, 16)
                        }
                    }
                    .tabItem {
                        Label("节点", systemImage: "server.rack")
                    }
                    .tag(DashboardRootTab.nodes)

                SettingsView(isEmbeddedInTab: true)
                    .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
                    .tabItem {
                        Label("设置", systemImage: "gearshape")
                    }
                    .tag(DashboardRootTab.settings)
            }
            .toolbar(.hidden, for: .navigationBar)
            .enableInteractivePopGesture()
            .navigationDestination(item: $selectedNode) { node in
                NodeDetailContainerView(initialNode: node)
            }
            .sheet(isPresented: $isShowingAddPanel) {
                AddPanelSheet()
            }
            .sheet(isPresented: $isShowingInbox) {
                InboxView(isModal: true)
            }
            .sheet(isPresented: $isShowingSortSheet) {
                ServerOrderEditorSheet(initialPanelID: appState.selectedPanelID) { outcome in
                    presentSortOutcomeBanner(outcome)
                }
            }
            .sheet(item: $cloudflareTarget) { target in
                CloudflareChallengeSheet(
                    panelName: target.panel.name,
                    targetURL: target.url,
                    allowInsecureTLS: target.panel.allowInsecureTLS
                ) { result in
                    Task {
                        await appState.applyCloudflareClearance(result, for: target.panel.id)
                    }
                }
            }
            .sheet(isPresented: $appState.isFloatingTerminalPresented) {
                if let session = appState.terminalSessions.first(where: { $0.id == appState.activeTerminalSessionID }) ?? appState.terminalSessions.first {
                    NavigationStack {
                        RemoteTerminalView(node: session.node)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("收起") {
                                        appState.isFloatingTerminalPresented = false
                                    }
                                }
                            }
                    }
                }
            }
        }
    }

    // MARK: - Nodes Tab

    private var nodesTabContent: some View {
        ScrollView {
            LazyVStack(spacing: 14) {
                headerToolbar

                if isShowingSearch {
                    searchBar
                }

                panelStatusBanner

                if let sortBannerMessage {
                    sortOutcomeBanner(message: sortBannerMessage)
                }

                if appState.sortOption != .weight {
                    activeSortBar
                }

                if appState.availableGroups.count > 1 {
                    groupFilterBar
                }

                if appState.filteredNodes.isEmpty {
                    if shouldShowColdStartSkeletons {
                        skeletonNodesGridOrList
                    } else {
                        emptyStateView
                    }
                } else {
                    nodesGridOrList
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .refreshable {
            await appState.refreshAllNow()
        }
    }

    // MARK: - Header Toolbar (Matches IMG_0145 & IMG_0146)

    private var headerToolbar: some View {
        HStack(alignment: .center, spacing: 10) {
            Menu {
                Button {
                    appState.selectedPanelID = nil
                } label: {
                    Label("全部面板 (\(appState.panels.count))", systemImage: appState.selectedPanelID == nil ? "checkmark" : "square.stack.3d.up")
                }
                Divider()
                ForEach(appState.panels) { panel in
                    Button {
                        appState.selectedPanelID = panel.id
                    } label: {
                        Label("\(panel.name) (\(panel.type.displayName))", systemImage: appState.selectedPanelID == panel.id ? "checkmark" : panel.type.symbolName)
                    }
                }
                Divider()
                Button {
                    isShowingAddPanel = true
                } label: {
                    Label("添加面板 / SSH 主机", systemImage: "plus.circle")
                }
            } label: {
                HStack(alignment: .center, spacing: 8) {
                    ServerMonitoBrandLogoView()

                    VStack(alignment: .leading, spacing: 1) {
                        Text(headerPanelDisplayName)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        if appState.appearance.showAggregatedTraffic {
                            Text("↓\(Formatters.speedCompact(appState.totalDownloadBps)) ↑\(Formatters.speedCompact(appState.totalUploadBps))")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                        } else {
                            let onlineCount = appState.allNodes.filter(\.isOnline).count
                            Text("\(onlineCount)/\(appState.allNodes.count) 在线")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: 6)

            ServerMonitoGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    // Circular + button
                    Button {
                        isShowingAddPanel = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                    }
                    .buttonStyle(.plain)
                    .serverMonitoGlassCircle()
                    .fixedSize()

                    // Combined rounded pill [🔍 | ...]
                    HStack(spacing: 0) {
                        Button {
                            withAnimation(.snappy) {
                                isShowingSearch.toggle()
                                if !isShowingSearch { appState.searchText = "" }
                            }
                        } label: {
                            Image(systemName: isShowingSearch ? "xmark" : "magnifyingglass")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(isShowingSearch ? Color.blue : Color.primary)
                                .frame(width: 40, height: 38)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Rectangle()
                            .fill(Color.primary.opacity(0.12))
                            .frame(width: 1, height: 18)

                        Menu {
                            Menu("排序方式") {
                                ForEach(NodeSortOption.allCases) { opt in
                                    Button {
                                        appState.setSortOption(opt)
                                    } label: {
                                        Label(opt.title, systemImage: appState.sortOption == opt ? "checkmark" : opt.symbolName)
                                    }
                                }
                                Divider()
                                Button {
                                    isShowingSortSheet = true
                                } label: {
                                    Label("调整服务器排序...", systemImage: "arrow.up.arrow.down")
                                }
                            }
                            Button {
                                isShowingSortSheet = true
                            } label: {
                                Label("调整服务器排序", systemImage: "list.number")
                            }
                            Menu("卡片外观") {
                                ForEach(CardStyle.allCases) { style in
                                    Button {
                                        appState.appearance.cardStyle = style
                                        appState.saveToDisk()
                                    } label: {
                                        Label(style.title, systemImage: appState.appearance.cardStyle == style ? "checkmark" : "")
                                    }
                                }
                            }
                            Divider()
                            Button {
                                Task { await appState.refreshAllNow() }
                            } label: {
                                Label("立即刷新", systemImage: "arrow.clockwise")
                            }
                            Button {
                                isShowingInbox = true
                            } label: {
                                Label(
                                    appState.unreadInboxCount > 0 ? "通知收件箱 (\(appState.unreadInboxCount))" : "通知收件箱",
                                    systemImage: "bell"
                                )
                            }
                            Button {
                                withAnimation(.snappy) {
                                    activeTab = .settings
                                }
                            } label: {
                                Label("设置与同步", systemImage: "gearshape")
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .frame(width: 40, height: 38)
                                    .contentShape(Rectangle())
                                if appState.unreadInboxCount > 0 {
                                    Circle()
                                        .fill(.red)
                                        .frame(width: 7, height: 7)
                                        .offset(x: -7, y: 7)
                                }
                            }
                        }
                    }
                    .serverMonitoLiquidGlassCapsule()
                    .fixedSize()
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var headerPanelDisplayName: String {
        if let currentPanel {
            return currentPanel.name
        }
        if appState.visiblePanels.count == 1, let only = appState.visiblePanels.first {
            return only.type == .komari ? "Komari" : only.name
        }
        return "全部面板"
    }

    private var currentPanel: PanelConfig? {
        guard let id = appState.selectedPanelID else { return nil }
        return appState.panels.first(where: { $0.id == id })
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索节点名称、地区、IP、分组...", text: $appState.searchText)
                .textFieldStyle(.plain)
            if !appState.searchText.isEmpty {
                Button {
                    appState.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .serverMonitoCard(cornerRadius: 14)
    }

    // MARK: - Panel Connection Banner

    @ViewBuilder
    private var panelStatusBanner: some View {
        let activePanels = currentPanel.map { [$0] } ?? appState.visiblePanels
        let expiredOrFailed = activePanels.compactMap { p -> (PanelConfig, ConnectionState)? in
            let st = appState.connectionStates[p.id] ?? .idle
            return st.isExpiredOrFailed ? (p, st) : nil
        }
        if !expiredOrFailed.isEmpty {
            ForEach(expiredOrFailed, id: \.0.id) { item in
                HStack(spacing: 10) {
                    Image(systemName: item.1.isCloudflareChallenge ? "shield.lefthalf.filled" : "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.0.name) · \(item.1.badgeText)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if case .cloudflareChallenge(_, let msg) = item.1 {
                            Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        } else if case .expired(let msg) = item.1 {
                            Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if case .failed(let msg) = item.1 {
                            Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    if case .cloudflareChallenge(let challengeURL, _) = item.1 {
                        Button("点击过盾") {
                            let targetURL = URL(string: item.0.normalizedBaseURL) ?? challengeURL
                            cloudflareTarget = CloudflareChallengeTarget(
                                id: item.0.id,
                                panel: item.0,
                                url: targetURL
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                        .controlSize(.small)
                        .lineLimit(1)
                        .fixedSize()
                    } else {
                        Button("重连") {
                            appState.restartStream(for: item.0.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .lineLimit(1)
                        .fixedSize()
                    }
                }
                .padding(12)
                .serverMonitoCard(cornerRadius: 16)
            }
        }
    }

    // MARK: - Group Filter Chips

    private var groupFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(appState.availableGroups, id: \.self) { group in
                    let isSelected = appState.selectedGroup == group
                    Button {
                        appState.selectedGroup = group
                    } label: {
                        Text(group)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(isSelected ? Color.blue : Color(.secondarySystemGroupedBackground), in: Capsule())
                            .foregroundStyle(isSelected ? .white : .primary)
                    }
                }
            }
        }
    }

    // MARK: - Adaptive Node List / Grid

    private var nodesGridOrList: some View {
        let columns = horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 340), spacing: 14)]
            : [GridItem(.flexible(), spacing: 13)]

        return LazyVGrid(columns: columns, spacing: 13) {
            ForEach(Array(appState.filteredNodes.enumerated()), id: \.element.id) { idx, node in
                Button {
                    selectedNode = node
                } label: {
                    NodeCardRouterView(
                        node: node,
                        index: idx,
                        appearance: appState.appearance,
                        connectionState: appState.connectionStates[node.panelId] ?? .idle,
                        hasInitialTelemetry: appState.hasReceivedInitialTelemetry(for: node.panelId)
                    )
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button {
                        isShowingSortSheet = true
                    } label: {
                        Label("调整服务器排序", systemImage: "arrow.up.arrow.down")
                    }
                }
            }
        }
    }

    private var activeSortBar: some View {
        HStack(spacing: 8) {
            Image(systemName: appState.sortOption.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
            Text("当前排序：\(appState.sortOption.title)")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 6)
            Button("调整排序") {
                isShowingSortSheet = true
            }
            .font(.caption.weight(.semibold))
            Button("默认") {
                withAnimation(.snappy) {
                    appState.setSortOption(.weight)
                }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .serverMonitoCard(cornerRadius: 12)
    }

    private func sortOutcomeBanner(message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                withAnimation(.snappy) {
                    sortBannerMessage = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .serverMonitoCard(cornerRadius: 14)
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func presentSortOutcomeBanner(_ outcome: NodeOrderSyncOutcome) {
        let message: String
        if !outcome.syncedPanels.isEmpty {
            message = "已同步排序至 \(outcome.syncedPanels.joined(separator: "、"))（\(outcome.verifiedNodeCount) 个节点）"
        } else {
            message = "已保存本地自定义排序（\(outcome.verifiedNodeCount) 个节点）"
        }
        withAnimation(.snappy) {
            sortBannerMessage = message
        }
        sortBannerDismissTask?.cancel()
        sortBannerDismissTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.snappy) {
                    sortBannerMessage = nil
                }
            }
        }
    }

    private var shouldShowColdStartSkeletons: Bool {
        guard appState.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              appState.selectedGroup == "全部",
              !appState.visiblePanels.isEmpty else {
            return false
        }
        return appState.visiblePanels.contains { panel in
            let state = appState.connectionStates[panel.id] ?? .idle
            return !appState.hasReceivedInitialTelemetry(for: panel.id)
                && (state == .idle || state == .connecting)
        }
    }

    private var skeletonNodesGridOrList: some View {
        let columns = horizontalSizeClass == .regular
            ? [GridItem(.adaptive(minimum: 340), spacing: 14)]
            : [GridItem(.flexible(), spacing: 13)]

        return LazyVGrid(columns: columns, spacing: 13) {
            ForEach(0..<4, id: \.self) { idx in
                SkeletonNodeCardRouterView(index: idx, appearance: appState.appearance)
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("暂无匹配节点")
                .font(.headline)
            Text("点击右上角 + 添加 Komari、哪吒、SSH 或其他监控面板")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("添加面板或 SSH 主机") {
                isShowingAddPanel = true
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
        .serverMonitoCard(cornerRadius: 22)
    }

    private var floatingTerminalPill: some View {
        Button {
            appState.isFloatingTerminalPresented = true
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(.green)
                Text("终端会话 (\(appState.terminalSessions.count))")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .serverMonitoPillGlass()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Server Sort & Komari Sync Editor Sheet

private struct ServerOrderEditorSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let initialPanelID: UUID?
    let onSaved: (NodeOrderSyncOutcome) -> Void

    @State private var selectedScopePanelID: UUID?
    @State private var orderedNodes: [ServerNode] = []
    @State private var hasChanges = false
    @State private var isSaving = false
    @State private var errorMessage: String?

    init(initialPanelID: UUID?, onSaved: @escaping (NodeOrderSyncOutcome) -> Void) {
        self.initialPanelID = initialPanelID
        self.onSaved = onSaved
    }

    private var syncablePanelsInSelection: [PanelConfig] {
        let panelIDs = Set(orderedNodes.map(\.panelId))
        return appState.panels.filter { panelIDs.contains($0.id) && appState.canSyncOrderRemotely(for: $0) }
    }

    private var willSyncRemotely: Bool {
        !syncablePanelsInSelection.isEmpty
    }

    private var scopeDescriptionText: String {
        if let pid = selectedScopePanelID,
           let panel = appState.panels.first(where: { $0.id == pid }) {
            if appState.canSyncOrderRemotely(for: panel) {
                if panel.type == .demo {
                    return "演示模式：保存后将在本地模拟 Komari 权重排序（权重越小越靠前）。"
                }
                return "拖动或使用上下按钮调整顺序，保存后将通过 Komari API 同步权重至「\(panel.name)」（权重越小越靠前）。"
            }
            if panel.type == .komari {
                return "「\(panel.name)」当前为访客模式，无管理员权限；排序将仅保存为本地自定义排序。配置管理员账号或 API Key 后可同步至服务端。"
            }
            return "「\(panel.name)」(\(panel.type.displayName)) 暂不支持同步排序至远程，将保存为本地自定义排序。"
        }

        if willSyncRemotely {
            let names = syncablePanelsInSelection.map(\.name).joined(separator: "、")
            return "保存后将更新本地自定义排序，并自动同步 \(names) 的节点相对权重到对应服务端。"
        }
        return "拖动或使用上下按钮调整顺序，保存后将持久化为本地自定义排序。"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if appState.visiblePanels.count > 1 {
                        Picker("排序范围", selection: $selectedScopePanelID) {
                            Text("全部面板 (\(appState.allNodesCountLabel))").tag(UUID?.none)
                            ForEach(appState.visiblePanels) { panel in
                                Text("\(panel.name) (\(panel.type.displayName))").tag(UUID?.some(panel.id))
                            }
                        }
                    }

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: willSyncRemotely ? "arrow.triangle.2.circlepath.circle.fill" : "hand.draw.fill")
                            .font(.title3)
                            .foregroundStyle(willSyncRemotely ? .blue : .secondary)
                        Text(scopeDescriptionText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)

                    if let errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                            HStack(spacing: 10) {
                                Button("重试同步") {
                                    Task { await performSave(syncToRemote: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(isSaving)

                                Button("仅保存本地排序") {
                                    Task { await performSave(syncToRemote: false) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(isSaving)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    if orderedNodes.isEmpty {
                        ContentUnavailableView(
                            "暂无可排序节点",
                            systemImage: "server.rack",
                            description: Text("请先连接面板并等待节点列表加载完成。")
                        )
                    } else {
                        ForEach(Array(orderedNodes.enumerated()), id: \.element.id) { idx, node in
                            orderRow(index: idx, node: node)
                                .deleteDisabled(true)
                        }
                        .onMove(perform: moveNodes)
                    }
                } header: {
                    Text("节点顺序（长按右侧 ≡ 拖拽，或点按箭头微调）")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("服务器排序")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        dismiss()
                    }
                    .disabled(isSaving)
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            applyQuickSortName()
                        } label: {
                            Label("按名称 A → Z", systemImage: "textformat.abc")
                        }
                        Button {
                            applyQuickSortOnlineFirst()
                        } label: {
                            Label("在线节点置前", systemImage: "bolt.horizontal.circle")
                        }
                        Divider()
                        Button {
                            reloadNodesFromState()
                        } label: {
                            Label("重置改动", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(!hasChanges)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .disabled(orderedNodes.isEmpty || isSaving)

                    Button {
                        Task { await performSave(syncToRemote: willSyncRemotely) }
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text(willSyncRemotely ? "保存并同步" : "保存")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(orderedNodes.isEmpty || isSaving)
                }
            }
            .onAppear {
                if let initialPanelID {
                    selectedScopePanelID = initialPanelID
                } else if appState.visiblePanels.count == 1, let only = appState.visiblePanels.first {
                    selectedScopePanelID = only.id
                } else {
                    selectedScopePanelID = nil
                }
                reloadNodesFromState()
            }
            .onChange(of: selectedScopePanelID) { _, _ in
                reloadNodesFromState()
            }
        }
    }

    @ViewBuilder
    private func orderRow(index: Int, node: ServerNode) -> some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: 22)

            FlagBadge(region: node.region, style: appState.appearance.flagStyle, size: 22)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(node.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Circle()
                        .fill(node.isOnline ? Color.green : Color.red.opacity(0.8))
                        .frame(width: 6, height: 6)
                }

                HStack(spacing: 6) {
                    if selectedScopePanelID == nil {
                        Text(node.panelName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !node.group.isEmpty {
                        Text(node.group)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    if let targetWeight = projectedRemoteWeight(for: node) {
                        if node.weight != targetWeight {
                            Text("权重 \(node.weight) → \(targetWeight)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.blue)
                        } else {
                            Text("权重 \(node.weight)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("本地顺序 #\(index + 1)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                Button {
                    moveNode(from: index, to: index - 1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .disabled(index == 0 || isSaving)

                Button {
                    moveNode(from: index, to: index + 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .disabled(index >= orderedNodes.count - 1 || isSaving)
            }
        }
        .padding(.vertical, 2)
    }

    private func projectedRemoteWeight(for node: ServerNode) -> Int? {
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }),
              appState.canSyncOrderRemotely(for: panel) else {
            return nil
        }
        var perPanelIndex = 0
        for candidate in orderedNodes where candidate.panelId == node.panelId {
            if candidate.id == node.id {
                return perPanelIndex
            }
            perPanelIndex += 1
        }
        return nil
    }

    private func reloadNodesFromState() {
        orderedNodes = appState.nodesForOrdering(panelID: selectedScopePanelID)
        hasChanges = false
        errorMessage = nil
    }

    private func moveNodes(from source: IndexSet, to destination: Int) {
        orderedNodes.move(fromOffsets: source, toOffset: destination)
        hasChanges = true
        errorMessage = nil
    }

    private func moveNode(from index: Int, to targetIndex: Int) {
        guard orderedNodes.indices.contains(index),
              orderedNodes.indices.contains(targetIndex),
              index != targetIndex else {
            return
        }
        withAnimation(.snappy(duration: 0.2)) {
            let item = orderedNodes.remove(at: index)
            orderedNodes.insert(item, at: targetIndex)
        }
        hasChanges = true
        errorMessage = nil
    }

    private func applyQuickSortName() {
        withAnimation(.snappy(duration: 0.2)) {
            orderedNodes.sort {
                let cmp = $0.name.localizedCaseInsensitiveCompare($1.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return $0.id < $1.id
            }
        }
        hasChanges = true
        errorMessage = nil
    }

    private func applyQuickSortOnlineFirst() {
        withAnimation(.snappy(duration: 0.2)) {
            let online = orderedNodes.filter(\.isOnline)
            let offline = orderedNodes.filter { !$0.isOnline }
            orderedNodes = online + offline
        }
        hasChanges = true
        errorMessage = nil
    }

    private func performSave(syncToRemote: Bool) async {
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            let outcome = try await appState.saveNodeOrder(
                orderedNodes,
                scopePanelID: selectedScopePanelID,
                syncToRemote: syncToRemote
            )
            onSaved(outcome)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private extension AppState {
    var allNodesCountLabel: String {
        let count = visiblePanels.reduce(0) { $0 + (nodesByPanel[$1.id]?.count ?? 0) }
        return "\(count)"
    }
}
