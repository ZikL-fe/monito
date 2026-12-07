import XCTest
@testable import Monito

final class MonitoTests: XCTestCase {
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
    func testAppStateMergeSamplesPreservesHistoryAndHandlesClockSkew() {
        let now = Date()
        let hist = [
            MetricSample(timestamp: now.addingTimeInterval(-10), value: 10),
            MetricSample(timestamp: now.addingTimeInterval(20), value: 20) // server clock +20s ahead
        ]
        // Even when live.count >= hist.count under clock skew, new live tail must still be appended
        let liveTick = [
            MetricSample(timestamp: now.addingTimeInterval(-5), value: 15),
            MetricSample(timestamp: now.addingTimeInterval(-2), value: 25),
            MetricSample(timestamp: now, value: 35)
        ]
        let merged = AppState.mergeSamples(historical: hist, live: liveTick, maxCount: 90)
        XCTAssertEqual(merged.count, 3)
        XCTAssertEqual(merged.last?.value, 35)
        XCTAssertTrue(merged[2].timestamp > merged[1].timestamp)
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
    }
}
