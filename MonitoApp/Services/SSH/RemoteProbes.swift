import Foundation

public enum RemoteProbes {
    // MARK: - Probe Commands

    public static let linuxMetricsCommand = """
    LC_ALL=C sh -c '
    echo "===HOST==="; uname -s; uname -m; hostname; cat /etc/os-release 2>/dev/null | grep -E "^PRETTY_NAME=" | head -n1 | cut -d= -f2- | tr -d "\\""
    echo "===CPU==="; grep -m1 "model name" /proc/cpuinfo | cut -d: -f2- ; nproc; head -n1 /proc/stat
    sleep 0.25
    echo "===CPU2==="; head -n1 /proc/stat
    echo "===MEM==="; cat /proc/meminfo | grep -E "^(MemTotal|MemAvailable|SwapTotal|SwapFree):"
    echo "===LOAD==="; cat /proc/loadavg; cat /proc/uptime
    echo "===DISK==="; df -B1 -x tmpfs -x devtmpfs -x overlay -x squashfs 2>/dev/null | tail -n +2
    echo "===NET==="; cat /proc/net/dev | tail -n +3
    echo "===CONN==="; ss -t -a 2>/dev/null | wc -l; ss -u -a 2>/dev/null | wc -l; ps -e --no-headers 2>/dev/null | wc -l
    echo "===TEMP==="; cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo ""
    '
    """

    public static let windowsMetricsCommand = """
    powershell -NoProfile -Command "
    $os = Get-CimInstance Win32_OperatingSystem;
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1;
    $disk = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Measure-Object -Property Size,FreeSpace -Sum;
    $cpuLoad = ($cpu.LoadPercentage);
    $uptime = [int]((Get-Date) - $os.LastBootUpTime).TotalSeconds;
    $procs = (Get-Process).Count;
    Write-Output ('OS=' + $os.Caption);
    Write-Output ('ARCH=' + $env:PROCESSOR_ARCHITECTURE);
    Write-Output ('CPU_NAME=' + $cpu.Name);
    Write-Output ('CPU_CORES=' + $cpu.NumberOfLogicalProcessors);
    Write-Output ('CPU_PCT=' + $cpuLoad);
    Write-Output ('MEM_TOTAL=' + ($os.TotalVisibleMemorySize * 1024));
    Write-Output ('MEM_FREE=' + ($os.FreePhysicalMemory * 1024));
    Write-Output ('DISK_TOTAL=' + ($disk[0].Sum));
    Write-Output ('DISK_FREE=' + ($disk[1].Sum));
    Write-Output ('UPTIME=' + $uptime);
    Write-Output ('PROCS=' + $procs);
    "
    """

    public static let linuxProcessCommand = "LC_ALL=C ps -eo pid,user:20,pcpu,pmem,rss,stat,comm,args --sort=-pcpu 2>/dev/null | head -n 120"

    public static let windowsProcessCommand = """
    powershell -NoProfile -Command "Get-Process | Sort-Object CPU -Descending | Select-Object -First 100 Id,ProcessName,CPU,WorkingSet64 | ConvertTo-Json -Compress"
    """

    public static let dockerOverviewCommand = """
    LC_ALL=C sh -c '
    echo "===VER==="; docker version --format "{{.Server.Version}}" 2>/dev/null || echo "STOPPED"
    echo "===PS==="; docker ps -a --no-trunc --format "{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}|{{.State}}|{{.Ports}}|{{.Label \"com.docker.compose.project\"}}" 2>/dev/null
    echo "===IMG==="; docker images --format "{{.ID}}|{{.Repository}}|{{.Tag}}|{{.Size}}|{{.CreatedSince}}" 2>/dev/null
    echo "===VOL==="; docker volume ls --format "{{.Name}}|{{.Driver}}|{{.Mountpoint}}" 2>/dev/null
    echo "===NET==="; docker network ls --format "{{.ID}}|{{.Name}}|{{.Driver}}|{{.Scope}}" 2>/dev/null
    echo "===CMP==="; docker compose ls --format json 2>/dev/null || echo "[]"
    '
    """

    public static let vnStatCommand = """
    LC_ALL=C sh -c '
    if ! command -v vnstat >/dev/null 2>&1; then
      echo "NOT_INSTALLED"
      exit 0
    fi
    vnstat --json 2>/dev/null || vnstat --json d 2>/dev/null
    '
    """

    // MARK: - Parsers

    public static func parseLinuxProcesses(_ output: String) -> [ProcessInfoItem] {
        var items: [ProcessInfoItem] = []
        let lines = output.components(separatedBy: .newlines).dropFirst()
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 7, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 7, let pid = Int(parts[0]) else { continue }
            let user = String(parts[1])
            let cpu = Double(parts[2]) ?? 0
            let mem = Double(parts[3]) ?? 0
            let rssKB = Int64(parts[4]) ?? 0
            let stat = String(parts[5])
            let comm = String(parts[6])
            let args = parts.count >= 8 ? String(parts[7]) : comm
            items.append(ProcessInfoItem(
                pid: pid,
                user: user,
                name: comm,
                command: args,
                cpuPercent: cpu,
                memoryPercent: mem,
                memoryBytes: rssKB * 1024,
                status: stat
            ))
        }
        return items
    }

    public static func parseWindowsProcesses(_ output: String) -> [ProcessInfoItem] {
        guard let data = output.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else {
            return []
        }
        let array: [[String: Any]]
        if let arr = json as? [[String: Any]] {
            array = arr
        } else if let single = json as? [String: Any] {
            array = [single]
        } else {
            return []
        }
        return array.compactMap { dict in
            guard let pid = dict["Id"] as? Int else { return nil }
            let name = (dict["ProcessName"] as? String) ?? "process"
            let cpu = (dict["CPU"] as? Double) ?? 0
            let ws = (dict["WorkingSet64"] as? NSNumber)?.int64Value ?? 0
            return ProcessInfoItem(
                pid: pid,
                user: "SYSTEM",
                name: name,
                command: name,
                cpuPercent: min(100, cpu),
                memoryPercent: 0,
                memoryBytes: ws,
                status: "Running"
            )
        }
    }

    public static func parseDockerOverview(_ output: String) -> DockerOverview {
        let sections = splitSections(output)
        let ver = (sections["VER"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let running = !ver.isEmpty && ver != "STOPPED"

        let containers: [DockerContainerInfo] = (sections["PS"] ?? "")
            .components(separatedBy: .newlines)
            .compactMap { line in
                let cols = line.components(separatedBy: "|")
                guard cols.count >= 5, !cols[0].isEmpty else { return nil }
                return DockerContainerInfo(
                    id: String(cols[0].prefix(12)),
                    name: cols[1],
                    image: cols[2],
                    status: cols[3],
                    state: cols[4],
                    ports: cols.count > 5 ? cols[5] : "",
                    cpuPercent: 0,
                    memoryText: "",
                    createdAt: "",
                    composeProject: cols.count > 6 && !cols[6].isEmpty ? cols[6] : nil
                )
            }

        let images: [DockerImageInfo] = (sections["IMG"] ?? "")
            .components(separatedBy: .newlines)
            .compactMap { line in
                let cols = line.components(separatedBy: "|")
                guard cols.count >= 4, !cols[0].isEmpty else { return nil }
                return DockerImageInfo(
                    id: cols[0],
                    repository: cols[1],
                    tag: cols[2],
                    size: cols[3],
                    createdSince: cols.count > 4 ? cols[4] : ""
                )
            }

        let volumes: [DockerVolumeInfo] = (sections["VOL"] ?? "")
            .components(separatedBy: .newlines)
            .compactMap { line in
                let cols = line.components(separatedBy: "|")
                guard cols.count >= 2, !cols[0].isEmpty else { return nil }
                return DockerVolumeInfo(
                    name: cols[0],
                    driver: cols[1],
                    mountpoint: cols.count > 2 ? cols[2] : ""
                )
            }

        let networks: [DockerNetworkInfo] = (sections["NET"] ?? "")
            .components(separatedBy: .newlines)
            .compactMap { line in
                let cols = line.components(separatedBy: "|")
                guard cols.count >= 4, !cols[0].isEmpty else { return nil }
                return DockerNetworkInfo(
                    id: cols[0],
                    name: cols[1],
                    driver: cols[2],
                    scope: cols[3]
                )
            }

        var composeProjects: [DockerComposeProject] = []
        if let cmpData = (sections["CMP"] ?? "[]").trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
           let arr = try? JSONSerialization.jsonObject(with: cmpData) as? [[String: Any]] {
            composeProjects = arr.compactMap { obj in
                guard let name = obj["Name"] as? String else { return nil }
                return DockerComposeProject(
                    name: name,
                    status: (obj["Status"] as? String) ?? "",
                    configFiles: (obj["ConfigFiles"] as? String) ?? ""
                )
            }
        }

        return DockerOverview(
            daemonVersion: running ? ver : "未运行",
            containers: containers,
            images: images,
            volumes: volumes,
            networks: networks,
            composeProjects: composeProjects,
            isServiceRunning: running
        )
    }

    public static func parseVnStat(_ output: String, quotaBytes: Int64 = 0) -> VnStatSummary {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("NOT_INSTALLED") || trimmed.isEmpty {
            return VnStatSummary(
                interfaceName: "eth0",
                isInstalled: false,
                currentMonthRxBytes: 0,
                currentMonthTxBytes: 0,
                daily: [],
                monthly: [],
                monthlyQuotaBytes: quotaBytes
            )
        }
        guard let data = trimmed.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let interfaces = root["interfaces"] as? [[String: Any]],
              let iface = interfaces.first else {
            return VnStatSummary(
                interfaceName: "eth0",
                isInstalled: true,
                currentMonthRxBytes: 0,
                currentMonthTxBytes: 0,
                daily: [],
                monthly: [],
                monthlyQuotaBytes: quotaBytes
            )
        }

        let name = (iface["name"] as? String) ?? "eth0"
        let traffic = (iface["traffic"] as? [String: Any]) ?? [:]
        // vnStat v2 uses traffic.day / traffic.month with rx/tx in bytes (or KiB in v1)
        let version = (root["jsonversion"] as? String) ?? "2"
        let multiplier: Int64 = version == "1" ? 1024 : 1

        var dailyBuckets: [VnStatTrafficBucket] = []
        let dayEntries = (traffic["day"] as? [[String: Any]]) ?? (traffic["days"] as? [[String: Any]]) ?? []
        for entry in dayEntries.suffix(14) {
            let dateDict = (entry["date"] as? [String: Any]) ?? [:]
            let m = dateDict["month"] as? Int ?? 0
            let d = dateDict["day"] as? Int ?? 0
            let rx = ((entry["rx"] as? NSNumber)?.int64Value ?? 0) * multiplier
            let tx = ((entry["tx"] as? NSNumber)?.int64Value ?? 0) * multiplier
            dailyBuckets.append(VnStatTrafficBucket(label: String(format: "%02d/%02d", m, d), rxBytes: rx, txBytes: tx))
        }

        var monthlyBuckets: [VnStatTrafficBucket] = []
        let monthEntries = (traffic["month"] as? [[String: Any]]) ?? (traffic["months"] as? [[String: Any]]) ?? []
        for entry in monthEntries.suffix(12) {
            let dateDict = (entry["date"] as? [String: Any]) ?? [:]
            let y = dateDict["year"] as? Int ?? 0
            let m = dateDict["month"] as? Int ?? 0
            let rx = ((entry["rx"] as? NSNumber)?.int64Value ?? 0) * multiplier
            let tx = ((entry["tx"] as? NSNumber)?.int64Value ?? 0) * multiplier
            monthlyBuckets.append(VnStatTrafficBucket(label: String(format: "%04d-%02d", y, m), rxBytes: rx, txBytes: tx))
        }

        let curMonth = monthlyBuckets.last
        return VnStatSummary(
            interfaceName: name,
            isInstalled: true,
            currentMonthRxBytes: curMonth?.rxBytes ?? 0,
            currentMonthTxBytes: curMonth?.txBytes ?? 0,
            daily: dailyBuckets,
            monthly: monthlyBuckets,
            monthlyQuotaBytes: quotaBytes
        )
    }

    public static func parseLinuxMetricsOutput(_ output: String, existing: ServerNode) -> ServerNode {
        let sections = splitSections(output)
        var node = existing
        node.isOnline = true

        let hostLines = (sections["HOST"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        if hostLines.count >= 2 { node.arch = hostLines[1] }
        if hostLines.count >= 4 { node.os = hostLines[3] }
        node.osKind = NodeOSKind.detect(from: node.os)

        let cpuLines = (sections["CPU"] ?? "").components(separatedBy: .newlines)
        if let first = cpuLines.first, !first.isEmpty {
            node.cpuName = first.trimmingCharacters(in: .whitespaces)
        }
        if cpuLines.count >= 2, let cores = Int(cpuLines[1].trimmingCharacters(in: .whitespaces)) {
            node.cpuCores = cores
        }
        if cpuLines.count >= 3,
           let stat2 = (sections["CPU2"] ?? "").components(separatedBy: .newlines).first {
            node.metrics.cpuPercent = computeCPUUsage(stat1: cpuLines[2], stat2: stat2)
        }

        for line in (sections["MEM"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            let kbStr = parts[1].replacingOccurrences(of: "kB", with: "").trimmingCharacters(in: .whitespaces)
            let bytes = (Int64(kbStr) ?? 0) * 1024
            switch parts[0] {
            case "MemTotal": node.metrics.ramTotalBytes = bytes
            case "MemAvailable": node.metrics.ramUsedBytes = max(0, node.metrics.ramTotalBytes - bytes)
            case "SwapTotal": node.metrics.swapTotalBytes = bytes
            case "SwapFree": node.metrics.swapUsedBytes = max(0, node.metrics.swapTotalBytes - bytes)
            default: break
            }
        }

        let loadLines = (sections["LOAD"] ?? "").components(separatedBy: .newlines)
        if let l = loadLines.first?.split(separator: " "), l.count >= 3 {
            node.metrics.load1 = Double(l[0]) ?? 0
            node.metrics.load5 = Double(l[1]) ?? 0
            node.metrics.load15 = Double(l[2]) ?? 0
        }
        if loadLines.count >= 2, let upStr = loadLines[1].split(separator: " ").first, let up = Double(upStr) {
            node.metrics.uptimeSeconds = Int64(up)
        }

        var diskTotal: Int64 = 0
        var diskUsed: Int64 = 0
        var seenDevices = Set<String>()
        for line in (sections["DISK"] ?? "").components(separatedBy: .newlines) {
            let cols = line.split(omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard cols.count >= 4 else { continue }
            let dev = String(cols[0])
            if !dev.hasPrefix("/dev/") || seenDevices.contains(dev) { continue }
            seenDevices.insert(dev)
            diskTotal += Int64(cols[1]) ?? 0
            diskUsed += Int64(cols[2]) ?? 0
        }
        if diskTotal > 0 {
            node.metrics.diskTotalBytes = diskTotal
            node.metrics.diskUsedBytes = diskUsed
        }

        // Ignore virtual/Docker interfaces (docker0, veth*, br-*) for accurate host traffic!
        var totalRx: Int64 = 0
        var totalTx: Int64 = 0
        for line in (sections["NET"] ?? "").components(separatedBy: .newlines) {
            let parts = line.split(separator: ":")
            guard parts.count == 2 else { continue }
            let iface = parts[0].trimmingCharacters(in: .whitespaces)
            if iface == "lo" || iface.hasPrefix("docker") || iface.hasPrefix("veth") || iface.hasPrefix("br-") {
                continue
            }
            let nums = parts[1].split(omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard nums.count >= 9 else { continue }
            totalRx += Int64(nums[0]) ?? 0
            totalTx += Int64(nums[8]) ?? 0
        }
        let now = Date()
        let elapsed = max(1.0, now.timeIntervalSince(node.metrics.updatedAt))
        if node.metrics.totalDownBytes > 0 && totalRx >= node.metrics.totalDownBytes {
            node.metrics.netDownBps = Int64(Double(totalRx - node.metrics.totalDownBytes) / elapsed)
        }
        if node.metrics.totalUpBytes > 0 && totalTx >= node.metrics.totalUpBytes {
            node.metrics.netUpBps = Int64(Double(totalTx - node.metrics.totalUpBytes) / elapsed)
        }
        node.metrics.totalDownBytes = totalRx
        node.metrics.totalUpBytes = totalTx

        let connLines = (sections["CONN"] ?? "").components(separatedBy: .newlines).filter { !$0.isEmpty }
        if connLines.count >= 3 {
            node.metrics.tcpConnections = max(0, (Int(connLines[0].trimmingCharacters(in: .whitespaces)) ?? 1) - 1)
            node.metrics.udpConnections = max(0, (Int(connLines[1].trimmingCharacters(in: .whitespaces)) ?? 1) - 1)
            node.metrics.processCount = Int(connLines[2].trimmingCharacters(in: .whitespaces)) ?? 0
        }

        if let tempRaw = (sections["TEMP"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
           let milli = Double(tempRaw) {
            node.metrics.temperatureCelsius = milli > 1000 ? milli / 1000.0 : milli
        }

        node.metrics.updatedAt = now
        return node
    }

    public static func parseWindowsMetricsOutput(_ output: String, existing: ServerNode) -> ServerNode {
        var node = existing
        node.isOnline = true
        node.osKind = .windows
        var map: [String: String] = [:]
        for line in output.components(separatedBy: .newlines) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                map[String(parts[0]).trimmingCharacters(in: .whitespaces)] = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let os = map["OS"], !os.isEmpty { node.os = os }
        if let arch = map["ARCH"], !arch.isEmpty { node.arch = arch }
        if let cpuName = map["CPU_NAME"], !cpuName.isEmpty { node.cpuName = cpuName }
        if let cores = Int(map["CPU_CORES"] ?? "") { node.cpuCores = cores }
        if let cpuPct = Double(map["CPU_PCT"] ?? "") { node.metrics.cpuPercent = cpuPct }
        let memTotal = Int64(map["MEM_TOTAL"] ?? "") ?? 0
        let memFree = Int64(map["MEM_FREE"] ?? "") ?? 0
        if memTotal > 0 {
            node.metrics.ramTotalBytes = memTotal
            node.metrics.ramUsedBytes = max(0, memTotal - memFree)
        }
        let diskTotal = Int64(map["DISK_TOTAL"] ?? "") ?? 0
        let diskFree = Int64(map["DISK_FREE"] ?? "") ?? 0
        if diskTotal > 0 {
            node.metrics.diskTotalBytes = diskTotal
            node.metrics.diskUsedBytes = max(0, diskTotal - diskFree)
        }
        node.metrics.uptimeSeconds = Int64(map["UPTIME"] ?? "") ?? 0
        node.metrics.processCount = Int(map["PROCS"] ?? "") ?? 0
        node.metrics.updatedAt = Date()
        return node
    }

    private static func splitSections(_ text: String) -> [String: String] {
        var sections: [String: String] = [:]
        var currentKey: String?
        var buffer: [String] = []
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("===") && line.hasSuffix("===") && line.count > 6 {
                if let key = currentKey {
                    sections[key] = buffer.joined(separator: "\n")
                }
                let start = line.index(line.startIndex, offsetBy: 3)
                let end = line.index(line.endIndex, offsetBy: -3)
                currentKey = String(line[start..<end])
                buffer.removeAll()
            } else if currentKey != nil {
                buffer.append(line)
            }
        }
        if let key = currentKey {
            sections[key] = buffer.joined(separator: "\n")
        }
        return sections
    }

    private static func computeCPUUsage(stat1: String, stat2: String) -> Double {
        let p1 = stat1.split(omittingEmptySubsequences: true, whereSeparator: { $0 == " " }).dropFirst().compactMap { Double($0) }
        let p2 = stat2.split(omittingEmptySubsequences: true, whereSeparator: { $0 == " " }).dropFirst().compactMap { Double($0) }
        guard p1.count >= 4, p2.count >= 4 else { return 0 }
        let idle1 = p1[3] + (p1.count > 4 ? p1[4] : 0)
        let idle2 = p2[3] + (p2.count > 4 ? p2[4] : 0)
        let total1 = p1.reduce(0, +)
        let total2 = p2.reduce(0, +)
        let totalDelta = total2 - total1
        let idleDelta = idle2 - idle1
        guard totalDelta > 0 else { return 0 }
        return min(100, max(0, (totalDelta - idleDelta) / totalDelta * 100.0))
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
