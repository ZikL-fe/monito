import SwiftUI

enum DashboardRootTab: Hashable {
    case nodes
    case settings
}

struct RootDashboardView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeTab: DashboardRootTab = .nodes
    @State private var isShowingAddPanel = false
    @State private var isShowingInbox = false
    @State private var isShowingSearch = false
    @State private var selectedNode: ServerNode?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color.monitoCanvasBackground
                    .ignoresSafeArea()

                Group {
                    switch activeTab {
                    case .nodes:
                        nodesTabContent
                    case .settings:
                        SettingsView(isEmbeddedInTab: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Floating suspended terminal pill (positioned above bottom tab capsule)
                if activeTab == .nodes && !appState.terminalSessions.isEmpty {
                    HStack {
                        Spacer()
                        floatingTerminalPill
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, 76)
                }

                // Bottom floating 2-tab glass capsule: 节点 | 设置
                bottomTabCapsule
                    .padding(.bottom, 10)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $selectedNode) { node in
                NodeDetailContainerView(initialNode: node)
            }
            .sheet(isPresented: $isShowingAddPanel) {
                AddPanelSheet()
            }
            .sheet(isPresented: $isShowingInbox) {
                InboxView(isModal: true)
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
            .padding(.bottom, 96)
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
                    MonitoBrandLogoView()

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

            // Circular + button
            Button {
                isShowingAddPanel = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 38, height: 38)
                    .background(headerControlBackground, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(headerControlBorder, lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.06), radius: 8, x: 0, y: 2)
            }
            .buttonStyle(.plain)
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
                                appState.sortOption = opt
                            } label: {
                                Label(opt.title, systemImage: appState.sortOption == opt ? "checkmark" : "")
                            }
                        }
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
            .background(headerControlBackground, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(headerControlBorder, lineWidth: 0.8)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.06), radius: 8, x: 0, y: 2)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }

    private var headerControlBackground: AnyShapeStyle {
        colorScheme == .dark
            ? AnyShapeStyle(Color(.secondarySystemGroupedBackground))
            : AnyShapeStyle(Color.white.opacity(0.95))
    }

    private var headerControlBorder: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.06)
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
        .monitoCard(cornerRadius: 14)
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
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.0.name) · \(item.1.badgeText)")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if case .expired(let msg) = item.1 {
                            Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        } else if case .failed(let msg) = item.1 {
                            Text(msg).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Button("重连") {
                        appState.restartStream(for: item.0.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .lineLimit(1)
                    .fixedSize()
                }
                .padding(12)
                .monitoCard(cornerRadius: 16)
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
                GradientSkeletonPlaceholderCard(index: idx, flagStyle: appState.appearance.flagStyle)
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
        .monitoCard(cornerRadius: 22)
    }

    // MARK: - Bottom Floating 2-Tab Glass Capsule (IMG_0145, IMG_0147)

    private var bottomTabCapsule: some View {
        HStack(spacing: 4) {
            tabPillButton(
                tab: .nodes,
                title: "节点",
                systemImage: "list.bullet.rectangle.portrait",
                activeImage: "list.bullet.rectangle.portrait.fill"
            )
            tabPillButton(
                tab: .settings,
                title: "设置",
                systemImage: "gearshape",
                activeImage: "gearshape.fill"
            )
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.16 : 0.65), lineWidth: 0.9)
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 16, x: 0, y: 6)
    }

    private func tabPillButton(
        tab: DashboardRootTab,
        title: String,
        systemImage: String,
        activeImage: String
    ) -> some View {
        let isActive = activeTab == tab
        return Button {
            withAnimation(.snappy(duration: 0.22)) {
                activeTab = tab
            }
        } label: {
            VStack(spacing: 2.5) {
                Image(systemName: isActive ? activeImage : systemImage)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(isActive ? Color(hex: "#2563EB") : Color.primary.opacity(0.62))
            .padding(.horizontal, 24)
            .padding(.vertical, 7)
            .background {
                if isActive {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.82))
                        .shadow(color: Color.black.opacity(0.05), radius: 3, x: 0, y: 1)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
            .monitoPillGlass()
        }
        .buttonStyle(.plain)
    }
}
