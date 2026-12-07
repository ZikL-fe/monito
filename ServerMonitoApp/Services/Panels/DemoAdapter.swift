import Foundation

/// Built-in rich demo adapter so all ServerMonito views (including Komari-style overview,
/// charts, Ping lines, vnStat, Docker, Processes, File Manager & Editor, Terminal, Billing)
/// work immediately on launch even before configuring a live server.
private final class DemoOrderStore: @unchecked Sendable {
    static let shared = DemoOrderStore()
    private let lock = NSLock()
    private var weightsByPanel: [UUID: [String: Int]] = [:]

    func update(panelID: UUID, weights: [String: Int]) {
        lock.lock()
        var current = weightsByPanel[panelID] ?? [:]
        for (remoteID, weight) in weights where !remoteID.isEmpty {
            current[remoteID] = weight
        }
        weightsByPanel[panelID] = current
        lock.unlock()
    }

    func weights(for panelID: UUID) -> [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return weightsByPanel[panelID] ?? [:]
    }
}

public final class DemoAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig

    public init(panel: PanelConfig) {
        self.panel = panel
    }

    public var supportsServerOrdering: Bool { true }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? { secrets }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        applyCustomWeights(to: Self.makeSampleNodes(panel: panel))
    }

    public func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws {
        DemoOrderStore.shared.update(panelID: panel.id, weights: weightsByRemoteID)
    }

    private func applyCustomWeights(to nodes: [ServerNode]) -> [ServerNode] {
        let snapshot = DemoOrderStore.shared.weights(for: panel.id)
        guard !snapshot.isEmpty else { return NodeOrderHelper.sortByWeight(nodes) }
        let updated = nodes.map { node -> ServerNode in
            var copy = node
            if let weight = snapshot[node.remoteID] {
                copy.weight = weight
            }
            return copy
        }
        return NodeOrderHelper.sortByWeight(updated)
    }

    public func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        // Real-time stream already ticks every 2.5s; do not inject extra random history points on 15s detail polls.
        node
    }

    public func fetchNodeHistory(node: ServerNode, range: MetricTimeRange, secrets: PanelSecrets?) async throws -> NodeHistorySnapshot? {
        guard let hours = range.hours else { return nil }

        let now = Date()
        let pointCount: Int
        switch range {
        case .realtime: return nil
        case .hours6: pointCount = 96
        case .hours12: pointCount = 120
        case .day1: pointCount = 144
        case .day30: pointCount = 180
        }

        let totalSeconds = Double(hours) * 3600.0
        let stepSeconds = max(60.0, floor(totalSeconds / Double(pointCount)))
        let endBucket = floor(now.timeIntervalSince1970 / stepSeconds) * stepSeconds
        let startBucket = endBucket - Double(pointCount - 1) * stepSeconds

        // Deterministic per-node phase offset
        let seed = node.remoteID.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        let phase = Double(abs(seed % 17)) * 0.37

        let baseCPU = max(3.0, min(65.0, node.metrics.cpuPercent > 0 ? node.metrics.cpuPercent : 12.0))
        let baseRAM = max(15.0, min(85.0, node.metrics.ramPercent > 0 ? node.metrics.ramPercent : 54.0))
        let baseSwap = max(0.0, min(60.0, node.metrics.swapPercent))
        let baseDown = max(12_000.0, Double(node.metrics.netDownBps))
        let baseUp = max(18_000.0, Double(node.metrics.netUpBps))
        let baseTCP = max(40.0, Double(node.metrics.tcpConnections))
        let baseUDP = max(4.0, Double(node.metrics.udpConnections))
        let baseProc = max(80.0, Double(node.metrics.processCount))
        let baseLoad = max(0.15, node.metrics.load1)

        var cpuHistory: [MetricSample] = []
        var ramHistory: [MetricSample] = []
        var netHistory: [MetricSample] = []
        var connHistory: [MetricSample] = []
        var loadHistory: [MetricSample] = []
        cpuHistory.reserveCapacity(pointCount)
        ramHistory.reserveCapacity(pointCount)
        netHistory.reserveCapacity(pointCount)
        connHistory.reserveCapacity(pointCount)
        loadHistory.reserveCapacity(pointCount)

        for i in 0..<pointCount {
            let ts = Date(timeIntervalSince1970: startBucket + Double(i) * stepSeconds)
            let progress = Double(i) / Double(max(1, pointCount - 1))
            let wave1 = sin(progress * .pi * 6.0 + phase)
            let wave2 = cos(progress * .pi * 14.0 + phase * 1.3)
            let burst = (i % 23 == 11) ? 1.8 : 1.0

            let cpu = min(98.0, max(1.0, baseCPU + wave1 * 6.5 + wave2 * 3.2 + (burst > 1.0 ? 11.0 : 0.0)))
            let ram = min(96.0, max(5.0, baseRAM + wave1 * 3.5 + progress * 2.0))
            let swap = min(90.0, max(0.0, baseSwap + wave1 * 1.2))
            let down = max(2_000.0, baseDown * (1.0 + 0.55 * (wave1 + 1.0)) * burst)
            let up = max(2_000.0, baseUp * (1.0 + 0.45 * (wave2 + 1.0)) * burst)
            let tcp = max(8.0, baseTCP + wave1 * 42.0 + wave2 * 18.0)
            let udp = max(1.0, baseUDP + wave2 * 4.0)
            let proc = max(40.0, baseProc + wave1 * 6.0)
            let l1 = max(0.05, baseLoad * (1.0 + 0.35 * wave1 + 0.15 * wave2))
            let l5 = max(0.05, baseLoad * (1.0 + 0.25 * wave1))
            let l15 = max(0.05, baseLoad * (1.0 + 0.15 * wave1))

            cpuHistory.append(MetricSample(timestamp: ts, value: cpu))
            ramHistory.append(MetricSample(timestamp: ts, value: ram, secondaryValue: swap))
            netHistory.append(MetricSample(timestamp: ts, value: down, secondaryValue: up))
            connHistory.append(MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: proc))
            loadHistory.append(MetricSample(timestamp: ts, value: l1, secondaryValue: l5, tertiaryValue: l15))
        }

        let baseTasks = node.pingTasks.isEmpty
            ? [
                PingTaskSummary(id: 1, name: "电信 CT", type: "icmp", target: "202.97.x.x", intervalSeconds: 60, latestMs: 146, avgMs: 148, minMs: 140, maxMs: 168, lossPercent: 0),
                PingTaskSummary(id: 2, name: "联通 CU", type: "tcp", target: "219.158.x.x:443", intervalSeconds: 60, latestMs: 132, avgMs: 135, minMs: 129, maxMs: 150, lossPercent: 0),
                PingTaskSummary(id: 3, name: "移动 CM", type: "icmp", target: "221.176.x.x", intervalSeconds: 60, latestMs: 164, avgMs: 171, minMs: 158, maxMs: 205, lossPercent: 0.5)
            ]
            : node.pingTasks

        let pingTasks: [PingTaskSummary] = baseTasks.enumerated().map { taskIdx, task in
            let baseLatency = Double(max(12, task.avgMs > 0 ? task.avgMs : (task.latestMs > 0 ? task.latestMs : 120)))
            var points: [PingPoint] = []
            points.reserveCapacity(pointCount)
            var validLatencies: [Int] = []
            var lossCount = 0

            for i in 0..<pointCount {
                let ts = Date(timeIntervalSince1970: startBucket + Double(i) * stepSeconds)
                let progress = Double(i) / Double(max(1, pointCount - 1))
                // Deterministic packet-loss gap on third task to exercise gap breaks
                if taskIdx == 2 && (i == pointCount / 3 || i == (pointCount * 2) / 3) {
                    points.append(PingPoint(time: ts, latencyMs: -1))
                    lossCount += 1
                    continue
                }
                let jitter = sin(progress * .pi * 8.0 + phase + Double(taskIdx) * 1.1) * 9.0
                    + cos(progress * .pi * 19.0 + Double(taskIdx)) * 4.5
                let peak = (i % 31 == (taskIdx * 7 + 5) % 31) ? 18.0 : 0.0
                let ms = max(4, Int(round(baseLatency + jitter + peak)))
                points.append(PingPoint(time: ts, latencyMs: ms))
                validLatencies.append(ms)
            }

            let sortedValid = validLatencies.sorted()
            let avg = validLatencies.isEmpty ? 0 : validLatencies.reduce(0, +) / validLatencies.count
            let minV = sortedValid.first ?? 0
            let maxV = sortedValid.last ?? 0
            let p50 = sortedValid.isEmpty ? nil : sortedValid[sortedValid.count / 2]
            let p99 = sortedValid.isEmpty ? nil : sortedValid[min(sortedValid.count - 1, Int(Double(sortedValid.count) * 0.99))]
            let lossPct = points.isEmpty ? 0 : Double(lossCount) / Double(points.count) * 100.0
            let latest = validLatencies.last ?? -1

            return PingTaskSummary(
                id: task.id,
                name: task.name,
                type: task.type,
                target: task.target,
                intervalSeconds: task.intervalSeconds,
                latestMs: latest,
                avgMs: avg,
                minMs: minV,
                maxMs: maxV,
                p50Ms: p50,
                p99Ms: p99,
                lossPercent: lossPct,
                history: points
            )
        }

        return NodeHistorySnapshot(
            range: range,
            fetchedAt: now,
            cpuHistory: cpuHistory,
            ramHistory: ramHistory,
            netHistory: netHistory,
            connHistory: connHistory,
            loadHistory: loadHistory,
            pingTasks: pingTasks
        )
    }

    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        onStateChange(.connected)
        var nodes = applyCustomWeights(to: Self.makeSampleNodes(panel: panel))
        onUpdate(nodes)
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if Task.isCancelled { return }
            let now = Date()
            let limit = KomariAdapter.realtimeHistoryLimit
            for idx in nodes.indices where nodes[idx].isOnline {
                nodes[idx].metrics.cpuPercent = max(1.5, min(92, nodes[idx].metrics.cpuPercent + Double.random(in: -2.8...3.1)))
                nodes[idx].metrics.netDownBps = max(800, nodes[idx].metrics.netDownBps + Int64.random(in: -9000...12000))
                nodes[idx].metrics.netUpBps = max(800, nodes[idx].metrics.netUpBps + Int64.random(in: -8000...10000))
                nodes[idx].metrics.tcpConnections = max(10, nodes[idx].metrics.tcpConnections + Int.random(in: -6...6))
                nodes[idx].metrics.updatedAt = now
                nodes[idx].cpuHistory = Array((nodes[idx].cpuHistory + [MetricSample(timestamp: now, value: nodes[idx].metrics.cpuPercent)]).suffix(limit))
                nodes[idx].ramHistory = Array((nodes[idx].ramHistory + [MetricSample(timestamp: now, value: nodes[idx].metrics.ramPercent, secondaryValue: nodes[idx].metrics.swapPercent)]).suffix(limit))
                nodes[idx].netHistory = Array((nodes[idx].netHistory + [MetricSample(timestamp: now, value: Double(nodes[idx].metrics.netDownBps), secondaryValue: Double(nodes[idx].metrics.netUpBps))]).suffix(limit))
                nodes[idx].connHistory = Array((nodes[idx].connHistory + [MetricSample(timestamp: now, value: Double(nodes[idx].metrics.tcpConnections), secondaryValue: Double(nodes[idx].metrics.udpConnections), tertiaryValue: Double(nodes[idx].metrics.processCount))]).suffix(limit))
            }
            nodes = applyCustomWeights(to: nodes)
            onUpdate(nodes)
        }
    }

    public func listFiles(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> [RemoteFileItem] {
        let p = RemotePathHelper.normalize(path)
        let date = Date().addingTimeInterval(-3600 * 24 * 5)
        if p == "/" {
            let dirs = ["boot", "dev", "etc", "home", "lost+found", "media", "mnt", "opt", "proc", "root", "run", "srv", "sys", "tmp", "usr", "var"]
            return dirs.map {
                RemoteFileItem(name: $0, path: "/\($0)", isDirectory: true, size: 4096, modifiedAt: date, permissions: "drwxr-xr-x")
            }
        }
        return [
            RemoteFileItem(name: "nginx", path: RemotePathHelper.join(p, "nginx"), isDirectory: true, size: 4096, modifiedAt: date, permissions: "drwxr-xr-x"),
            RemoteFileItem(name: "docker-compose.yml", path: RemotePathHelper.join(p, "docker-compose.yml"), isDirectory: false, size: 1240, modifiedAt: date, permissions: "-rw-r--r--"),
            RemoteFileItem(name: "config.json", path: RemotePathHelper.join(p, "config.json"), isDirectory: false, size: 842, modifiedAt: date, permissions: "-rw-r--r--")
        ]
    }

    public func readFile(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> Data {
        let sample = """
        # ServerMonito Demo Remote File: \(path)
        services:
          komari:
            image: ghcr.io/komari-monitor/komari:latest
            restart: unless-stopped
            ports:
              - "25774:25774"
        """
        return Data(sample.utf8)
    }

    public func writeFile(node: ServerNode, path: String, data: Data, secrets: PanelSecrets?) async throws {}
    public func createDirectory(node: ServerNode, path: String, secrets: PanelSecrets?) async throws {}
    public func deletePath(node: ServerNode, path: String, isDirectory: Bool, secrets: PanelSecrets?) async throws {}
    public func movePath(node: ServerNode, from source: String, to destination: String, secrets: PanelSecrets?) async throws {}

    public func fetchProcesses(node: ServerNode, secrets: PanelSecrets?) async throws -> [ProcessInfoItem] {
        [
            ProcessInfoItem(pid: 1, user: "root", name: "systemd", command: "/sbin/init", cpuPercent: 0.4, memoryPercent: 0.9, memoryBytes: 68_000_000),
            ProcessInfoItem(pid: 812, user: "root", name: "komari-agent", command: "/opt/komari/agent -e wss://panel.example.com", cpuPercent: 1.8, memoryPercent: 1.4, memoryBytes: 112_000_000),
            ProcessInfoItem(pid: 1244, user: "root", name: "dockerd", command: "/usr/bin/dockerd -H fd://", cpuPercent: 3.1, memoryPercent: 4.5, memoryBytes: 340_000_000),
            ProcessInfoItem(pid: 2048, user: "www-data", name: "nginx", command: "nginx: worker process", cpuPercent: 0.7, memoryPercent: 0.8, memoryBytes: 64_000_000)
        ]
    }

    public func fetchDockerOverview(node: ServerNode, secrets: PanelSecrets?) async throws -> DockerOverview {
        DockerOverview(
            daemonVersion: "27.3.1",
            containers: [
                DockerContainerInfo(id: "a83f10d2e11c", name: "komari-panel", image: "ghcr.io/komari-monitor/komari:latest", status: "Up 18 days", state: "running", ports: "0.0.0.0:25774->25774/tcp", cpuPercent: 1.2, memoryText: "92 MB", createdAt: "2026-10-08", composeProject: "monitor"),
                DockerContainerInfo(id: "c904b120e44a", name: "caddy-proxy", image: "caddy:2-alpine", status: "Up 18 days", state: "running", ports: "0.0.0.0:443->443/tcp", cpuPercent: 0.5, memoryText: "41 MB", createdAt: "2026-10-08", composeProject: "monitor")
            ],
            images: [
                DockerImageInfo(id: "sha256:9b1c2d", repository: "ghcr.io/komari-monitor/komari", tag: "latest", size: "58.4 MB", createdSince: "3 weeks ago"),
                DockerImageInfo(id: "sha256:41aa0e", repository: "caddy", tag: "2-alpine", size: "44.2 MB", createdSince: "1 month ago")
            ],
            volumes: [
                DockerVolumeInfo(name: "komari_data", driver: "local", mountpoint: "/var/lib/docker/volumes/komari_data/_data")
            ],
            networks: [
                DockerNetworkInfo(id: "net01", name: "monitor_default", driver: "bridge", scope: "local")
            ],
            composeProjects: [
                DockerComposeProject(name: "monitor", status: "running(2)", configFiles: "/opt/monitor/docker-compose.yml")
            ],
            isServiceRunning: true
        )
    }

    public func fetchVnStat(node: ServerNode, secrets: PanelSecrets?) async throws -> VnStatSummary {
        let daily = (1...10).map { d in
            VnStatTrafficBucket(
                label: String(format: "12/%02d", d),
                rxBytes: Int64.random(in: 2_000_000_000...14_000_000_000),
                txBytes: Int64.random(in: 3_000_000_000...18_000_000_000)
            )
        }
        let monthly = [
            VnStatTrafficBucket(label: "2026-10", rxBytes: 120_000_000_000, txBytes: 210_000_000_000),
            VnStatTrafficBucket(label: "2026-11", rxBytes: 145_000_000_000, txBytes: 268_000_000_000),
            VnStatTrafficBucket(label: "2026-12", rxBytes: 45_000_000_000, txBytes: 181_000_000_000)
        ]
        return VnStatSummary(
            interfaceName: "eth0",
            isInstalled: true,
            currentMonthRxBytes: 45_000_000_000,
            currentMonthTxBytes: 181_000_000_000,
            daily: daily,
            monthly: monthly,
            monthlyQuotaBytes: 1_099_511_627_776
        )
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {}

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        DemoTerminalSession(nodeName: node.name)
    }

    // MARK: - Sample Nodes

    static func makeSampleNodes(panel: PanelConfig) -> [ServerNode] {
        let now = Date()
        let cpuSchedule: [Double] = [6.2, 8.1, 14.3, 9.4, 7.5, 11.2, 18.0, 9.4]
        let netRxSchedule: [Double] = [12_000, 48_000, 146_000, 586_000, 32_000, 12_000]
        let netTxSchedule: [Double] = [39_000, 82_000, 293_000, 439_000, 64_000, 39_000]
        let cpuPoints: [MetricSample] = (0..<24).map { (idx: Int) -> MetricSample in
            let ts = now.addingTimeInterval(Double((idx - 24) * 5))
            return MetricSample(timestamp: ts, value: cpuSchedule[idx % 8])
        }
        let ramPoints: [MetricSample] = (0..<24).map { (idx: Int) -> MetricSample in
            let ts = now.addingTimeInterval(Double((idx - 24) * 5))
            return MetricSample(timestamp: ts, value: 68.5 + Double(idx % 3) * 0.3, secondaryValue: 18.5)
        }
        let netPoints: [MetricSample] = (0..<24).map { (idx: Int) -> MetricSample in
            let ts = now.addingTimeInterval(Double((idx - 24) * 5))
            return MetricSample(timestamp: ts, value: netRxSchedule[idx % 6], secondaryValue: netTxSchedule[idx % 6])
        }
        let connPoints: [MetricSample] = (0..<24).map { (idx: Int) -> MetricSample in
            let ts = now.addingTimeInterval(Double((idx - 24) * 5))
            let tcp = Double(830 + (idx % 7))
            let udp = Double(14 + (idx % 3))
            return MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: 211)
        }
        let pingHistory = (0..<20).map { idx in
            PingPoint(time: now.addingTimeInterval(Double((idx - 20) * 60)), latencyMs: 142 + (idx % 5) * 4)
        }
        let pingTasks = [
            PingTaskSummary(id: 1, name: "电信 CT", type: "icmp", target: "202.97.x.x", intervalSeconds: 60, latestMs: 146, avgMs: 148, minMs: 140, maxMs: 168, p50Ms: 146, p99Ms: 165, lossPercent: 0.0, history: pingHistory),
            PingTaskSummary(id: 2, name: "联通 CU", type: "tcp", target: "219.158.x.x:443", intervalSeconds: 60, latestMs: 132, avgMs: 135, minMs: 129, maxMs: 150, p50Ms: 134, p99Ms: 148, lossPercent: 0.0, history: pingHistory),
            PingTaskSummary(id: 3, name: "移动 CM", type: "icmp", target: "221.176.x.x", intervalSeconds: 60, latestMs: 164, avgMs: 171, minMs: 158, maxMs: 205, p50Ms: 167, p99Ms: 198, lossPercent: 0.5, history: pingHistory)
        ]

        let ovh = ServerNode(
            id: "\(panel.id.uuidString):ovh",
            panelId: panel.id,
            panelType: .komari,
            panelName: panel.name,
            remoteID: "demo-ovh",
            name: "OVH",
            region: "DE",
            group: "欧洲生产",
            tags: ["Debian", "Prod"],
            weight: 1,
            isOnline: true,
            isHidden: false,
            cpuName: "Intel Core Processor (Haswell, no TSX) 4 Virtual CPU",
            cpuCores: 4,
            arch: "x86_64",
            os: "Debian 13.5",
            kernelVersion: "6.12.0-amd64",
            virtualization: "kvm",
            ipv4: "51.75.x.x",
            ipv6: "2001:41d0::1",
            version: "1.2.4",
            osKind: .linux,
            metrics: NodeMetrics(
                cpuPercent: 9.4,
                ramUsedBytes: 5_620_000_000,
                ramTotalBytes: 8_160_000_000,
                swapUsedBytes: 1_580_000_000,
                swapTotalBytes: 8_589_934_592,
                diskUsedBytes: 36_500_000_000,
                diskTotalBytes: 79_456_894_976,
                netUpBps: 39_936,
                netDownBps: 12_288,
                totalUpBytes: 194_347_000_000,
                totalDownBytes: 48_318_000_000,
                load1: 1.22,
                load5: 0.69,
                load15: 0.59,
                tcpConnections: 834,
                udpConnections: 15,
                processCount: 211,
                uptimeSeconds: 37 * 86_400 + 7 * 3600,
                temperatureCelsius: 46.5,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: 146,
                updatedAt: now
            ),
            billing: BillingAndPlanConfig(
                startDate: now.addingTimeInterval(-86_400 * 60),
                expiredAt: now.addingTimeInterval(86_400 * 48),
                autoRenewal: true,
                billingCycleDays: 30,
                price: 18.79,
                currency: "USD",
                bandwidth: "1Gbps",
                trafficLimitBytes: 1_099_511_627_776,
                trafficLimitType: .max,
                hasPublicIPv4: true,
                hasPublicIPv6: true,
                networkRoutes: ["CN2", "AS4837"],
                extraTags: ["Debian", "OVH"],
                publicRemarkRaw: #"{"bandwidth":"1Gbps","traffic":"1TB/Month","route":"AS4837"}"#
            ),
            cpuHistory: cpuPoints,
            ramHistory: ramPoints,
            netHistory: netPoints,
            connHistory: connPoints,
            pingTasks: pingTasks,
            capabilities: .full
        )

        let bwg = ServerNode(
            id: "\(panel.id.uuidString):bwg",
            panelId: panel.id,
            panelType: .komari,
            panelName: panel.name,
            remoteID: "demo-bwg",
            name: "BWG",
            region: "US",
            group: "北美线路",
            tags: ["CN2 GIA"],
            weight: 2,
            isOnline: true,
            isHidden: false,
            cpuName: "AMD EPYC 7763 2-Core Processor",
            cpuCores: 2,
            arch: "x86_64",
            os: "Ubuntu 24.04 LTS",
            kernelVersion: "6.8.0",
            virtualization: "kvm",
            ipv4: "172.93.x.x",
            ipv6: "",
            version: "1.2.4",
            osKind: .linux,
            metrics: NodeMetrics(
                cpuPercent: 3.1,
                ramUsedBytes: 980_000_000,
                ramTotalBytes: 2_147_483_648,
                swapUsedBytes: 120_000_000,
                swapTotalBytes: 1_073_741_824,
                diskUsedBytes: 11_200_000_000,
                diskTotalBytes: 42_949_672_960,
                netUpBps: 18_432,
                netDownBps: 6_144,
                totalUpBytes: 88_000_000_000,
                totalDownBytes: 34_000_000_000,
                load1: 0.18,
                load5: 0.22,
                load15: 0.19,
                tcpConnections: 192,
                udpConnections: 8,
                processCount: 118,
                uptimeSeconds: 112 * 86_400 + 4 * 3600,
                temperatureCelsius: 41.0,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: 132,
                updatedAt: now
            ),
            billing: BillingAndPlanConfig(
                startDate: now.addingTimeInterval(-86_400 * 120),
                expiredAt: now.addingTimeInterval(86_400 * 195),
                autoRenewal: true,
                billingCycleDays: 365,
                price: 49.90,
                currency: "USD",
                bandwidth: "2.5Gbps",
                trafficLimitBytes: 1_099_511_627_776,
                trafficLimitType: .sum,
                hasPublicIPv4: true,
                hasPublicIPv6: false,
                networkRoutes: ["CN2 GIA"],
                extraTags: ["CN2 GIA"],
                publicRemarkRaw: #"{"bandwidth":"2.5Gbps","traffic":"1TB/Month","route":"CN2 GIA"}"#
            ),
            cpuHistory: cpuPoints,
            ramHistory: ramPoints,
            netHistory: netPoints,
            connHistory: connPoints,
            pingTasks: pingTasks,
            capabilities: .full
        )

        let hk = ServerNode(
            id: "\(panel.id.uuidString):hk",
            panelId: panel.id,
            panelType: .komari,
            panelName: panel.name,
            remoteID: "demo-hk",
            name: "HK-BGP",
            region: "HK",
            group: "亚太节点",
            tags: ["BGP"],
            weight: 3,
            isOnline: true,
            isHidden: false,
            cpuName: "Intel Xeon Platinum 8358",
            cpuCores: 2,
            arch: "x86_64",
            os: "Debian 12.8",
            kernelVersion: "6.1.0",
            virtualization: "kvm",
            ipv4: "103.88.x.x",
            ipv6: "",
            version: "1.2.4",
            osKind: .linux,
            metrics: NodeMetrics(
                cpuPercent: 21.8,
                ramUsedBytes: 1_520_000_000,
                ramTotalBytes: 2_147_483_648,
                swapUsedBytes: 0,
                swapTotalBytes: 536_870_912,
                diskUsedBytes: 18_400_000_000,
                diskTotalBytes: 32_212_254_720,
                netUpBps: 124_000,
                netDownBps: 98_500,
                totalUpBytes: 312_000_000_000,
                totalDownBytes: 280_000_000_000,
                load1: 0.74,
                load5: 0.61,
                load15: 0.55,
                tcpConnections: 410,
                udpConnections: 24,
                processCount: 132,
                uptimeSeconds: 19 * 86_400 + 14 * 3600,
                temperatureCelsius: 49.2,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: 36,
                updatedAt: now
            ),
            billing: BillingAndPlanConfig(
                startDate: now.addingTimeInterval(-86_400 * 25),
                expiredAt: now.addingTimeInterval(86_400 * 5),
                autoRenewal: false,
                billingCycleDays: 30,
                price: 38.0,
                currency: "CNY",
                bandwidth: "500Mbps",
                trafficLimitBytes: 536_870_912_000,
                trafficLimitType: .max,
                hasPublicIPv4: true,
                hasPublicIPv6: false,
                networkRoutes: ["CMI", "CTG"],
                extraTags: ["HK", "BGP"]
            ),
            cpuHistory: cpuPoints,
            ramHistory: ramPoints,
            netHistory: netPoints,
            connHistory: connPoints,
            pingTasks: pingTasks,
            capabilities: .full
        )

        return [ovh, bwg, hk]
    }
}

public final class DemoTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public let sessionID = UUID().uuidString
    public var onOutput: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private let nodeName: String
    private var lineBuffer = ""

    init(nodeName: String) {
        self.nodeName = nodeName
    }

    public func connect(cols: Int, rows: Int) async throws {
        onStateChange?(.connecting)
        try? await Task.sleep(nanoseconds: 250_000_000)
        onStateChange?(.connected(reattachID: sessionID))
        emit("ServerMonito Demo Terminal (\(nodeName))\r\nroot@\(nodeName):~# ")
    }

    public func sendInput(_ data: Data) async throws {
        let text = String(data: data, encoding: .utf8) ?? ""
        for ch in text {
            if ch == "\r" || ch == "\n" {
                let cmd = lineBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
                lineBuffer = ""
                emit("\r\n")
                handleDemoCommand(cmd)
                emit("root@\(nodeName):~# ")
            } else if ch == "\u{7F}" {
                if !lineBuffer.isEmpty {
                    lineBuffer.removeLast()
                    emit("\u{08} \u{08}")
                }
            } else {
                lineBuffer.append(ch)
                emit(String(ch))
            }
        }
    }

    private func handleDemoCommand(_ cmd: String) {
        switch cmd {
        case "": break
        case "uname -a":
            emit("Linux \(nodeName) 6.12.0-amd64 #1 SMP PREEMPT_DYNAMIC Debian 13.5 x86_64 GNU/Linux\r\n")
        case "uptime":
            emit(" 11:42:08 up 37 days,  7:15,  1 user,  load average: 1.22, 0.69, 0.59\r\n")
        case "clear":
            emit("\u{1B}[2J\u{1B}[H")
        default:
            emit("[Demo] executed: \(cmd)\r\n")
        }
    }

    private func emit(_ text: String) {
        if let data = text.data(using: .utf8) {
            onOutput?(data)
        }
    }

    public func resize(cols: Int, rows: Int) async throws {}
    public func suspend() async { onStateChange?(.suspended(reattachID: sessionID)) }
    public func disconnect() async { onStateChange?(.closed(reason: "已断开")) }
}
