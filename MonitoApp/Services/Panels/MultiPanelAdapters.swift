import Foundation

// MARK: - 1. Nezha Adapter (V0 & V1)

public final class NezhaAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    public let isV1: Bool
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        isV1: Bool,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        self.isV1 = isV1
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard isV1, panel.authMode == .credentials,
              !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            return secrets
        }
        let body = try JSONSerialization.data(withJSONObject: ["username": panel.username, "password": password])
        let (data, _) = try await http.request(url: try url("/api/v1/login"), method: "POST", body: body)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let d = json["data"] as? [String: Any],
           let token = d["token"] as? String {
            var next = secrets ?? PanelSecrets()
            next.apiKey = token
            return next
        }
        return secrets
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let endpoint = isV1 ? "/api/v1/server" : "/api/v1/server/list"
        let data: Data
        do {
            (data, _) = try await http.request(url: try url(endpoint), secrets: secrets)
        } catch PanelAdapterError.sessionExpired where isV1 && panel.authMode == .credentials {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (data, _) = try await http.request(url: try url(endpoint), secrets: refreshed)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("哪吒面板返回格式异常")
        }
        let list = (root["data"] as? [[String: Any]]) ?? (root["result"] as? [[String: Any]]) ?? []
        return list.map(mapNezhaNode)
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        guard isV1 else {
            throw PanelAdapterError.unsupportedOperation("Nezha V0 不支持通过 API 编辑配置")
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "name": node.name,
            "public_note": billing.publicRemarkRaw,
            "note": billing.adminRemark
        ])
        _ = try await http.request(url: try url("/api/v1/server/\(node.remoteID)"), method: "PATCH", body: body, secrets: secrets)
    }

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        guard let wsURL = URL(string: panel.websocketBaseURL + "/api/v1/ws/terminal/\(node.remoteID)") else {
            throw PanelAdapterError.invalidURL
        }
        return WebSocketRawTerminalSession(wsURL: wsURL, http: http, secrets: secrets)
    }

    private func mapNezhaNode(_ item: [String: Any]) -> ServerNode {
        let idStr = "\(item["id"] ?? UUID().uuidString)"
        let name = (item["name"] as? String) ?? "Server \(idStr)"
        let host = (item["host"] as? [String: Any]) ?? [:]
        let state = (item["state"] as? [String: Any]) ?? [:]
        let os = (host["platform"] as? String) ?? (host["os"] as? String) ?? "Linux"
        let region = ((host["country_code"] as? String) ?? "US").uppercased()

        let cpuArr = host["cpu"] as? [String]
        let cpuName = cpuArr?.first ?? (host["cpu_model"] as? String) ?? "Unknown CPU"
        let memTotal = (host["mem_total"] as? NSNumber)?.int64Value ?? 0
        let swapTotal = (host["swap_total"] as? NSNumber)?.int64Value ?? 0
        let diskTotal = (host["disk_total"] as? NSNumber)?.int64Value ?? 0

        let temps = state["temperatures"] as? [[String: Any]]
        let temp = (temps?.first?["Temperature"] as? NSNumber)?.doubleValue

        let metrics = NodeMetrics(
            cpuPercent: (state["cpu"] as? NSNumber)?.doubleValue ?? 0,
            ramUsedBytes: (state["mem_used"] as? NSNumber)?.int64Value ?? 0,
            ramTotalBytes: memTotal,
            swapUsedBytes: (state["swap_used"] as? NSNumber)?.int64Value ?? 0,
            swapTotalBytes: swapTotal,
            diskUsedBytes: (state["disk_used"] as? NSNumber)?.int64Value ?? 0,
            diskTotalBytes: diskTotal,
            netUpBps: (state["net_out_speed"] as? NSNumber)?.int64Value ?? 0,
            netDownBps: (state["net_in_speed"] as? NSNumber)?.int64Value ?? 0,
            totalUpBytes: (state["net_out_transfer"] as? NSNumber)?.int64Value ?? 0,
            totalDownBytes: (state["net_in_transfer"] as? NSNumber)?.int64Value ?? 0,
            load1: (state["load_1"] as? NSNumber)?.doubleValue ?? 0,
            load5: (state["load_5"] as? NSNumber)?.doubleValue ?? 0,
            load15: (state["load_15"] as? NSNumber)?.doubleValue ?? 0,
            tcpConnections: (state["tcp_conn_count"] as? Int) ?? 0,
            udpConnections: (state["udp_conn_count"] as? Int) ?? 0,
            processCount: (state["process_count"] as? Int) ?? 0,
            uptimeSeconds: (state["uptime"] as? NSNumber)?.int64Value ?? 0,
            temperatureCelsius: temp,
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: nil,
            updatedAt: Date()
        )

        let publicNote = (item["public_note"] as? String) ?? ""
        return ServerNode(
            id: "\(panel.id.uuidString):\(idStr)",
            panelId: panel.id,
            panelType: panel.type,
            panelName: panel.name,
            remoteID: idStr,
            name: name,
            region: region,
            group: (item["tag"] as? String) ?? "",
            tags: [],
            weight: (item["display_index"] as? Int) ?? 0,
            isOnline: (metrics.uptimeSeconds > 0),
            isHidden: (item["hide_for_guest"] as? Bool) ?? false,
            cpuName: cpuName,
            cpuCores: cpuArr?.count ?? 1,
            arch: (host["arch"] as? String) ?? "x86_64",
            os: os,
            kernelVersion: (host["kernel_version"] as? String) ?? "",
            virtualization: (host["virtualization"] as? String) ?? "",
            ipv4: ((item["geoip"] as? [String: Any])?["ip"] as? [String: Any])?["ipv4_addr"] as? String ?? "",
            ipv6: "",
            version: (host["version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: os),
            metrics: metrics,
            billing: BillingAndPlanConfig(publicRemarkRaw: publicNote),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: isV1 ? .full : .readOnlyMonitor
        )
    }
}

// MARK: - 2. NodeGet Adapter (REST + JSON-RPC)

public final class NodeGetAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? { secrets }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        guard let url = URL(string: panel.normalizedBaseURL + "/api/nodes") else {
            throw PanelAdapterError.invalidURL
        }
        let data: Data
        do {
            (data, _) = try await http.request(url: url, secrets: secrets)
        } catch PanelAdapterError.sessionExpired where !(secrets?.password ?? "").isEmpty {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (data, _) = try await http.request(url: url, secrets: refreshed)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (json["data"] as? [[String: Any]]) ?? (json["nodes"] as? [[String: Any]]) else {
            return []
        }
        return list.map { item in
            let id = (item["id"] as? String) ?? UUID().uuidString
            let os = (item["os"] as? String) ?? "Linux"
            let metrics = NodeMetrics(
                cpuPercent: (item["cpu"] as? NSNumber)?.doubleValue ?? 0,
                ramUsedBytes: (item["mem_used"] as? NSNumber)?.int64Value ?? 0,
                ramTotalBytes: (item["mem_total"] as? NSNumber)?.int64Value ?? 0,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                diskUsedBytes: (item["disk_used"] as? NSNumber)?.int64Value ?? 0,
                diskTotalBytes: (item["disk_total"] as? NSNumber)?.int64Value ?? 0,
                netUpBps: (item["net_out"] as? NSNumber)?.int64Value ?? 0,
                netDownBps: (item["net_in"] as? NSNumber)?.int64Value ?? 0,
                totalUpBytes: (item["total_out"] as? NSNumber)?.int64Value ?? 0,
                totalDownBytes: (item["total_in"] as? NSNumber)?.int64Value ?? 0,
                load1: (item["load"] as? NSNumber)?.doubleValue ?? 0,
                load5: 0,
                load15: 0,
                tcpConnections: (item["tcp"] as? Int) ?? 0,
                udpConnections: (item["udp"] as? Int) ?? 0,
                processCount: (item["process"] as? Int) ?? 0,
                uptimeSeconds: (item["uptime"] as? NSNumber)?.int64Value ?? 0,
                temperatureCelsius: nil,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: item["latency"] as? Int,
                updatedAt: Date()
            )
            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .nodeGet,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? id,
                region: (item["region"] as? String) ?? "US",
                group: (item["group"] as? String) ?? "",
                tags: [],
                weight: 0,
                isOnline: (item["online"] as? Bool) ?? true,
                isHidden: false,
                cpuName: (item["cpu_name"] as? String) ?? "CPU",
                cpuCores: (item["cores"] as? Int) ?? 1,
                arch: (item["arch"] as? String) ?? "x86_64",
                os: os,
                kernelVersion: "",
                virtualization: "",
                ipv4: (item["ip"] as? String) ?? "",
                ipv6: "",
                version: "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: .full
            )
        }
    }

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        guard let wsURL = URL(string: panel.websocketBaseURL + "/api/ws/terminal/\(node.remoteID)") else {
            throw PanelAdapterError.invalidURL
        }
        return WebSocketRawTerminalSession(wsURL: wsURL, http: http, secrets: secrets)
    }
}

// MARK: - 3. DStatus Adapter

public final class DStatusAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? { secrets }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        guard let url = URL(string: panel.normalizedBaseURL + "/api/servers") else {
            throw PanelAdapterError.invalidURL
        }
        let (data, _) = try await http.request(url: url, secrets: secrets)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (json["data"] as? [[String: Any]]) ?? (json["servers"] as? [[String: Any]]) else {
            return []
        }
        return list.map { item in
            let id = "\(item["id"] ?? item["sid"] ?? UUID().uuidString)"
            let os = (item["os"] as? String) ?? "Linux"
            let metrics = NodeMetrics(
                cpuPercent: (item["cpu"] as? NSNumber)?.doubleValue ?? 0,
                ramUsedBytes: (item["mem_used"] as? NSNumber)?.int64Value ?? 0,
                ramTotalBytes: (item["mem_total"] as? NSNumber)?.int64Value ?? 0,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                diskUsedBytes: (item["disk_used"] as? NSNumber)?.int64Value ?? 0,
                diskTotalBytes: (item["disk_total"] as? NSNumber)?.int64Value ?? 0,
                netUpBps: (item["net_out"] as? NSNumber)?.int64Value ?? 0,
                netDownBps: (item["net_in"] as? NSNumber)?.int64Value ?? 0,
                totalUpBytes: (item["total_out"] as? NSNumber)?.int64Value ?? 0,
                totalDownBytes: (item["total_in"] as? NSNumber)?.int64Value ?? 0,
                load1: (item["load"] as? NSNumber)?.doubleValue ?? 0,
                load5: 0,
                load15: 0,
                tcpConnections: 0,
                udpConnections: 0,
                processCount: 0,
                uptimeSeconds: (item["uptime"] as? NSNumber)?.int64Value ?? 0,
                temperatureCelsius: nil,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: item["latency"] as? Int,
                updatedAt: Date()
            )
            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .dstatus,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? id,
                region: (item["country"] as? String) ?? "US",
                group: (item["group"] as? String) ?? "",
                tags: [],
                weight: 0,
                isOnline: (item["online"] as? Bool) ?? true,
                isHidden: false,
                cpuName: (item["cpu_name"] as? String) ?? "CPU",
                cpuCores: (item["cores"] as? Int) ?? 1,
                arch: (item["arch"] as? String) ?? "x86_64",
                os: os,
                kernelVersion: "",
                virtualization: "",
                ipv4: (item["ip"] as? String) ?? "",
                ipv6: "",
                version: "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: .full
            )
        }
    }
}

// MARK: - 4. Beszel Adapter (PocketBase REST API, 0.16.1+ Compatible)

public final class BeszelAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            return secrets
        }
        let body = try JSONSerialization.data(withJSONObject: ["identity": panel.username, "password": password])
        let (data, _) = try await http.request(
            url: try url("/api/collections/users/auth-with-password"),
            method: "POST",
            body: body
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let token = json["token"] as? String {
            var next = secrets ?? PanelSecrets()
            next.apiKey = token
            return next
        }
        return secrets
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        func perform(_ activeSecrets: PanelSecrets?) async throws -> Data {
            var headers: [String: String] = [:]
            if let token = activeSecrets?.apiKey, !token.isEmpty {
                headers["Authorization"] = token // PocketBase accepts raw token or Bearer
            }
            let (data, _) = try await http.request(
                url: try url("/api/collections/systems/records?perPage=200"),
                headers: headers,
                secrets: activeSecrets
            )
            return data
        }

        let data: Data
        do {
            data = try await perform(secrets)
        } catch PanelAdapterError.sessionExpired where !panel.username.isEmpty && !(secrets?.password ?? "").isEmpty {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            data = try await perform(refreshed)
        }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }

        return items.map { item in
            let id = (item["id"] as? String) ?? UUID().uuidString
            let info = (item["info"] as? [String: Any]) ?? [:]
            let statusStr = (item["status"] as? String) ?? "up"
            let cpuPct = (info["cpu"] as? NSNumber)?.doubleValue ?? 0
            let mp = (info["mp"] as? NSNumber)?.doubleValue ?? 0
            let dp = (info["dp"] as? NSNumber)?.doubleValue ?? 0
            let ramTotalBytes = Int64(((info["m"] as? NSNumber)?.doubleValue ?? 0) * 1_073_741_824)
            let ramUsedBytes = Int64(Double(ramTotalBytes) * (mp / 100.0))
            let diskTotalBytes = Int64(((info["d"] as? NSNumber)?.doubleValue ?? 0) * 1_073_741_824)
            let diskUsedBytes = Int64(Double(diskTotalBytes) * (dp / 100.0))
            let os = (info["os"] as? String) ?? "Linux"

            let metrics = NodeMetrics(
                cpuPercent: cpuPct,
                ramUsedBytes: ramUsedBytes,
                ramTotalBytes: ramTotalBytes,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                diskUsedBytes: diskUsedBytes,
                diskTotalBytes: diskTotalBytes,
                netUpBps: Int64(((info["b"] as? NSNumber)?.doubleValue ?? 0) * 1_048_576),
                netDownBps: Int64(((info["b"] as? NSNumber)?.doubleValue ?? 0) * 1_048_576),
                totalUpBytes: 0,
                totalDownBytes: 0,
                load1: (info["l1"] as? NSNumber)?.doubleValue ?? 0,
                load5: (info["l5"] as? NSNumber)?.doubleValue ?? 0,
                load15: (info["l15"] as? NSNumber)?.doubleValue ?? 0,
                tcpConnections: 0,
                udpConnections: 0,
                processCount: 0,
                uptimeSeconds: (info["u"] as? NSNumber)?.int64Value ?? 0,
                temperatureCelsius: (info["t"] as? NSNumber)?.doubleValue,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: nil,
                updatedAt: Date()
            )
            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .beszel,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? id,
                region: "US",
                group: "Beszel",
                tags: [],
                weight: 0,
                isOnline: statusStr.lowercased() == "up",
                isHidden: false,
                cpuName: (info["cm"] as? String) ?? "CPU",
                cpuCores: (info["c"] as? Int) ?? 1,
                arch: "x86_64",
                os: os,
                kernelVersion: (info["k"] as? String) ?? "",
                virtualization: "",
                ipv4: (item["host"] as? String) ?? "",
                ipv6: "",
                version: (info["v"] as? String) ?? "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: .readOnlyMonitor
            )
        }
    }
}

// MARK: - 5. BandwagonHost (搬瓦工 KiwiVM API)

public final class BandwagonAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? { secrets }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        guard !panel.veid.isEmpty, let apiKey = secrets?.apiKey, !apiKey.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请填写搬瓦工 VEID 与 API Key")
        }
        let base = panel.baseURL.isEmpty ? "https://api.64clouds.com" : panel.normalizedBaseURL
        guard let url = URL(string: "\(base)/v1/getLiveServiceInfo?veid=\(panel.veid)&api_key=\(apiKey)") else {
            throw PanelAdapterError.invalidURL
        }
        let (data, _) = try await http.request(url: url)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("KiwiVM 返回解析失败")
        }
        if let err = json["error"] as? Int, err != 0 {
            throw PanelAdapterError.serverError((json["message"] as? String) ?? "KiwiVM Error \(err)")
        }

        let vzStatus = (json["vz_status"] as? [String: Any]) ?? [:]
        let isRunning = ((vzStatus["status"] as? String) ?? "").lowercased() == "running"
        let ramTotal = (json["plan_ram"] as? NSNumber)?.int64Value ?? 0
        let ramAvailKB = Int64((vzStatus["oomguarpages"] as? String) ?? "0") ?? 0
        let diskTotal = (json["plan_disk"] as? NSNumber)?.int64Value ?? 0
        let diskUsed = (json["ve_used_disk_space_b"] as? NSNumber)?.int64Value ?? 0
        let monthlyQuota = (json["plan_monthly_data"] as? NSNumber)?.int64Value ?? 0
        let dataCounter = (json["data_counter"] as? NSNumber)?.int64Value ?? 0
        let ips = (json["ip_addresses"] as? [String]) ?? []
        let loadStr = (vzStatus["load_average"] as? String) ?? "0/0/0"
        let loads = loadStr.split(separator: "/").compactMap { Double($0) }

        let metrics = NodeMetrics(
            cpuPercent: 0,
            ramUsedBytes: max(0, ramTotal - ramAvailKB * 4096),
            ramTotalBytes: ramTotal,
            swapUsedBytes: 0,
            swapTotalBytes: (json["plan_swap"] as? NSNumber)?.int64Value ?? 0,
            diskUsedBytes: diskUsed,
            diskTotalBytes: diskTotal,
            netUpBps: 0,
            netDownBps: 0,
            totalUpBytes: dataCounter / 2,
            totalDownBytes: dataCounter / 2,
            load1: loads.first ?? 0,
            load5: loads.count > 1 ? loads[1] : 0,
            load15: loads.count > 2 ? loads[2] : 0,
            tcpConnections: 0,
            udpConnections: 0,
            processCount: Int((vzStatus["nproc"] as? String) ?? "0") ?? 0,
            uptimeSeconds: 0,
            temperatureCelsius: nil,
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: nil,
            updatedAt: Date()
        )

        var caps = NodeCapabilities.readOnlyMonitor
        caps.supportsPowerControl = true

        return [
            ServerNode(
                id: "\(panel.id.uuidString):\(panel.veid)",
                panelId: panel.id,
                panelType: .bandwagon,
                panelName: panel.name,
                remoteID: panel.veid,
                name: (json["hostname"] as? String) ?? panel.name,
                region: ((json["node_datacenter"] as? String) ?? "US").prefix(2).uppercased(),
                group: (json["node_location"] as? String) ?? "KiwiVM",
                tags: [(json["plan"] as? String) ?? ""].filter { !$0.isEmpty },
                weight: 0,
                isOnline: isRunning,
                isHidden: false,
                cpuName: "KVM Virtual CPU",
                cpuCores: 1,
                arch: "x86_64",
                os: (json["os"] as? String) ?? "Linux",
                kernelVersion: "",
                virtualization: (json["vm_type"] as? String) ?? "kvm",
                ipv4: ips.first ?? "",
                ipv6: "",
                version: "",
                osKind: .linux,
                metrics: metrics,
                billing: BillingAndPlanConfig(
                    trafficLimitBytes: monthlyQuota,
                    trafficLimitType: .sum,
                    hasPublicIPv4: !ips.isEmpty,
                    publicRemarkRaw: (json["node_location"] as? String) ?? ""
                ),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: caps
            )
        ]
    }
}

// MARK: - 6. CF-Server-Monitor Adapter

public final class CFMonitorAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? { secrets }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        guard let url = URL(string: panel.normalizedBaseURL + "/api/servers") else {
            throw PanelAdapterError.invalidURL
        }
        let (data, _) = try await http.request(url: url, secrets: secrets)
        let rawList: [[String: Any]]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rawList = arr
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = (obj["servers"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) {
            rawList = arr
        } else {
            rawList = []
        }

        return rawList.map { item in
            let id = (item["id"] as? String) ?? UUID().uuidString
            let status = (item["status"] as? [String: Any]) ?? item
            let os = (item["os"] as? String) ?? "Linux"
            let metrics = NodeMetrics(
                cpuPercent: (status["cpu"] as? NSNumber)?.doubleValue ?? 0,
                ramUsedBytes: (status["mem_used"] as? NSNumber)?.int64Value ?? 0,
                ramTotalBytes: (status["mem_total"] as? NSNumber)?.int64Value ?? 0,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                diskUsedBytes: (status["disk_used"] as? NSNumber)?.int64Value ?? 0,
                diskTotalBytes: (status["disk_total"] as? NSNumber)?.int64Value ?? 0,
                netUpBps: (status["net_out"] as? NSNumber)?.int64Value ?? 0,
                netDownBps: (status["net_in"] as? NSNumber)?.int64Value ?? 0,
                totalUpBytes: (status["total_out"] as? NSNumber)?.int64Value ?? 0,
                totalDownBytes: (status["total_in"] as? NSNumber)?.int64Value ?? 0,
                load1: (status["load1"] as? NSNumber)?.doubleValue ?? 0,
                load5: 0,
                load15: 0,
                tcpConnections: 0,
                udpConnections: 0,
                processCount: 0,
                uptimeSeconds: (status["uptime"] as? NSNumber)?.int64Value ?? 0,
                temperatureCelsius: nil,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: status["latency"] as? Int,
                updatedAt: Date()
            )
            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .cfMonitor,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? id,
                region: (item["region"] as? String) ?? "US",
                group: (item["group"] as? String) ?? "CF-Monitor",
                tags: [],
                weight: (item["weight"] as? Int) ?? 0,
                isOnline: (item["online"] as? Bool) ?? true,
                isHidden: false,
                cpuName: (item["cpu_name"] as? String) ?? "CPU",
                cpuCores: (item["cpu_cores"] as? Int) ?? 1,
                arch: (item["arch"] as? String) ?? "x86_64",
                os: os,
                kernelVersion: "",
                virtualization: "",
                ipv4: (item["ipv4"] as? String) ?? "",
                ipv6: "",
                version: "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: NodeCapabilities(
                    supportsTerminal: false,
                    supportsFiles: false,
                    supportsDocker: false,
                    supportsProcesses: false,
                    supportsVnStat: false,
                    supportsConfigEdit: true,
                    supportsPingTasks: true,
                    supportsPowerControl: false
                )
            )
        }
    }
}

// MARK: - 7. 极简探针 (Jijian-Monitor) Adapter

public final class JijianAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(
        panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.panel = panel
        let merged = panel.customHeaderDictionary.merging(customHeaders) { _, rhs in rhs }
        self.http = PanelHTTPClient(
            allowInsecureTLS: panel.allowInsecureTLS,
            panelID: panel.id,
            timeoutSeconds: timeoutSeconds,
            customHeaders: merged
        )
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard let password = secrets?.password, !password.isEmpty,
              let url = URL(string: panel.normalizedBaseURL + "/api/login") else {
            return secrets
        }
        let body = try JSONSerialization.data(withJSONObject: ["password": password])
        let (data, _) = try await http.request(url: url, method: "POST", body: body)
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let token = (json["token"] as? String) ?? ((json["data"] as? [String: Any])?["token"] as? String) {
            var next = secrets ?? PanelSecrets()
            next.apiKey = token
            return next
        }
        return secrets
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        guard let url = URL(string: panel.normalizedBaseURL + "/api/nodes") else {
            throw PanelAdapterError.invalidURL
        }
        let data: Data
        do {
            (data, _) = try await http.request(url: url, secrets: secrets)
        } catch PanelAdapterError.sessionExpired where !(secrets?.password ?? "").isEmpty {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (data, _) = try await http.request(url: url, secrets: refreshed)
        }
        let list: [[String: Any]]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            list = arr
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = (obj["nodes"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) {
            list = arr
        } else {
            list = []
        }

        return list.map { item in
            let id = "\(item["id"] ?? item["uuid"] ?? UUID().uuidString)"
            let os = (item["os"] as? String) ?? "Linux"
            let metrics = NodeMetrics(
                cpuPercent: (item["cpu"] as? NSNumber)?.doubleValue ?? 0,
                ramUsedBytes: (item["mem_used"] as? NSNumber)?.int64Value ?? 0,
                ramTotalBytes: (item["mem_total"] as? NSNumber)?.int64Value ?? 0,
                swapUsedBytes: 0,
                swapTotalBytes: 0,
                diskUsedBytes: (item["disk_used"] as? NSNumber)?.int64Value ?? 0,
                diskTotalBytes: (item["disk_total"] as? NSNumber)?.int64Value ?? 0,
                netUpBps: (item["net_tx"] as? NSNumber)?.int64Value ?? 0,
                netDownBps: (item["net_rx"] as? NSNumber)?.int64Value ?? 0,
                totalUpBytes: (item["total_tx"] as? NSNumber)?.int64Value ?? 0,
                totalDownBytes: (item["total_rx"] as? NSNumber)?.int64Value ?? 0,
                load1: (item["load"] as? NSNumber)?.doubleValue ?? 0,
                load5: 0,
                load15: 0,
                tcpConnections: 0,
                udpConnections: 0,
                processCount: 0,
                uptimeSeconds: (item["uptime"] as? NSNumber)?.int64Value ?? 0,
                temperatureCelsius: nil,
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: item["latency"] as? Int,
                updatedAt: Date()
            )
            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .jijian,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? id,
                region: (item["region"] as? String) ?? "HK",
                group: (item["group"] as? String) ?? "极简探针",
                tags: [],
                weight: (item["weight"] as? Int) ?? 0,
                isOnline: (item["online"] as? Bool) ?? true,
                isHidden: false,
                cpuName: (item["cpu_name"] as? String) ?? "CPU",
                cpuCores: (item["cpu_cores"] as? Int) ?? 1,
                arch: (item["arch"] as? String) ?? "x86_64",
                os: os,
                kernelVersion: "",
                virtualization: "",
                ipv4: (item["ipv4"] as? String) ?? "",
                ipv6: "",
                version: "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: NodeCapabilities(
                    supportsTerminal: false,
                    supportsFiles: false,
                    supportsDocker: false,
                    supportsProcesses: false,
                    supportsVnStat: false,
                    supportsConfigEdit: true,
                    supportsPingTasks: true,
                    supportsPowerControl: false
                )
            )
        }
    }
}

// MARK: - Generic WebSocket Terminal Fallback (Nezha / NodeGet / DStatus)

public final class WebSocketRawTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public let sessionID = UUID().uuidString
    public var onOutput: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private let wsURL: URL
    private let http: PanelHTTPClient
    private let secrets: PanelSecrets?
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    init(wsURL: URL, http: PanelHTTPClient, secrets: PanelSecrets?) {
        self.wsURL = wsURL
        self.http = http
        self.secrets = secrets
    }

    public func connect(cols: Int, rows: Int) async throws {
        onStateChange?(.connecting)
        let ws = http.webSocketTask(url: wsURL, secrets: secrets)
        task = ws
        ws.resume()
        onStateChange?(.connected(reattachID: sessionID))

        receiveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let msg = try await ws.receive()
                    switch msg {
                    case .data(let d): self.onOutput?(d)
                    case .string(let s):
                        if let d = s.data(using: .utf8) { self.onOutput?(d) }
                    @unknown default: break
                    }
                } catch {
                    if !Task.isCancelled { self.onStateChange?(.failed(error.localizedDescription)) }
                    break
                }
            }
        }
    }

    public func sendInput(_ data: Data) async throws {
        try await task?.send(.data(data))
    }

    public func resize(cols: Int, rows: Int) async throws {
        let json = #"{"cols":\#(cols),"rows":\#(rows)}"#
        try? await task?.send(.string(json))
    }

    public func suspend() async {
        onStateChange?(.suspended(reattachID: sessionID))
    }

    public func disconnect() async {
        receiveTask?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        onStateChange?(.closed(reason: "已断开"))
    }
}
