import Foundation

public final class SSHPanelAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig

    public init(panel: PanelConfig) {
        self.panel = panel
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        _ = try await fetchNodes(secrets: secrets)
        return secrets
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let meta = panel.sshMetadata ?? SSHHostMetadata()
        let baseNode = makeBaseNode(meta: meta)
        let cmd = meta.osKind == .windows ? RemoteProbes.windowsMetricsCommand : RemoteProbes.linuxMetricsCommand
        let output = try await SSHConnectionHelper.execute(panel: panel, secrets: secrets, command: cmd)
        if meta.osKind == .windows || output.contains("CPU_PCT=") {
            return [RemoteProbes.parseWindowsMetricsOutput(output, existing: baseNode)]
        }
        return [RemoteProbes.parseLinuxMetricsOutput(output, existing: baseNode)]
    }

    public func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        let cmd = node.osKind == .windows ? RemoteProbes.windowsMetricsCommand : RemoteProbes.linuxMetricsCommand
        let output = try await SSHConnectionHelper.execute(panel: panel, secrets: secrets, command: cmd)
        let parsed = (node.osKind == .windows || output.contains("CPU_PCT="))
            ? RemoteProbes.parseWindowsMetricsOutput(output, existing: node)
            : RemoteProbes.parseLinuxMetricsOutput(output, existing: node)
        return appendSamples(to: parsed, previous: node)
    }

    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        onStateChange(.connecting)
        var current: ServerNode?
        while !Task.isCancelled {
            do {
                if let existing = current {
                    let updated = try await fetchNodeDetail(node: existing, secrets: secrets)
                    current = updated
                    onStateChange(.connected)
                    onUpdate([updated])
                } else {
                    let list = try await fetchNodes(secrets: secrets)
                    current = list.first
                    onStateChange(.connected)
                    onUpdate(list)
                }
                try await Task.sleep(nanoseconds: 3_000_000_000)
            } catch let err as PanelAdapterError {
                switch err {
                case .authenticationRequired(let msg), .sessionExpired(let msg):
                    onStateChange(.expired(msg))
                    return
                default:
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    public func listFiles(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> [RemoteFileItem] {
        try await SSHConnectionHelper.listDirectory(panel: panel, secrets: secrets, path: path)
    }

    public func readFile(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> Data {
        try await SSHConnectionHelper.readFileStreaming(panel: panel, secrets: secrets, path: path)
    }

    public func writeFile(node: ServerNode, path: String, data: Data, secrets: PanelSecrets?) async throws {
        try await SSHConnectionHelper.writeFileStreaming(panel: panel, secrets: secrets, path: path, data: data)
    }

    public func createDirectory(node: ServerNode, path: String, secrets: PanelSecrets?) async throws {
        try await SSHConnectionHelper.createDirectory(panel: panel, secrets: secrets, path: path)
    }

    public func deletePath(node: ServerNode, path: String, isDirectory: Bool, secrets: PanelSecrets?) async throws {
        try await SSHConnectionHelper.deletePath(panel: panel, secrets: secrets, path: path, isDirectory: isDirectory)
    }

    public func movePath(node: ServerNode, from source: String, to destination: String, secrets: PanelSecrets?) async throws {
        try await SSHConnectionHelper.movePath(panel: panel, secrets: secrets, from: source, to: destination)
    }

    public func executeCommand(node: ServerNode, command: String, secrets: PanelSecrets?) async throws -> String {
        try await SSHConnectionHelper.execute(panel: panel, secrets: secrets, command: command)
    }

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        SSHTerminalSession(panel: panel, secrets: secrets)
    }

    private func makeBaseNode(meta: SSHHostMetadata) -> ServerNode {
        let billing = BillingAndPlanConfig(
            startDate: panel.createdAt,
            expiredAt: meta.expiredAt,
            autoRenewal: meta.autoRenewal,
            billingCycleDays: meta.renewalCycleDays,
            price: meta.price,
            currency: meta.currency,
            bandwidth: "",
            trafficLimitBytes: meta.monthlyTrafficQuotaBytes,
            trafficLimitType: .max,
            hasPublicIPv4: !meta.host.contains(":"),
            hasPublicIPv6: meta.host.contains(":"),
            networkRoutes: [],
            extraTags: meta.tags,
            publicRemarkRaw: "",
            adminRemark: "\(meta.username)@\(meta.host):\(meta.port)"
        )
        return ServerNode(
            id: "\(panel.id.uuidString):ssh",
            panelId: panel.id,
            panelType: .ssh,
            panelName: panel.name,
            remoteID: meta.host,
            name: panel.name,
            region: meta.region,
            group: meta.group,
            tags: meta.tags,
            weight: 0,
            isOnline: false,
            isHidden: false,
            cpuName: "SSH Host",
            cpuCores: 1,
            arch: "x86_64",
            os: meta.osKind == .windows ? "Windows" : "Linux",
            kernelVersion: "",
            virtualization: "",
            ipv4: meta.host.contains(":") ? "" : meta.host,
            ipv6: meta.host.contains(":") ? meta.host : "",
            version: "",
            osKind: meta.osKind,
            metrics: .empty,
            billing: billing,
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: .full
        )
    }

    private func appendSamples(to node: ServerNode, previous: ServerNode) -> ServerNode {
        var next = node
        let now = node.metrics.updatedAt
        next.cpuHistory = Array((previous.cpuHistory + [MetricSample(timestamp: now, value: next.metrics.cpuPercent)]).suffix(60))
        next.ramHistory = Array((previous.ramHistory + [MetricSample(timestamp: now, value: next.metrics.ramPercent, secondaryValue: next.metrics.swapPercent)]).suffix(60))
        next.netHistory = Array((previous.netHistory + [MetricSample(timestamp: now, value: Double(next.metrics.netDownBps), secondaryValue: Double(next.metrics.netUpBps))]).suffix(60))
        next.connHistory = Array((previous.connHistory + [MetricSample(timestamp: now, value: Double(next.metrics.tcpConnections), secondaryValue: Double(next.metrics.udpConnections), tertiaryValue: Double(next.metrics.processCount))]).suffix(60))
        return next
    }
}
