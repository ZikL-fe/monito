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
        ZStack(alignment: .bottom) {
            Color.monitoCanvasBackground
                .ignoresSafeArea()

            if selectedTab == .overview {
                ZStack(alignment: .top) {
                    NodeOverviewView(
                        node: node,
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
                                    Color.monitoCanvasBackground.opacity(0.95),
                                    Color.monitoCanvasBackground.opacity(0.78),
                                    Color.monitoCanvasBackground.opacity(0.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .ignoresSafeArea(edges: .top)
                        )
                }
            } else {
                VStack(spacing: 0) {
                    topHeaderBar
                    tabBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            // Bottom Floating 5-Tab Liquid Glass Capsule (IMG_0150 / IMG_0151)
            floatingTabCapsule
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
        }
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(true)
        .task(id: initialNode.id) {
            await loadDetail(showLoading: node.pingTasks.isEmpty)
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if Task.isCancelled { break }
                await loadDetail(showLoading: false)
            }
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
                    .monitoPillGlass()
            }
            .buttonStyle(.plain)
            .fixedSize()

            Spacer(minLength: 8)

            Text(node.name)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.8)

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
                    .monitoPillGlass()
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

    @ViewBuilder
    private var tabBody: some View {
        switch selectedTab {
        case .overview:
            EmptyView()
        case .files:
            RemoteFilesView(node: node)
        case .terminal:
            RemoteTerminalView(node: node)
        case .docker:
            DockerManagerView(node: node, isEmbeddedInTab: true)
        case .config:
            NodeConfigView(node: node)
        }
    }

    private var floatingTabCapsule: some View {
        HStack(spacing: 2) {
            ForEach(NodeDetailTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(isSelected ? Color.blue : Color.primary.opacity(0.68))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(
                        isSelected ? Color.blue.opacity(0.11) : Color.clear,
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .monitoPillGlass()
    }

    private func refreshAllDetail() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if let panel = appState.panels.first(where: { $0.id == initialNode.panelId }) {
            await appState.refreshPanel(panel)
        }
        await loadDetail(showLoading: false)
    }

    private func loadDetail(showLoading: Bool) async {
        guard let panel = appState.panels.first(where: { $0.id == initialNode.panelId }) else { return }
        if showLoading { isLoadingDetail = true }
        defer { if showLoading { isLoadingDetail = false } }

        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        if let fetched = try? await adapter.fetchNodeDetail(node: liveNode, secrets: secrets) {
            detailSupplement = fetched
            appState.applyDetailedNode(fetched)
        }
    }
}
