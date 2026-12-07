import Foundation

/// Full-featured Komari Monitor adapter aligned with `komari-monitor/komari`:
/// - Auth: `POST /api/login` (session_token cookie + 2FA) or `Authorization: Bearer <api_key>` or guest/temp_key
/// - Nodes & Live WS: `POST /api/rpc2` (`common:getNodes`, `common:getNodesLatestStatus`), `GET /api/nodes`, WS `/api/clients` ("get")
/// - Records & Ping: `/api/records/load`, `/api/task/ping`, `/api/records/ping`, `public:getPingMetricStats`
/// - Terminal WS: `/api/admin/client/:uuid/terminal` (binary PTY frames + JSON control frames + 5-min request_id reattach)
/// - Files: RPC2 `admin:fileList`, `admin:fileMkdir`, `admin:fileDelete`, `admin:fileMove` + `/api/admin/client/:uuid/file/{download,upload}`
/// - Exec: `POST /api/admin/task/exec` + `GET /api/admin/task/:task_id/result/:uuid` (powers Docker, Processes, vnStat)
/// - Config Edit: `POST /api/admin/client/:uuid/edit`
public final class KomariAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient

    public init(panel: PanelConfig) {
        self.panel = panel
        self.http = PanelHTTPClient(allowInsecureTLS: panel.allowInsecureTLS)
    }

    private func makeURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        let base = panel.normalizedBaseURL
        guard !base.isEmpty, var comps = URLComponents(string: base + path) else {
            throw PanelAdapterError.invalidURL
        }
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else { throw PanelAdapterError.invalidURL }
        return url
    }

    private func makeWSURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        let base = panel.websocketBaseURL
        guard !base.isEmpty, var comps = URLComponents(string: base + path) else {
            throw PanelAdapterError.invalidURL
        }
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else { throw PanelAdapterError.invalidURL }
        return url
    }

    private var extraCookies: [String: String] {
        panel.tempShareToken.isEmpty ? [:] : ["temp_key": panel.tempShareToken]
    }

    // MARK: - Auth

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        if panel.authMode == .apiKey, let key = secrets?.apiKey, !key.isEmpty {
            _ = try await callRPC2(method: "common:getMe", params: [:], secrets: secrets)
            return secrets
        }
        guard panel.authMode == .credentials else {
            return secrets
        }
        guard !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请输入 Komari 管理员账号和密码")
        }
        let url = try makeURL("/api/login")
        var bodyObj: [String: String] = ["username": panel.username, "password": password]
        if let totp = secrets?.twoFactorSecret, !totp.isEmpty {
            bodyObj["2fa_code"] = totp
        }
        let body = try JSONSerialization.data(withJSONObject: bodyObj)
        let (data, httpResp) = try await http.request(url: url, method: "POST", body: body, secrets: nil, extraCookies: extraCookies)

        var updated = secrets ?? PanelSecrets()
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let dataObj = json["data"] as? [String: Any],
           let cookieObj = dataObj["set-cookie"] as? [String: Any],
           let token = cookieObj["session_token"] as? String {
            updated.sessionCookie = token
        } else if let setCookie = httpResp.value(forHTTPHeaderField: "Set-Cookie"),
                  let token = extractCookieValue(named: "session_token", from: setCookie) {
            updated.sessionCookie = token
        }
        return updated
    }

    // MARK: - JSON-RPC2 Helper

    func callRPC2(method: String, params: [String: Any] = [:], secrets: PanelSecrets?) async throws -> Any {
        let url = try makeURL("/api/rpc2")
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": UUID().uuidString,
            "method": method,
            "params": params
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, _) = try await http.request(url: url, method: "POST", body: body, secrets: secrets, extraCookies: extraCookies)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("RPC2 返回非 JSON 对象")
        }
        if let err = root["error"] as? [String: Any] {
            let msg = (err["message"] as? String) ?? "RPC2 Error"
            let code = err["code"] as? Int ?? 0
            if code == -32001 || msg.lowercased().contains("unauthorized") {
                throw PanelAdapterError.sessionExpired(msg)
            }
            throw PanelAdapterError.serverError(msg)
        }
        return root["result"] ?? NSNull()
    }

    // MARK: - Nodes & Realtime Stream

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        // Fetch metadata + latest status + public ping tasks concurrently
        async let nodesRaw = callRPC2(method: "common:getNodes", params: [:], secrets: secrets)
        async let latestRaw = callRPC2(method: "common:getNodesLatestStatus", params: [:], secrets: secrets)
        async let pingTasksRaw = try? callRPC2(method: "public:getPublicPingTasks", params: [:], secrets: secrets)

        let nodesAny = try await nodesRaw
        let latestAny = try? await latestRaw
        let pingTasksAny = await pingTasksRaw

        let clientDicts = Self.extractNodeDicts(from: nodesAny)
        let latestDict = (latestAny as? [String: [String: Any]]) ?? [:]
        let pingTasks = Self.parsePingTasks(from: pingTasksAny)

        var results = clientDicts.map { raw in
            let uuid = (raw["uuid"] as? String) ?? UUID().uuidString
            let status = latestDict[uuid] ?? [:]
            return mapKomariNode(clientDict: raw, statusDict: status, pingTasks: pingTasks)
        }

        // Attach 1h ping stats for top latency badge if available
        for idx in results.indices {
            if let stats = try? await fetchPingMetricStats(uuid: results[idx].remoteID, tasks: pingTasks, secrets: secrets) {
                results[idx].pingTasks = stats
                if let first = stats.first(where: { $0.latestMs > 0 }) {
                    results[idx].metrics.latencyMs = first.latestMs
                }
            }
        }
        return results.sorted {
            if $0.weight != $1.weight { return $0.weight < $1.weight }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        var updated = node
        // Fetch recent load history (last 1 hour)
        if let url = try? makeURL("/api/recent/\(node.remoteID)"),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let arr = (root["data"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]) {
            updated = applyRecentRecords(arr, to: updated)
        } else if let loadRes = try? await callRPC2(method: "public:getRecordsByUUID", params: ["uuid": node.remoteID, "hours": 1], secrets: secrets) as? [String: Any],
                  let arr = loadRes["records"] as? [[String: Any]] {
            updated = applyRecentRecords(arr, to: updated)
        }

        // Fetch Ping Tasks & Ping History
        if let pingTasksAny = try? await callRPC2(method: "public:getPublicPingTasks", params: [:], secrets: secrets) {
            let tasks = Self.parsePingTasks(from: pingTasksAny)
            var summaries = (try? await fetchPingMetricStats(uuid: node.remoteID, tasks: tasks, secrets: secrets)) ?? []
            for idx in summaries.indices {
                let taskID = summaries[idx].id
                if let url = try? makeURL("/api/records/ping", query: [
                    URLQueryItem(name: "uuid", value: node.remoteID),
                    URLQueryItem(name: "task_id", value: String(taskID)),
                    URLQueryItem(name: "hours", value: "6")
                ]),
                   let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
                   let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let dataDict = root["data"] as? [String: Any],
                   let records = (dataDict["records"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]) {
                    summaries[idx].history = Self.parsePingHistory(records)
                }
            }
            updated.pingTasks = summaries
            if let first = summaries.first(where: { $0.latestMs > 0 }) {
                updated.metrics.latencyMs = first.latestMs
            }
        }
        return updated
    }

    /// Single shared WebSocket connection (`/api/clients`) per Komari panel!
    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        onStateChange(.connecting)
        var cachedNodes: [ServerNode] = []
        do {
            cachedNodes = try await fetchNodes(secrets: secrets)
            onUpdate(cachedNodes)
        } catch let err as PanelAdapterError {
            if case .sessionExpired(let msg) = err {
                onStateChange(.expired(msg))
                return
            }
        } catch {
            // Continue into reconnect loop
        }

        while !Task.isCancelled {
            do {
                let wsURL = try makeWSURL("/api/clients")
                let task = http.webSocketTask(url: wsURL, secrets: secrets, extraCookies: extraCookies)
                task.resume()
                onStateChange(.connected)

                // Send "get" periodically and decode pushed snapshots
                while !Task.isCancelled {
                    try await task.send(.string("get"))
                    let msg = try await task.receive()
                    if case .string(let text) = msg,
                       let data = text.data(using: .utf8),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                       let payload = root["data"] as? [String: Any] {
                        let onlineSet = Set((payload["online"] as? [String]) ?? [])
                        let reports = (payload["data"] as? [String: [String: Any]]) ?? [:]

                        if cachedNodes.isEmpty {
                            cachedNodes = (try? await fetchNodes(secrets: secrets)) ?? []
                        }
                        var nextNodes = cachedNodes
                        for idx in nextNodes.indices {
                            let uuid = nextNodes[idx].remoteID
                            nextNodes[idx].isOnline = onlineSet.contains(uuid)
                            if let report = reports[uuid] {
                                nextNodes[idx] = mergeWSReport(report, into: nextNodes[idx])
                            }
                        }
                        cachedNodes = nextNodes
                        onUpdate(nextNodes)
                    }
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                }
                task.cancel(with: .normalClosure, reason: nil)
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    // MARK: - Ping Stats

    private func fetchPingMetricStats(uuid: String, tasks: [PingTaskSummary], secrets: PanelSecrets?) async throws -> [PingTaskSummary] {
        let res = try await callRPC2(
            method: "public:getPingMetricStats",
            params: ["uuid": uuid, "hours": 1],
            secrets: secrets
        )
        guard let root = res as? [String: Any],
              let stats = root["stats"] as? [[String: Any]] else {
            return tasks
        }
        return stats.compactMap { item in
            let tidStr = (item["task_id"] as? String) ?? "\(item["task_id"] ?? 0)"
            let tid = Int(tidStr) ?? 0
            let matched = tasks.first(where: { $0.id == tid })
            let latest = (item["latest"] as? NSNumber)?.intValue ?? -1
            let avg = (item["avg"] as? NSNumber)?.intValue ?? 0
            let minV = (item["min"] as? NSNumber)?.intValue ?? 0
            let maxV = (item["max"] as? NSNumber)?.intValue ?? 0
            let p50 = (item["p50"] as? NSNumber)?.intValue
            let p99 = (item["p99"] as? NSNumber)?.intValue
            let loss = (item["loss"] as? NSNumber)?.doubleValue ?? 0
            return PingTaskSummary(
                id: tid,
                name: (item["name"] as? String) ?? matched?.name ?? "Ping #\(tid)",
                type: (item["type"] as? String) ?? matched?.type ?? "icmp",
                target: matched?.target ?? "",
                intervalSeconds: (item["interval"] as? Int) ?? matched?.intervalSeconds ?? 60,
                latestMs: latest,
                avgMs: avg,
                minMs: minV,
                maxMs: maxV,
                p50Ms: p50,
                p99Ms: p99,
                lossPercent: loss,
                history: []
            )
        }
    }

    // MARK: - Remote Files (RPC2 + HTTP Streaming)

    public func listFiles(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> [RemoteFileItem] {
        let normalized = RemotePathHelper.normalize(path)
        let res = try await callRPC2(
            method: "admin:fileList",
            params: ["uuid": node.remoteID, "path": normalized],
            secrets: secrets
        )
        let entries: [[String: Any]]
        if let arr = res as? [[String: Any]] {
            entries = arr
        } else if let dict = res as? [String: Any], let arr = (dict["entries"] as? [[String: Any]]) ?? (dict["files"] as? [[String: Any]]) {
            entries = arr
        } else {
            entries = []
        }

        let items = entries.compactMap { item -> RemoteFileItem? in
            guard let name = item["name"] as? String, !name.isEmpty, name != ".", name != ".." else { return nil }
            let isDir = (item["is_dir"] as? Bool) ?? (item["isDir"] as? Bool) ?? ((item["type"] as? String) == "dir")
            let size = (item["size"] as? NSNumber)?.int64Value ?? 0
            let modStr = (item["mod_time"] as? String) ?? (item["modified_at"] as? String) ?? ""
            let modDate = Self.parseISO8601(modStr)
            let perm = (item["mode"] as? String) ?? (item["permissions"] as? String) ?? ""
            return RemoteFileItem(
                name: name,
                path: RemotePathHelper.join(normalized, name),
                isDirectory: isDir,
                isSymlink: (item["is_symlink"] as? Bool) ?? false,
                size: size,
                modifiedAt: modDate,
                permissions: perm
            )
        }
        return items.sorted {
            if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func readFile(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> Data {
        let url = try makeURL("/api/admin/client/\(node.remoteID)/file/download", query: [
            URLQueryItem(name: "path", value: path)
        ])
        let (data, _) = try await http.request(url: url, method: "GET", secrets: secrets, extraCookies: extraCookies)
        return data
    }

    public func writeFile(node: ServerNode, path: String, data: Data, secrets: PanelSecrets?) async throws {
        let url = try makeURL("/api/admin/client/\(node.remoteID)/file/upload", query: [
            URLQueryItem(name: "path", value: path)
        ])
        _ = try await http.request(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/octet-stream"],
            body: data,
            secrets: secrets,
            extraCookies: extraCookies
        )
    }

    public func createDirectory(node: ServerNode, path: String, secrets: PanelSecrets?) async throws {
        _ = try await callRPC2(method: "admin:fileMkdir", params: ["uuid": node.remoteID, "path": path], secrets: secrets)
    }

    public func deletePath(node: ServerNode, path: String, isDirectory: Bool, secrets: PanelSecrets?) async throws {
        _ = try await callRPC2(method: "admin:fileDelete", params: ["uuid": node.remoteID, "path": path], secrets: secrets)
    }

    public func movePath(node: ServerNode, from source: String, to destination: String, secrets: PanelSecrets?) async throws {
        _ = try await callRPC2(method: "admin:fileMove", params: [
            "uuid": node.remoteID,
            "source": source,
            "destination": destination
        ], secrets: secrets)
    }

    // MARK: - Remote Exec (Docker / Processes / vnStat)

    public func executeCommand(node: ServerNode, command: String, secrets: PanelSecrets?) async throws -> String {
        let execResult = try await callRPC2(
            method: "admin:exec",
            params: ["command": command, "clients": [node.remoteID]],
            secrets: secrets
        )
        guard let dict = execResult as? [String: Any],
              let taskID = (dict["task_id"] as? String) ?? (dict["id"] as? String) else {
            throw PanelAdapterError.serverError("Komari 未返回 task_id（请检查管理员权限或 2FA）")
        }

        // Poll task result for up to 25 seconds
        for _ in 0..<50 {
            try await Task.sleep(nanoseconds: 500_000_000)
            let url = try makeURL("/api/admin/task/\(taskID)/result/\(node.remoteID)")
            if let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let obj = (json["data"] as? [String: Any]) ?? json
                if let finished = obj["finished_at"] as? String, !finished.isEmpty {
                    return (obj["result"] as? String) ?? ""
                }
                if let resultText = obj["result"] as? String, (obj["exit_code"] as? Int) != nil {
                    return resultText
                }
            }
        }
        throw PanelAdapterError.serverError("远程命令执行超时")
    }

    // MARK: - Node Config & Billing Update

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        let url = try makeURL("/api/admin/client/\(node.remoteID)/edit")
        var payload: [String: Any] = [
            "uuid": node.remoteID,
            "name": node.name,
            "group": node.group,
            "tags": billing.extraTags.joined(separator: ";"),
            "price": billing.price,
            "billing_cycle": billing.billingCycleDays,
            "auto_renewal": billing.autoRenewal,
            "currency": billing.currency,
            "traffic_limit": billing.trafficLimitBytes,
            "traffic_limit_type": billing.trafficLimitType.rawValue,
            "public_remark": billing.publicRemarkRaw,
            "remark": billing.adminRemark
        ]
        if let exp = billing.expiredAt {
            payload["expired_at"] = ISO8601DateFormatter().string(from: exp)
        } else {
            payload["expired_at"] = NSNull()
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await http.request(url: url, method: "POST", body: body, secrets: secrets, extraCookies: extraCookies)
    }

    // MARK: - Interactive Terminal WebSocket

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        var query: [URLQueryItem] = []
        if let reattachID, !reattachID.isEmpty {
            query.append(URLQueryItem(name: "request_id", value: reattachID))
            query.append(URLQueryItem(name: "client_id", value: "monito-ios"))
        }
        let wsURL = try makeWSURL("/api/admin/client/\(node.remoteID)/terminal", query: query)
        return KomariTerminalSession(wsURL: wsURL, http: http, secrets: secrets, extraCookies: extraCookies)
    }

    // MARK: - Mapping Helpers

    static func extractNodeDicts(from any: Any) -> [[String: Any]] {
        if let arr = any as? [[String: Any]] {
            return arr
        }
        if let map = any as? [String: Any] {
            if let dataArr = map["data"] as? [[String: Any]] { return dataArr }
            return map.values.compactMap { $0 as? [String: Any] }
        }
        return []
    }

    static func parsePingTasks(from any: Any?) -> [PingTaskSummary] {
        guard let arr = (any as? [[String: Any]]) ?? ((any as? [String: Any])?["data"] as? [[String: Any]]) else {
            return []
        }
        return arr.compactMap { item in
            let id = (item["id"] as? Int) ?? 0
            return PingTaskSummary(
                id: id,
                name: (item["name"] as? String) ?? "Ping #\(id)",
                type: (item["type"] as? String) ?? "icmp",
                target: (item["target"] as? String) ?? "",
                intervalSeconds: (item["interval"] as? Int) ?? 60,
                latestMs: -1,
                avgMs: 0,
                minMs: 0,
                maxMs: 0,
                lossPercent: 0
            )
        }
    }

    static func parsePingHistory(_ records: [[String: Any]]) -> [PingPoint] {
        records.compactMap { r in
            let val = (r["value"] as? Int) ?? -1
            let timeStr = (r["time"] as? String) ?? ""
            guard let date = parseISO8601(timeStr) else { return nil }
            return PingPoint(time: date, latencyMs: val)
        }
    }

    private func mapKomariNode(clientDict: [String: Any], statusDict: [String: Any], pingTasks: [PingTaskSummary]) -> ServerNode {
        let uuid = (clientDict["uuid"] as? String) ?? UUID().uuidString
        let name = (clientDict["name"] as? String) ?? uuid
        let os = (clientDict["os"] as? String) ?? "Linux"
        let tagsStr = (clientDict["tags"] as? String) ?? ""
        let tags = tagsStr.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let expiredAt = Self.parseISO8601(clientDict["expired_at"] as? String ?? "")
        let createdAt = Self.parseISO8601(clientDict["created_at"] as? String ?? "")

        let memTotal = (statusDict["ram_total"] as? NSNumber)?.int64Value ?? (clientDict["mem_total"] as? NSNumber)?.int64Value ?? 0
        let swapTotal = (statusDict["swap_total"] as? NSNumber)?.int64Value ?? (clientDict["swap_total"] as? NSNumber)?.int64Value ?? 0
        let diskTotal = (statusDict["disk_total"] as? NSNumber)?.int64Value ?? (clientDict["disk_total"] as? NSNumber)?.int64Value ?? 0

        let metrics = NodeMetrics(
            cpuPercent: (statusDict["cpu"] as? NSNumber)?.doubleValue ?? 0,
            ramUsedBytes: (statusDict["ram"] as? NSNumber)?.int64Value ?? 0,
            ramTotalBytes: memTotal,
            swapUsedBytes: (statusDict["swap"] as? NSNumber)?.int64Value ?? 0,
            swapTotalBytes: swapTotal,
            diskUsedBytes: (statusDict["disk"] as? NSNumber)?.int64Value ?? 0,
            diskTotalBytes: diskTotal,
            netUpBps: (statusDict["net_out"] as? NSNumber)?.int64Value ?? 0,
            netDownBps: (statusDict["net_in"] as? NSNumber)?.int64Value ?? 0,
            totalUpBytes: (statusDict["net_total_up"] as? NSNumber)?.int64Value ?? 0,
            totalDownBytes: (statusDict["net_total_down"] as? NSNumber)?.int64Value ?? 0,
            load1: (statusDict["load"] as? NSNumber)?.doubleValue ?? 0,
            load5: (statusDict["load5"] as? NSNumber)?.doubleValue ?? 0,
            load15: (statusDict["load15"] as? NSNumber)?.doubleValue ?? 0,
            tcpConnections: (statusDict["connections"] as? Int) ?? 0,
            udpConnections: (statusDict["connections_udp"] as? Int) ?? 0,
            processCount: (statusDict["process"] as? Int) ?? 0,
            uptimeSeconds: (statusDict["uptime"] as? NSNumber)?.int64Value ?? 0,
            temperatureCelsius: (statusDict["temp"] as? NSNumber)?.doubleValue,
            gpuAveragePercent: (statusDict["gpu"] as? NSNumber)?.doubleValue,
            gpus: [],
            latencyMs: nil,
            updatedAt: Self.parseISO8601(statusDict["time"] as? String ?? "") ?? Date()
        )

        let limitType = TrafficLimitType(rawValue: (clientDict["traffic_limit_type"] as? String) ?? "max") ?? .max
        let billing = BillingAndPlanConfig(
            startDate: createdAt,
            expiredAt: expiredAt,
            autoRenewal: (clientDict["auto_renewal"] as? Bool) ?? false,
            billingCycleDays: (clientDict["billing_cycle"] as? Int) ?? 30,
            price: (clientDict["price"] as? NSNumber)?.doubleValue ?? 0,
            currency: (clientDict["currency"] as? String) ?? "USD",
            bandwidth: "",
            trafficLimitBytes: (clientDict["traffic_limit"] as? NSNumber)?.int64Value ?? 0,
            trafficLimitType: limitType,
            hasPublicIPv4: !((clientDict["ipv4"] as? String) ?? "").isEmpty,
            hasPublicIPv6: !((clientDict["ipv6"] as? String) ?? "").isEmpty,
            networkRoutes: [],
            extraTags: tags,
            publicRemarkRaw: (clientDict["public_remark"] as? String) ?? "",
            adminRemark: (clientDict["remark"] as? String) ?? ""
        )

        let isOnline = (statusDict["online"] as? Bool) ?? (metrics.uptimeSeconds > 0 && Date().timeIntervalSince(metrics.updatedAt) < 30)
        return ServerNode(
            id: "\(panel.id.uuidString):\(uuid)",
            panelId: panel.id,
            panelType: .komari,
            panelName: panel.name,
            remoteID: uuid,
            name: name,
            region: (clientDict["region"] as? String) ?? "US",
            group: (clientDict["group"] as? String) ?? "",
            tags: tags,
            weight: (clientDict["weight"] as? Int) ?? 0,
            isOnline: isOnline,
            isHidden: (clientDict["hidden"] as? Bool) ?? false,
            cpuName: (clientDict["cpu_name"] as? String) ?? "Unknown CPU",
            cpuCores: (clientDict["cpu_cores"] as? Int) ?? 1,
            arch: (clientDict["arch"] as? String) ?? "x86_64",
            os: os,
            kernelVersion: (clientDict["kernel_version"] as? String) ?? "",
            virtualization: (clientDict["virtualization"] as? String) ?? "",
            ipv4: (clientDict["ipv4"] as? String) ?? "",
            ipv6: (clientDict["ipv6"] as? String) ?? "",
            version: (clientDict["version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: os),
            metrics: metrics,
            billing: billing,
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: pingTasks,
            capabilities: .full
        )
    }

    private func mergeWSReport(_ report: [String: Any], into existing: ServerNode) -> ServerNode {
        var node = existing
        let cpu = (report["cpu"] as? [String: Any])?["usage"] as? NSNumber
        let ram = report["ram"] as? [String: Any]
        let swap = report["swap"] as? [String: Any]
        let disk = report["disk"] as? [String: Any]
        let load = report["load"] as? [String: Any]
        let net = report["network"] as? [String: Any]
        let conn = report["connections"] as? [String: Any]
        let gpu = report["gpu"] as? [String: Any]

        let now = Date()
        if let cpuVal = cpu?.doubleValue { node.metrics.cpuPercent = cpuVal }
        if let rUsed = (ram?["used"] as? NSNumber)?.int64Value { node.metrics.ramUsedBytes = rUsed }
        if let rTot = (ram?["total"] as? NSNumber)?.int64Value, rTot > 0 { node.metrics.ramTotalBytes = rTot }
        if let sUsed = (swap?["used"] as? NSNumber)?.int64Value { node.metrics.swapUsedBytes = sUsed }
        if let sTot = (swap?["total"] as? NSNumber)?.int64Value, sTot > 0 { node.metrics.swapTotalBytes = sTot }
        if let dUsed = (disk?["used"] as? NSNumber)?.int64Value { node.metrics.diskUsedBytes = dUsed }
        if let dTot = (disk?["total"] as? NSNumber)?.int64Value, dTot > 0 { node.metrics.diskTotalBytes = dTot }
        if let up = (net?["up"] as? NSNumber)?.int64Value { node.metrics.netUpBps = up }
        if let down = (net?["down"] as? NSNumber)?.int64Value { node.metrics.netDownBps = down }
        if let tUp = (net?["totalUp"] as? NSNumber)?.int64Value { node.metrics.totalUpBytes = tUp }
        if let tDown = (net?["totalDown"] as? NSNumber)?.int64Value { node.metrics.totalDownBytes = tDown }
        if let l1 = (load?["load1"] as? NSNumber)?.doubleValue { node.metrics.load1 = l1 }
        if let l5 = (load?["load5"] as? NSNumber)?.doubleValue { node.metrics.load5 = l5 }
        if let l15 = (load?["load15"] as? NSNumber)?.doubleValue { node.metrics.load15 = l15 }
        if let tcp = conn?["tcp"] as? Int { node.metrics.tcpConnections = tcp }
        if let udp = conn?["udp"] as? Int { node.metrics.udpConnections = udp }
        if let proc = report["process"] as? Int { node.metrics.processCount = proc }
        if let uptime = (report["uptime"] as? NSNumber)?.int64Value { node.metrics.uptimeSeconds = uptime }
        if let avgGpu = (gpu?["average_usage"] as? NSNumber)?.doubleValue { node.metrics.gpuAveragePercent = avgGpu }
        node.metrics.updatedAt = now

        appendHistory(&node.cpuHistory, sample: MetricSample(timestamp: now, value: node.metrics.cpuPercent))
        appendHistory(&node.ramHistory, sample: MetricSample(timestamp: now, value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent))
        appendHistory(&node.netHistory, sample: MetricSample(timestamp: now, value: Double(node.metrics.netDownBps), secondaryValue: Double(node.metrics.netUpBps)))
        appendHistory(&node.connHistory, sample: MetricSample(timestamp: now, value: Double(node.metrics.tcpConnections), secondaryValue: Double(node.metrics.udpConnections), tertiaryValue: Double(node.metrics.processCount)))
        return node
    }

    private func applyRecentRecords(_ records: [[String: Any]], to node: ServerNode) -> ServerNode {
        var updated = node
        var cpuSamples: [MetricSample] = []
        var ramSamples: [MetricSample] = []
        var netSamples: [MetricSample] = []
        var connSamples: [MetricSample] = []

        for r in records {
            let ts = Self.parseISO8601((r["time"] as? String) ?? (r["updated_at"] as? String) ?? "") ?? Date()
            let cpu = (r["cpu"] as? NSNumber)?.doubleValue ?? 0
            let ramUsed = (r["ram"] as? NSNumber)?.doubleValue ?? 0
            let ramTot = max(1, (r["ram_total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.ramTotalBytes))
            let swapUsed = (r["swap"] as? NSNumber)?.doubleValue ?? 0
            let swapTot = max(1, (r["swap_total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.swapTotalBytes))
            let netIn = (r["net_in"] as? NSNumber)?.doubleValue ?? 0
            let netOut = (r["net_out"] as? NSNumber)?.doubleValue ?? 0
            let tcp = (r["connections"] as? NSNumber)?.doubleValue ?? 0
            let udp = (r["connections_udp"] as? NSNumber)?.doubleValue ?? 0
            let proc = (r["process"] as? NSNumber)?.doubleValue ?? 0

            cpuSamples.append(MetricSample(timestamp: ts, value: cpu))
            ramSamples.append(MetricSample(timestamp: ts, value: ramUsed / ramTot * 100.0, secondaryValue: swapUsed / swapTot * 100.0))
            netSamples.append(MetricSample(timestamp: ts, value: netIn, secondaryValue: netOut))
            connSamples.append(MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: proc))
        }
        if !cpuSamples.isEmpty { updated.cpuHistory = Array(cpuSamples.suffix(60)) }
        if !ramSamples.isEmpty { updated.ramHistory = Array(ramSamples.suffix(60)) }
        if !netSamples.isEmpty { updated.netHistory = Array(netSamples.suffix(60)) }
        if !connSamples.isEmpty { updated.connHistory = Array(connSamples.suffix(60)) }
        return updated
    }

    private func appendHistory(_ array: inout [MetricSample], sample: MetricSample, maxCount: Int = 60) {
        array.append(sample)
        if array.count > maxCount {
            array.removeFirst(array.count - maxCount)
        }
    }

    static func parseISO8601(_ str: String) -> Date? {
        guard !str.isEmpty else { return nil }
        let fmt1 = ISO8601DateFormatter()
        fmt1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fmt1.date(from: str) { return d }
        let fmt2 = ISO8601DateFormatter()
        return fmt2.date(from: str)
    }

    private func extractCookieValue(named name: String, from header: String) -> String? {
        for part in header.components(separatedBy: ";") {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\(name)=") {
                return String(trimmed.dropFirst(name.count + 1))
            }
        }
        return nil
    }
}

// MARK: - Komari WebSocket Terminal Transport

public final class KomariTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public let sessionID: String
    public var onOutput: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private let wsURL: URL
    private let http: PanelHTTPClient
    private let secrets: PanelSecrets?
    private let extraCookies: [String: String]
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var assignedRequestID: String?
    private var pendingCols: Int = 80
    private var pendingRows: Int = 24

    init(wsURL: URL, http: PanelHTTPClient, secrets: PanelSecrets?, extraCookies: [String: String]) {
        self.sessionID = UUID().uuidString
        self.wsURL = wsURL
        self.http = http
        self.secrets = secrets
        self.extraCookies = extraCookies
    }

    public func connect(cols: Int, rows: Int) async throws {
        pendingCols = max(20, cols)
        pendingRows = max(10, rows)
        onStateChange?(.connecting)

        let wsTask = http.webSocketTask(url: wsURL, secrets: secrets, extraCookies: extraCookies)
        self.task = wsTask
        wsTask.resume()

        receiveTask = Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let message = try await wsTask.receive()
                    switch message {
                    case .data(let data):
                        // Binary frame = raw PTY bytes
                        self.onOutput?(data)
                    case .string(let text):
                        self.handleTextFrame(text)
                    @unknown default:
                        break
                    }
                } catch {
                    if !Task.isCancelled {
                        self.onStateChange?(.failed(error.localizedDescription))
                    }
                    break
                }
            }
        }

        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, let task = self.task else { return }
                let hb = #"{"type":"heartbeat"}"#
                try? await task.send(.string(hb))
            }
        }
    }

    private func handleTextFrame(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else {
            // Non-JSON text frames are treated as terminal output per Komari spec
            if let raw = text.data(using: .utf8) {
                onOutput?(raw)
            }
            return
        }

        switch type {
        case "assigned":
            assignedRequestID = json["request_id"] as? String
        case "ready":
            onStateChange?(.connected(reattachID: assignedRequestID))
            Task { try? await resize(cols: pendingCols, rows: pendingRows) }
        case "abort":
            onStateChange?(.suspended(reattachID: assignedRequestID))
        case "terminate":
            onStateChange?(.closed(reason: "远端已关闭终端会话"))
            receiveTask?.cancel()
            heartbeatTask?.cancel()
        default:
            break
        }
    }

    public func sendInput(_ data: Data) async throws {
        guard let task else { return }
        try await task.send(.data(data))
    }

    public func resize(cols: Int, rows: Int) async throws {
        pendingCols = max(20, cols)
        pendingRows = max(10, rows)
        guard let task else { return }
        let payload = #"{"type":"resize","cols":\#(pendingCols),"rows":\#(pendingRows)}"#
        try await task.send(.string(payload))
    }

    public func suspend() async {
        // Keep session alive via assignedRequestID for 5-min reattach
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        onStateChange?(.suspended(reattachID: assignedRequestID))
    }

    public func disconnect() async {
        if let task {
            try? await task.send(.string(#"{"type":"terminate"}"#))
        }
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        task?.cancel(with: .normalClosure, reason: nil)
        task = nil
        onStateChange?(.closed(reason: "已断开"))
    }
}
