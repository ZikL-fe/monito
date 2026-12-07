import XCTest
@testable import ServerMonito

final class ServerMonitoTests: XCTestCase {
    static func makeNode(
        id: String = "node-1",
        panelID: UUID,
        name: String,
        weight: Int = 0,
        metrics: NodeMetrics = .empty,
        cpuHistory: [MetricSample] = [],
        netHistory: [MetricSample] = [],
        pingTasks: [PingTaskSummary] = []
    ) -> ServerNode {
        ServerNode(
            id: id,
            panelId: panelID,
            panelType: .komari,
            panelName: "Test",
            remoteID: id,
            name: name,
            region: "JP",
            group: "",
            tags: [],
            weight: weight,
            isOnline: true,
            isHidden: false,
            cpuName: "",
            cpuCores: 1,
            arch: "x86_64",
            os: "Linux",
            kernelVersion: "",
            virtualization: "",
            ipv4: "",
            ipv6: "",
            version: "",
            osKind: .linux,
            metrics: metrics,
            billing: BillingAndPlanConfig(),
            cpuHistory: cpuHistory,
            ramHistory: [],
            netHistory: netHistory,
            connHistory: [],
            pingTasks: pingTasks,
            capabilities: .full
        )
    }

    func testFormattersAndFlags() {
        XCTAssertEqual(Formatters.bytes(512), "512 B")
        XCTAssertEqual(Formatters.bytes(1024 * 1024 * 2), "2.0 MB")
        XCTAssertEqual(Formatters.speed(39_936), "39.0 KB/s")
        XCTAssertEqual(Formatters.uptime(37 * 86_400 + 7 * 3600), "37d 7h")
        XCTAssertEqual(Formatters.flagEmoji(for: "DE"), "🇩🇪")
        XCTAssertEqual(Formatters.flagEmoji(for: "hk"), "🇭🇰")
    }

    func testRemotePathHelpers() {
        XCTAssertEqual(RemotePathHelper.normalize("//etc///nginx/"), "/etc/nginx")
        XCTAssertEqual(RemotePathHelper.parent(of: "/etc/nginx"), "/etc")
        XCTAssertEqual(RemotePathHelper.parent(of: "/"), "/")
        XCTAssertEqual(RemotePathHelper.join("/", "var"), "/var")
        XCTAssertEqual(RemotePathHelper.join("/etc", "nginx.conf"), "/etc/nginx.conf")

        let renamed = RemotePathHelper.renamedPath(
            for: "/etc/nginx.conf",
            existingNames: ["nginx.conf", "nginx (1).conf"]
        )
        XCTAssertEqual(renamed, "/etc/nginx (2).conf")
    }

    func testBillingAutoRenewalAndRemainingDays() {
        let now = Date()
        let pastExpiry = Calendar.current.date(byAdding: .day, value: -10, to: now)!
        let billing = BillingAndPlanConfig(
            expiredAt: pastExpiry,
            autoRenewal: true,
            billingCycleDays: 30
        )
        let days = billing.remainingDays(from: now)
        XCTAssertNotNil(days)
        XCTAssertEqual(days, 20)
    }

    func testParseLinuxProcesses() {
        let output = """
          PID USER     %CPU %MEM   RSS STAT COMMAND ARGS
            1 root      0.4  0.9 68000 Ss   systemd /sbin/init
          812 root      1.8  1.4 112000 Ssl komari-agent /opt/komari/agent -e wss://example.com
        """
        let list = RemoteProbes.parseLinuxProcesses(output)
        XCTAssertEqual(list.count, 2)
        XCTAssertEqual(list[1].pid, 812)
        XCTAssertEqual(list[1].name, "komari-agent")
        XCTAssertEqual(list[1].memoryBytes, 112_000 * 1024)
    }

    func testParseDockerOverview() {
        let output = """
        ===VER===
        27.3.1
        ===PS===
        abc123456789|komari|ghcr.io/komari-monitor/komari:latest|Up 3 days|running|0.0.0.0:25774->25774/tcp|monitor
        ===IMG===
        sha256:111|ghcr.io/komari-monitor/komari|latest|58.4MB|2 weeks ago
        ===VOL===
        komari_data|local|/var/lib/docker/volumes/komari_data/_data
        ===NET===
        net123|monitor_default|bridge|local
        ===CMP===
        [{"Name":"monitor","Status":"running(1)","ConfigFiles":"/opt/monitor/docker-compose.yml"}]
        """
        let overview = RemoteProbes.parseDockerOverview(output)
        XCTAssertTrue(overview.isServiceRunning)
        XCTAssertEqual(overview.daemonVersion, "27.3.1")
        XCTAssertEqual(overview.containers.count, 1)
        XCTAssertEqual(overview.containers.first?.composeProject, "monitor")
        XCTAssertEqual(overview.images.count, 1)
        XCTAssertEqual(overview.volumes.count, 1)
        XCTAssertEqual(overview.networks.count, 1)
        XCTAssertEqual(overview.composeProjects.first?.name, "monitor")
    }

    func testParseVnStat() {
        let json = """
        {
          "jsonversion": "2",
          "interfaces": [{
            "name": "eth0",
            "traffic": {
              "day": [{"date": {"year": 2026, "month": 12, "day": 7}, "rx": 1073741824, "tx": 2147483648}],
              "month": [{"date": {"year": 2026, "month": 12}, "rx": 45000000000, "tx": 181000000000}]
            }
          }]
        }
        """
        let summary = RemoteProbes.parseVnStat(json, quotaBytes: 1_000_000_000_000)
        XCTAssertTrue(summary.isInstalled)
        XCTAssertEqual(summary.interfaceName, "eth0")
        XCTAssertEqual(summary.daily.count, 1)
        XCTAssertEqual(summary.monthly.count, 1)
        XCTAssertEqual(summary.currentMonthTxBytes, 181_000_000_000)
    }

    func testKomariPingAndNodeDictExtraction() {
        let dictMap: [String: Any] = [
            "u1": ["uuid": "u1", "name": "Node 1"],
            "u2": ["uuid": "u2", "name": "Node 2"]
        ]
        let list = KomariAdapter.extractNodeDicts(from: dictMap)
        XCTAssertEqual(list.count, 2)

        let iso = KomariAdapter.parseISO8601("2026-10-26T16:31:36.123Z")
        XCTAssertNotNil(iso)
    }

    func testKomariPingParsingGroupingAndMerging() {
        let rawTasks: [[String: Any]] = [
            ["id": 1, "name": "电信 CT", "type": "icmp", "target": "202.97.1.1", "interval": 60, "clients": ["u1"]],
            ["id": 2, "name": "联通 CU", "type": "tcp", "target": "219.158.1.1", "interval": 60, "clients": ["u2"]]
        ]
        let filteredForU1 = KomariAdapter.parsePingTasks(from: rawTasks, filterNodeUUID: "u1")
        XCTAssertEqual(filteredForU1.count, 1)
        XCTAssertEqual(filteredForU1.first?.id, 1)

        let records: [[String: Any]] = [
            ["task_id": 1, "time": "2026-10-26T16:31:00Z", "value": 32.6],
            ["task_id": 1, "time": "2026-10-26T16:32:00Z", "value": -1],
            ["task_id": 1, "time": "2026-10-26T16:33:00Z", "value": 40.2]
        ]
        let grouped = KomariAdapter.groupPingRecords(records)
        XCTAssertEqual(grouped[1]?.count, 3)
        XCTAssertEqual(grouped[1]?[0].latencyMs, 33)
        XCTAssertEqual(grouped[1]?[1].latencyMs, -1)
        XCTAssertEqual(grouped[1]?[2].latencyMs, 40)

        let merged = KomariAdapter.mergePingSummaries(
            nodeUUID: "u1",
            existing: [],
            taskDefs: filteredForU1,
            stats: [],
            bundleTasks: [],
            recordsByTask: grouped
        )
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].latestMs, 40)
        XCTAssertEqual(merged[0].avgMs, 36)
        XCTAssertEqual(merged[0].minMs, 33)
        XCTAssertEqual(merged[0].maxMs, 40)
        XCTAssertEqual(merged[0].history.count, 3)

        let statusPing: [String: Any] = [
            "1": ["name": "电信 CT", "latest": 38.4, "avg": 37.0, "min": 30, "max": 45, "loss": 0.0]
        ]
        let fromStatus = KomariAdapter.parseLatestStatusPing(statusPing, tasks: filteredForU1)
        XCTAssertEqual(fromStatus.count, 1)
        XCTAssertEqual(fromStatus[0].latestMs, 38)
        XCTAssertEqual(fromStatus[0].target, "202.97.1.1")

        // Ensure stats with missing `latest` (-1) do NOT clobber valid existing latency, and target is preserved
        let missingLatestStats = [
            PingTaskSummary(id: 1, name: "电信 CT", type: "icmp", target: "", intervalSeconds: 60, latestMs: -1, avgMs: 0, minMs: 0, maxMs: 0, lossPercent: 0)
        ]
        let mergedNoClobber = KomariAdapter.mergePingSummaries(
            nodeUUID: "u1",
            existing: fromStatus,
            taskDefs: filteredForU1,
            stats: missingLatestStats,
            bundleTasks: [],
            recordsByTask: [:]
        )
        XCTAssertEqual(mergedNoClobber[0].latestMs, 38)
        XCTAssertEqual(mergedNoClobber[0].target, "202.97.1.1")

        // Ensure public:queryMetrics series response parses task_id and rounded float latencies
        let queryMetricsResp: [String: Any] = [
            "series": [[
                "metric_key": "ping",
                "entity_id": "u1",
                "tags": ["task_id": "1"],
                "points": [
                    ["time": "2026-10-26T16:31:00Z", "value": 24.7],
                    ["time": "2026-10-26T16:32:00Z", "value": -1]
                ]
            ]]
        ]
        let queried = KomariAdapter.parsePingQueryMetrics(queryMetricsResp)
        XCTAssertEqual(queried[1]?.count, 2)
        XCTAssertEqual(queried[1]?[0].latencyMs, 25)
        XCTAssertEqual(queried[1]?[1].latencyMs, -1)
    }

    @MainActor
    func testAppStateMergeSamplesDeduplicatesTimestampsAndEnforcesFIFO() {
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        let hist = [
            MetricSample(timestamp: base, value: 10),
            MetricSample(timestamp: base.addingTimeInterval(2), value: 20),
            MetricSample(timestamp: base.addingTimeInterval(4), value: 30)
        ]
        // Duplicate timestamp at +4s must deduplicate (no fabricated +2.5s timestamp); +6s appends cleanly
        let liveTick = [
            MetricSample(timestamp: base.addingTimeInterval(4), value: 30),
            MetricSample(timestamp: base.addingTimeInterval(6), value: 40)
        ]
        let merged = AppState.mergeSamples(historical: hist, live: liveTick, maxCount: 90)
        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(merged.map(\.timestamp), [
            base,
            base.addingTimeInterval(2),
            base.addingTimeInterval(4),
            base.addingTimeInterval(6)
        ])
        XCTAssertEqual(merged.map(\.value), [10, 20, 30, 40])

        // FIFO cap trims oldest samples only
        let capped = AppState.mergeSamples(historical: hist, live: liveTick, maxCount: 3)
        XCTAssertEqual(capped.count, 3)
        XCTAssertEqual(capped.map(\.value), [20, 30, 40])
    }

    @MainActor
    func testNormalizedNetSamplesUnaliasedFIFOPreservesHistoricalSpikes() {
        let base = Date(timeIntervalSince1970: 1_760_000_000)
        var raw: [MetricSample] = (0..<60).map { i in
            let isSpike = (i == 25)
            return MetricSample(
                timestamp: base.addingTimeInterval(Double(i) * 2.0),
                value: isSpike ? 8_000_000 : 10_000,
                secondaryValue: isSpike ? 4_000_000 : 5_000
            )
        }
        let spikeTimestamp = raw[25].timestamp
        let initialChart = NodeOverviewView.normalizedNetSamples(raw, currentDown: 10_000, currentUp: 5_000)
        XCTAssertEqual(initialChart.count, 60)
        let initialCeiling = NodeOverviewView.niceSpeedCeiling(for: initialChart.map { max($0.down, $0.up) }.max() ?? 0)

        // Appending 10 new ticks must never alias away or mutate the historical spike at index 25
        for step in 1...10 {
            raw.append(MetricSample(
                timestamp: base.addingTimeInterval(Double(59 + step) * 2.0),
                value: 12_000,
                secondaryValue: 6_000
            ))
            let chart = NodeOverviewView.normalizedNetSamples(raw, currentDown: 12_000, currentUp: 6_000)
            XCTAssertEqual(chart.count, 60 + step)
            let spikePoint = chart.first(where: { $0.timestamp == spikeTimestamp })
            XCTAssertEqual(spikePoint?.down, 8_000_000)
            XCTAssertEqual(spikePoint?.up, 4_000_000)
            let ceiling = NodeOverviewView.niceSpeedCeiling(for: chart.map { max($0.down, $0.up) }.max() ?? 0)
            XCTAssertEqual(ceiling, initialCeiling)
        }

        // Exceeding FIFO cap returns exact latest 90-point FIFO tail without stride downsampling
        for extra in 70..<100 {
            raw.append(MetricSample(
                timestamp: base.addingTimeInterval(Double(extra) * 2.0),
                value: Double(extra * 100),
                secondaryValue: Double(extra * 50)
            ))
        }
        let tailed = NodeOverviewView.normalizedNetSamples(raw, currentDown: 9900, currentUp: 4950)
        XCTAssertEqual(tailed.count, KomariAdapter.realtimeHistoryLimit)
        XCTAssertEqual(tailed.first?.timestamp, raw[10].timestamp)
        XCTAssertEqual(tailed.last?.timestamp, raw.last?.timestamp)
    }

    func testKomariMergeWSReportParsesServerTimestampAndDeduplicates() {
        let panelID = UUID()
        var node = ServerMonitoTests.makeNode(panelID: panelID, name: "Komari-WS")

        let ts1Str = "2026-10-26T16:31:36.000Z"
        let ts2Str = "2026-10-26T16:31:38.000Z"
        let staleStr = "2026-10-26T16:31:30.000Z"
        let ts1 = KomariAdapter.parseISO8601(ts1Str)!
        let ts2 = KomariAdapter.parseISO8601(ts2Str)!

        let report1: [String: Any] = [
            "updated_at": ts1Str,
            "cpu": ["usage": 15.5],
            "network": ["down": 120_000, "up": 45_000]
        ]
        node = KomariAdapter.mergeWSReport(report1, into: node)
        XCTAssertEqual(node.metrics.updatedAt, ts1)
        XCTAssertEqual(node.netHistory.count, 1)
        XCTAssertEqual(node.netHistory[0].timestamp, ts1)
        XCTAssertEqual(node.netHistory[0].value, 120_000)
        XCTAssertEqual(node.netHistory[0].secondaryValue, 45_000)

        // Identical server updated_at must NOT append a duplicate sample
        node = KomariAdapter.mergeWSReport(report1, into: node)
        XCTAssertEqual(node.netHistory.count, 1)
        XCTAssertEqual(node.cpuHistory.count, 1)

        // Older/stale server timestamp must NOT append out-of-order sample
        let staleReport: [String: Any] = [
            "updated_at": staleStr,
            "network": ["down": 999_000, "up": 999_000]
        ]
        node = KomariAdapter.mergeWSReport(staleReport, into: node)
        XCTAssertEqual(node.netHistory.count, 1)

        // Newer server timestamp (via "time" fallback) appends cleanly
        let report2: [String: Any] = [
            "time": ts2Str,
            "cpu": ["usage": 22.0],
            "network": ["down": 240_000, "up": 80_000]
        ]
        node = KomariAdapter.mergeWSReport(report2, into: node)
        XCTAssertEqual(node.metrics.updatedAt, ts2)
        XCTAssertEqual(node.netHistory.count, 2)
        XCTAssertEqual(node.netHistory[1].timestamp, ts2)
        XCTAssertEqual(node.netHistory[1].value, 240_000)
        XCTAssertEqual(node.netHistory[1].secondaryValue, 80_000)
    }

    @MainActor
    func testAppStateApplyDetailedNodePreservesLiveHistoryOnBackgroundRefresh() {
        let appState = AppState()
        let panelID = UUID()
        let base = Date(timeIntervalSince1970: 1_760_000_000)

        let liveNetHistory = [
            MetricSample(timestamp: base.addingTimeInterval(10), value: 100_000, secondaryValue: 50_000),
            MetricSample(timestamp: base.addingTimeInterval(12), value: 5_000_000, secondaryValue: 2_500_000),
            MetricSample(timestamp: base.addingTimeInterval(14), value: 120_000, secondaryValue: 60_000)
        ]
        let liveCpuHistory = [
            MetricSample(timestamp: base.addingTimeInterval(10), value: 12.0),
            MetricSample(timestamp: base.addingTimeInterval(12), value: 45.0),
            MetricSample(timestamp: base.addingTimeInterval(14), value: 14.0)
        ]
        let liveNode = ServerMonitoTests.makeNode(
            id: "panel:node-1",
            panelID: panelID,
            name: "Edge-1",
            cpuHistory: liveCpuHistory,
            netHistory: liveNetHistory
        )
        appState.nodesByPanel[panelID] = [liveNode]

        // Background 15s poll returns coarse DB history + fresh ping tasks
        let coarseNetHistory = [
            MetricSample(timestamp: base, value: 10_000, secondaryValue: 5_000),
            MetricSample(timestamp: base.addingTimeInterval(60), value: 20_000, secondaryValue: 10_000)
        ]
        let freshPing = [
            PingTaskSummary(id: 1, name: "CT", type: "icmp", target: "1.1.1.1", intervalSeconds: 60, latestMs: 42, avgMs: 40, minMs: 38, maxMs: 45, lossPercent: 0)
        ]
        let detailPollNode = ServerMonitoTests.makeNode(
            id: "panel:node-1",
            panelID: panelID,
            name: "Edge-1",
            cpuHistory: [MetricSample(timestamp: base, value: 5.0)],
            netHistory: coarseNetHistory,
            pingTasks: freshPing
        )

        // Default background detail refresh (seedHistories: false) must preserve live histories & still update ping tasks
        appState.applyDetailedNode(detailPollNode)
        let afterPoll = appState.nodesByPanel[panelID]?.first
        XCTAssertEqual(afterPoll?.netHistory.map(\.timestamp), liveNetHistory.map(\.timestamp))
        XCTAssertEqual(afterPoll?.netHistory.map(\.value), liveNetHistory.map(\.value))
        XCTAssertEqual(afterPoll?.cpuHistory.map(\.value), liveCpuHistory.map(\.value))
        XCTAssertEqual(afterPoll?.pingTasks.first?.latestMs, 42)
        XCTAssertEqual(afterPoll?.metrics.latencyMs, 42)

        // Explicit initial/manual seed (seedHistories: true) merges seed history with live points cleanly
        let seedNetHistory = [
            MetricSample(timestamp: base.addingTimeInterval(6), value: 80_000, secondaryValue: 40_000),
            MetricSample(timestamp: base.addingTimeInterval(8), value: 90_000, secondaryValue: 45_000)
        ]
        let initialSeedNode = ServerMonitoTests.makeNode(
            id: "panel:node-1",
            panelID: panelID,
            name: "Edge-1",
            netHistory: seedNetHistory
        )
        appState.applyDetailedNode(initialSeedNode, seedHistories: true)
        let afterSeed = appState.nodesByPanel[panelID]?.first
        XCTAssertEqual(afterSeed?.netHistory.count, 5)
        XCTAssertEqual(afterSeed?.netHistory.first?.timestamp, base.addingTimeInterval(6))
        XCTAssertEqual(afterSeed?.netHistory[3].value, 5_000_000)
    }

    @MainActor
    func testAppStateMergePingTaskListsPreservesTargetHistoryAndLatency() {
        let history = [PingPoint(time: Date().addingTimeInterval(-60), latencyMs: 42)]
        let existing = [
            PingTaskSummary(id: 1, name: "电信 CT", type: "icmp", target: "202.97.1.1", intervalSeconds: 60, latestMs: 42, avgMs: 40, minMs: 35, maxMs: 50, p50Ms: 40, p99Ms: 49, lossPercent: 0, history: history),
            PingTaskSummary(id: 2, name: "联通 CU", type: "tcp", target: "219.158.1.1", intervalSeconds: 60, latestMs: 55, avgMs: 52, minMs: 48, maxMs: 60, lossPercent: 0, history: history)
        ]
        let partialIncoming = [
            PingTaskSummary(id: 1, name: "Ping #1", type: "icmp", target: "", intervalSeconds: 60, latestMs: 44, avgMs: 41, minMs: 35, maxMs: 50, lossPercent: 0, history: [])
        ]
        let merged = AppState.mergePingTaskLists(existing: existing, incoming: partialIncoming)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].name, "电信 CT")
        XCTAssertEqual(merged[0].target, "202.97.1.1")
        XCTAssertEqual(merged[0].latestMs, 44)
        XCTAssertEqual(merged[0].history.count, 1)
        XCTAssertEqual(merged[0].p99Ms, 49)

        let incomingZeroStats = [
            PingTaskSummary(id: 1, name: "电信 CT", type: "icmp", target: "", intervalSeconds: 60, latestMs: -1, avgMs: 0, minMs: 0, maxMs: 0, lossPercent: 100)
        ]
        let preserved = AppState.mergePingTaskLists(existing: existing, incoming: incomingZeroStats, preferIncomingStats: false)
        XCTAssertEqual(preserved[0].latestMs, 42)
        XCTAssertEqual(preserved[0].avgMs, 40)
    }

    func testKomariURLNormalizationAndWebsocketBaseURL() {
        let bareIPPort = PanelConfig(name: "Local", type: .komari, baseURL: "192.168.1.10:25774/komari/?foo=1#top")
        XCTAssertFalse(bareIPPort.hasExplicitScheme)
        XCTAssertEqual(bareIPPort.normalizedBaseURL, "http://192.168.1.10:25774/komari")
        XCTAssertEqual(bareIPPort.websocketBaseURL, "ws://192.168.1.10:25774/komari")

        let domain = PanelConfig(name: "Prod", type: .komari, baseURL: "probe.example.com/sub/")
        XCTAssertFalse(domain.hasExplicitScheme)
        XCTAssertEqual(domain.normalizedBaseURL, "https://probe.example.com/sub")
        XCTAssertEqual(domain.websocketBaseURL, "wss://probe.example.com/sub")

        let wsExplicit = PanelConfig(name: "WS", type: .komari, baseURL: "WSS://panel.example.com/v1/")
        XCTAssertTrue(wsExplicit.hasExplicitScheme)
        XCTAssertEqual(wsExplicit.normalizedBaseURL, "https://panel.example.com/v1")
        XCTAssertEqual(wsExplicit.websocketBaseURL, "wss://panel.example.com/v1")

        let localhost = PanelConfig(name: "Loopback", type: .komari, baseURL: "localhost:8080")
        XCTAssertEqual(localhost.normalizedBaseURL, "http://localhost:8080")

        let ipv6 = PanelConfig(name: "V6", type: .komari, baseURL: "[::1]:25774/")
        XCTAssertEqual(ipv6.normalizedBaseURL, "http://[::1]:25774")
    }

    func testPanelHTTPClientCustomHeadersAndTimeoutPropagation() {
        defer {
            NetworkSettingsStore.shared.update(timeoutSeconds: 30, customHeaders: [:])
        }
        NetworkSettingsStore.shared.update(
            timeoutSeconds: 45,
            customHeaders: ["CF-Access-Client-Id": "global-id", "X-Shared": "from-global"]
        )

        let panelID = UUID()
        let panelHeaders = ["X-Shared": "from-panel", "X-Panel-Key": "panel-val"]
        let client = PanelHTTPClient(
            allowInsecureTLS: true,
            panelID: panelID,
            timeoutSeconds: nil,
            customHeaders: panelHeaders
        )
        XCTAssertEqual(client.effectiveTimeout, 45)

        let url = URL(string: "https://panel.example.com:8443/api/rpc2")!
        let secrets = PanelSecrets(apiKey: "secret-token", sessionCookie: "session_token=abc123; theme=dark")
        let req = client.buildURLRequest(
            url: url,
            method: "POST",
            headers: ["x-panel-key": "from-request", "X-Trace": "1"],
            body: Data("{}".utf8),
            secrets: secrets,
            extraCookies: ["temp_key": "share-xyz"],
            isWebSocket: true
        )

        XCTAssertEqual(req.timeoutInterval, 45)
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer secret-token")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Origin"), "https://panel.example.com:8443")
        XCTAssertEqual(req.value(forHTTPHeaderField: "CF-Access-Client-Id"), "global-id")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Shared"), "from-panel")
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-panel-key"), "from-request")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Trace"), "1")

        let cookieHeader = req.value(forHTTPHeaderField: "Cookie") ?? ""
        XCTAssertTrue(cookieHeader.contains("session_token=abc123"))
        XCTAssertTrue(cookieHeader.contains("temp_key=share-xyz"))

        // Explicit timeout clamping (5...120)
        let clampedLow = PanelHTTPClient(timeoutSeconds: 1)
        let clampedHigh = PanelHTTPClient(timeoutSeconds: 300)
        XCTAssertEqual(clampedLow.effectiveTimeout, 5)
        XCTAssertEqual(clampedHigh.effectiveTimeout, 120)

        // Cookie jar isolation per panel ID
        let otherPanelID = UUID()
        let jarA = PanelCookieJarRegistry.shared.cookieStorage(for: panelID)
        let jarB = PanelCookieJarRegistry.shared.cookieStorage(for: otherPanelID)
        let probeCookie = HTTPCookie(properties: [
            .domain: "panel.example.com", .path: "/", .name: "session_token", .value: "A", .secure: "TRUE"
        ])!
        jarA.setCookie(probeCookie)
        XCTAssertEqual(jarA.cookies?.count, 1)
        XCTAssertTrue((jarB.cookies ?? []).isEmpty)
        PanelCookieJarRegistry.shared.reset(for: panelID)
        PanelCookieJarRegistry.shared.reset(for: otherPanelID)
    }

    @MainActor
    func testAppStateAppearancePropagatesToNetworkSettingsStore() {
        defer {
            NetworkSettingsStore.shared.update(timeoutSeconds: 30, customHeaders: [:])
        }
        let appState = AppState()
        appState.appearance.requestTimeoutSeconds = 55
        appState.appearance.customHeaders = [
            CustomHTTPHeader(name: "CF-Access-Client-Secret", value: "top-secret", isEnabled: true),
            CustomHTTPHeader(name: "X-Disabled", value: "ignored", isEnabled: false)
        ]

        XCTAssertEqual(NetworkSettingsStore.shared.timeoutSeconds, 55)
        XCTAssertEqual(NetworkSettingsStore.shared.customHeaders["CF-Access-Client-Secret"], "top-secret")
        XCTAssertNil(NetworkSettingsStore.shared.customHeaders["X-Disabled"])
    }

    func testKomariPingTaskPairingAndMetadataPreservation() {
        let rawTasks: [[String: Any]] = [
            ["id": 10, "name": "全局节点", "type": "icmp", "target": "1.1.1.1", "interval": 60, "clients": []],
            ["id": 20, "name": "香港专用", "type": "tcp", "target": "8.8.8.8", "interval": 30, "clients": ["hk-1"]]
        ]
        let u2Tasks = KomariAdapter.parsePingTasks(from: rawTasks, filterNodeUUID: "jp-1")
        XCTAssertEqual(u2Tasks.map(\.id), [10])

        let hkTasks = KomariAdapter.parsePingTasks(from: rawTasks, filterNodeUUID: "hk-1")
        XCTAssertEqual(hkTasks.map(\.id), [10, 20])

        let flattened = KomariAdapter.flattenWSReport([
            "cpu": ["usage": 32.5],
            "ram": ["used": 1024, "total": 4096],
            "network": ["up": 500, "down": 1500, "totalUp": 10_000, "totalDown": 20_000],
            "connections": ["tcp": 42, "udp": 7]
        ])
        XCTAssertEqual(flattened["cpu"] as? Double, 32.5)
        XCTAssertEqual(flattened["ram"] as? Int, 1024)
        XCTAssertEqual(flattened["net_out"] as? Int, 500)
        XCTAssertEqual(flattened["net_in"] as? Int, 1500)
        XCTAssertEqual(flattened["connections"] as? Int, 42)
        XCTAssertEqual(flattened["connections_udp"] as? Int, 7)

        let panelID = UUID()
        let historyPoint = MetricSample(timestamp: Date().addingTimeInterval(-30), value: 18.0)
        let pingHistory = [PingPoint(time: Date().addingTimeInterval(-60), latencyMs: 28)]
        var existingMetrics = NodeMetrics.empty
        existingMetrics.cpuPercent = 18
        existingMetrics.latencyMs = 28
        let existingNode = ServerMonitoTests.makeNode(
            panelID: panelID,
            name: "Tokyo",
            metrics: existingMetrics,
            cpuHistory: [historyPoint],
            pingTasks: [PingTaskSummary(id: 10, name: "全局节点", type: "icmp", target: "1.1.1.1", intervalSeconds: 60, latestMs: 28, avgMs: 28, minMs: 28, maxMs: 28, lossPercent: 0, history: pingHistory)]
        )
        var incomingMetrics = NodeMetrics.empty
        incomingMetrics.cpuPercent = 22
        let incomingMetadata = ServerMonitoTests.makeNode(panelID: panelID, name: "Tokyo-Renamed", metrics: incomingMetrics)
        let mergedNodes = KomariAdapter.mergeMetadataPreservingHistory(existing: [existingNode], incoming: [incomingMetadata])
        XCTAssertEqual(mergedNodes.count, 1)
        XCTAssertEqual(mergedNodes[0].name, "Tokyo-Renamed")
        XCTAssertEqual(mergedNodes[0].cpuHistory.count, 1)
        XCTAssertEqual(mergedNodes[0].pingTasks.count, 1)
        XCTAssertEqual(mergedNodes[0].metrics.latencyMs, 28)
    }

    func testCardStyleGradientAndSettingsRoundTripCompatibility() throws {
        XCTAssertEqual(CardStyle.gradient.rawValue, "gradient")
        XCTAssertEqual(CardStyle.gradient.title, "渐变")

        // Default AppearanceSettings should match IMG_0147-0149 defaults
        let defaults = AppearanceSettings()
        XCTAssertEqual(defaults.cardStyle, .gradient)
        XCTAssertEqual(defaults.flagStyle, .square)
        XCTAssertEqual(defaults.requestTimeoutSeconds, 30)
        XCTAssertEqual(defaults.collapseCards, false)
        XCTAssertEqual(defaults.fileViewMode, .list)
        XCTAssertEqual(defaults.pingDisplayMode, .swipe)
        XCTAssertEqual(defaults.appIconStyle, .light)
        XCTAssertEqual(defaults.appLanguage, .system)
        XCTAssertEqual(defaults.expiryReminderDays, [7, 3, 1, 0])
        XCTAssertEqual(defaults.expiryReminderTimeMinutes, 540)
        XCTAssertTrue(defaults.enableTrafficStatsCard)

        // Legacy payload missing settingsVersion (< 2) migrates .full -> .gradient and .circle -> .square
        let legacyJSON = #"{"themeMode":"dark","cardStyle":"full","flagStyle":"circle","requestTimeoutSeconds":250}"#
        let decodedLegacy = try JSONDecoder().decode(AppearanceSettings.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.settingsVersion, 2)
        XCTAssertEqual(decodedLegacy.themeMode, .dark)
        XCTAssertEqual(decodedLegacy.cardStyle, .gradient)
        XCTAssertEqual(decodedLegacy.flagStyle, .square)
        XCTAssertEqual(decodedLegacy.requestTimeoutSeconds, 120)
        XCTAssertEqual(decodedLegacy.customHeaders, [])
        XCTAssertEqual(decodedLegacy.pingDisplayMode, .swipe)

        // Explicit v2 payload preserves user choices (.full / .circle)
        let v2JSON = #"{"settingsVersion":2,"cardStyle":"full","flagStyle":"circle"}"#
        let decodedV2 = try JSONDecoder().decode(AppearanceSettings.self, from: Data(v2JSON.utf8))
        XCTAssertEqual(decodedV2.settingsVersion, 2)
        XCTAssertEqual(decodedV2.cardStyle, .full)
        XCTAssertEqual(decodedV2.flagStyle, .circle)

        // Full round-trip encoding/decoding
        var configured = AppearanceSettings()
        configured.cardStyle = .gradient
        configured.flagStyle = .circle
        configured.collapseCards = true
        configured.fileViewMode = .grid
        configured.pingDisplayMode = .list
        configured.appIconStyle = .dark
        configured.appLanguage = .zhHans
        configured.requestTimeoutSeconds = 45
        configured.customHeaders = [CustomHTTPHeader(name: "Authorization", value: "Bearer abc", isEnabled: true)]
        configured.vnstatEnabledNodeIDs = ["panel:node-1"]
        let encoded = try JSONEncoder().encode(configured)
        let roundTripped = try JSONDecoder().decode(AppearanceSettings.self, from: encoded)
        XCTAssertEqual(roundTripped, configured)
        XCTAssertEqual(roundTripped.enabledCustomHeaderDictionary["Authorization"], "Bearer abc")

        // Legacy PanelConfig missing customHeaders
        let legacyPanelJSON = #"{"name":"Komari","type":"komari","baseURL":"https://demo.example.com"}"#
        let decodedPanel = try JSONDecoder().decode(PanelConfig.self, from: Data(legacyPanelJSON.utf8))
        XCTAssertEqual(decodedPanel.name, "Komari")
        XCTAssertEqual(decodedPanel.customHeaders, [])
        XCTAssertTrue(decodedPanel.isEnabled)
    }

    func testKomariConfigParseAndEditPayloadPreservation() throws {
        let serverRecord: [String: Any] = [
            "uuid": "node-1",
            "name": "Tokyo-Authoritative",
            "group": "JP-Prod",
            "weight": 42,
            "hidden": true,
            "tags": "CN2;BGP",
            "price": 12.5,
            "billing_cycle": 30,
            "auto_renewal": true,
            "currency": "¥",
            "traffic_limit": Int64(1_073_741_824_000),
            "traffic_limit_type": "sum",
            "expired_at": "2027-01-15T00:00:00Z",
            "created_at": "2026-01-15T00:00:00Z",
            "remark": "private-admin-note",
            "public_remark": #"{"bandwidth":"1Gbps","route":"IIJ,Softbank","ipv4":true,"ipv6":false,"customKey":"keepMe"}"#
        ]

        let parsed = KomariAdapter.parseBillingConfig(from: serverRecord)
        XCTAssertEqual(parsed.extraTags, ["CN2", "BGP"])
        XCTAssertEqual(parsed.price, 12.5, accuracy: 0.001)
        XCTAssertEqual(parsed.billingCycleDays, 30)
        XCTAssertTrue(parsed.autoRenewal)
        XCTAssertEqual(parsed.currency, "¥")
        XCTAssertEqual(parsed.trafficLimitBytes, 1_073_741_824_000)
        XCTAssertEqual(parsed.trafficLimitType, .sum)
        XCTAssertEqual(parsed.bandwidth, "1Gbps")
        XCTAssertEqual(parsed.networkRoutes, ["IIJ", "Softbank"])
        XCTAssertTrue(parsed.hasPublicIPv4)
        XCTAssertFalse(parsed.hasPublicIPv6)
        XCTAssertEqual(parsed.adminRemark, "private-admin-note")
        XCTAssertNotNil(parsed.expiredAt)
        XCTAssertTrue(parsed.publicRemarkRaw.contains("customKey"))

        // Plain-text public_remark must also survive untouched
        let plainTextRecord: [String: Any] = [
            "uuid": "node-2",
            "public_remark": "My plain text note",
            "traffic_limit": Int64(536_870_912_000),
            "currency": ""
        ]
        let parsedPlain = KomariAdapter.parseBillingConfig(from: plainTextRecord)
        XCTAssertEqual(parsedPlain.publicRemarkRaw, "My plain text note")
        XCTAssertEqual(parsedPlain.currency, "$")

        // When client builds edit payload with existingServerClient, authoritative name/group/weight/hidden/remark must be preserved
        let node = ServerMonitoTests.makeNode(panelID: UUID(), name: "Stale-Local-Name")
        var editedBilling = parsed
        editedBilling.adminRemark = "" // simulate client that did not edit/load adminRemark
        editedBilling.price = 19.9
        editedBilling.trafficLimitBytes = 2_147_483_648_000

        let payload = KomariAdapter.buildKomariEditPayload(
            node: node,
            billing: editedBilling,
            existingServerClient: serverRecord
        )
        XCTAssertEqual(payload["uuid"] as? String, "node-1")
        XCTAssertEqual(payload["name"] as? String, "Tokyo-Authoritative")
        XCTAssertEqual(payload["group"] as? String, "JP-Prod")
        XCTAssertEqual(payload["weight"] as? Int, 42)
        XCTAssertEqual(payload["hidden"] as? Bool, true)
        XCTAssertEqual(payload["remark"] as? String, "private-admin-note")
        XCTAssertEqual(payload["tags"] as? String, "CN2;BGP")
        XCTAssertEqual(payload["price"] as? Double, 19.9)
        XCTAssertEqual(payload["billing_cycle"] as? Int, 30)
        XCTAssertEqual(payload["auto_renewal"] as? Bool, true)
        XCTAssertEqual(payload["currency"] as? String, "¥")
        XCTAssertEqual(payload["traffic_limit"] as? Int64, 2_147_483_648_000)
        XCTAssertEqual(payload["traffic_limit_type"] as? String, "sum")
        XCTAssertEqual(payload["expired_at"] as? String, "2027-01-15T00:00:00Z")

        // Nil expiry emits NSNull() so server clears expired_at cleanly
        var clearedExpiry = editedBilling
        clearedExpiry.expiredAt = nil
        let clearedPayload = KomariAdapter.buildKomariEditPayload(
            node: node,
            billing: clearedExpiry,
            existingServerClient: serverRecord
        )
        XCTAssertTrue(clearedPayload["expired_at"] is NSNull)
    }

    func testPanelAdapterStreamReauthAndReconnectRecovery() async {
        let panel = PanelConfig(name: "Mock", type: .komari, baseURL: "https://mock.local", authMode: .credentials, username: "admin")
        let adapter = MockRecoveryAdapter(panel: panel)

        actor Collector {
            var states: [ConnectionState] = []
            var nodeBatches: [[ServerNode]] = []
            func addState(_ s: ConnectionState) { states.append(s) }
            func addNodes(_ n: [ServerNode]) { nodeBatches.append(n) }
            func snapshot() -> ([ConnectionState], [[ServerNode]]) { (states, nodeBatches) }
        }
        let collector = Collector()

        let task = Task {
            await adapter.streamRealtimeUpdates(
                secrets: PanelSecrets(password: "pass"),
                onUpdate: { nodes in Task { await collector.addNodes(nodes) } },
                onStateChange: { state in Task { await collector.addState(state) } }
            )
        }

        // Wait until the mock adapter reaches connected state after re-auth + transient error recovery
        for _ in 0..<40 {
            let (_, batches) = await collector.snapshot()
            if !batches.isEmpty { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        task.cancel()
        _ = await task.result

        let (states, batches) = await collector.snapshot()
        XCTAssertTrue(states.contains(.reconnecting))
        XCTAssertTrue(states.contains(.connected))
        XCTAssertEqual(batches.first?.first?.name, "Recovered-Node")
    }

    func testTrafficQuotaMetricsThresholdsAndOverage() {
        func makeQuota(up: Int64, down: Int64, limit: Int64, type: TrafficLimitType = .sum) -> TrafficQuotaMetrics {
            var metrics = NodeMetrics.empty
            metrics.totalUpBytes = up
            metrics.totalDownBytes = down
            var billing = BillingAndPlanConfig()
            billing.trafficLimitBytes = limit
            billing.trafficLimitType = type
            return TrafficQuotaMetrics(metrics: metrics, billing: billing)
        }

        // < 75%: normal
        let normal = makeQuota(up: 300, down: 449, limit: 1000)
        XCTAssertEqual(normal.status, .normal)
        XCTAssertNil(normal.statusBadgeTitle)
        XCTAssertFalse(normal.isExceeded)
        XCTAssertEqual(normal.usedBytes, 749)
        XCTAssertEqual(normal.overageBytes, 0)
        XCTAssertEqual(normal.clampedProgress, 0.749, accuracy: 0.0001)
        XCTAssertEqual(normal.percentText, "74.9%")

        // 75..<90%: warning
        let warningLow = makeQuota(up: 500, down: 250, limit: 1000)
        XCTAssertEqual(warningLow.status, .warning)
        XCTAssertEqual(warningLow.statusBadgeTitle, "接近上限")
        XCTAssertFalse(warningLow.isExceeded)
        XCTAssertEqual(warningLow.clampedProgress, 0.75, accuracy: 0.0001)

        let warningHigh = makeQuota(up: 500, down: 399, limit: 1000)
        XCTAssertEqual(warningHigh.status, .warning)
        XCTAssertFalse(warningHigh.isExceeded)

        // >= 90% and <= 100%: critical
        let critical90 = makeQuota(up: 500, down: 400, limit: 1000)
        XCTAssertEqual(critical90.status, .critical)
        XCTAssertEqual(critical90.statusBadgeTitle, "即将耗尽")
        XCTAssertFalse(critical90.isExceeded)
        XCTAssertEqual(critical90.clampedProgress, 0.9, accuracy: 0.0001)

        let exact100 = makeQuota(up: 500, down: 500, limit: 1000)
        XCTAssertEqual(exact100.status, .critical)
        XCTAssertFalse(exact100.isExceeded)
        XCTAssertEqual(exact100.clampedProgress, 1.0, accuracy: 0.0001)
        XCTAssertEqual(exact100.overageBytes, 0)

        // > 100%: exceeded overage, clampedProgress pinned to 1.0
        let exceeded = makeQuota(up: 800, down: 500, limit: 1000)
        XCTAssertEqual(exceeded.status, .exceeded)
        XCTAssertEqual(exceeded.statusBadgeTitle, "已超额")
        XCTAssertTrue(exceeded.isExceeded)
        XCTAssertEqual(exceeded.usedBytes, 1300)
        XCTAssertEqual(exceeded.overageBytes, 300)
        XCTAssertEqual(exceeded.clampedProgress, 1.0, accuracy: 0.0001)
        XCTAssertEqual(exceeded.percent, 130.0, accuracy: 0.0001)
        XCTAssertEqual(exceeded.percentText, "130.0%")

        // .max limit type uses max(up, down)
        let maxMode = makeQuota(up: 600, down: 800, limit: 1000, type: .max)
        XCTAssertEqual(maxMode.usedBytes, 800)
        XCTAssertEqual(maxMode.status, .warning)
    }

    @MainActor
    func testNodeOrderingKomariPayloadAndMergedCustomOrder() {
        let weights = NodeOrderHelper.sequentialWeights(forRemoteIDs: [" u2 ", "u1", "u2", "", "u3"])
        XCTAssertEqual(weights, ["u2": 0, "u1": 1, "u3": 2])

        let payload = KomariAdapter.buildClientOrderPayload(orderedRemoteIDs: ["uuid-b", "uuid-a", "uuid-c"])
        XCTAssertEqual(payload, ["uuid-b": 0, "uuid-a": 1, "uuid-c": 2])

        let panelID = UUID()
        let nodeA = ServerMonitoTests.makeNode(id: "p:a", panelID: panelID, name: "Alpha", weight: 10)
        let nodeB = ServerMonitoTests.makeNode(id: "p:b", panelID: panelID, name: "Beta", weight: 2)
        let nodeC = ServerMonitoTests.makeNode(id: "p:c", panelID: panelID, name: "Gamma", weight: 2)
        let nodeD = ServerMonitoTests.makeNode(id: "p:d", panelID: panelID, name: "Delta", weight: 5)

        let byWeight = NodeOrderHelper.sortByWeight([nodeA, nodeC, nodeB, nodeD])
        XCTAssertEqual(byWeight.map(\.id), ["p:b", "p:c", "p:d", "p:a"])

        let sortedWeightOption = AppState.sortNodes([nodeA, nodeC, nodeB, nodeD], option: .weight, customOrder: [])
        XCTAssertEqual(sortedWeightOption.map(\.id), ["p:b", "p:c", "p:d", "p:a"])

        let sortedCustom = AppState.sortNodes(
            [nodeA, nodeB, nodeC, nodeD],
            option: .custom,
            customOrder: ["p:d", "p:a"]
        )
        XCTAssertEqual(sortedCustom.map(\.id), ["p:d", "p:a", "p:b", "p:c"])

        let merged = AppState.mergedCustomOrder(
            existing: ["p1:a", "p2:x", "p1:b", "p2:y"],
            reorderedIDs: ["p1:b", "p1:a"],
            scopeNodeIDs: ["p1:a", "p1:b"],
            allCurrentIDs: ["p1:a", "p2:x", "p1:b", "p2:y", "p3:z"]
        )
        XCTAssertEqual(merged, ["p1:b", "p2:x", "p1:a", "p2:y", "p3:z"])
    }

    func testSSHTerminalSessionLifecycleAndCancelStateMachine() async {
        XCTAssertEqual(SSHSessionLifecyclePhase.idle, .idle)
        XCTAssertNotEqual(SSHSessionLifecyclePhase.connecting, .connected)
        XCTAssertNotEqual(SSHSessionLifecyclePhase.suspended, .closed)
        XCTAssertNotEqual(SSHSessionLifecyclePhase.closed, .failed)

        let sshPanel = PanelConfig(
            name: "SSH-Test",
            type: .ssh,
            baseURL: "",
            sshMetadata: SSHHostMetadata(host: "127.0.0.1", port: 22, username: "root")
        )
        let session = SSHTerminalSession(panel: sshPanel, secrets: nil)
        XCTAssertEqual(session.lifecyclePhase, .idle)

        actor EventRecorder {
            var states: [TerminalTransportState] = []
            func append(_ state: TerminalTransportState) { states.append(state) }
            func all() -> [TerminalTransportState] { states }
        }
        let recorder = EventRecorder()
        session.onStateChange = { state in
            Task { await recorder.append(state) }
        }

        // Suspending while idle must not enter .suspended
        await session.suspend()
        XCTAssertEqual(session.lifecyclePhase, .idle)

        // First disconnect moves to .closed and emits .closed once; second disconnect is idempotent
        await session.disconnect()
        await session.disconnect()
        XCTAssertEqual(session.lifecyclePhase, .closed)

        try? await Task.sleep(nanoseconds: 50_000_000)
        let recordedStates = await recorder.all()
        let closedCount = recordedStates.filter {
            if case .closed = $0 { return true }
            return false
        }.count
        XCTAssertEqual(closedCount, 1)

        // Attempting to connect after closed rejects immediately with CancellationError
        do {
            try await session.connect(cols: 80, rows: 24)
            XCTFail("Expected CancellationError when connecting a closed SSHTerminalSession")
        } catch is CancellationError {
            XCTAssertEqual(session.lifecyclePhase, .closed)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testHostKeyTrustCoordinatorCancelChallengesByAttemptID() async {
        let coordinator = HostKeyTrustCoordinator.shared
        defer { coordinator.onChallenge = nil }

        actor ChallengeBox {
            var received: [SSHHostKeyChallenge] = []
            private var waiters: [CheckedContinuation<SSHHostKeyChallenge, Never>] = []

            func push(_ challenge: SSHHostKeyChallenge) {
                if !waiters.isEmpty {
                    let waiter = waiters.removeFirst()
                    waiter.resume(returning: challenge)
                } else {
                    received.append(challenge)
                }
            }

            func nextChallenge() async -> SSHHostKeyChallenge {
                if !received.isEmpty {
                    return received.removeFirst()
                }
                return await withCheckedContinuation { cont in
                    waiters.append(cont)
                }
            }
        }

        let box = ChallengeBox()
        coordinator.onChallenge = { challenge in
            Task { await box.push(challenge) }
        }

        let attemptA = UUID()
        let attemptB = UUID()
        let panelA = UUID()
        let panelB = UUID()

        let taskA = Task {
            await coordinator.verifyFingerprint(
                "SHA256:test-fp-A",
                panelID: panelA,
                host: "10.0.0.1",
                port: 22,
                attemptID: attemptA
            )
        }
        let challengeA = await box.nextChallenge()
        XCTAssertEqual(challengeA.panelID, panelA)

        // Queue a second challenge while challengeA is active
        let taskB = Task {
            await coordinator.verifyFingerprint(
                "SHA256:test-fp-B",
                panelID: panelB,
                host: "10.0.0.2",
                port: 22,
                attemptID: attemptB
            )
        }
        try? await Task.sleep(nanoseconds: 50_000_000)

        // Cancelling attemptA resolves taskA as false and advances queue to challengeB
        coordinator.cancelChallenges(forAttemptID: attemptA)
        let resultA = await taskA.value
        XCTAssertFalse(resultA)

        let challengeB = await box.nextChallenge()
        XCTAssertEqual(challengeB.panelID, panelB)
        coordinator.resolveChallenge(
            id: challengeB.id,
            accepted: true,
            panelID: panelB,
            fingerprint: challengeB.newFingerprintSHA256
        )
        let resultB = await taskB.value
        XCTAssertTrue(resultB)

        // Pre-cancelled attemptID immediately rejects without prompting, until cleared
        let attemptC = UUID()
        let panelC = UUID()
        coordinator.cancelChallenges(forAttemptID: attemptC)
        let preCancelled = await coordinator.verifyFingerprint(
            "SHA256:test-fp-C",
            panelID: panelC,
            host: "10.0.0.3",
            port: 22,
            attemptID: attemptC
        )
        XCTAssertFalse(preCancelled)

        coordinator.clearAttemptCancellation(attemptC)
        let taskC = Task {
            await coordinator.verifyFingerprint(
                "SHA256:test-fp-C",
                panelID: panelC,
                host: "10.0.0.3",
                port: 22,
                attemptID: attemptC
            )
        }
        let challengeC = await box.nextChallenge()
        coordinator.resolveChallenge(
            id: challengeC.id,
            accepted: false,
            panelID: panelC,
            fingerprint: challengeC.newFingerprintSHA256
        )
        let resultC = await taskC.value
        XCTAssertFalse(resultC)
    }

    func testRealOSAndFlagIconCatalogResolution() {
        // OS catalog resolution
        XCTAssertEqual(RealOSIconCatalog.resolve(osName: "Debian GNU/Linux 12", osKind: .linux)?.assetName, "os_debian")
        XCTAssertEqual(RealOSIconCatalog.resolve(osName: "Ubuntu 24.04 LTS", osKind: .linux)?.assetName, "os_ubuntu")
        XCTAssertEqual(RealOSIconCatalog.resolve(osName: "Proxmox VE 8.2", osKind: .linux)?.assetName, "os_proxmox")

        let macOS = RealOSIconCatalog.resolve(osName: "Darwin 24.0.0", osKind: .macos)
        XCTAssertEqual(macOS?.assetName, "os_macos")
        XCTAssertEqual(macOS?.isTemplate, true)

        XCTAssertEqual(RealOSIconCatalog.resolve(osName: "Windows Server 2022", osKind: .windows)?.assetName, "os_windows")
        XCTAssertEqual(RealOSIconCatalog.resolve(osName: "", osKind: .bsd)?.assetName, "os_bsd")
        XCTAssertNil(RealOSIconCatalog.resolve(osName: "", osKind: .unknown))

        // Flag catalog region normalization
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("🇭🇰"), "hk")
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("UK"), "gb")
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("新加坡"), "sg")
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("us-west"), "us")
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("gb_sct"), "gb-sct")
        XCTAssertEqual(RealFlagIconCatalog.normalizeRegionCode("  JP  "), "jp")
        XCTAssertNil(RealFlagIconCatalog.normalizeRegionCode(""))
        XCTAssertNil(RealFlagIconCatalog.normalizeRegionCode("unknown-region"))

        // Flag asset names & fallback between square and circle catalogs
        XCTAssertEqual(RealFlagIconCatalog.assetName(for: "🇭🇰", style: .square), "flag_sq_hk")
        XCTAssertEqual(RealFlagIconCatalog.assetName(for: "🇭🇰", style: .circle), "flag_ci_hk")
        XCTAssertEqual(RealFlagIconCatalog.assetName(for: "UK", style: .square), "flag_sq_gb")
        XCTAssertEqual(RealFlagIconCatalog.assetName(for: "ac", style: .square), "flag_ci_ac")
        XCTAssertNil(RealFlagIconCatalog.assetName(for: "mars-1", style: .circle))
    }

    func testMetricTimeRangePropertiesAndCacheTTL() {
        XCTAssertEqual(MetricTimeRange.allCases, [.realtime, .hours6, .hours12, .day1, .day30])
        XCTAssertEqual(MetricTimeRange.realtime.label, "实时")
        XCTAssertNil(MetricTimeRange.realtime.hours)
        XCTAssertEqual(MetricTimeRange.realtime.pingQueryHours, 1)
        XCTAssertEqual(MetricTimeRange.realtime.cacheTTL, 0)

        XCTAssertEqual(MetricTimeRange.hours6.label, "6h")
        XCTAssertEqual(MetricTimeRange.hours6.hours, 6)
        XCTAssertEqual(MetricTimeRange.hours6.pingQueryHours, 6)
        XCTAssertEqual(MetricTimeRange.hours6.cacheTTL, 60)

        XCTAssertEqual(MetricTimeRange.hours12.label, "12h")
        XCTAssertEqual(MetricTimeRange.hours12.hours, 12)
        XCTAssertEqual(MetricTimeRange.hours12.pingQueryHours, 12)
        XCTAssertEqual(MetricTimeRange.hours12.cacheTTL, 120)

        XCTAssertEqual(MetricTimeRange.day1.label, "1d")
        XCTAssertEqual(MetricTimeRange.day1.hours, 24)
        XCTAssertEqual(MetricTimeRange.day1.pingQueryHours, 24)
        XCTAssertEqual(MetricTimeRange.day1.cacheTTL, 180)

        XCTAssertEqual(MetricTimeRange.day30.label, "30d")
        XCTAssertEqual(MetricTimeRange.day30.hours, 720)
        XCTAssertEqual(MetricTimeRange.day30.pingQueryHours, 720)
        XCTAssertEqual(MetricTimeRange.day30.cacheTTL, 600)
    }

    func testKomariFixedBucketDownsamplingMetricSamplesAndPingPoints() {
        let baseTs: TimeInterval = 1_760_000_000
        // 1. Below threshold (<= 240): returned sorted without downsampling
        let small = (0..<100).map { i in
            MetricSample(
                timestamp: Date(timeIntervalSince1970: baseTs + Double(i) * 60),
                value: Double(i),
                secondaryValue: Double(i * 2)
            )
        }
        let smallOut = KomariAdapter.downsampleMetricSamples(small, rangeHours: 6)
        XCTAssertEqual(smallOut.count, 100)
        XCTAssertEqual(smallOut.first?.value, 0)
        XCTAssertEqual(smallOut.last?.value, 99)

        // 2. Large 24h series (1440 points): deterministic fixed wall-clock buckets <= 240
        let largeMetrics = (0..<1440).map { i in
            MetricSample(
                timestamp: Date(timeIntervalSince1970: baseTs + Double(i) * 60),
                value: 20.0 + Double(i % 10),
                secondaryValue: 50.0,
                tertiaryValue: 100.0
            )
        }
        let downsampledA = KomariAdapter.downsampleMetricSamples(largeMetrics, rangeHours: 24)
        let downsampledB = KomariAdapter.downsampleMetricSamples(largeMetrics.reversed(), rangeHours: 24)
        XCTAssertLessThanOrEqual(downsampledA.count, KomariAdapter.historicalDownsampleThreshold)
        XCTAssertGreaterThan(downsampledA.count, 100)
        XCTAssertEqual(downsampledA.map(\.timestamp), downsampledB.map(\.timestamp))
        XCTAssertEqual(downsampledA.map(\.value), downsampledB.map(\.value))
        XCTAssertEqual(downsampledA.first?.secondaryValue ?? 0, 50.0, accuracy: 0.001)
        XCTAssertEqual(downsampledA.first?.tertiaryValue ?? 0, 100.0, accuracy: 0.001)

        // 3. Large ping series with an all-loss window preserves -1 gap bucket
        let largePings: [PingPoint] = (0..<1200).map { i in
            let ts = Date(timeIntervalSince1970: baseTs + Double(i) * 60)
            // 30-minute total outage window in the middle
            if i >= 500 && i < 530 {
                return PingPoint(time: ts, latencyMs: -1)
            }
            return PingPoint(time: ts, latencyMs: 40 + (i % 5))
        }
        let downsampledPings = KomariAdapter.downsamplePingPoints(largePings, rangeHours: 24)
        XCTAssertLessThanOrEqual(downsampledPings.count, KomariAdapter.historicalDownsampleThreshold)
        XCTAssertTrue(downsampledPings.contains { $0.latencyMs == -1 })
        XCTAssertTrue(downsampledPings.contains { $0.latencyMs >= 40 && $0.latencyMs <= 44 })
    }

    func testKomariNegativeCapabilityCachingAndISO8601Parsing() async {
        let panel = PanelConfig(name: "Komari-Cap", type: .komari, baseURL: "https://komari.zikl.dev")
        let adapter = KomariAdapter(panel: panel)

        XCTAssertTrue(adapter.supportsPingMetricStats)
        XCTAssertTrue(adapter.supportsQueryMetrics)

        adapter.markRPC2MethodUnsupported("public:getPingMetricStats")
        XCTAssertFalse(adapter.supportsPingMetricStats)
        XCTAssertTrue(adapter.supportsQueryMetrics)

        // Calling a cached-unsupported RPC2 method throws unsupportedOperation immediately without hitting network
        do {
            _ = try await adapter.callRPC2(method: "public:getPingMetricStats", params: ["uuid": "u1"], secrets: nil)
            XCTFail("Expected cached unsupportedOperation error")
        } catch let err as PanelAdapterError {
            if case .unsupportedOperation = err {
                // expected
            } else {
                XCTFail("Unexpected PanelAdapterError: \(err)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        // Cached ISO8601 parser handles fractional seconds, basic UTC, timezone offsets, and invalid inputs
        let withFrac = KomariAdapter.parseISO8601("2026-10-26T16:31:36.456Z")
        let withoutFrac = KomariAdapter.parseISO8601("2026-10-26T16:31:36Z")
        let withOffset = KomariAdapter.parseISO8601("2026-10-27T00:31:36+08:00")
        XCTAssertNotNil(withFrac)
        XCTAssertNotNil(withoutFrac)
        XCTAssertEqual(withoutFrac, withOffset)
        XCTAssertNil(KomariAdapter.parseISO8601(""))
        XCTAssertNil(KomariAdapter.parseISO8601("not-a-date"))
        if let withoutFrac {
            XCTAssertEqual(KomariAdapter.formatISO8601(withoutFrac), "2026-10-26T16:31:36Z")
        }

        // Verify PanelHTTPClient disables HTTP/3 QUIC by default to avoid LiveContainer proxy stalls
        let client = PanelHTTPClient(panelID: panel.id)
        let req = client.buildURLRequest(url: URL(string: "https://komari.zikl.dev/api/rpc2")!)
        XCTAssertFalse(req.assumesHTTP3Capable)
    }

    @MainActor
    func testAppStateHistoryCacheTTLAdapterReuseAndDemoHistory() async {
        let appState = AppState()
        let demoPanel = PanelConfig(name: "Demo-History", type: .demo, baseURL: "https://demo.local", authMode: .guest)
        appState.panels = [demoPanel]

        // Adapter caching & reuse for identical panel config
        let adapterA = appState.adapter(for: demoPanel)
        let adapterB = appState.adapter(for: demoPanel)
        XCTAssertTrue((adapterA as AnyObject) === (adapterB as AnyObject))

        // Changing panel config invalidates cached adapter
        var modifiedPanel = demoPanel
        modifiedPanel.baseURL = "https://demo2.local"
        let adapterC = appState.adapter(for: modifiedPanel)
        XCTAssertFalse((adapterA as AnyObject) === (adapterC as AnyObject))

        let liveTimestamp = Date(timeIntervalSince1970: 1_760_000_000)
        let liveNode = ServerMonitoTests.makeNode(
            id: "\(demoPanel.id.uuidString):demo-ovh",
            panelID: demoPanel.id,
            name: "OVH",
            cpuHistory: [MetricSample(timestamp: liveTimestamp, value: 12.5)]
        )
        appState.nodesByPanel[demoPanel.id] = [liveNode]

        // Realtime range returns nil and does not pollute historyCache
        let realtimeSnap = await appState.loadNodeHistory(node: liveNode, range: .realtime)
        XCTAssertNil(realtimeSnap)
        XCTAssertNil(appState.historyCache[liveNode.id]?[.realtime])

        // 6h query populates historyCache without mutating live WS FIFO history
        let snap6h = await appState.loadNodeHistory(node: liveNode, range: .hours6)
        XCTAssertNotNil(snap6h)
        XCTAssertEqual(snap6h?.range, .hours6)
        XCTAssertFalse(snap6h?.cpuHistory.isEmpty ?? true)
        XCTAssertFalse(snap6h?.loadHistory.isEmpty ?? true)
        XCTAssertFalse(snap6h?.pingTasks.isEmpty ?? true)
        XCTAssertEqual(appState.nodesByPanel[demoPanel.id]?.first?.cpuHistory.count, 1)
        XCTAssertEqual(appState.nodesByPanel[demoPanel.id]?.first?.cpuHistory.first?.timestamp, liveTimestamp)

        // Cached snapshot is reused while within TTL
        let cachedSnap6h = await appState.loadNodeHistory(node: liveNode, range: .hours6)
        XCTAssertEqual(cachedSnap6h?.fetchedAt, snap6h?.fetchedAt)

        // Freshness check respects per-range TTL
        let staleSnapshot = NodeHistorySnapshot(
            range: .hours6,
            fetchedAt: Date().addingTimeInterval(-(MetricTimeRange.hours6.cacheTTL + 5))
        )
        XCTAssertFalse(AppState.isHistorySnapshotFresh(staleSnapshot))
        let freshSnapshot = NodeHistorySnapshot(
            range: .day30,
            fetchedAt: Date().addingTimeInterval(-120)
        )
        XCTAssertTrue(AppState.isHistorySnapshotFresh(freshSnapshot))
    }
}

private final class MockRecoveryAdapter: PanelAdapter, @unchecked Sendable {
    let panel: PanelConfig
    private let lock = NSLock()
    private var attempt = 0

    init(panel: PanelConfig) {
        self.panel = panel
    }

    func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        var next = secrets ?? PanelSecrets()
        next.sessionCookie = "refreshed_cookie"
        return next
    }

    func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        lock.lock()
        attempt += 1
        let current = attempt
        lock.unlock()

        if current == 1 {
            throw PanelAdapterError.sessionExpired("cookie expired")
        }
        if current == 2 && secrets?.sessionCookie != "refreshed_cookie" {
            throw PanelAdapterError.authenticationRequired("missing refreshed cookie")
        }
        return [ServerMonitoTests.makeNode(panelID: panel.id, name: "Recovered-Node")]
    }
}
