import SwiftUI

struct RootDashboardView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var isShowingAddPanel = false
    @State private var isShowingSettings = false
    @State private var isShowingInbox = false
    @State private var isShowingSearch = false
    @State private var selectedNode: ServerNode?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                Color.monitoCanvasBackground
                    .ignoresSafeArea()

                ScrollView {
                    LazyVStack(spacing: 14) {
                        headerToolbar
                        panelStatusBanner

                        if appState.appearance.showAggregatedTraffic {
                            aggregatedTrafficBanner
                        }

                        if appState.availableGroups.count > 1 {
                            groupFilterBar
                        }

                        if appState.filteredNodes.isEmpty {
                            emptyStateView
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

                // Floating suspended terminal pill
                if !appState.terminalSessions.isEmpty {
                    floatingTerminalPill
                        .padding(.trailing, 18)
                        .padding(.bottom, 18)
                }
            }
            .navigationBarHidden(true)
            .navigationDestination(item: $selectedNode) { node in
                NodeDetailContainerView(initialNode: node)
            }
            .sheet(isPresented: $isShowingAddPanel) {
                AddPanelSheet()
            }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
            .sheet(isPresented: $isShowingInbox) {
                InboxView()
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

    // MARK: - Header Toolbar (Matches Poster 2)

    private var headerToolbar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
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
                    HStack(spacing: 8) {
                        Image(systemName: currentPanel?.type.symbolName ?? "square.stack.3d.up.fill")
                            .foregroundStyle(.blue)
                        Text(currentPanel?.name ?? "Monito")
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .monitoPillGlass()
                }

                Spacer()

                Button {
                    isShowingAddPanel = true
                } label: {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .monitoPillGlass()
                }
                .fixedSize()

                Button {
                    withAnimation(.snappy) {
                        isShowingSearch.toggle()
                        if !isShowingSearch { appState.searchText = "" }
                    }
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.body.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .monitoPillGlass()
                }
                .fixedSize()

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
                    Menu("卡片样式") {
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
                        isShowingInbox = true
                    } label: {
                        Label(
                            appState.unreadInboxCount > 0 ? "通知收件箱 (\(appState.unreadInboxCount))" : "通知收件箱",
                            systemImage: "tray.full"
                        )
                    }
                    Button {
                        isShowingSettings = true
                    } label: {
                        Label("外观与同步设置", systemImage: "gearshape")
                    }
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "ellipsis")
                            .font(.body.weight(.semibold))
                            .frame(width: 38, height: 38)
                            .monitoPillGlass()
                        if appState.unreadInboxCount > 0 {
                            Circle()
                                .fill(.red)
                                .frame(width: 9, height: 9)
                                .offset(x: -2, y: 2)
                        }
                    }
                }
                .fixedSize()
            }

            if isShowingSearch {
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
        }
    }

    private var currentPanel: PanelConfig? {
        guard let id = appState.selectedPanelID else { return nil }
        return appState.panels.first(where: { $0.id == id })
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

    // MARK: - Aggregated Traffic Banner (v1.2.0)

    private var aggregatedTrafficBanner: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Circle().fill(.blue).frame(width: 7, height: 7)
                Text("总下载")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(Formatters.speed(appState.totalDownloadBps))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Divider().frame(height: 14)
            HStack(spacing: 4) {
                Circle().fill(.green).frame(width: 7, height: 7)
                Text("总上传")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(Formatters.speed(appState.totalUploadBps))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 4)
            let onlineCount = appState.allNodes.filter(\.isOnline).count
            Text("\(onlineCount)/\(appState.allNodes.count) 在线")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .monitoCard(cornerRadius: 16, isGlass: appState.appearance.enableLiquidGlass)
    }

    // MARK: - Group Filter Chips (v1.2.2)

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
            : [GridItem(.flexible(), spacing: 12)]

        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(appState.filteredNodes) { node in
                Button {
                    selectedNode = node
                } label: {
                    NodeCardRouterView(
                        node: node,
                        appearance: appState.appearance,
                        connectionState: appState.connectionStates[node.panelId] ?? .idle
                    )
                }
                .buttonStyle(.plain)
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
