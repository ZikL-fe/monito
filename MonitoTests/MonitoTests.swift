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
}
