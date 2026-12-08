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

    func testNezhaV1AndV0NodeMappingAndTerminalFraming() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let v1Panel = PanelConfig(name: "NezhaV1", type: .nezhaV1, baseURL: "https://nz1.example.com", authMode: .credentials)
        let v1Item: [String: Any] = [
            "id": 7,
            "name": "HK-Node",
            "display_index": 12,
            "hide_for_guest": false,
            "last_active": "2025-10-09T08:53:10Z",
            "public_note": "{\"billingDataMod\":{\"amount\":\"5\"}}",
            "note": "Admin note",
            "geoip": [
                "country_code": "hk",
                "ip": [
                    "ipv4_addr": "1.2.3.4",
                    "ipv6_addr": "2001:db8::1"
                ]
            ],
            "host": [
                "platform": "Debian",
                "platform_version": "12",
                "cpu": ["Intel Xeon 4 Virtual Core"],
                "mem_total": 4_294_967_296,
                "swap_total": 1_073_741_824,
                "disk_total": 42_949_672_960,
                "arch": "amd64",
                "kernel_version": "6.1.0",
                "virtualization": "kvm",
                "version": "1.5.0"
            ],
            "state": [
                "cpu": 22.5,
                "mem_used": 1_073_741_824,
                "swap_used": 134_217_728,
                "disk_used": 10_737_418_240,
                "net_in_speed": 1024,
                "net_out_speed": 2048,
                "net_in_transfer": 5000,
                "net_out_transfer": 6000,
                "load_1": 0.4,
                "load_5": 0.3,
                "load_15": 0.2,
                "tcp_conn_count": 30,
                "udp_conn_count": 5,
                "process_count": 110,
                "uptime": 86400,
                "gpu": [33.0],
                "temperatures": [["Name": "coretemp", "Temperature": 45.5]]
            ]
        ]

        let v1Node = NezhaAdapter.mapNezhaV1Node(v1Item, panel: v1Panel, groupMap: ["7": "Prod"], now: now)
        XCTAssertTrue(v1Node.isOnline)
        XCTAssertEqual(v1Node.region, "HK")
        XCTAssertEqual(v1Node.group, "Prod")
        XCTAssertEqual(v1Node.weight, -12)
        XCTAssertEqual(v1Node.cpuCores, 4)
        XCTAssertEqual(v1Node.ipv4, "1.2.3.4")
        XCTAssertEqual(v1Node.ipv6, "2001:db8::1")
        XCTAssertEqual(v1Node.metrics.temperatureCelsius, 45.5)
        XCTAssertEqual(v1Node.metrics.gpuAveragePercent, 33.0)
        XCTAssertEqual(v1Node.billing.adminRemark, "Admin note")
        XCTAssertTrue(v1Node.capabilities.supportsTerminal)
        XCTAssertTrue(v1Node.capabilities.supportsConfigEdit)
        XCTAssertFalse(v1Node.capabilities.supportsFiles)
        XCTAssertFalse(v1Node.capabilities.supportsDocker)

        let staleItem: [String: Any] = ["id": 8, "name": "Offline", "last_active": "2025-10-09T08:50:00Z", "state": ["uptime": 99999]]
        let staleNode = NezhaAdapter.mapNezhaV1Node(staleItem, panel: v1Panel, groupMap: [:], now: now)
        XCTAssertFalse(staleNode.isOnline)

        // Binary terminal framing verification
        let inputFrame = WebSocketRawTerminalSession.encodeNezhaV1Input(Data("ls\n".utf8))
        XCTAssertEqual(inputFrame.first, 0x00)
        XCTAssertEqual(String(data: inputFrame.dropFirst(), encoding: .utf8), "ls\n")
        let resizeFrame = WebSocketRawTerminalSession.encodeNezhaV1Resize(cols: 120, rows: 40)
        XCTAssertEqual(resizeFrame.first, 0x01)
        XCTAssertEqual(String(data: resizeFrame.dropFirst(), encoding: .utf8), #"{"Cols":120,"Rows":40}"#)

        // Nezha V0 PascalCase + status key
        let v0Panel = PanelConfig(name: "NezhaV0", type: .nezhaV0, baseURL: "https://nz0.example.com", authMode: .apiKey)
        let v0Item: [String: Any] = [
            "id": 3,
            "name": "JP-V0",
            "last_active": Int64(now.timeIntervalSince1970 - 10),
            "ipv4": "8.8.8.8",
            "ipv6": "2001:db8::2",
            "host": [
                "Platform": "Ubuntu",
                "PlatformVersion": "22.04",
                "CPU": ["AMD EPYC 2 Physical Core"],
                "MemTotal": 2_147_483_648,
                "DiskTotal": 21_474_836_480,
                "CountryCode": "jp",
                "Arch": "x86_64"
            ],
            "status": [
                "CPU": 15.2,
                "MemUsed": 1_073_741_824,
                "DiskUsed": 5_368_709_120,
                "NetInSpeed": 512,
                "NetOutSpeed": 1024,
                "Uptime": 3600
            ]
        ]
        let v0Node = NezhaAdapter.mapNezhaV0Node(v0Item, panel: v0Panel, now: now)
        XCTAssertTrue(v0Node.isOnline)
        XCTAssertEqual(v0Node.region, "JP")
        XCTAssertEqual(v0Node.cpuCores, 2)
        XCTAssertEqual(v0Node.metrics.cpuPercent, 15.2)
        XCTAssertEqual(v0Node.metrics.ramUsedBytes, 1_073_741_824)
        XCTAssertEqual(v0Node.ipv4, "8.8.8.8")
        XCTAssertFalse(v0Node.capabilities.supportsTerminal)
        XCTAssertFalse(v0Node.capabilities.supportsPingTasks)
    }

    func testNodeGetTokenAndRPCResponseParsing() {
        let credPanel = PanelConfig(name: "NG", type: .nodeGet, baseURL: "https://ng.example.com", authMode: .credentials, username: "alice")
        let credSecrets = PanelSecrets(password: "s3cr3t")
        XCTAssertEqual(NodeGetAdapter.buildToken(panel: credPanel, secrets: credSecrets), "alice|s3cr3t")

        let keyPanel = PanelConfig(name: "NG", type: .nodeGet, baseURL: "https://ng.example.com", authMode: .apiKey)
        let keySecrets = PanelSecrets(apiKey: "k1:sec1")
        XCTAssertEqual(NodeGetAdapter.buildToken(panel: keyPanel, secrets: keySecrets), "k1:sec1")

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let rpcResult: [String: Any] = [
            "uuid-1": [
                "name": "SG-Node",
                "online": true,
                "static": [
                    "os": "Debian",
                    "cores": 4,
                    "mem_total": 4_000_000_000,
                    "disk_total": 40_000_000_000,
                    "ipv4": "9.9.9.9",
                    "country": "sg"
                ],
                "dynamic": [
                    "cpu": 41.5,
                    "mem_used": 2_000_000_000,
                    "disk_used": 10_000_000_000,
                    "net_in": 3000,
                    "net_out": 4000,
                    "load": [0.5, 0.4, 0.3],
                    "uptime": 7200,
                    "timestamp": Int64(now.timeIntervalSince1970)
                ]
            ]
        ]
        let nodes = NodeGetAdapter.parseNodesResponse(rpcResult, panel: keyPanel, now: now)
        XCTAssertEqual(nodes.count, 1)
        XCTAssertEqual(nodes[0].remoteID, "uuid-1")
        XCTAssertEqual(nodes[0].region, "SG")
        XCTAssertTrue(nodes[0].isOnline)
        XCTAssertEqual(nodes[0].metrics.cpuPercent, 41.5)
        XCTAssertEqual(nodes[0].metrics.load1, 0.5)
        XCTAssertTrue(nodes[0].capabilities.supportsTerminal)
        XCTAssertFalse(nodes[0].capabilities.supportsFiles)
    }

    func testDStatusMergeServersAndAllNodeStatus() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let panel = PanelConfig(name: "DS", type: .dstatus, baseURL: "https://ds.example.com", authMode: .guest)
        let serversJSON: [String: Any] = [
            "success": true,
            "data": [
                ["sid": "s1", "name": "Tokyo-1", "country": "jp", "group": "JP", "ip": "10.0.0.1"],
                ["sid": "s2", "name": "Offline-2", "country": "us", "group": "US"]
            ]
        ]
        let statusJSON: [String: Any] = [
            "success": true,
            "order": ["s2", "s1"],
            "data": [
                "s1": [
                    "sampleUpdatedAt": Int64(now.timeIntervalSince1970 * 1000) - 5_000,
                    "stat": [
                        "cpu": ["multi": 0.425, "cores": 2],
                        "mem": [
                            "virtual": ["used": 1_000_000_000, "total": 2_000_000_000],
                            "swap": ["used": 100_000_000, "total": 500_000_000]
                        ],
                        "disk": ["used": 10_000_000_000, "total": 50_000_000_000],
                        "net": [
                            "delta": ["in": 12000, "out": 24000],
                            "total": ["in": 1_000_000, "out": 2_000_000]
                        ],
                        "load": [0.11, 0.22, 0.33],
                        "uptime": 12345
                    ]
                ],
                "s2": [
                    "sampleUpdatedAt": Int64(now.timeIntervalSince1970 * 1000) - 300_000
                ]
            ]
        ]

        let nodes = DStatusAdapter.mergeServersAndStatus(serversJSON: serversJSON, statusJSON: statusJSON, panel: panel, now: now)
        XCTAssertEqual(nodes.count, 2)
        let s1 = nodes.first(where: { $0.remoteID == "s1" })!
        let s2 = nodes.first(where: { $0.remoteID == "s2" })!
        XCTAssertTrue(s1.isOnline)
        XCTAssertFalse(s2.isOnline)
        XCTAssertEqual(s1.weight, 1)
        XCTAssertEqual(s2.weight, 0)
        XCTAssertEqual(s1.metrics.cpuPercent, 42.5, accuracy: 0.01)
        XCTAssertEqual(s1.metrics.ramUsedBytes, 1_000_000_000)
        XCTAssertEqual(s1.metrics.netUpBps, 24000)
        XCTAssertFalse(s1.capabilities.supportsTerminal)
        XCTAssertFalse(s1.capabilities.supportsPingTasks)
    }

    func testBeszelSystemAndDetailsMapping() {
        let panel = PanelConfig(name: "Beszel", type: .beszel, baseURL: "https://bz.example.com", authMode: .credentials)
        let systemItem: [String: Any] = [
            "id": "sys1",
            "name": "HomeLab",
            "host": "192.168.1.50",
            "status": "up",
            "info": [
                "cpu": 18.5,
                "mp": 50.0,
                "dp": 25.0,
                "t": 8,
                "dt": 54.0,
                "bb": 250_000,
                "la": [0.35, 0.40, 0.45],
                "os": 1,
                "u": 7200,
                "m": "DeprecatedCPUName"
            ]
        ]
        let detailsItem: [String: Any] = [
            "system": "sys1",
            "memory": 17_179_869_184,
            "disk": 500_000_000_000,
            "cores": 8,
            "cpuModel": "Apple M2",
            "osName": "macOS 15.1",
            "kernel": "24.1.0",
            "arch": "arm64"
        ]

        let node = BeszelAdapter.mapSystem(systemItem, details: detailsItem, panel: panel)
        XCTAssertTrue(node.isOnline)
        XCTAssertEqual(node.os, "macOS 15.1")
        XCTAssertEqual(node.osKind, .macos)
        XCTAssertEqual(node.cpuName, "Apple M2")
        XCTAssertEqual(node.cpuCores, 8)
        XCTAssertEqual(node.metrics.temperatureCelsius, 54.0)
        XCTAssertEqual(node.metrics.ramTotalBytes, 17_179_869_184)
        XCTAssertEqual(node.metrics.ramUsedBytes, 8_589_934_592)
        XCTAssertEqual(node.metrics.diskTotalBytes, 500_000_000_000)
        XCTAssertEqual(node.metrics.load1, 0.35)
        XCTAssertEqual(node.metrics.netDownBps, 250_000)
        XCTAssertEqual(node.metrics.netUpBps, 0)
        XCTAssertFalse(node.capabilities.supportsPingTasks)
    }

    func testBandwagonKVMAndOpenVZMapping() {
        let panel = PanelConfig(name: "BWH", type: .bandwagon, baseURL: "", authMode: .apiKey, veid: "123456")
        let kvmJSON: [String: Any] = [
            "vm_type": "kvm",
            "hostname": "bwh-cn2gia",
            "ve_status": "Running",
            "node_datacenter": "USCA_6",
            "node_location": "Los Angeles, US (CN2 GIA)",
            "plan": "SPECIAL 20G KVM PROMO V5",
            "plan_ram": 1_073_741_824,
            "mem_available_kb": 524_288,
            "swap_total_kb": 262_144,
            "swap_available_kb": 131_072,
            "plan_disk": 21_474_836_480,
            "ve_used_disk_space_b": 4_000_000_000,
            "plan_monthly_data": 1_000_000_000_000,
            "data_counter": 200_000_000_000,
            "monthly_data_multiplier": 3,
            "data_next_reset": 1_762_000_000,
            "load_average": "0.12, 0.08, 0.05",
            "ip_addresses": ["23.252.1.2", "2607:f8b0::1"]
        ]

        let node = BandwagonAdapter.mapKiwiVMNode(kvmJSON, panel: panel)
        XCTAssertTrue(node.isOnline)
        XCTAssertEqual(node.region, "US")
        XCTAssertEqual(node.metrics.ramTotalBytes, 1_073_741_824)
        XCTAssertEqual(node.metrics.ramUsedBytes, 1_073_741_824 - 524_288 * 1024)
        XCTAssertEqual(node.metrics.swapTotalBytes, 262_144 * 1024)
        XCTAssertEqual(node.metrics.swapUsedBytes, 131_072 * 1024)
        XCTAssertEqual(node.metrics.load1, 0.12, accuracy: 0.001)
        XCTAssertEqual(node.metrics.load5, 0.08, accuracy: 0.001)
        XCTAssertEqual(node.metrics.load15, 0.05, accuracy: 0.001)
        XCTAssertEqual(node.billing.trafficLimitBytes, 3_000_000_000_000)
        XCTAssertEqual(node.metrics.totalUpBytes + node.metrics.totalDownBytes, 600_000_000_000)
        XCTAssertNotNil(node.billing.expiredAt)
        XCTAssertEqual(node.ipv4, "23.252.1.2")
        XCTAssertEqual(node.ipv6, "2607:f8b0::1")
        XCTAssertFalse(node.capabilities.supportsPowerControl)
    }

    func testCFMonitorMBConversionAndFields() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let panel = PanelConfig(name: "CF", type: .cfMonitor, baseURL: "https://cf.workers.dev", authMode: .apiKey)
        let appHeaders = CFMonitorAdapter.authHeaders(panel: panel, secrets: PanelSecrets(apiKey: "my-app-pass"))
        XCTAssertEqual(appHeaders["X-App-Password"], "my-app-pass")
        XCTAssertEqual(appHeaders["Authorization"], "")

        let jwtHeaders = CFMonitorAdapter.authHeaders(panel: panel, secrets: PanelSecrets(apiKey: "eyJhbGciOiJIUzI1NiJ9.abc.def"))
        XCTAssertEqual(jwtHeaders["Authorization"], "Bearer eyJhbGciOiJIUzI1NiJ9.abc.def")

        let cfItem: [String: Any] = [
            "id": "cf-1",
            "name": "Workers-Node",
            "region": "jp",
            "server_group": "Edge",
            "sort_order": 2,
            "cpu_info": "EPYC 7763",
            "cpu_cores": 2,
            "ip_v4": "1.1.1.1",
            "ip_v6": "2606:4700::1",
            "last_updated": Int64(now.timeIntervalSince1970 * 1000) - 30_000,
            "boot_time": Int64(now.timeIntervalSince1970 * 1000) - 86_400_000,
            "cpu": 19.5,
            "ram_used": 512,
            "ram_total": 2048,
            "swap_used": 64,
            "swap_total": 1024,
            "disk_used": 10240,
            "disk_total": 40960,
            "net_in_speed": 10000,
            "net_out_speed": 20000,
            "net_rx": 1_000_000,
            "net_tx": 2_000_000,
            "load_avg": "0.10 0.20 0.30",
            "tcp_conn": 40,
            "udp_conn": 6,
            "processes": 90,
            "ping_ct": 45.2,
            "loss_ct": 0.5
        ]

        let node = CFMonitorAdapter.mapCFNode(cfItem, panel: panel, now: now)
        XCTAssertTrue(node.isOnline)
        XCTAssertEqual(node.group, "Edge")
        XCTAssertEqual(node.weight, 2)
        XCTAssertEqual(node.metrics.ramTotalBytes, 2048 * 1_048_576)
        XCTAssertEqual(node.metrics.diskTotalBytes, 40960 * 1_048_576)
        XCTAssertEqual(node.metrics.uptimeSeconds, 86_400)
        XCTAssertEqual(node.metrics.load15, 0.30, accuracy: 0.001)
        XCTAssertEqual(node.pingTasks.count, 1)
        XCTAssertEqual(node.metrics.latencyMs, 45)
        XCTAssertTrue(node.capabilities.supportsConfigEdit)
        XCTAssertTrue(node.capabilities.supportsPingTasks)
    }

    func testJijianNestedMetricsAndMetadataMapping() {
        let panel = PanelConfig(name: "Jijian", type: .jijian, baseURL: "https://jj.example.com", authMode: .githubOrEmergency)
        XCTAssertEqual(JijianAdapter.emergencyPassword(from: PanelSecrets(apiKey: "legacy-pass")), "legacy-pass")
        XCTAssertEqual(JijianAdapter.emergencyPassword(from: PanelSecrets(password: "pw-123", apiKey: "legacy")), "pw-123")

        let item: [String: Any] = [
            "id": 42,
            "name": "HK-Mini",
            "country": "hk",
            "group": "Mini",
            "sort": 5,
            "online": true,
            "public": false,
            "os": "Alpine Linux",
            "kernel": "6.6.0",
            "virt": "kvm",
            "agent_version": "0.9.2",
            "mem_total": 1_073_741_824,
            "swap_total": 536_870_912,
            "disk_total": 10_737_418_240,
            "total_rx": 111_000,
            "total_tx": 222_000,
            "ipv4": "45.1.2.3",
            "ipv6": "2400::1",
            "metrics": [
                "cpu": 11.2,
                "mem_used": 268_435_456,
                "swap_used": 67_108_864,
                "disk_used": 2_147_483_648,
                "net_rx": 4096,
                "net_tx": 8192,
                "load": [0.15, 0.25, 0.35],
                "tcp": 18,
                "udp": 2,
                "procs": 55,
                "uptime": 43200
            ]
        ]

        let node = JijianAdapter.mapJijianNode(item, panel: panel)
        XCTAssertTrue(node.isOnline)
        XCTAssertTrue(node.isHidden)
        XCTAssertEqual(node.region, "HK")
        XCTAssertEqual(node.weight, 5)
        XCTAssertEqual(node.kernelVersion, "6.6.0")
        XCTAssertEqual(node.virtualization, "kvm")
        XCTAssertEqual(node.version, "0.9.2")
        XCTAssertEqual(node.metrics.cpuPercent, 11.2, accuracy: 0.01)
        XCTAssertEqual(node.metrics.ramUsedBytes, 268_435_456)
        XCTAssertEqual(node.metrics.load5, 0.25, accuracy: 0.001)
        XCTAssertEqual(node.metrics.tcpConnections, 18)
        XCTAssertEqual(node.metrics.uptimeSeconds, 43200)
        XCTAssertTrue(node.capabilities.supportsConfigEdit)
    }

    func testNezhaV1ClockSkewRFC3339NanoAndWebSocketServerNow() throws {
        let v1Panel = PanelConfig(name: "NezhaV1", type: .nezhaV1, baseURL: "https://nz1.example.com", authMode: .guest)
        // Server clock is 2 hours ahead of client clock
        let serverNowMs: Int64 = 1_760_007_200_500 // 2025-10-09T10:53:20.500Z
        let payload: [String: Any] = [
            "now": serverNowMs,
            "servers": [
                [
                    "id": 11,
                    "name": "Skewed-Online",
                    "last_active": "2025-10-09T18:53:15.123456789+08:00", // 5.37s before serverNow, 9-digit Go RFC3339Nano
                    "state": ["cpu": 12.0, "uptime": 3600]
                ],
                [
                    "id": 12,
                    "name": "ZeroTime-Offline",
                    "last_active": "0001-01-01T00:00:00Z",
                    "state": ["cpu": 0.0, "uptime": 0]
                ],
                [
                    "id": 13,
                    "name": "Stale-Offline",
                    "last_active": "2025-10-09T10:50:00Z",
                    "state": ["cpu": 0.0, "uptime": 99999]
                ]
            ]
        ]
        let rawData = try JSONSerialization.data(withJSONObject: payload)
        let snapshot = try XCTUnwrap(NezhaAdapter.parseWebSocketSnapshot(rawData))
        let serverNow = try XCTUnwrap(snapshot.serverNow)
        XCTAssertEqual(serverNow.timeIntervalSince1970, Double(serverNowMs) / 1000.0, accuracy: 0.01)

        let nodes = snapshot.servers.map {
            NezhaAdapter.mapNezhaV1Node($0, panel: v1Panel, groupMap: [:], now: serverNow)
        }
        XCTAssertEqual(nodes.count, 3)
        XCTAssertTrue(nodes[0].isOnline)
        XCTAssertFalse(nodes[1].isOnline)
        XCTAssertFalse(nodes[2].isOnline)

        // Fallback when a fork omits `now` and device clock is skewed, but live WS ticks show advancing last_active
        let skewedDeviceNow = Date(timeIntervalSince1970: 1_760_000_000)
        let activeFallback = NezhaAdapter.mapNezhaV1Node(
            snapshot.servers[0],
            panel: v1Panel,
            groupMap: [:],
            now: skewedDeviceNow,
            recentlyObservedActive: true
        )
        XCTAssertTrue(activeFallback.isOnline)

        // PascalCase LastActive + space-separated >3-digit fractional timestamp
        let customForkItem: [String: Any] = [
            "id": 14,
            "name": "CustomFork-Online",
            "LastActive": "2025-10-09 10:53:18.987654Z",
            "state": ["cpu": 5.0, "uptime": 120]
        ]
        let customForkNode = NezhaAdapter.mapNezhaV1Node(customForkItem, panel: v1Panel, groupMap: [:], now: serverNow)
        XCTAssertTrue(customForkNode.isOnline)
    }

    func testCloudflareChallengeDetectionClearanceAndCookieMatching() throws {
        let apiURL = URL(string: "https://probe.example.com/api/v1/server")!
        let wsURL = URL(string: "wss://probe.example.com:8443/api/v1/ws/server")!

        // 1. cf-mitigated: challenge header
        let headerChallenge = try XCTUnwrap(HTTPURLResponse(
            url: apiURL,
            statusCode: 403,
            httpVersion: "HTTP/1.1",
            headerFields: ["cf-mitigated": "challenge"]
        ))
        XCTAssertTrue(PanelHTTPClient.isCloudflareChallenge(response: headerChallenge, data: nil))

        // 2. HTML challenge page body
        let htmlResponse = try XCTUnwrap(HTTPURLResponse(
            url: apiURL,
            statusCode: 403,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/html"]
        ))
        let htmlBody = Data("<html><head><title>Just a moment...</title></head><body>Cloudflare /cdn-cgi/challenge-platform/</body></html>".utf8)
        XCTAssertTrue(PanelHTTPClient.isCloudflareChallenge(response: htmlResponse, data: htmlBody))

        // 3. Normal JSON 403 auth error must NOT trigger Cloudflare challenge
        let jsonBody = Data(#"{"success":false,"error":"unauthorized"}"#.utf8)
        XCTAssertFalse(PanelHTTPClient.isCloudflareChallenge(response: htmlResponse, data: jsonBody))

        // 4. WebSocket URL converts to HTTPS root page URL for WKWebView
        XCTAssertEqual(
            PanelHTTPClient.cloudflareChallengePageURL(from: wsURL).absoluteString,
            "https://probe.example.com:8443/"
        )

        // 5. CF clearance cookies & UA propagate into PanelHTTPClient and survive preservingCloudflare reset
        let panelID = UUID()
        defer { PanelCookieJarRegistry.shared.reset(for: panelID) }

        let cfCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: ".example.com",
            .path: "/",
            .name: "cf_clearance",
            .value: "cf-token-123",
            .secure: "TRUE"
        ]))
        let sessionCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "probe.example.com",
            .path: "/",
            .name: "session_token",
            .value: "old-session",
            .secure: "TRUE"
        ]))
        let safariUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15"
        PanelCookieJarRegistry.shared.storeCloudflareClearance(
            cookies: [cfCookie, sessionCookie],
            userAgent: safariUA,
            for: panelID
        )
        PanelCookieJarRegistry.shared.reset(for: panelID, preservingCloudflare: true)

        let client = PanelHTTPClient(panelID: panelID)
        let req = client.buildURLRequest(url: apiURL, secrets: PanelSecrets(cfCookies: "cf_clearance=cf-token-123", cfUserAgent: safariUA))
        XCTAssertEqual(req.value(forHTTPHeaderField: "User-Agent"), safariUA)
        let cookieHeader = req.value(forHTTPHeaderField: "Cookie") ?? ""
        XCTAssertTrue(cookieHeader.contains("cf_clearance=cf-token-123"))
        XCTAssertFalse(cookieHeader.contains("session_token=old-session"))

        // 5b. WebSocket wss:// requests normalize cookie lookup to https:// so jar cookies attach without explicit secrets.cfCookies
        XCTAssertEqual(
            PanelHTTPClient.httpCookieLookupURL(from: wsURL).absoluteString,
            "https://probe.example.com:8443/api/v1/ws/server"
        )
        let wsReq = client.buildURLRequest(url: wsURL, secrets: nil, isWebSocket: true)
        XCTAssertEqual(wsReq.value(forHTTPHeaderField: "User-Agent"), safariUA)
        XCTAssertTrue((wsReq.value(forHTTPHeaderField: "Cookie") ?? "").contains("cf_clearance=cf-token-123"))

        // 6. Host matching (including redirected hosts) & CF-only cookie selection
        XCTAssertTrue(CloudflareCookieHelper.cookieMatchesHost(cfCookie, host: "probe.example.com"))
        XCTAssertTrue(CloudflareCookieHelper.cookieMatchesHost(cfCookie, host: "example.com"))
        XCTAssertFalse(CloudflareCookieHelper.cookieMatchesHost(cfCookie, host: "evil-example.com"))

        let wwwCookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "www.other.com",
            .path: "/",
            .name: "cf_clearance",
            .value: "www-token",
            .secure: "TRUE"
        ]))
        XCTAssertTrue(CloudflareCookieHelper.cookieMatchesAnyHost(wwwCookie, hosts: ["other.com", "www.other.com"]))
        let selectedCF = CloudflareCookieHelper.selectClearanceCookies(from: [cfCookie, sessionCookie])
        XCTAssertEqual(selectedCF.map(\.name), ["cf_clearance"])
        let fallbackOnly = CloudflareCookieHelper.selectClearanceCookies(from: [sessionCookie])
        XCTAssertEqual(fallbackOnly.map(\.name), ["session_token"])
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
