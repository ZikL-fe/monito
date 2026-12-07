import SwiftUI

enum NodeDetailTab: String, CaseIterable, Identifiable {
    case overview
    case files
    case terminal
    case docker
    case config

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .files: return "文件"
        case .terminal: return "终端"
        case .docker: return "容器"
        case .config: return "配置"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "desktopcomputer"
        case .files: return "folder"
        case .terminal: return "rectangle.on.rectangle"
        case .docker: return "cube"
        case .config: return "gearshape"
        }
    }
}

struct NodeDetailContainerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let initialNode: ServerNode
    @State private var selectedTab: NodeDetailTab = .overview
    @State private var selectedTimeRange: MetricTimeRange = .realtime
    @State private var detailSupplement: ServerNode?
    @State private var isLoadingDetail: Bool = false
    @State private var isRefreshing: Bool = false

    private var liveNode: ServerNode {
        appState.latestNode(for: initialNode)
    }

    private var node: ServerNode {
        if let found = appState.nodesByPanel[initialNode.panelId]?.first(where: { $0.id == initialNode.id }) {
            return found
        }
        return detailSupplement ?? liveNode
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            overviewTabContent
                .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
                .tabItem {
                    Label("概览", systemImage: "desktopcomputer")
                }
                .tag(NodeDetailTab.overview)

            VStack(spacing: 0) {
                topHeaderBar
                RemoteFilesView(node: node)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
            .tabItem {
                Label("文件", systemImage: "folder")
            }
            .tag(NodeDetailTab.files)

            VStack(spacing: 0) {
                topHeaderBar
                RemoteTerminalView(node: node)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
            .tabItem {
                Label("终端", systemImage: "rectangle.on.rectangle")
            }
            .tag(NodeDetailTab.terminal)

            VStack(spacing: 0) {
                topHeaderBar
                DockerManagerView(node: node, isEmbeddedInTab: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
            .tabItem {
                Label("容器", systemImage: "cube")
            }
            .tag(NodeDetailTab.docker)

            VStack(spacing: 0) {
                topHeaderBar
                NodeConfigView(node: node)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
            .tabItem {
                Label("配置", systemImage: "gearshape")
            }
            .tag(NodeDetailTab.config)
        }
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(true)
        .task(id: initialNode.id) {
            await loadDetail(showLoading: node.pingTasks.isEmpty, seedHistories: true)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                guard selectedTab == .overview, selectedTimeRange == .realtime else {
                    continue
                }
                await loadDetail(showLoading: false, seedHistories: false)
            }
        }
    }

    private var overviewTabContent: some View {
        ZStack(alignment: .top) {
            NodeOverviewView(
                node: node,
                selectedRange: $selectedTimeRange,
                isLoadingDetail: isLoadingDetail,
                topInsetPadding: 54,
                onRefresh: {
                    await refreshAllDetail()
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            topHeaderBar
                .background(
                    LinearGradient(
                        colors: [
                            Color.serverMonitoCanvasBackground.opacity(0.95),
                            Color.serverMonitoCanvasBackground.opacity(0.78),
                            Color.serverMonitoCanvasBackground.opacity(0.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea(edges: .top)
                )
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .serverMonitoGlassCircle()
            }
            .buttonStyle(.plain)
            .fixedSize()

            Spacer(minLength: 8)

            HStack(spacing: 7) {
                if selectedTab != .overview {
                    RealFlagIconView(region: node.region, style: appState.appearance.flagStyle, size: 18)
                }
                Text(node.name)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8)

            if selectedTab == .overview {
                Button {
                    Task { await refreshAllDetail() }
                } label: {
                    ZStack {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Circle()
                                .fill(node.isOnline ? Color(hex: "#16A34A") : Color(hex: "#EF4444"))
                                .frame(width: 6, height: 6)
                                .offset(x: 11, y: -11)
                        }
                    }
                    .frame(width: 40, height: 40)
                    .serverMonitoGlassCircle()
                }
                .buttonStyle(.plain)
                .disabled(isRefreshing)
                .fixedSize()
            } else {
                Color.clear
                    .frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private func refreshAllDetail() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let currentRange = selectedTimeRange
        if currentRange == .realtime {
            await loadDetail(showLoading: false, seedHistories: true)
        } else {
            let targetNode = liveNode
            async let detailTask: Void = loadDetail(showLoading: false, seedHistories: false)
            async let historyTask = appState.loadNodeHistory(
                node: targetNode,
                range: currentRange,
                forceRefresh: true
            )
            _ = await (detailTask, historyTask)
        }
    }

    private func loadDetail(showLoading: Bool, seedHistories: Bool) async {
        guard let panel = appState.panels.first(where: { $0.id == initialNode.panelId }) else { return }
        if showLoading { isLoadingDetail = true }
        defer { if showLoading { isLoadingDetail = false } }

        let adapter = appState.adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        if let fetched = try? await adapter.fetchNodeDetail(node: liveNode, secrets: secrets) {
            if seedHistories || detailSupplement == nil {
                detailSupplement = fetched
            }
            appState.applyDetailedNode(fetched, seedHistories: seedHistories)
        }
    }
}
