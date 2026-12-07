import SwiftUI

enum NodeDetailTab: String, CaseIterable, Identifiable {
    case overview
    case files
    case terminal
    case config

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .files: return "文件"
        case .terminal: return "终端"
        case .config: return "配置"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "desktopcomputer"
        case .files: return "folder"
        case .terminal: return "rectangle.on.rectangle"
        case .config: return "gearshape"
        }
    }
}

struct NodeDetailContainerView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let initialNode: ServerNode
    @State private var selectedTab: NodeDetailTab = .overview
    @State private var detailedNode: ServerNode?

    private var node: ServerNode {
        detailedNode ?? appState.latestNode(for: initialNode)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Floating top header (< Back + Centered Pill)
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.body.weight(.semibold))
                            .frame(width: 40, height: 40)
                            .monitoPillGlass()
                    }

                    Spacer()

                    Text(node.name)
                        .font(.headline.weight(.semibold))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 9)
                        .monitoPillGlass()

                    Spacer()

                    Color.clear.frame(width: 40, height: 40)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 6)

                // Tab Body
                Group {
                    switch selectedTab {
                    case .overview:
                        NodeOverviewView(node: node)
                    case .files:
                        RemoteFilesView(node: node)
                    case .terminal:
                        RemoteTerminalView(node: node)
                    case .config:
                        NodeConfigView(node: node)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Bottom Floating 4-Tab Liquid Glass Capsule (Matches Posters 1, 3, 5)
            floatingTabCapsule
                .padding(.bottom, 10)
        }
        .navigationBarBackButtonHidden(true)
        .navigationBarHidden(true)
        .task {
            await loadDetail()
        }
    }

    private var floatingTabCapsule: some View {
        HStack(spacing: 4) {
            ForEach(NodeDetailTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: isSelected ? tab.icon : tab.icon)
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? Color.blue : Color.primary.opacity(0.72))
                    .frame(width: 68, height: 48)
                    .background(isSelected ? Color.blue.opacity(0.12) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .monitoPillGlass()
    }

    private func loadDetail() async {
        guard let panel = appState.panels.first(where: { $0.id == initialNode.panelId }) else { return }
        let adapter = PanelAdapterFactory.makeAdapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        if let fetched = try? await adapter.fetchNodeDetail(node: appState.latestNode(for: initialNode), secrets: secrets) {
            detailedNode = fetched
        }
    }
}
