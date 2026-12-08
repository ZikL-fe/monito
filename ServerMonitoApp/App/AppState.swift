import Foundation
import Observation
import SwiftUI
import WidgetKit

@MainActor
public final class TerminalSessionContainer: ObservableObject, Identifiable {
    public let id: String
    public let node: ServerNode
    public let panel: PanelConfig
    public let transport: TerminalTransportSession
    @Published public var state: TerminalTransportState = .connecting
    @Published public var reattachID: String?
    @Published public var transcriptBuffer = Data()
    public var onLiveBytes: ((Data) -> Void)?

    public init(node: ServerNode, panel: PanelConfig, transport: TerminalTransportSession) {
        self.id = transport.sessionID
        self.node = node
        self.panel = panel
        self.transport = transport

        transport.onOutput = { [weak self] data in
            Task { @MainActor in
                guard let self else { return }
                self.transcriptBuffer.append(data)
                if self.transcriptBuffer.count > 256_000 {
                    self.transcriptBuffer.removeFirst(self.transcriptBuffer.count - 256_000)
                }
                self.onLiveBytes?(data)
            }
        }
        transport.onStateChange = { [weak self] nextState in
            Task { @MainActor in
                guard let self else { return }
                self.state = nextState
                switch nextState {
                case .connected(let rid), .suspended(let rid):
                    if let rid { self.reattachID = rid }
                default:
                    break
                }
            }
        }
    }
}

public enum NodeSortOption: String, CaseIterable, Identifiable, Codable, Sendable {
    case weight
    case custom
    case name
    case cpu
    case memory
    case expiry

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .weight: return "默认排序 (权重)"
        case .custom: return "自定义排序"
        case .name: return "按名称"
        case .cpu: return "按 CPU 占用"
        case .memory: return "按内存占用"
        case .expiry: return "按到期时间"
        }
    }

    public var symbolName: String {
        switch self {
        case .weight: return "arrow.up.arrow.down.circle"
        case .custom: return "hand.draw"
        case .name: return "textformat.abc"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .expiry: return "calendar.badge.clock"
        }
    }
}

public struct NodeOrderSyncOutcome: Sendable {
    public let syncedPanels: [String]
    public let localOnlyPanels: [String]
    public let verifiedNodeCount: Int
}

@MainActor
public final class AppState: ObservableObject {
    @Published public var panels: [PanelConfig] = []
    @Published public var selectedPanelID: UUID? // nil = All panels
    @Published public var nodesByPanel: [UUID: [ServerNode]] = [:]
    @Published public var connectionStates: [UUID: ConnectionState] = [:]
    @Published public var initialTelemetryPanelIDs: Set<UUID> = []
    @Published public var appearance: AppearanceSettings = AppearanceSettings() {
        didSet {
            syncNetworkSettings()
            if oldValue.requestTimeoutSeconds != appearance.requestTimeoutSeconds
                || oldValue.customHeaders != appearance.customHeaders {
                invalidateAllAdapters()
                reconnectAllStreams()
            }
        }
    }
    @Published public var snippets: [TerminalSnippet] = TerminalSnippet.defaults
    @Published public var inbox: [InboxNotification] = []
    @Published public var webdavTargets: [WebDAVSyncTarget] = []

    // Filters & Sorting
    @Published public var searchText: String = ""
    @Published public var selectedGroup: String = "全部"
    @Published public var sortOption: NodeSortOption = .weight
    @Published public var customNodeOrder: [String] = []

    // Terminal Sessions & Floating Pill
    @Published public var terminalSessions: [TerminalSessionContainer] = []
    @Published public var activeTerminalSessionID: String?
    @Published public var isFloatingTerminalPresented: Bool = false

    // Host Key Fingerprint Confirmation
    @Published public var pendingHostKeyChallenge: SSHHostKeyChallenge?

    // Historical Metric Cache (isolated from live WS FIFO histories)
    @Published public var historyCache: [String: [MetricTimeRange: NodeHistorySnapshot]] = [:]
    @Published public var historyLoadingKeys: Set<String> = []

    private struct AdapterCacheKey: Equatable {
        let type: PanelType
        let baseURL: String
        let authMode: AuthMode
        let username: String
        let veid: String
        let allowInsecureTLS: Bool
        let tempShareToken: String
        let customHeaders: [CustomHTTPHeader]
        let sshMetadata: SSHHostMetadata?
        let requestTimeoutSeconds: Int
        let globalHeaders: [String: String]
    }

    private struct ExpiryScheduleSignature: Equatable {
        struct NodeExpiry: Equatable {
            let id: String
            let expiredAt: Date?
            let autoRenewal: Bool
            let billingCycleDays: Int
        }
        let nodes: [NodeExpiry]
        let daysBefore: Int
        let reminderDays: [Int]
        let timeMinutes: Int
    }

    private var adapterCache: [UUID: (key: AdapterCacheKey, adapter: any PanelAdapter)] = [:]
    private var lastWidgetPublishAt: Date = .distantPast
    private let widgetPublishMinInterval: TimeInterval = 45
    private var lastExpirySignature: ExpiryScheduleSignature?
    private var streamTasks: [UUID: Task<Void, Never>] = [:]
    private var activeStreamTokens: [UUID: UUID] = [:]
    private var pendingWeightOverrides: [UUID: [String: Int]] = [:]
    private var lastBackgroundedAt: Date?
    private let storageURL: URL

    public init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.storageURL = docs.appendingPathComponent("servermonito_state_v1.json")

        HostKeyTrustCoordinator.shared.onChallenge = { [weak self] challenge in
            self?.pendingHostKeyChallenge = challenge
        }

        loadFromDisk()
        syncNetworkSettings()
        if panels.isEmpty {
            let demoPanel = PanelConfig(
                name: "演示环境 (Komari)",
                type: .demo,
                baseURL: "https://demo.komari.local",
                authMode: .guest
            )
            panels = [demoPanel]
            saveToDisk()
        }
        startAllStreams()
    }

    private func syncNetworkSettings() {
        NetworkSettingsStore.shared.update(
            timeoutSeconds: appearance.requestTimeoutSeconds,
            customHeaders: appearance.enabledCustomHeaderDictionary
        )
    }

    // MARK: - Adapter Cache (URLSession & Capability Reuse)

    private func adapterCacheKey(for panel: PanelConfig) -> AdapterCacheKey {
        AdapterCacheKey(
            type: panel.type,
            baseURL: panel.baseURL,
            authMode: panel.authMode,
            username: panel.username,
            veid: panel.veid,
            allowInsecureTLS: panel.allowInsecureTLS,
            tempShareToken: panel.tempShareToken,
            customHeaders: panel.customHeaders,
            sshMetadata: panel.sshMetadata,
            requestTimeoutSeconds: appearance.requestTimeoutSeconds,
            globalHeaders: appearance.enabledCustomHeaderDictionary
        )
    }

    public func adapter(for panel: PanelConfig) -> any PanelAdapter {
        let key = adapterCacheKey(for: panel)
        if let existing = adapterCache[panel.id], existing.key == key {
            return existing.adapter
        }
        let created = PanelAdapterFactory.makeAdapter(for: panel)
        adapterCache[panel.id] = (key, created)
        return created
    }

    public func invalidateAdapter(for panelID: UUID) {
        adapterCache.removeValue(forKey: panelID)
    }

    public func invalidateAllAdapters() {
        adapterCache.removeAll()
    }

    // MARK: - Historical Queries & Isolated Cache

    public static func historyCacheKey(nodeID: String, range: MetricTimeRange) -> String {
        "\(nodeID)::\(range.rawValue)"
    }

    public func isLoadingHistory(nodeID: String, range: MetricTimeRange) -> Bool {
        historyLoadingKeys.contains(Self.historyCacheKey(nodeID: nodeID, range: range))
    }

    public static func isHistorySnapshotFresh(_ snapshot: NodeHistorySnapshot, now: Date = Date()) -> Bool {
        guard snapshot.range.cacheTTL > 0 else { return false }
        return now.timeIntervalSince(snapshot.fetchedAt) < snapshot.range.cacheTTL
    }

    @discardableResult
    public func loadNodeHistory(
        node: ServerNode,
        range: MetricTimeRange,
        forceRefresh: Bool = false
    ) async -> NodeHistorySnapshot? {
        guard range != .realtime else { return nil }

        if !forceRefresh,
           let cached = historyCache[node.id]?[range],
           Self.isHistorySnapshotFresh(cached) {
            return cached
        }

        guard let panel = panels.first(where: { $0.id == node.panelId }) else {
            return historyCache[node.id]?[range]
        }

        let loadingKey = Self.historyCacheKey(nodeID: node.id, range: range)
        historyLoadingKeys.insert(loadingKey)
        defer { historyLoadingKeys.remove(loadingKey) }

        let panelAdapter = adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        let targetNode = latestNode(for: node)
        if let snapshot = try? await panelAdapter.fetchNodeHistory(node: targetNode, range: range, secrets: secrets) {
            historyCache[node.id, default: [:]][range] = snapshot
            return snapshot
        }
        return historyCache[node.id]?[range]
    }

    // MARK: - Derived Properties

    public var visiblePanels: [PanelConfig] {
        panels.filter(\.isEnabled)
    }

    public var allNodes: [ServerNode] {
        let panelIDs: [UUID]
        if let selectedPanelID {
            panelIDs = [selectedPanelID]
        } else {
            panelIDs = visiblePanels.map(\.id)
        }
        return panelIDs.flatMap { nodesByPanel[$0] ?? [] }
    }

    public var availableGroups: [String] {
        let groups = Set(allNodes.map(\.group).filter { !$0.isEmpty })
        return ["全部"] + groups.sorted()
    }

    public var filteredNodes: [ServerNode] {
        var list = allNodes
        if selectedGroup != "全部" {
            list = list.filter { $0.group == selectedGroup }
        }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let q = searchText.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q)
                    || $0.region.lowercased().contains(q)
                    || $0.group.lowercased().contains(q)
                    || $0.ipv4.lowercased().contains(q)
                    || $0.os.lowercased().contains(q)
            }
        }
        return Self.sortNodes(list, option: sortOption, customOrder: customNodeOrder)
    }

    public static func sortNodes(
        _ nodes: [ServerNode],
        option: NodeSortOption,
        customOrder: [String]
    ) -> [ServerNode] {
        switch option {
        case .weight:
            return NodeOrderHelper.sortByWeight(nodes)
        case .custom:
            guard !customOrder.isEmpty else {
                return NodeOrderHelper.sortByWeight(nodes)
            }
            var rankByID: [String: Int] = [:]
            for (idx, id) in customOrder.enumerated() where rankByID[id] == nil {
                rankByID[id] = idx
            }
            return nodes.sorted { lhs, rhs in
                let lRank = rankByID[lhs.id]
                let rRank = rankByID[rhs.id]
                switch (lRank, rRank) {
                case let (l?, r?):
                    if l != r { return l < r }
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    break
                }
                if lhs.weight != rhs.weight { return lhs.weight < rhs.weight }
                let nameOrder = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if nameOrder != .orderedSame { return nameOrder == .orderedAscending }
                return lhs.id < rhs.id
            }
        case .name:
            return nodes.sorted { lhs, rhs in
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.id < rhs.id
            }
        case .cpu:
            return nodes.sorted { lhs, rhs in
                if lhs.metrics.cpuPercent != rhs.metrics.cpuPercent {
                    return lhs.metrics.cpuPercent > rhs.metrics.cpuPercent
                }
                return lhs.weight < rhs.weight
            }
        case .memory:
            return nodes.sorted { lhs, rhs in
                if lhs.metrics.ramPercent != rhs.metrics.ramPercent {
                    return lhs.metrics.ramPercent > rhs.metrics.ramPercent
                }
                return lhs.weight < rhs.weight
            }
        case .expiry:
            return nodes.sorted { lhs, rhs in
                let lDays = lhs.billing.remainingDays() ?? Int.max
                let rDays = rhs.billing.remainingDays() ?? Int.max
                if lDays != rDays { return lDays < rDays }
                return lhs.weight < rhs.weight
            }
        }
    }

    public func setSortOption(_ option: NodeSortOption) {
        sortOption = option
        saveToDisk()
        publishWidgetSnapshots(force: true)
    }

    public func canSyncOrderRemotely(for panel: PanelConfig) -> Bool {
        adapter(for: panel).supportsServerOrdering
    }

    public func nodesForOrdering(panelID: UUID?) -> [ServerNode] {
        let baseNodes: [ServerNode]
        if let panelID {
            baseNodes = nodesByPanel[panelID] ?? []
        } else {
            baseNodes = visiblePanels.flatMap { nodesByPanel[$0.id] ?? [] }
        }
        let editorOption: NodeSortOption = sortOption == .custom ? .custom : .weight
        return Self.sortNodes(baseNodes, option: editorOption, customOrder: customNodeOrder)
    }

    public static func mergedCustomOrder(
        existing: [String],
        reorderedIDs: [String],
        scopeNodeIDs: Set<String>,
        allCurrentIDs: [String]
    ) -> [String] {
        var cleanReordered: [String] = []
        var seenReordered = Set<String>()
        for id in reorderedIDs where !id.isEmpty && seenReordered.insert(id).inserted {
            cleanReordered.append(id)
        }

        let baseList = existing.isEmpty ? allCurrentIDs : existing
        var result: [String] = []
        var inserted = Set<String>()
        var reorderedCursor = 0

        for existingID in baseList {
            if scopeNodeIDs.contains(existingID) {
                if reorderedCursor < cleanReordered.count {
                    let nextID = cleanReordered[reorderedCursor]
                    reorderedCursor += 1
                    if inserted.insert(nextID).inserted {
                        result.append(nextID)
                    }
                }
            } else if inserted.insert(existingID).inserted {
                result.append(existingID)
            }
        }

        while reorderedCursor < cleanReordered.count {
            let nextID = cleanReordered[reorderedCursor]
            reorderedCursor += 1
            if inserted.insert(nextID).inserted {
                result.append(nextID)
            }
        }

        for id in allCurrentIDs where !id.isEmpty && inserted.insert(id).inserted {
            result.append(id)
        }
        return result
    }

    public func saveNodeOrder(
        _ orderedNodes: [ServerNode],
        scopePanelID: UUID?,
        syncToRemote: Bool
    ) async throws -> NodeOrderSyncOutcome {
        guard !orderedNodes.isEmpty else {
            return NodeOrderSyncOutcome(syncedPanels: [], localOnlyPanels: [], verifiedNodeCount: 0)
        }

        let allCurrentIDs = visiblePanels.flatMap { (nodesByPanel[$0.id] ?? []).map(\.id) }
        var scopeIDs = Set(orderedNodes.map(\.id))
        if let scopePanelID {
            for node in nodesByPanel[scopePanelID] ?? [] {
                scopeIDs.insert(node.id)
            }
        } else {
            scopeIDs.formUnion(allCurrentIDs)
        }

        let nextCustomOrder = Self.mergedCustomOrder(
            existing: customNodeOrder,
            reorderedIDs: orderedNodes.map(\.id),
            scopeNodeIDs: scopeIDs,
            allCurrentIDs: allCurrentIDs
        )

        if !syncToRemote {
            customNodeOrder = nextCustomOrder
            sortOption = .custom
            saveToDisk()
            publishWidgetSnapshots(force: true)
            return NodeOrderSyncOutcome(
                syncedPanels: [],
                localOnlyPanels: [],
                verifiedNodeCount: orderedNodes.count
            )
        }

        // Partition ordered nodes per panel while keeping relative order within each panel
        var orderedRemoteIDsByPanel: [UUID: [String]] = [:]
        var panelOrderSequence: [UUID] = []
        for node in orderedNodes {
            if orderedRemoteIDsByPanel[node.panelId] == nil {
                panelOrderSequence.append(node.panelId)
                orderedRemoteIDsByPanel[node.panelId] = []
            }
            orderedRemoteIDsByPanel[node.panelId]?.append(node.remoteID)
        }

        var syncTargets: [(panel: PanelConfig, adapter: PanelAdapter, weights: [String: Int])] = []
        var localOnlyPanels: [String] = []

        for panelID in panelOrderSequence {
            guard let panel = panels.first(where: { $0.id == panelID }) else { continue }
            let panelAdapter = adapter(for: panel)
            if panelAdapter.supportsServerOrdering,
               let remoteIDs = orderedRemoteIDsByPanel[panelID] {
                let weights = NodeOrderHelper.sequentialWeights(forRemoteIDs: remoteIDs)
                if !weights.isEmpty {
                    syncTargets.append((panel, panelAdapter, weights))
                }
            } else {
                localOnlyPanels.append(panel.name)
            }
        }

        guard !syncTargets.isEmpty else {
            customNodeOrder = nextCustomOrder
            sortOption = .custom
            saveToDisk()
            publishWidgetSnapshots(force: true)
            return NodeOrderSyncOutcome(
                syncedPanels: [],
                localOnlyPanels: localOnlyPanels,
                verifiedNodeCount: orderedNodes.count
            )
        }

        // Optimistically apply new weights locally and guard incoming WS updates until verified
        var previousNodesByPanel: [UUID: [ServerNode]] = [:]
        for target in syncTargets {
            let pid = target.panel.id
            previousNodesByPanel[pid] = nodesByPanel[pid] ?? []
            pendingWeightOverrides[pid] = target.weights
            if var list = nodesByPanel[pid] {
                for idx in list.indices {
                    if let newWeight = target.weights[list[idx].remoteID] {
                        list[idx].weight = newWeight
                    }
                }
                nodesByPanel[pid] = NodeOrderHelper.sortByWeight(list)
            }
        }

        var syncedPanels: [String] = []
        var syncedPanelIDs = Set<UUID>()
        do {
            for target in syncTargets {
                let pid = target.panel.id
                let secrets = await KeychainStore.shared.loadSecrets(for: pid)
                try await target.adapter.updateNodeOrder(weightsByRemoteID: target.weights, secrets: secrets)
                syncedPanelIDs.insert(pid)
                syncedPanels.append(target.panel.name)

                // Refresh verification from panel server without failing an already-committed reorder
                if let verifiedNodes = try? await target.adapter.fetchNodes(secrets: secrets), !verifiedNodes.isEmpty {
                    pendingWeightOverrides.removeValue(forKey: pid)
                    nodesByPanel[pid] = mergeIncomingNodes(verifiedNodes, into: pid)
                    initialTelemetryPanelIDs.insert(pid)
                    connectionStates[pid] = .connected
                } else {
                    pendingWeightOverrides.removeValue(forKey: pid)
                }
                restartStream(for: pid)
            }
        } catch {
            // Roll back optimistic weights only for panels whose remote order did not commit
            for (pid, previousList) in previousNodesByPanel where !syncedPanelIDs.contains(pid) {
                pendingWeightOverrides.removeValue(forKey: pid)
                nodesByPanel[pid] = previousList
            }
            throw error
        }

        customNodeOrder = nextCustomOrder
        if scopePanelID == nil && (visiblePanels.count > 1 || !localOnlyPanels.isEmpty) {
            sortOption = .custom
        } else {
            sortOption = .weight
        }
        saveToDisk()
        publishWidgetSnapshots(force: true)
        return NodeOrderSyncOutcome(
            syncedPanels: syncedPanels,
            localOnlyPanels: localOnlyPanels,
            verifiedNodeCount: orderedNodes.count
        )
    }

    public var totalDownloadBps: Int64 {
        allNodes.filter(\.isOnline).reduce(0) { $0 + $1.metrics.netDownBps }
    }

    public var totalUploadBps: Int64 {
        allNodes.filter(\.isOnline).reduce(0) { $0 + $1.metrics.netUpBps }
    }

    public var unreadInboxCount: Int {
        inbox.filter { !$0.isRead }.count
    }

    public func latestNode(for node: ServerNode) -> ServerNode {
        nodesByPanel[node.panelId]?.first(where: { $0.id == node.id }) ?? node
    }

    public func hasReceivedInitialTelemetry(for panelID: UUID) -> Bool {
        initialTelemetryPanelIDs.contains(panelID)
    }

    public static let realtimeHistoryLimit = 90

    public func applyDetailedNode(_ detailed: ServerNode, seedHistories: Bool = false) {
        guard var list = nodesByPanel[detailed.panelId],
              let idx = list.firstIndex(where: { $0.id == detailed.id }) else {
            return
        }
        var current = list[idx]
        if detailed.metrics.updatedAt > current.metrics.updatedAt {
            let existingLatency = current.metrics.latencyMs
            current.metrics = detailed.metrics
            if current.metrics.latencyMs == nil {
                current.metrics.latencyMs = existingLatency
            }
        }
        if seedHistories {
            current.cpuHistory = Self.mergeSamples(historical: detailed.cpuHistory, live: current.cpuHistory, maxCount: Self.realtimeHistoryLimit)
            current.ramHistory = Self.mergeSamples(historical: detailed.ramHistory, live: current.ramHistory, maxCount: Self.realtimeHistoryLimit)
            current.netHistory = Self.mergeSamples(historical: detailed.netHistory, live: current.netHistory, maxCount: Self.realtimeHistoryLimit)
            current.connHistory = Self.mergeSamples(historical: detailed.connHistory, live: current.connHistory, maxCount: Self.realtimeHistoryLimit)
        } else {
            // Preserve live WS histories on background detail polls; only seed if currently empty.
            if current.cpuHistory.isEmpty && !detailed.cpuHistory.isEmpty {
                current.cpuHistory = Self.mergeSamples(historical: detailed.cpuHistory, live: [], maxCount: Self.realtimeHistoryLimit)
            }
            if current.ramHistory.isEmpty && !detailed.ramHistory.isEmpty {
                current.ramHistory = Self.mergeSamples(historical: detailed.ramHistory, live: [], maxCount: Self.realtimeHistoryLimit)
            }
            if current.netHistory.isEmpty && !detailed.netHistory.isEmpty {
                current.netHistory = Self.mergeSamples(historical: detailed.netHistory, live: [], maxCount: Self.realtimeHistoryLimit)
            }
            if current.connHistory.isEmpty && !detailed.connHistory.isEmpty {
                current.connHistory = Self.mergeSamples(historical: detailed.connHistory, live: [], maxCount: Self.realtimeHistoryLimit)
            }
        }
        if !detailed.pingTasks.isEmpty {
            current.pingTasks = Self.mergePingTaskLists(existing: current.pingTasks, incoming: detailed.pingTasks, preferIncomingStats: true)
        }
        if let lat = detailed.metrics.latencyMs, lat >= 0 {
            current.metrics.latencyMs = lat
        } else if let first = current.pingTasks.first(where: { $0.latestMs >= 0 }) {
            current.metrics.latencyMs = first.latestMs
        }
        list[idx] = current
        nodesByPanel[detailed.panelId] = list
        publishWidgetSnapshots()
    }

    public func refreshNodeDetail(_ node: ServerNode) async -> ServerNode {
        guard let panel = panels.first(where: { $0.id == node.panelId }) else {
            return latestNode(for: node)
        }
        let panelAdapter = adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        let current = latestNode(for: node)
        if let fetched = try? await panelAdapter.fetchNodeDetail(node: current, secrets: secrets) {
            applyDetailedNode(fetched, seedHistories: true)
            return latestNode(for: fetched)
        }
        return current
    }

    public func fetchProcesses(for node: ServerNode) async throws -> [ProcessInfoItem] {
        guard let panel = panels.first(where: { $0.id == node.panelId }) else {
            throw PanelAdapterError.invalidURL
        }
        let panelAdapter = adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        return try await panelAdapter.fetchProcesses(node: latestNode(for: node), secrets: secrets)
    }

    public func applyLocalNodeBilling(_ billing: BillingAndPlanConfig, for node: ServerNode) {
        guard var list = nodesByPanel[node.panelId],
              let idx = list.firstIndex(where: { $0.id == node.id }) else {
            return
        }
        list[idx].billing = billing
        list[idx].tags = billing.extraTags
        nodesByPanel[node.panelId] = list
        publishWidgetSnapshots(force: true)
        scheduleExpiryNotificationsIfNeeded()
    }

    public static func mergePingTaskLists(
        existing: [PingTaskSummary],
        incoming: [PingTaskSummary],
        preferIncomingStats: Bool = false
    ) -> [PingTaskSummary] {
        guard !incoming.isEmpty else { return existing }
        guard !existing.isEmpty else { return incoming }
        var byID: [Int: PingTaskSummary] = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        for task in incoming {
            if var prev = byID[task.id] {
                if !task.name.isEmpty && !task.name.hasPrefix("Ping #") {
                    prev.name = task.name
                } else if prev.name.isEmpty {
                    prev.name = task.name
                }
                if !task.type.isEmpty { prev.type = task.type }
                if !task.target.isEmpty { prev.target = task.target }
                if task.intervalSeconds > 0 { prev.intervalSeconds = task.intervalSeconds }
                if task.latestMs >= 0 || (preferIncomingStats && prev.latestMs < 0) {
                    prev.latestMs = task.latestMs
                }
                if task.avgMs > 0 || task.maxMs > 0 || prev.avgMs == 0 {
                    prev.avgMs = task.avgMs
                    prev.minMs = task.minMs
                    prev.maxMs = task.maxMs
                }
                if let p50 = task.p50Ms { prev.p50Ms = p50 }
                if let p99 = task.p99Ms { prev.p99Ms = p99 }
                if task.lossPercent > 0 || task.latestMs >= 0 || preferIncomingStats {
                    prev.lossPercent = task.lossPercent
                }
                if !task.history.isEmpty {
                    prev.history = task.history
                }
                byID[task.id] = prev
            } else {
                byID[task.id] = task
            }
        }
        return byID.values.sorted { lhs, rhs in
            if (lhs.latestMs >= 0) != (rhs.latestMs >= 0) {
                return lhs.latestMs >= 0
            }
            return lhs.id < rhs.id
        }
    }

    public static func mergeSamples(
        historical: [MetricSample],
        live: [MetricSample],
        maxCount: Int = realtimeHistoryLimit
    ) -> [MetricSample] {
        guard maxCount > 0 else { return [] }
        let combined = (historical + live).sorted { $0.timestamp < $1.timestamp }
        guard !combined.isEmpty else { return [] }

        var deduped: [MetricSample] = []
        deduped.reserveCapacity(min(combined.count, maxCount))
        for sample in combined {
            if let last = deduped.last, last.timestamp == sample.timestamp {
                deduped[deduped.count - 1] = sample
            } else {
                deduped.append(sample)
            }
        }
        return Array(deduped.suffix(maxCount))
    }

    private func mergeIncomingNodes(_ incoming: [ServerNode], into panelID: UUID) -> [ServerNode] {
        let existingByID = Dictionary(uniqueKeysWithValues: (nodesByPanel[panelID] ?? []).map { ($0.id, $0) })
        let activeWeightOverrides = pendingWeightOverrides[panelID]
        return incoming.map { newNode in
            var merged = newNode
            if let overrideWeight = activeWeightOverrides?[merged.remoteID] {
                merged.weight = overrideWeight
            }
            guard let prev = existingByID[newNode.id] else { return merged }

            // Pure timestamp-deduplicated FIFO append for live metric histories
            if merged.cpuHistory.isEmpty {
                var arr = prev.cpuHistory
                let ts = merged.metrics.updatedAt
                if arr.last.map({ ts > $0.timestamp }) ?? true {
                    arr.append(MetricSample(timestamp: ts, value: merged.metrics.cpuPercent))
                }
                merged.cpuHistory = Array(arr.suffix(Self.realtimeHistoryLimit))
            } else {
                merged.cpuHistory = Self.mergeSamples(historical: prev.cpuHistory, live: merged.cpuHistory, maxCount: Self.realtimeHistoryLimit)
            }

            if merged.ramHistory.isEmpty {
                var arr = prev.ramHistory
                let ts = merged.metrics.updatedAt
                if arr.last.map({ ts > $0.timestamp }) ?? true {
                    arr.append(MetricSample(timestamp: ts, value: merged.metrics.ramPercent, secondaryValue: merged.metrics.swapPercent))
                }
                merged.ramHistory = Array(arr.suffix(Self.realtimeHistoryLimit))
            } else {
                merged.ramHistory = Self.mergeSamples(historical: prev.ramHistory, live: merged.ramHistory, maxCount: Self.realtimeHistoryLimit)
            }

            if merged.netHistory.isEmpty {
                var arr = prev.netHistory
                let ts = merged.metrics.updatedAt
                if arr.last.map({ ts > $0.timestamp }) ?? true {
                    arr.append(MetricSample(timestamp: ts, value: Double(merged.metrics.netDownBps), secondaryValue: Double(merged.metrics.netUpBps)))
                }
                merged.netHistory = Array(arr.suffix(Self.realtimeHistoryLimit))
            } else {
                merged.netHistory = Self.mergeSamples(historical: prev.netHistory, live: merged.netHistory, maxCount: Self.realtimeHistoryLimit)
            }

            if merged.connHistory.isEmpty {
                var arr = prev.connHistory
                let ts = merged.metrics.updatedAt
                if arr.last.map({ ts > $0.timestamp }) ?? true {
                    arr.append(MetricSample(timestamp: ts, value: Double(merged.metrics.tcpConnections), secondaryValue: Double(merged.metrics.udpConnections), tertiaryValue: Double(merged.metrics.processCount)))
                }
                merged.connHistory = Array(arr.suffix(Self.realtimeHistoryLimit))
            } else {
                merged.connHistory = Self.mergeSamples(historical: prev.connHistory, live: merged.connHistory, maxCount: Self.realtimeHistoryLimit)
            }

            // Preserve ping task history & latency if incoming snapshot lacks it
            if merged.pingTasks.isEmpty && !prev.pingTasks.isEmpty {
                merged.pingTasks = prev.pingTasks
            } else if !merged.pingTasks.isEmpty && !prev.pingTasks.isEmpty {
                merged.pingTasks = Self.mergePingTaskLists(existing: prev.pingTasks, incoming: merged.pingTasks)
            }
            if merged.metrics.latencyMs == nil {
                merged.metrics.latencyMs = prev.metrics.latencyMs
                    ?? merged.pingTasks.first(where: { $0.latestMs >= 0 })?.latestMs
            }

            return merged
        }
    }

    // MARK: - Panel Lifecycle & Shared Streams

    public func startAllStreams() {
        for panel in visiblePanels {
            startStream(for: panel)
        }
    }

    public func reconnectAllStreams() {
        let visibleIDs = Set(visiblePanels.map(\.id))
        for (panelID, task) in streamTasks where !visibleIDs.contains(panelID) {
            activeStreamTokens.removeValue(forKey: panelID)
            task.cancel()
            streamTasks.removeValue(forKey: panelID)
        }
        for panel in visiblePanels {
            startStream(for: panel)
        }
    }

    public func ensureStreamRunning(for panelID: UUID) {
        guard let panel = panels.first(where: { $0.id == panelID && $0.isEnabled }) else { return }
        if connectionStates[panelID]?.isCloudflareChallenge == true {
            return
        }
        if streamTasks[panelID] == nil || connectionStates[panelID]?.isExpiredOrFailed == true {
            startStream(for: panel)
        }
    }

    public func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            lastBackgroundedAt = Date()
        case .active:
            let backgroundDuration = lastBackgroundedAt.map { Date().timeIntervalSince($0) }
            lastBackgroundedAt = nil
            if let backgroundDuration, backgroundDuration > 12 {
                for panel in visiblePanels where connectionStates[panel.id]?.isCloudflareChallenge != true {
                    startStream(for: panel)
                }
            } else {
                for panel in visiblePanels
                where (streamTasks[panel.id] == nil || connectionStates[panel.id] != .connected)
                    && connectionStates[panel.id]?.isCloudflareChallenge != true {
                    startStream(for: panel)
                }
            }
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    public func restartStream(for panelID: UUID) {
        activeStreamTokens.removeValue(forKey: panelID)
        streamTasks[panelID]?.cancel()
        streamTasks.removeValue(forKey: panelID)
        if let panel = panels.first(where: { $0.id == panelID && $0.isEnabled }) {
            startStream(for: panel)
        }
    }

    public func refreshAllNow() async {
        for panel in visiblePanels {
            await refreshPanel(panel)
        }
    }

    private func needsInitialAuthentication(for panel: PanelConfig, secrets: PanelSecrets?) -> Bool {
        guard panel.authMode == .credentials || panel.authMode == .githubOrEmergency else {
            return false
        }
        if !(secrets?.sessionCookie ?? "").isEmpty {
            return false
        }
        switch panel.type {
        case .nezhaV1, .beszel, .cfMonitor:
            return (secrets?.apiKey ?? "").isEmpty
        default:
            return true
        }
    }

    public func refreshPanel(_ panel: PanelConfig) async {
        let panelAdapter = adapter(for: panel)
        var secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            if needsInitialAuthentication(for: panel, secrets: secrets) {
                do {
                    if let refreshed = try await panelAdapter.authenticate(secrets: secrets) {
                        secrets = refreshed
                        try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
                    }
                } catch let err as PanelAdapterError {
                    if case .cloudflareChallenge = err {
                        throw err
                    }
                } catch {
                    // Let fetchNodes attempt or surface error
                }
            }
            let nodes = try await panelAdapter.fetchNodes(secrets: secrets)
            nodesByPanel[panel.id] = mergeIncomingNodes(nodes, into: panel.id)
            initialTelemetryPanelIDs.insert(panel.id)
            connectionStates[panel.id] = .connected
            publishWidgetSnapshots(force: true)
            scheduleExpiryNotificationsIfNeeded()
        } catch let err as PanelAdapterError {
            switch err {
            case .cloudflareChallenge(let challengeURL, let msg):
                connectionStates[panel.id] = .cloudflareChallenge(challengeURL, msg)
            case .sessionExpired(let msg), .authenticationRequired(let msg):
                connectionStates[panel.id] = .expired(msg)
            default:
                connectionStates[panel.id] = .failed(err.localizedDescription)
            }
        } catch {
            connectionStates[panel.id] = .failed(error.localizedDescription)
        }
    }

    private func startStream(for panel: PanelConfig) {
        let streamToken = UUID()
        activeStreamTokens[panel.id] = streamToken
        streamTasks[panel.id]?.cancel()
        let panelAdapter = adapter(for: panel)
        let task = Task { [weak self] in
            guard let self else { return }
            var secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
            // Skip redundant login when sessionCookie or JWT apiKey is already present (401/403 recovery re-authenticates on demand)
            let needsInitialAuth = needsInitialAuthentication(for: panel, secrets: secrets)
            if needsInitialAuth {
                do {
                    if let refreshed = try await panelAdapter.authenticate(secrets: secrets) {
                        secrets = refreshed
                        try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
                    }
                } catch let err as PanelAdapterError {
                    switch err {
                    case .cloudflareChallenge(let challengeURL, let msg):
                        if self.activeStreamTokens[panel.id] == streamToken {
                            self.connectionStates[panel.id] = .cloudflareChallenge(challengeURL, msg)
                        }
                        return
                    case .sessionExpired(let msg), .authenticationRequired(let msg):
                        if self.activeStreamTokens[panel.id] == streamToken {
                            self.connectionStates[panel.id] = .expired(msg)
                        }
                        return
                    default:
                        break
                    }
                } catch {
                    // Transient error during initial auth — let stream loop retry with backoff
                }
            }
            guard !Task.isCancelled, self.activeStreamTokens[panel.id] == streamToken else { return }
            await panelAdapter.streamRealtimeUpdates(
                secrets: secrets,
                onUpdate: { [weak self] nodes in
                    Task { @MainActor in
                        guard let self, self.activeStreamTokens[panel.id] == streamToken else { return }
                        self.nodesByPanel[panel.id] = self.mergeIncomingNodes(nodes, into: panel.id)
                        self.initialTelemetryPanelIDs.insert(panel.id)
                        self.publishWidgetSnapshots()
                        self.scheduleExpiryNotificationsIfNeeded()
                    }
                },
                onStateChange: { [weak self] state in
                    Task { @MainActor in
                        guard let self, self.activeStreamTokens[panel.id] == streamToken else { return }
                        self.connectionStates[panel.id] = state
                    }
                }
            )
        }
        streamTasks[panel.id] = task
    }

    private func scheduleExpiryNotificationsIfNeeded() {
        guard appearance.enableExpiryReminders else { return }
        let nodesSnapshot = allNodes
        let signature = ExpiryScheduleSignature(
            nodes: nodesSnapshot.map {
                ExpiryScheduleSignature.NodeExpiry(
                    id: $0.id,
                    expiredAt: $0.billing.expiredAt,
                    autoRenewal: $0.billing.autoRenewal,
                    billingCycleDays: $0.billing.billingCycleDays
                )
            },
            daysBefore: appearance.expiryReminderDaysBefore,
            reminderDays: appearance.expiryReminderDays,
            timeMinutes: appearance.expiryReminderTimeMinutes
        )
        guard signature != lastExpirySignature else { return }
        lastExpirySignature = signature
        let daysBefore = appearance.expiryReminderDaysBefore
        Task {
            await NotificationService.shared.scheduleExpiryNotifications(
                for: nodesSnapshot,
                daysBefore: daysBefore
            )
        }
    }

    public func applyCloudflareClearance(_ result: CloudflareClearanceResult, for panelID: UUID) async {
        PanelCookieJarRegistry.shared.storeCloudflareClearance(
            cookies: result.cookies,
            userAgent: result.userAgent,
            for: panelID
        )
        var secrets = await KeychainStore.shared.loadSecrets(for: panelID) ?? PanelSecrets()
        if !result.cookieHeader.isEmpty {
            secrets.cfCookies = result.cookieHeader
        }
        if let ua = result.userAgent, !ua.isEmpty {
            secrets.cfUserAgent = ua
        }
        try? await KeychainStore.shared.saveSecrets(secrets, for: panelID)
        connectionStates[panelID] = .connecting
        restartStream(for: panelID)
    }

    // MARK: - Panel CRUD

    public func addOrUpdatePanel(_ panel: PanelConfig, secrets: PanelSecrets?) async {
        let existingHost = panels.first(where: { $0.id == panel.id })
            .flatMap { URL(string: $0.normalizedBaseURL)?.host?.lowercased() }
        let newHost = URL(string: panel.normalizedBaseURL)?.host?.lowercased()
        let preserveCF = (existingHost == nil || existingHost == newHost) || (secrets?.cfCookies?.isEmpty == false)
        PanelCookieJarRegistry.shared.reset(for: panel.id, preservingCloudflare: preserveCF)
        if let ua = secrets?.cfUserAgent, !ua.isEmpty {
            PanelCookieJarRegistry.shared.storeCloudflareClearance(cookies: [], userAgent: ua, for: panel.id)
        }
        invalidateAdapter(for: panel.id)
        if let secrets {
            try? await KeychainStore.shared.saveSecrets(secrets, for: panel.id)
        }
        if let idx = panels.firstIndex(where: { $0.id == panel.id }) {
            panels[idx] = panel
        } else {
            panels.append(panel)
        }
        saveToDisk()
        restartStream(for: panel.id)
    }

    public func deletePanel(_ panelID: UUID) {
        activeStreamTokens.removeValue(forKey: panelID)
        pendingWeightOverrides.removeValue(forKey: panelID)
        streamTasks[panelID]?.cancel()
        streamTasks.removeValue(forKey: panelID)
        invalidateAdapter(for: panelID)
        PanelCookieJarRegistry.shared.reset(for: panelID)
        panels.removeAll { $0.id == panelID }
        nodesByPanel.removeValue(forKey: panelID)
        connectionStates.removeValue(forKey: panelID)
        initialTelemetryPanelIDs.remove(panelID)
        customNodeOrder.removeAll { $0.hasPrefix("\(panelID.uuidString):") }
        historyCache = historyCache.filter { !$0.key.hasPrefix("\(panelID.uuidString):") }
        if selectedPanelID == panelID { selectedPanelID = nil }
        Task { await KeychainStore.shared.deleteSecrets(for: panelID) }
        saveToDisk()
        publishWidgetSnapshots(force: true)
        scheduleExpiryNotificationsIfNeeded()
    }

    public func resolveHostKeyChallenge(accepted: Bool) {
        guard let challenge = pendingHostKeyChallenge else { return }
        pendingHostKeyChallenge = nil
        HostKeyTrustCoordinator.shared.resolveChallenge(
            id: challenge.id,
            accepted: accepted,
            panelID: challenge.panelID,
            fingerprint: challenge.newFingerprintSHA256
        )
        if accepted, let idx = panels.firstIndex(where: { $0.id == challenge.panelID }) {
            panels[idx].sshMetadata?.trustedFingerprintSHA256 = challenge.newFingerprintSHA256
            saveToDisk()
        }
    }

    // MARK: - Terminal Session Management

    public func openOrFocusTerminal(for node: ServerNode, cols: Int = 80, rows: Int = 24) async throws -> TerminalSessionContainer {
        terminalSessions.removeAll {
            guard $0.node.id == node.id else { return false }
            switch $0.state {
            case .closed, .failed: return true
            default: return false
            }
        }
        if let existing = terminalSessions.first(where: { $0.node.id == node.id }) {
            activeTerminalSessionID = existing.id
            if case .suspended(let rid) = existing.state {
                try? await existing.transport.connect(cols: cols, rows: rows)
                _ = rid
            }
            updateLiveActivity()
            return existing
        }

        guard let panel = panels.first(where: { $0.id == node.panelId }) else {
            throw PanelAdapterError.invalidURL
        }
        let panelAdapter = adapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        let transport = try await panelAdapter.createTerminalSession(node: node, reattachID: nil, secrets: secrets)
        let container = TerminalSessionContainer(node: node, panel: panel, transport: transport)
        terminalSessions.append(container)
        activeTerminalSessionID = container.id
        do {
            try await transport.connect(cols: cols, rows: rows)
            updateLiveActivity()
            return container
        } catch {
            terminalSessions.removeAll { $0.id == container.id }
            if activeTerminalSessionID == container.id {
                activeTerminalSessionID = terminalSessions.first?.id
            }
            updateLiveActivity()
            await transport.disconnect()
            throw error
        }
    }

    public func suspendTerminal(id: String) async {
        guard let session = terminalSessions.first(where: { $0.id == id }) else { return }
        await session.transport.suspend()
        isFloatingTerminalPresented = false
        updateLiveActivity()
    }

    public func closeTerminal(id: String) async {
        guard let idx = terminalSessions.firstIndex(where: { $0.id == id }) else { return }
        let session = terminalSessions[idx]
        terminalSessions.remove(at: idx)
        if activeTerminalSessionID == id {
            activeTerminalSessionID = terminalSessions.first?.id
        }
        updateLiveActivity()
        await session.transport.disconnect()
    }

    private func updateLiveActivity() {
        if let active = terminalSessions.first(where: { $0.id == activeTerminalSessionID }) ?? terminalSessions.first {
            TerminalLiveActivityManager.shared.startOrUpdate(
                nodeName: active.node.name,
                panelName: active.panel.name,
                statusText: active.state.label,
                count: terminalSessions.count
            )
        } else {
            TerminalLiveActivityManager.shared.endAll()
        }
    }

    // MARK: - Inbox & Sync

    public func appendInboxMessage(title: String, body: String, source: String, nodeID: String? = nil, notify: Bool = true) {
        let msg = InboxNotification(title: title, body: body, source: source, nodeID: nodeID)
        inbox.insert(msg, at: 0)
        saveToDisk()
        if notify {
            Task { await NotificationService.shared.sendLocalNotification(title: title, body: body) }
        }
    }

    public func buildSyncPayload() async -> SyncSnapshotPayload {
        var secretsMap: [String: PanelSecrets] = [:]
        if appearance.includeCredentialsInSync {
            for p in panels {
                if let sec = await KeychainStore.shared.loadSecrets(for: p.id) {
                    secretsMap[p.id.uuidString] = sec
                }
            }
        }
        return SyncSnapshotPayload(
            exportedAt: Date(),
            appVersion: "1.2.4",
            panels: panels,
            appearance: appearance,
            snippets: snippets,
            secretsByPanelID: appearance.includeCredentialsInSync ? secretsMap : nil
        )
    }

    public func applySyncPayload(_ payload: SyncSnapshotPayload) async {
        self.panels = payload.panels
        self.appearance = payload.appearance
        self.snippets = payload.snippets
        invalidateAllAdapters()
        syncNetworkSettings()
        if let map = payload.secretsByPanelID {
            for (idStr, sec) in map {
                if let uuid = UUID(uuidString: idStr) {
                    try? await KeychainStore.shared.saveSecrets(sec, for: uuid)
                }
            }
        }
        saveToDisk()
        startAllStreams()
    }

    public func toggleVnStat(for nodeID: String) {
        if appearance.vnstatEnabledNodeIDs.contains(nodeID) {
            appearance.vnstatEnabledNodeIDs.remove(nodeID)
        } else {
            appearance.vnstatEnabledNodeIDs.insert(nodeID)
        }
        saveToDisk()
    }

    public func setVnStatEnabled(_ enabled: Bool, for nodeID: String) {
        if enabled {
            appearance.vnstatEnabledNodeIDs.insert(nodeID)
        } else {
            appearance.vnstatEnabledNodeIDs.remove(nodeID)
        }
        saveToDisk()
    }

    public func vnStatEnabledCount(for panelID: UUID) -> Int {
        let nodeIDs = Set((nodesByPanel[panelID] ?? []).map(\.id))
        return appearance.vnstatEnabledNodeIDs.filter { nodeIDs.contains($0) }.count
    }

    public func performManualSync() async -> String {
        let payload = await buildSyncPayload()
        var syncedDestinations: [String] = []
        var errors: [String] = []

        if appearance.enableiCloudSync {
            if await iCloudSyncService.shared.isAvailable() {
                do {
                    try await iCloudSyncService.shared.upload(payload: payload)
                    syncedDestinations.append("iCloud")
                } catch {
                    errors.append("iCloud: \(error.localizedDescription)")
                }
            } else {
                errors.append("iCloud 不可用")
            }
        }

        if appearance.enableWebDAVSync {
            let enabledTargets = webdavTargets.filter(\.isEnabled)
            for target in enabledTargets {
                let pwd = await KeychainStore.shared.loadWebDAVPassword(for: target.id) ?? ""
                do {
                    try await WebDAVSyncService.shared.upload(payload: payload, to: target, password: pwd)
                    if let idx = webdavTargets.firstIndex(where: { $0.id == target.id }) {
                        webdavTargets[idx].lastSyncedAt = Date()
                    }
                    syncedDestinations.append(target.name)
                } catch {
                    errors.append("\(target.name): \(error.localizedDescription)")
                }
            }
        }

        if !syncedDestinations.isEmpty {
            appearance.lastSyncedAt = Date()
            saveToDisk()
            if errors.isEmpty {
                return "已同步至：\(syncedDestinations.joined(separator: "、"))"
            }
            return "部分同步成功（\(syncedDestinations.joined(separator: "、"))），失败：\(errors.joined(separator: "；"))"
        }
        if !errors.isEmpty {
            return errors.joined(separator: "；")
        }
        return "请先开启 iCloud 或配置并启用 WebDAV 同步"
    }

    // MARK: - Widget Publishing

    public func publishWidgetSnapshots(force: Bool = false) {
        let now = Date()
        if !force && now.timeIntervalSince(lastWidgetPublishAt) < widgetPublishMinInterval {
            return
        }
        lastWidgetPublishAt = now
        let sortedForWidgets = Self.sortNodes(allNodes, option: sortOption, customOrder: customNodeOrder)
        let snapshots = sortedForWidgets.prefix(12).map { node in
            WidgetNodeSnapshot(
                id: node.id,
                panelId: node.panelId,
                panelName: node.panelName,
                panelType: node.panelType,
                name: node.name,
                region: node.region,
                os: node.os,
                isOnline: node.isOnline,
                cpuPercent: node.metrics.cpuPercent,
                ramPercent: node.metrics.ramPercent,
                diskPercent: node.metrics.diskPercent,
                netDownBps: node.metrics.netDownBps,
                netUpBps: node.metrics.netUpBps,
                latencyMs: node.metrics.latencyMs,
                uptimeSeconds: node.metrics.uptimeSeconds,
                updatedAt: node.metrics.updatedAt
            )
        }
        SharedContainer.saveWidgetNodes(snapshots)

        let pingLines = allNodes.flatMap { node in
            node.pingTasks.map { task in
                WidgetPingLineSnapshot(
                    id: "\(node.id):\(task.id)",
                    nodeName: node.name,
                    taskName: task.name,
                    target: task.target,
                    latestMs: task.latestMs,
                    avgMs: task.avgMs,
                    lossPercent: task.lossPercent,
                    updatedAt: node.metrics.updatedAt
                )
            }
        }
        SharedContainer.saveWidgetPingLines(Array(pingLines.prefix(12)))
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: - Persistence

    private struct DiskSnapshot: Codable {
        var panels: [PanelConfig]
        var appearance: AppearanceSettings
        var snippets: [TerminalSnippet]
        var inbox: [InboxNotification]
        var webdavTargets: [WebDAVSyncTarget]
        var sortOption: NodeSortOption?
        var customNodeOrder: [String]?
    }

    public func saveToDisk() {
        let snap = DiskSnapshot(
            panels: panels,
            appearance: appearance,
            snippets: snippets,
            inbox: inbox,
            webdavTargets: webdavTargets,
            sortOption: sortOption,
            customNodeOrder: customNodeOrder
        )
        if let data = try? JSONEncoder.prettyISO8601.encode(snap) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL),
              let snap = try? JSONDecoder.iso8601.decode(DiskSnapshot.self, from: data) else {
            return
        }
        self.panels = snap.panels
        self.appearance = snap.appearance
        self.snippets = snap.snippets.isEmpty ? TerminalSnippet.defaults : snap.snippets
        self.inbox = snap.inbox
        self.webdavTargets = snap.webdavTargets
        if let savedSort = snap.sortOption {
            self.sortOption = savedSort
        }
        self.customNodeOrder = snap.customNodeOrder ?? []
        syncNetworkSettings()
    }
}
