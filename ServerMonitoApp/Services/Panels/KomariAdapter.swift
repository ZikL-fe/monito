import Foundation

/// Full-featured Komari Monitor adapter aligned with `komari-monitor/komari`:
/// - Auth: `POST /api/login` (session_token cookie + 2FA) or `Authorization: Bearer <api_key>` or guest/temp_key
/// - Nodes & Live WS: `POST /api/rpc2` (`common:getNodes`, `common:getNodesLatestStatus`), `GET /api/nodes`, WS `/api/clients` ("get")
/// - Records & Ping: `/api/records/load`, `/api/task/ping`, `/api/records/ping`, `public:getPingMetricStats`
/// - Terminal WS: `/api/admin/client/:uuid/terminal` (binary PTY frames + JSON control frames + 5-min request_id reattach)
/// - Files: RPC2 `admin:fileList`, `admin:fileMkdir`, `admin:fileDelete`, `admin:fileMove` + `/api/admin/client/:uuid/file/{download,upload}`
/// - Exec: `POST /api/admin/task/exec` + `GET /api/admin/task/:task_id/result/:uuid` (powers Docker, Processes, vnStat)
/// - Config Edit: `POST /api/admin/client/:uuid/edit`
/// - Server Ordering: `POST /api/admin/client/order` (and RPC2 `admin:orderClients`)
public final class KomariAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    private let http: PanelHTTPClient
    private let stateLock = NSLock()
    private var _resolvedBaseURL: String
    private var _cachedSecrets: PanelSecrets?
    private var _unsupportedRPC2Methods: Set<String> = []
    private var _cachedPingTaskDefs: (fetchedAt: Date, defs: [PingTaskDefinition])?

    private static let pingTaskDefsTTL: TimeInterval = 300
    private static let isoFormatterLock = NSLock()
    private static let isoFormatterWithFractional: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        return fmt
    }()
    private static let isoFormatterBasic: ISO8601DateFormatter = {
        let fmt = ISO8601DateFormatter()
        fmt.formatOptions = [.withInternetDateTime]
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        return fmt
    }()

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
        self._resolvedBaseURL = panel.normalizedBaseURL
    }

    private var activeBaseURL: String {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _resolvedBaseURL
    }

    private var activeWebsocketBaseURL: String {
        let base = activeBaseURL
        if base.hasPrefix("https://") {
            return "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            return "ws://" + base.dropFirst("http://".count)
        }
        return base
    }

    private func updateResolvedBaseURL(_ next: String) {
        stateLock.lock()
        _resolvedBaseURL = next
        stateLock.unlock()
    }

    private func latestSecrets(fallback: PanelSecrets?) -> PanelSecrets? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _cachedSecrets ?? fallback
    }

    private func storeCachedSecrets(_ secrets: PanelSecrets?) {
        stateLock.lock()
        _cachedSecrets = secrets
        stateLock.unlock()
    }

    public var supportsPingMetricStats: Bool {
        !isRPC2MethodUnsupported("public:getPingMetricStats")
    }

    public var supportsQueryMetrics: Bool {
        !isRPC2MethodUnsupported("public:queryMetrics")
    }

    func isRPC2MethodUnsupported(_ method: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _unsupportedRPC2Methods.contains(method)
    }

    func markRPC2MethodUnsupported(_ method: String) {
        stateLock.lock()
        _unsupportedRPC2Methods.insert(method)
        stateLock.unlock()
    }

    private func cachedPingTaskDefinitionsIfFresh(now: Date = Date()) -> [PingTaskDefinition]? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let cached = _cachedPingTaskDefs,
              now.timeIntervalSince(cached.fetchedAt) < Self.pingTaskDefsTTL else {
            return nil
        }
        return cached.defs
    }

    private func storeCachedPingTaskDefinitions(_ defs: [PingTaskDefinition], now: Date = Date()) {
        stateLock.lock()
        _cachedPingTaskDefs = (now, defs)
        stateLock.unlock()
    }

    private func makeURL(_ path: String, query: [URLQueryItem] = [], baseOverride: String? = nil) throws -> URL {
        let base = baseOverride ?? activeBaseURL
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard !base.isEmpty, var comps = URLComponents(string: base + normalizedPath) else {
            throw PanelAdapterError.invalidURL
        }
        if !query.isEmpty {
            comps.queryItems = query
        }
        guard let url = comps.url else { throw PanelAdapterError.invalidURL }
        return url
    }

    private func makeWSURL(_ path: String, query: [URLQueryItem] = []) throws -> URL {
        let base = activeWebsocketBaseURL
        let normalizedPath = path.hasPrefix("/") ? path : "/" + path
        guard !base.isEmpty, var comps = URLComponents(string: base + normalizedPath) else {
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

    /// Executes an HTTP/RPC2 request with automatic scheme fallback (for schemeless URLs)
    /// and automatic re-authentication on 401/403 when credentials are configured.
    private func performWithRecovery<T: Sendable>(
        secrets: PanelSecrets?,
        allowSchemeFallback: Bool = true,
        operation: @Sendable (PanelSecrets?) async throws -> T
    ) async throws -> T {
        let initialSecrets = latestSecrets(fallback: secrets)
        do {
            return try await operation(initialSecrets)
        } catch let err as PanelAdapterError {
            switch err {
            case .sessionExpired, .authenticationRequired:
                if panel.authMode == .credentials,
                   !panel.username.isEmpty,
                   !(initialSecrets?.password ?? "").isEmpty {
                    let refreshed = try await authenticate(secrets: initialSecrets)
                    if let refreshed {
                        storeCachedSecrets(refreshed)
                        try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
                    }
                    return try await operation(refreshed)
                }
                throw err
            case .networkError:
                if allowSchemeFallback && !panel.hasExplicitScheme {
                    let current = activeBaseURL
                    let alternate: String?
                    if current.hasPrefix("https://") {
                        alternate = "http://" + current.dropFirst("https://".count)
                    } else if current.hasPrefix("http://") {
                        alternate = "https://" + current.dropFirst("http://".count)
                    } else {
                        alternate = nil
                    }
                    if let alternate {
                        updateResolvedBaseURL(alternate)
                        do {
                            return try await operation(initialSecrets)
                        } catch {
                            updateResolvedBaseURL(current)
                            throw err
                        }
                    }
                }
                throw err
            default:
                throw err
            }
        }
    }

    // MARK: - Auth

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        if let secrets { storeCachedSecrets(secrets) }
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
        PanelCookieJarRegistry.shared.reset(for: panel.id, preservingCloudflare: true)
        let url = try makeURL("/api/login")
        var bodyObj: [String: String] = ["username": panel.username, "password": password]
        if let totp = secrets?.twoFactorSecret, !totp.isEmpty {
            bodyObj["2fa_code"] = totp
        }
        let body = try JSONSerialization.data(withJSONObject: bodyObj)
        let (data, httpResp) = try await http.request(url: url, method: "POST", body: body, secrets: secrets?.cloudflareOnly, extraCookies: extraCookies)

        var updated = secrets ?? PanelSecrets()
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let status = json["status"] as? String, status.lowercased() == "error" {
                let msg = (json["message"] as? String) ?? "登录失败"
                throw PanelAdapterError.sessionExpired(msg)
            }
            if let dataObj = json["data"] as? [String: Any],
               let cookieObj = dataObj["set-cookie"] as? [String: Any],
               let token = cookieObj["session_token"] as? String, !token.isEmpty {
                updated.sessionCookie = token
            }
        }
        if (updated.sessionCookie ?? "").isEmpty,
           let headerFields = httpResp.allHeaderFields as? [String: String],
           let respURL = httpResp.url ?? URL(string: activeBaseURL) {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: respURL)
            if let token = cookies.first(where: { $0.name == "session_token" })?.value, !token.isEmpty {
                updated.sessionCookie = token
            }
        }
        if (updated.sessionCookie ?? "").isEmpty,
           let setCookie = httpResp.value(forHTTPHeaderField: "Set-Cookie"),
           let token = extractCookieValue(named: "session_token", from: setCookie) {
            updated.sessionCookie = token
        }
        storeCachedSecrets(updated)
        return updated
    }

    // MARK: - JSON-RPC2 Helper

    func callRPC2(method: String, params: [String: Any] = [:], secrets: PanelSecrets?) async throws -> Any {
        if isRPC2MethodUnsupported(method) {
            throw PanelAdapterError.unsupportedOperation("RPC2 method \(method) unsupported (cached -32601)")
        }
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
            if code == -32601 || msg.lowercased().contains("method not found") {
                markRPC2MethodUnsupported(method)
                throw PanelAdapterError.unsupportedOperation(msg)
            }
            if code == -32001 || msg.lowercased().contains("unauthorized") {
                throw PanelAdapterError.sessionExpired(msg)
            }
            throw PanelAdapterError.serverError(msg)
        }
        return root["result"] ?? NSNull()
    }

    // MARK: - Nodes & Realtime Stream

    private struct PingTaskDefinition: Sendable {
        let summary: PingTaskSummary
        let clients: [String]

        func applies(to uuid: String) -> Bool {
            clients.isEmpty || clients.contains(uuid)
        }
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        try await performWithRecovery(secrets: secrets) { activeSecrets in
            var clientDicts: [[String: Any]] = []
            var latestDict: [String: [String: Any]] = [:]
            var primaryError: Error?

            // 1. Primary: Komari JSON-RPC2 (common:getNodes + common:getNodesLatestStatus + cached ping task defs in parallel)
            async let pingTaskDefsTask = fetchPublicPingTaskDefinitionsWithClients(secrets: activeSecrets)
            do {
                async let nodesRaw = callRPC2(method: "common:getNodes", params: [:], secrets: activeSecrets)
                async let latestRaw = callRPC2(method: "common:getNodesLatestStatus", params: [:], secrets: activeSecrets)
                let nodesAny = try await nodesRaw
                clientDicts = Self.extractNodeDicts(from: nodesAny)
                if let latestAny = try? await latestRaw as? [String: [String: Any]] {
                    latestDict = latestAny
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .cloudflareChallenge, .sessionExpired, .authenticationRequired:
                    throw err
                default:
                    primaryError = err
                }
            } catch {
                primaryError = error
            }

            // 2. Fallback: REST GET /api/nodes
            if clientDicts.isEmpty {
                if let restNodes = try? await fetchNodesViaREST(secrets: activeSecrets), !restNodes.isEmpty {
                    clientDicts = restNodes
                }
            }

            // 3. Fallback: REST GET /api/public (and /api/clients JSON if proxied)
            if clientDicts.isEmpty {
                if let publicNodes = try? await fetchNodesViaEndpoint("/api/public", secrets: activeSecrets), !publicNodes.isEmpty {
                    clientDicts = publicNodes
                } else if let clientsNodes = try? await fetchNodesViaEndpoint("/api/clients", secrets: activeSecrets), !clientsNodes.isEmpty {
                    clientDicts = clientsNodes
                }
            }

            if clientDicts.isEmpty, let primaryError {
                throw primaryError
            }

            let pingTaskDefs = await pingTaskDefsTask

            // If latestDict is empty (e.g. REST fallback or RPC2 latest status failed), try one-shot WS /api/clients snapshot
            if latestDict.isEmpty && !clientDicts.isEmpty {
                if let wsSnapshot = await fetchOneShotClientStatusSnapshot(secrets: activeSecrets) {
                    latestDict = wsSnapshot
                }
            }

            var results = clientDicts.map { raw in
                let uuid = (raw["uuid"] as? String) ?? (raw["id"] as? String) ?? UUID().uuidString
                let status = latestDict[uuid] ?? (raw["status"] as? [String: Any]) ?? [:]
                let nodeTaskDefs = pingTaskDefs.filter { $0.applies(to: uuid) }.map(\.summary)
                return mapKomariNode(clientDict: raw, statusDict: status, pingTasks: nodeTaskDefs)
            }

            // Fallback per-node recent load ONLY for online nodes whose status metrics are genuinely missing
            await withTaskGroup(of: (Int, [[String: Any]]?).self) { group in
                for idx in results.indices where results[idx].isOnline && results[idx].metrics.ramTotalBytes == 0 && results[idx].metrics.uptimeSeconds == 0 {
                    let uuid = results[idx].remoteID
                    group.addTask {
                        let recent = await self.fetchRecentLoadRecords(uuid: uuid, secrets: activeSecrets)
                        return (idx, recent.isEmpty ? nil : recent)
                    }
                }
                for await (idx, recent) in group {
                    if let recent, let latest = recent.last {
                        results[idx] = self.mergeWSReport(latest, into: results[idx])
                        results[idx] = self.applyRecentRecords(recent, to: results[idx])
                    }
                }
            }

            // Do NOT block fetchNodes() on N× per-node fetchBestPingSummaries when common:getNodesLatestStatus
            // already provides ping summaries (or on large panels). If none of the nodes received ping summaries
            // from latestDict and public:getPingMetricStats is supported, attach lightweight stats concurrently.
            let hasStatusPingSummaries = results.contains { !$0.pingTasks.isEmpty }
            if !hasStatusPingSummaries && supportsPingMetricStats {
                await withTaskGroup(of: (Int, [PingTaskSummary]?).self) { group in
                    for idx in results.indices where results[idx].isOnline {
                        let uuid = results[idx].remoteID
                        let existingTasks = results[idx].pingTasks
                        let nodeTaskDefs = pingTaskDefs.filter { $0.applies(to: uuid) }.map(\.summary)
                        group.addTask {
                            let stats = (try? await self.fetchPingMetricStats(
                                uuid: uuid,
                                tasks: existingTasks.isEmpty ? nodeTaskDefs : existingTasks,
                                hours: 1,
                                secrets: activeSecrets
                            )) ?? []
                            return (idx, stats.isEmpty ? nil : stats)
                        }
                    }
                    for await (idx, stats) in group {
                        if let stats, !stats.isEmpty {
                            results[idx].pingTasks = stats
                        }
                        if let first = results[idx].pingTasks.first(where: { $0.latestMs >= 0 }) {
                            results[idx].metrics.latencyMs = first.latestMs
                        }
                    }
                }
            }

            return NodeOrderHelper.sortByWeight(results)
        }
    }

    private func fetchNodeMetadataOnly(secrets: PanelSecrets?) async -> [ServerNode] {
        var clientDicts: [[String: Any]] = []
        if let nodesAny = try? await callRPC2(method: "common:getNodes", params: [:], secrets: secrets) {
            clientDicts = Self.extractNodeDicts(from: nodesAny)
        } else if let restNodes = try? await fetchNodesViaREST(secrets: secrets) {
            clientDicts = restNodes
        }
        guard !clientDicts.isEmpty else { return [] }
        let pingTaskDefs = cachedPingTaskDefinitionsIfFresh() ?? []
        let mapped = clientDicts.map { raw -> ServerNode in
            let uuid = (raw["uuid"] as? String) ?? (raw["id"] as? String) ?? UUID().uuidString
            let status = (raw["status"] as? [String: Any]) ?? [:]
            let nodeTaskDefs = pingTaskDefs.filter { $0.applies(to: uuid) }.map(\.summary)
            return mapKomariNode(clientDict: raw, statusDict: status, pingTasks: nodeTaskDefs)
        }
        return NodeOrderHelper.sortByWeight(mapped)
    }

    private func fetchNodesViaREST(secrets: PanelSecrets?) async throws -> [[String: Any]] {
        try await fetchNodesViaEndpoint("/api/nodes", secrets: secrets)
    }

    private func fetchNodesViaEndpoint(_ path: String, secrets: PanelSecrets?) async throws -> [[String: Any]] {
        let url = try makeURL(path)
        let (data, _) = try await http.request(url: url, secrets: secrets, extraCookies: extraCookies)
        let json = try JSONSerialization.jsonObject(with: data)
        return Self.extractNodeDicts(from: json)
    }

    private func fetchOneShotClientStatusSnapshot(secrets: PanelSecrets?) async -> [String: [String: Any]]? {
        guard let wsURL = try? makeWSURL("/api/clients") else { return nil }
        guard let task = try? await http.openWebSocketTask(url: wsURL, secrets: secrets, extraCookies: extraCookies, timeout: 6) else {
            return nil
        }
        defer { task.cancel(with: .normalClosure, reason: nil) }
        do {
            let msg = try await withAsyncTimeout(seconds: 6) {
                try await task.send(.string("get"))
                return try await withTaskCancellationHandler {
                    try await task.receive()
                } onCancel: {
                    task.cancel(with: .goingAway, reason: nil)
                }
            }
            let textPayload: String?
            switch msg {
            case .string(let text): textPayload = text
            case .data(let data): textPayload = String(data: data, encoding: .utf8)
            @unknown default: textPayload = nil
            }
            guard let textPayload,
                  let data = textPayload.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let payload = (root["data"] as? [String: Any]) ?? (root["reports"] as? [String: Any]) ?? root as [String: Any]?,
                  let reports = (payload["data"] as? [String: [String: Any]]) ?? (payload["clients"] as? [String: [String: Any]]) else {
                return nil
            }
            let onlineSet = Set((payload["online"] as? [String]) ?? [])
            var normalized: [String: [String: Any]] = [:]
            for (uuid, report) in reports {
                var enriched = Self.flattenWSReport(report)
                if !onlineSet.isEmpty {
                    enriched["online"] = onlineSet.contains(uuid)
                }
                normalized[uuid] = enriched
            }
            return normalized
        } catch {
            return nil
        }
    }

    public func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        let activeSecrets = latestSecrets(fallback: secrets)
        var updated = node

        // Real-time detail view uses 1h ping window (historical 6h/12h/1d/30d are queried via fetchNodeHistory)
        async let recentLoadTask = fetchRecentLoadRecords(uuid: node.remoteID, secrets: activeSecrets)
        async let pingTaskDefsTask = fetchPublicPingTaskDefinitions(filterNodeUUID: node.remoteID, secrets: activeSecrets)
        async let pingStatsTask = fetchPingMetricStatsIfSupported(uuid: node.remoteID, tasks: node.pingTasks, hours: 1, secrets: activeSecrets)
        async let pingRecordsTask = fetchPingRecordsBundle(uuid: node.remoteID, hours: 1, secrets: activeSecrets)

        let (recentArr, taskDefs, statsSummaries, pingBundle) = await (recentLoadTask, pingTaskDefsTask, pingStatsTask, pingRecordsTask)

        if !recentArr.isEmpty {
            updated = applyRecentRecords(recentArr, to: updated)
        }

        let downsampledRecords = pingBundle.recordsByTask.mapValues { points in
            Self.downsamplePingPoints(points, rangeHours: 1)
        }

        let mergedPing = Self.mergePingSummaries(
            nodeUUID: node.remoteID,
            existing: node.pingTasks,
            taskDefs: taskDefs,
            stats: statsSummaries,
            bundleTasks: pingBundle.tasks,
            recordsByTask: downsampledRecords
        )

        if !mergedPing.isEmpty {
            updated.pingTasks = mergedPing
            if let first = mergedPing.first(where: { $0.latestMs >= 0 }) {
                updated.metrics.latencyMs = first.latestMs
            }
        }
        return updated
    }

    public func fetchNodeHistory(
        node: ServerNode,
        range: MetricTimeRange,
        secrets: PanelSecrets?
    ) async throws -> NodeHistorySnapshot? {
        guard let hours = range.hours else { return nil }

        return try await performWithRecovery(secrets: secrets) { activeSecrets in
            async let loadRecordsTask = fetchHistoricalLoadRecords(uuid: node.remoteID, hours: hours, secrets: activeSecrets)
            async let pingTaskDefsTask = fetchPublicPingTaskDefinitions(filterNodeUUID: node.remoteID, secrets: activeSecrets)
            async let pingStatsTask = fetchPingMetricStatsIfSupported(uuid: node.remoteID, tasks: node.pingTasks, hours: hours, secrets: activeSecrets)
            async let pingBundleTask = fetchPingRecordsBundle(uuid: node.remoteID, hours: hours, preferQueryMetrics: true, secrets: activeSecrets)

            let (loadRecords, taskDefs, statsSummaries, pingBundle) = await (
                loadRecordsTask,
                pingTaskDefsTask,
                pingStatsTask,
                pingBundleTask
            )

            let parsedLoad = Self.extractLoadHistories(
                from: loadRecords,
                ramTotalBytes: node.metrics.ramTotalBytes,
                swapTotalBytes: node.metrics.swapTotalBytes,
                rangeHours: hours
            )

            let metadataHints = node.pingTasks.map { existing in
                PingTaskSummary(
                    id: existing.id,
                    name: existing.name,
                    type: existing.type,
                    target: existing.target,
                    intervalSeconds: existing.intervalSeconds,
                    latestMs: -1,
                    avgMs: 0,
                    minMs: 0,
                    maxMs: 0,
                    lossPercent: 0
                )
            }

            let historicalPingTasks = Self.buildHistoricalPingSummaries(
                taskDefs: taskDefs.isEmpty ? metadataHints : taskDefs,
                metadataHints: metadataHints,
                stats: statsSummaries,
                bundleTasks: pingBundle.tasks,
                rawRecordsByTask: pingBundle.recordsByTask,
                rangeHours: hours
            )

            return NodeHistorySnapshot(
                range: range,
                fetchedAt: Date(),
                cpuHistory: parsedLoad.cpu,
                ramHistory: parsedLoad.ram,
                netHistory: parsedLoad.net,
                connHistory: parsedLoad.conn,
                loadHistory: parsedLoad.load,
                pingTasks: historicalPingTasks
            )
        }
    }

    /// Single shared WebSocket connection (`/api/clients`) per Komari panel with HTTP fallback & watchdog.
    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        storeCachedSecrets(secrets)
        onStateChange(.connecting)

        var activeSecrets = secrets
        if panel.authMode == .credentials, (activeSecrets?.sessionCookie ?? "").isEmpty {
            do {
                if let authed = try await authenticate(secrets: activeSecrets) {
                    activeSecrets = authed
                    try? await KeychainStore.shared.saveSecrets(authed, for: panel.id)
                }
            } catch let err as PanelAdapterError {
                if case .cloudflareChallenge(let challengeURL, let msg) = err {
                    onStateChange(.cloudflareChallenge(challengeURL, msg))
                    return
                }
                if case .sessionExpired(let msg) = err {
                    onStateChange(.expired(msg))
                    return
                }
                if case .authenticationRequired(let msg) = err {
                    onStateChange(.expired(msg))
                    return
                }
            } catch {
                // Continue into reconnect loop on transient network error
            }
        }

        var cachedNodes: [ServerNode] = []
        do {
            cachedNodes = try await fetchNodes(secrets: activeSecrets)
            activeSecrets = latestSecrets(fallback: activeSecrets)
            if !cachedNodes.isEmpty {
                onUpdate(cachedNodes)
                onStateChange(.connected)
            }
        } catch let err as PanelAdapterError {
            if case .cloudflareChallenge(let challengeURL, let msg) = err {
                onStateChange(.cloudflareChallenge(challengeURL, msg))
                return
            }
            if case .sessionExpired(let msg) = err {
                onStateChange(.expired(msg))
                return
            }
            if case .authenticationRequired(let msg) = err {
                onStateChange(.expired(msg))
                return
            }
        } catch {
            // Continue into reconnect loop
        }

        var tickCount = 0
        var backoffSeconds: Double = 2.0
        var pendingMetadataTask: Task<[ServerNode], Never>?

        defer {
            pendingMetadataTask?.cancel()
        }

        while !Task.isCancelled {
            do {
                let wsURL = try makeWSURL("/api/clients")
                let wsTask = try await http.openWebSocketTask(
                    url: wsURL,
                    secrets: latestSecrets(fallback: activeSecrets),
                    extraCookies: extraCookies,
                    timeout: min(http.effectiveTimeout, 15)
                )
                backoffSeconds = 2.0
                onStateChange(.connected)

                defer {
                    wsTask.cancel(with: .normalClosure, reason: nil)
                }

                // Send "get" periodically and decode pushed snapshots with bounded timeout
                while !Task.isCancelled {
                    let frameTimeout = min(http.effectiveTimeout, 12)
                    let msg = try await withAsyncTimeout(seconds: frameTimeout) {
                        try await wsTask.send(.string("get"))
                        return try await withTaskCancellationHandler {
                            try await wsTask.receive()
                        } onCancel: {
                            wsTask.cancel(with: .goingAway, reason: nil)
                        }
                    }

                    let textPayload: String?
                    switch msg {
                    case .string(let text):
                        textPayload = text
                    case .data(let data):
                        textPayload = String(data: data, encoding: .utf8)
                    @unknown default:
                        textPayload = nil
                    }

                    if let text = textPayload,
                       let data = text.data(using: .utf8),
                       let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                        let payload = (root["data"] as? [String: Any]) ?? root
                        let onlineSet = Set((payload["online"] as? [String]) ?? [])
                        let reports = (payload["data"] as? [String: [String: Any]])
                            ?? (payload["clients"] as? [String: [String: Any]])
                            ?? [:]

                        if cachedNodes.isEmpty {
                            let freshMetadata = await fetchNodeMetadataOnly(secrets: latestSecrets(fallback: activeSecrets))
                            if !freshMetadata.isEmpty {
                                cachedNodes = Self.mergeMetadataPreservingHistory(existing: cachedNodes, incoming: freshMetadata)
                            }
                        } else if tickCount > 0 && tickCount % 24 == 0 && pendingMetadataTask == nil {
                            let secretsSnapshot = latestSecrets(fallback: activeSecrets)
                            pendingMetadataTask = Task { [weak self] in
                                guard let self else { return [] }
                                return await self.fetchNodeMetadataOnly(secrets: secretsSnapshot)
                            }
                        }

                        if let task = pendingMetadataTask, task.isCancelled == false {
                            // Non-blocking check: only await if we've reached the next tick after spawning, or harvest when ready
                            if tickCount % 24 == 1 {
                                let freshMetadata = await task.value
                                pendingMetadataTask = nil
                                if !freshMetadata.isEmpty {
                                    cachedNodes = Self.mergeMetadataPreservingHistory(existing: cachedNodes, incoming: freshMetadata)
                                }
                            }
                        }

                        var nextNodes = cachedNodes
                        for idx in nextNodes.indices {
                            let uuid = nextNodes[idx].remoteID
                            if !onlineSet.isEmpty {
                                nextNodes[idx].isOnline = onlineSet.contains(uuid)
                            }
                            if let report = reports[uuid] {
                                if onlineSet.isEmpty, let onlineFlag = report["online"] as? Bool {
                                    nextNodes[idx].isOnline = onlineFlag
                                }
                                nextNodes[idx] = mergeWSReport(report, into: nextNodes[idx])
                            }
                        }

                        tickCount += 1
                        if tickCount % 12 == 0 {
                            nextNodes = await refreshPingStatsForNodes(nextNodes, secrets: latestSecrets(fallback: activeSecrets))
                        }

                        cachedNodes = nextNodes
                        onUpdate(nextNodes)
                    }
                    try await Task.sleep(nanoseconds: 2_500_000_000)
                }
            } catch {
                if Task.isCancelled { return }
                if let adapterErr = error as? PanelAdapterError {
                    if case .cloudflareChallenge(let challengeURL, let msg) = adapterErr {
                        onStateChange(.cloudflareChallenge(challengeURL, msg))
                        return
                    }
                    if case .sessionExpired(let msg) = adapterErr {
                        if panel.authMode == .credentials {
                            do {
                                if let authed = try await authenticate(secrets: latestSecrets(fallback: activeSecrets)) {
                                    activeSecrets = authed
                                    try? await KeychainStore.shared.saveSecrets(authed, for: panel.id)
                                    continue
                                }
                            } catch PanelAdapterError.cloudflareChallenge(let challengeURL, let cfMsg) {
                                onStateChange(.cloudflareChallenge(challengeURL, cfMsg))
                                return
                            } catch {
                                // Fall through to .expired(msg)
                            }
                        }
                        onStateChange(.expired(msg))
                        return
                    }
                    if case .authenticationRequired(let msg) = adapterErr {
                        onStateChange(.expired(msg))
                        return
                    }
                }

                onStateChange(.reconnecting)

                // HTTP fallback polling so node list & node detail keep refreshing even if WS is dropped by proxy
                do {
                    let polled = try await fetchNodes(secrets: latestSecrets(fallback: activeSecrets))
                    activeSecrets = latestSecrets(fallback: activeSecrets)
                    if !polled.isEmpty {
                        cachedNodes = Self.mergeMetadataPreservingHistory(existing: cachedNodes, incoming: polled)
                        backoffSeconds = 2.0
                        onStateChange(.connected)
                        onUpdate(cachedNodes)
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        continue
                    }
                } catch let err as PanelAdapterError {
                    if case .cloudflareChallenge(let challengeURL, let msg) = err {
                        onStateChange(.cloudflareChallenge(challengeURL, msg))
                        return
                    }
                    if case .sessionExpired(let msg) = err {
                        onStateChange(.expired(msg))
                        return
                    }
                    if case .authenticationRequired(let msg) = err {
                        onStateChange(.expired(msg))
                        return
                    }
                } catch {
                    // Fall through to exponential backoff
                }

                let sleepNs = UInt64(backoffSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: sleepNs)
                backoffSeconds = min(20.0, backoffSeconds * 1.8)
            }
        }
    }

    // MARK: - Ping Stats & Load Records Helpers

    private func fetchPublicPingTaskDefinitionsWithClients(secrets: PanelSecrets?) async -> [PingTaskDefinition] {
        if let cached = cachedPingTaskDefinitionsIfFresh() {
            return cached
        }
        if let rpcRes = try? await callRPC2(method: "public:getPublicPingTasks", params: [:], secrets: secrets) {
            let parsed = Self.parsePingTaskDefinitions(from: rpcRes)
            storeCachedPingTaskDefinitions(parsed)
            return parsed
        }
        if let url = try? makeURL("/api/task/ping"),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let json = try? JSONSerialization.jsonObject(with: data) {
            let parsed = Self.parsePingTaskDefinitions(from: json)
            if !parsed.isEmpty {
                storeCachedPingTaskDefinitions(parsed)
                return parsed
            }
        }
        if let adminRes = try? await callRPC2(method: "admin:getAllPingTasks", params: [:], secrets: secrets) {
            let parsed = Self.parsePingTaskDefinitions(from: adminRes)
            if !parsed.isEmpty {
                storeCachedPingTaskDefinitions(parsed)
                return parsed
            }
        }
        return []
    }

    private func fetchPublicPingTaskDefinitions(filterNodeUUID: String? = nil, secrets: PanelSecrets?) async -> [PingTaskSummary] {
        let defs = await fetchPublicPingTaskDefinitionsWithClients(secrets: secrets)
        guard let filterNodeUUID else { return defs.map(\.summary) }
        return defs.filter { $0.applies(to: filterNodeUUID) }.map(\.summary)
    }

    private func fetchRecentLoadRecords(uuid: String, secrets: PanelSecrets?) async -> [[String: Any]] {
        // Match Komari real-time seed order: prioritize /api/recent/:uuid (same cadence/schema as WS ticks),
        // then /api/recent?uuid= and RPC2 common:getNodeRecentStatus; only fall back to coarse /api/records/load.
        if let url = try? makeURL("/api/recent/\(uuid)"),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let json = try? JSONSerialization.jsonObject(with: data) {
            if let arr = json as? [[String: Any]], !arr.isEmpty {
                return arr
            }
            if let root = json as? [String: Any],
               let arr = (root["data"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]), !arr.isEmpty {
                return arr
            }
        }
        if let url = try? makeURL("/api/recent", query: [URLQueryItem(name: "uuid", value: uuid)]),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let json = try? JSONSerialization.jsonObject(with: data) {
            if let arr = json as? [[String: Any]], !arr.isEmpty {
                return arr
            }
            if let root = json as? [String: Any],
               let arr = (root["data"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]), !arr.isEmpty {
                return arr
            }
        }
        if let res = try? await callRPC2(method: "common:getNodeRecentStatus", params: ["uuid": uuid], secrets: secrets) {
            if let arr = res as? [[String: Any]], !arr.isEmpty { return arr }
            if let dict = res as? [String: Any],
               let arr = (dict["data"] as? [[String: Any]]) ?? (dict["records"] as? [[String: Any]]) ?? (dict[uuid] as? [[String: Any]]) ?? (dict["list"] as? [[String: Any]]), !arr.isEmpty {
                return arr
            }
        }
        if let url = try? makeURL("/api/records/load", query: [
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "hours", value: "1")
        ]),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let dataDict = root["data"] as? [String: Any]
            if let arr = (dataDict?["records"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]), !arr.isEmpty {
                return arr
            }
        }
        if let loadRes = try? await callRPC2(method: "public:getRecordsByUUID", params: ["uuid": uuid, "hours": 1], secrets: secrets) as? [String: Any],
           let arr = (loadRes["records"] as? [[String: Any]]) ?? (loadRes["data"] as? [[String: Any]]), !arr.isEmpty {
            return arr
        }
        return []
    }

    private func fetchHistoricalLoadRecords(uuid: String, hours: Int, secrets: PanelSecrets?) async -> [[String: Any]] {
        // 1. Primary REST endpoint (works on BOTH Komari v0.x and v1.x; v1.x auto-rollups to <=500 points)
        if let url = try? makeURL("/api/records/load", query: [
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "hours", value: String(hours))
        ]),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let dataDict = root["data"] as? [String: Any]
            if let arr = (dataDict?["records"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]), !arr.isEmpty {
                return arr
            }
        }
        // 2. Fallback RPC2 public:getRecordsByUUID
        if let loadRes = try? await callRPC2(method: "public:getRecordsByUUID", params: ["uuid": uuid, "hours": hours], secrets: secrets) as? [String: Any],
           let arr = (loadRes["records"] as? [[String: Any]]) ?? (loadRes["data"] as? [[String: Any]]), !arr.isEmpty {
            return arr
        }
        // 3. Fallback v1.x RPC2 public:queryMetrics (skipped if cached -32601)
        if supportsQueryMetrics,
           let res = try? await callRPC2(
               method: "public:queryMetrics",
               params: [
                   "metric_keys": [
                       "cpu.usage",
                       "memory.used",
                       "swap.used",
                       "load.average",
                       "net.in.rate",
                       "net.out.rate",
                       "connections.tcp",
                       "connections.udp",
                       "process.count"
                   ],
                   "entity_id": uuid,
                   "hours": hours,
                   "max_points": 200,
                   "aggregation": "avg",
                   "fill_empty": true
               ],
               secrets: secrets
           ) {
            let parsed = Self.parseLoadQueryMetrics(res)
            if !parsed.isEmpty { return parsed }
        }
        return []
    }

    private func fetchPingRecordsBundle(
        uuid: String,
        hours: Int,
        preferQueryMetrics: Bool = false,
        secrets: PanelSecrets?
    ) async -> (tasks: [PingTaskSummary], recordsByTask: [Int: [PingPoint]]) {
        var parsedTasks: [PingTaskSummary] = []
        var grouped: [Int: [PingPoint]] = [:]

        // 0. For historical ranges (6h/12h/1d/30d), try v1.x server-downsampled RPC2 public:queryMetrics first
        // if not cached as unsupported (-32601), avoiding tens of thousands of raw rows on 30d.
        if preferQueryMetrics && supportsQueryMetrics,
           let res = try? await callRPC2(
               method: "public:queryMetrics",
               params: [
                   "metric_keys": ["ping.latency_ms"],
                   "entity_id": uuid,
                   "hours": hours,
                   "max_points": 200,
                   "aggregation": "avg",
                   "fill_empty": true
               ],
               secrets: secrets
           ) {
            let queried = Self.parsePingQueryMetrics(res)
            if !queried.isEmpty {
                grouped = queried
            }
        }

        // 1. Combined REST /api/records/ping?uuid=...&hours=... (v0.x & v1.x)
        if grouped.isEmpty,
           let url = try? makeURL("/api/records/ping", query: [
               URLQueryItem(name: "uuid", value: uuid),
               URLQueryItem(name: "hours", value: String(hours))
           ]),
           let (data, _) = try? await http.request(url: url, secrets: secrets, extraCookies: extraCookies),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let dataDict = (root["data"] as? [String: Any]) ?? root
            if let tasksArr = dataDict["tasks"] as? [[String: Any]] {
                parsedTasks = Self.parsePingTasks(from: tasksArr)
            }
            if let records = (dataDict["records"] as? [[String: Any]]) ?? (root["records"] as? [[String: Any]]) {
                grouped = Self.groupPingRecords(records)
            }
        }

        // 2. RPC2 fallback public:getPingRecords
        if grouped.isEmpty,
           let res = try? await callRPC2(method: "public:getPingRecords", params: ["uuid": uuid, "hours": hours], secrets: secrets) as? [String: Any] {
            if parsedTasks.isEmpty, let tasksArr = res["tasks"] as? [[String: Any]] {
                parsedTasks = Self.parsePingTasks(from: tasksArr)
            }
            if let records = (res["records"] as? [[String: Any]]) ?? (res["data"] as? [[String: Any]]) {
                grouped = Self.groupPingRecords(records)
            }
        }

        // 3. RPC2 metricstore fallback public:queryMetrics (if not tried above and still supported)
        if grouped.isEmpty && !preferQueryMetrics && supportsQueryMetrics,
           let res = try? await callRPC2(
               method: "public:queryMetrics",
               params: [
                   "metric_keys": ["ping.latency_ms"],
                   "entity_id": uuid,
                   "hours": hours,
                   "max_points": 200,
                   "aggregation": "avg",
                   "fill_empty": true
               ],
               secrets: secrets
           ) {
            let queried = Self.parsePingQueryMetrics(res)
            if !queried.isEmpty {
                grouped = queried
            }
        }

        return (parsedTasks, grouped)
    }

    private func fetchBestPingSummaries(
        uuid: String,
        knownTasks: [PingTaskSummary],
        fallbackTaskDefs: [PingTaskSummary] = [],
        hours: Int,
        includeHistory: Bool,
        secrets: PanelSecrets?
    ) async -> [PingTaskSummary]? {
        let lookupTasks = knownTasks.isEmpty ? fallbackTaskDefs : knownTasks
        let stats = (try? await fetchPingMetricStats(uuid: uuid, tasks: lookupTasks, hours: hours, secrets: secrets)) ?? []
        if !stats.isEmpty && !includeHistory {
            return Self.mergePingSummaries(
                nodeUUID: uuid,
                existing: knownTasks,
                taskDefs: fallbackTaskDefs,
                stats: stats,
                bundleTasks: [],
                recordsByTask: [:]
            )
        }
        let bundle = await fetchPingRecordsBundle(uuid: uuid, hours: hours, secrets: secrets)
        let merged = Self.mergePingSummaries(
            nodeUUID: uuid,
            existing: knownTasks,
            taskDefs: fallbackTaskDefs,
            stats: stats,
            bundleTasks: bundle.tasks,
            recordsByTask: bundle.recordsByTask
        )
        return merged.isEmpty ? (stats.isEmpty ? nil : stats) : merged
    }

    private func refreshPingStatsForNodes(_ nodes: [ServerNode], secrets: PanelSecrets?) async -> [ServerNode] {
        var next = nodes
        let latestStatusMap = (try? await callRPC2(method: "common:getNodesLatestStatus", params: [:], secrets: secrets)) as? [String: [String: Any]] ?? [:]

        var missingPingIndices: [Int] = []
        for idx in next.indices where next[idx].isOnline {
            let uuid = next[idx].remoteID
            let existingTasks = next[idx].pingTasks
            if let pingMap = latestStatusMap[uuid]?["ping"] as? [String: Any], !pingMap.isEmpty {
                let statusPing = Self.parseLatestStatusPing(pingMap, tasks: existingTasks)
                if !statusPing.isEmpty {
                    next[idx].pingTasks = Self.mergePingSummaries(
                        nodeUUID: uuid,
                        existing: existingTasks,
                        taskDefs: [],
                        stats: statusPing,
                        bundleTasks: [],
                        recordsByTask: [:]
                    )
                    if let first = next[idx].pingTasks.first(where: { $0.latestMs >= 0 }) {
                        next[idx].metrics.latencyMs = first.latestMs
                    }
                    continue
                }
            }
            missingPingIndices.append(idx)
        }

        // Only probe public:getPingMetricStats for nodes lacking statusPing AND when supported (not -32601)
        if !missingPingIndices.isEmpty && supportsPingMetricStats {
            await withTaskGroup(of: (Int, [PingTaskSummary]?).self) { group in
                for idx in missingPingIndices {
                    let uuid = next[idx].remoteID
                    let existingTasks = next[idx].pingTasks
                    group.addTask {
                        let stats = await self.fetchPingMetricStatsIfSupported(uuid: uuid, tasks: existingTasks, hours: 1, secrets: secrets)
                        return (idx, stats.isEmpty ? nil : stats)
                    }
                }
                for await (idx, stats) in group {
                    if let stats, !stats.isEmpty {
                        next[idx].pingTasks = Self.mergePingSummaries(
                            nodeUUID: next[idx].remoteID,
                            existing: next[idx].pingTasks,
                            taskDefs: [],
                            stats: stats,
                            bundleTasks: [],
                            recordsByTask: [:]
                        )
                    }
                    if let first = next[idx].pingTasks.first(where: { $0.latestMs >= 0 }) {
                        next[idx].metrics.latencyMs = first.latestMs
                    }
                }
            }
        }
        return next
    }

    private func fetchPingMetricStatsIfSupported(
        uuid: String,
        tasks: [PingTaskSummary],
        hours: Int = 1,
        secrets: PanelSecrets?
    ) async -> [PingTaskSummary] {
        guard supportsPingMetricStats else { return [] }
        return (try? await fetchPingMetricStats(uuid: uuid, tasks: tasks, hours: hours, secrets: secrets)) ?? []
    }

    private func fetchPingMetricStats(uuid: String, tasks: [PingTaskSummary], hours: Int = 1, secrets: PanelSecrets?) async throws -> [PingTaskSummary] {
        let res = try await callRPC2(
            method: "public:getPingMetricStats",
            params: [
                "entity_id": uuid,
                "uuid": uuid,
                "hours": hours,
                "max_points": 200
            ],
            secrets: secrets
        )
        guard let root = res as? [String: Any],
              let stats = root["stats"] as? [[String: Any]] else {
            return []
        }
        return stats.compactMap { item in
            let tid = Self.parseInt(item["task_id"]) ?? 0
            guard tid > 0 else { return nil }
            let matched = tasks.first(where: { $0.id == tid })
            let latest = Self.parseRoundedInt(item["latest"]) ?? -1
            let avg = Self.parseRoundedInt(item["avg"]) ?? 0
            let minV = Self.parseRoundedInt(item["min"]) ?? 0
            let maxV = Self.parseRoundedInt(item["max"]) ?? 0
            let p50 = Self.parseRoundedInt(item["p50"])
            let p99 = Self.parseRoundedInt(item["p99"])
            let loss = (item["loss"] as? NSNumber)?.doubleValue ?? 0
            return PingTaskSummary(
                id: tid,
                name: (item["name"] as? String) ?? matched?.name ?? "Ping #\(tid)",
                type: (item["type"] as? String) ?? matched?.type ?? "icmp",
                target: (item["target"] as? String) ?? matched?.target ?? "",
                intervalSeconds: Self.parseInt(item["interval"]) ?? matched?.intervalSeconds ?? 60,
                latestMs: latest,
                avgMs: avg,
                minMs: minV,
                maxMs: maxV,
                p50Ms: p50,
                p99Ms: p99,
                lossPercent: loss,
                history: matched?.history ?? []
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

    private func fetchAdminClientDict(uuid: String, secrets: PanelSecrets?) async throws -> [String: Any]? {
        if let url = try? makeURL("/api/admin/client/\(uuid)") {
            do {
                let (data, _) = try await http.request(url: url, method: "GET", secrets: secrets, extraCookies: extraCookies)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    if let nested = json["data"] as? [String: Any] {
                        return nested
                    }
                    if json["uuid"] != nil || json["name"] != nil {
                        return json
                    }
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .sessionExpired, .authenticationRequired:
                    throw err
                default:
                    break
                }
            }
        }
        if let rpcRes = try? await callRPC2(method: "admin:getClient", params: ["uuid": uuid], secrets: secrets) as? [String: Any],
           rpcRes["uuid"] != nil || rpcRes["name"] != nil {
            return rpcRes
        }
        return nil
    }

    public func fetchNodeConfig(node: ServerNode, secrets: PanelSecrets?) async throws -> BillingAndPlanConfig {
        try await performWithRecovery(secrets: secrets) { activeSecrets in
            guard let clientDict = try await fetchAdminClientDict(uuid: node.remoteID, secrets: activeSecrets) else {
                return node.billing
            }
            return Self.parseBillingConfig(
                from: clientDict,
                fallbackIPv4: node.ipv4,
                fallbackIPv6: node.ipv6
            )
        }
    }

    static func parseBillingConfig(
        from clientDict: [String: Any],
        fallbackIPv4: String = "",
        fallbackIPv6: String = ""
    ) -> BillingAndPlanConfig {
        let tagsStr = (clientDict["tags"] as? String) ?? ""
        let tags = tagsStr
            .split(separator: ";")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let expiredAt = parseISO8601(clientDict["expired_at"] as? String ?? "")
        let createdAt = parseISO8601(clientDict["created_at"] as? String ?? "")
        let limitType = TrafficLimitType(rawValue: (clientDict["traffic_limit_type"] as? String) ?? "max") ?? .max
        let publicRemarkRaw = (clientDict["public_remark"] as? String) ?? ""
        let adminRemark = (clientDict["remark"] as? String) ?? ""
        let rawCurrency = (clientDict["currency"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let currency = (rawCurrency?.isEmpty == false) ? rawCurrency! : "$"

        var bandwidth = ""
        var routes: [String] = []
        var hasPublicIPv4 = !((clientDict["ipv4"] as? String) ?? fallbackIPv4).isEmpty
        var hasPublicIPv6 = !((clientDict["ipv6"] as? String) ?? fallbackIPv6).isEmpty

        if let data = publicRemarkRaw.data(using: .utf8),
           let remarkJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let bw = remarkJSON["bandwidth"] as? String {
                bandwidth = bw
            }
            if let routeStr = remarkJSON["route"] as? String {
                routes = routeStr
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            } else if let routeArr = remarkJSON["routes"] as? [String] {
                routes = routeArr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            if let v4 = remarkJSON["ipv4"] as? Bool {
                hasPublicIPv4 = v4
            }
            if let v6 = remarkJSON["ipv6"] as? Bool {
                hasPublicIPv6 = v6
            }
        }

        return BillingAndPlanConfig(
            startDate: createdAt,
            expiredAt: expiredAt,
            autoRenewal: (clientDict["auto_renewal"] as? Bool) ?? false,
            billingCycleDays: (clientDict["billing_cycle"] as? NSNumber)?.intValue ?? 30,
            price: (clientDict["price"] as? NSNumber)?.doubleValue ?? 0,
            currency: currency,
            bandwidth: bandwidth,
            trafficLimitBytes: max(0, (clientDict["traffic_limit"] as? NSNumber)?.int64Value ?? 0),
            trafficLimitType: limitType,
            hasPublicIPv4: hasPublicIPv4,
            hasPublicIPv6: hasPublicIPv6,
            networkRoutes: routes,
            extraTags: tags,
            publicRemarkRaw: publicRemarkRaw,
            adminRemark: adminRemark
        )
    }

    static func buildKomariEditPayload(
        node: ServerNode,
        billing: BillingAndPlanConfig,
        existingServerClient: [String: Any]? = nil
    ) -> [String: Any] {
        let serverName = (existingServerClient?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? node.name
        let serverGroup = (existingServerClient?["group"] as? String) ?? node.group
        let serverRemark = (existingServerClient?["remark"] as? String) ?? ""
        // Preserve server private remark if client-side node never fetched admin remark and didn't specify one
        let resolvedRemark = (!billing.adminRemark.isEmpty || !node.billing.adminRemark.isEmpty)
            ? billing.adminRemark
            : serverRemark

        var payload: [String: Any] = [
            "uuid": node.remoteID,
            "name": serverName,
            "group": serverGroup,
            "tags": billing.extraTags
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: ";"),
            "price": billing.price,
            "billing_cycle": max(0, billing.billingCycleDays),
            "auto_renewal": billing.autoRenewal,
            "currency": billing.currency.isEmpty ? "$" : billing.currency,
            "traffic_limit": max(0, billing.trafficLimitBytes),
            "traffic_limit_type": billing.trafficLimitType.rawValue,
            "public_remark": billing.publicRemarkRaw,
            "remark": resolvedRemark
        ]

        if let weight = existingServerClient?["weight"] {
            payload["weight"] = weight
        }
        if let hidden = existingServerClient?["hidden"] {
            payload["hidden"] = hidden
        }

        if let exp = billing.expiredAt {
            payload["expired_at"] = formatISO8601(exp)
        } else {
            payload["expired_at"] = NSNull()
        }
        return payload
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        try await performWithRecovery(secrets: secrets) { activeSecrets in
            let existingServerClient = try? await fetchAdminClientDict(uuid: node.remoteID, secrets: activeSecrets)
            let payload = Self.buildKomariEditPayload(
                node: node,
                billing: billing,
                existingServerClient: existingServerClient
            )
            let body = try JSONSerialization.data(withJSONObject: payload)
            let url = try makeURL("/api/admin/client/\(node.remoteID)/edit")
            do {
                let (data, _) = try await http.request(url: url, method: "POST", body: body, secrets: activeSecrets, extraCookies: extraCookies)
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let status = json["status"] as? String,
                   status.lowercased() == "error" {
                    let msg = (json["message"] as? String) ?? "Komari 保存配置失败"
                    throw PanelAdapterError.serverError(msg)
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .sessionExpired, .authenticationRequired:
                    throw err
                default:
                    // Fallback to JSON-RPC2 admin:editClient if REST /edit route is unavailable
                    _ = try await callRPC2(method: "admin:editClient", params: payload, secrets: activeSecrets)
                }
            }
        }
    }

    // MARK: - Server Ordering

    public var supportsServerOrdering: Bool {
        switch panel.authMode {
        case .credentials, .apiKey:
            return true
        case .guest, .privateKey, .githubOrEmergency:
            return false
        }
    }

    public static func buildClientOrderPayload(orderedRemoteIDs: [String]) -> [String: Int] {
        NodeOrderHelper.sequentialWeights(forRemoteIDs: orderedRemoteIDs)
    }

    /// Updates Komari client `weight` values via `POST /api/admin/client/order` (`map[string]int`),
    /// falling back to JSON-RPC2 `admin:orderClients`. Komari sorts ascending by `weight` (smaller first).
    public func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws {
        var sanitized: [String: Int] = [:]
        for (rawID, weight) in weightsByRemoteID {
            let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                sanitized[trimmed] = weight
            }
        }
        guard !sanitized.isEmpty else { return }

        guard supportsServerOrdering else {
            throw PanelAdapterError.authenticationRequired("同步排序到 Komari 需要配置管理员账号密码或 API Key")
        }

        try await performWithRecovery(secrets: secrets) { activeSecrets in
            let body = try JSONSerialization.data(withJSONObject: sanitized)
            let url = try makeURL("/api/admin/client/order")
            do {
                let (data, _) = try await http.request(
                    url: url,
                    method: "POST",
                    body: body,
                    secrets: activeSecrets,
                    extraCookies: extraCookies
                )
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let status = json["status"] as? String,
                   status.lowercased() == "error" {
                    let msg = (json["message"] as? String) ?? "Komari 保存节点排序失败"
                    throw PanelAdapterError.serverError(msg)
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .sessionExpired, .authenticationRequired:
                    throw err
                default:
                    let rpcParams: [String: Any] = sanitized.mapValues { $0 as Any }
                    _ = try await callRPC2(method: "admin:orderClients", params: rpcParams, secrets: activeSecrets)
                }
            }
        }
    }

    // MARK: - Interactive Terminal WebSocket

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        var query: [URLQueryItem] = []
        if let reattachID, !reattachID.isEmpty {
            query.append(URLQueryItem(name: "request_id", value: reattachID))
            query.append(URLQueryItem(name: "client_id", value: "servermonito-ios"))
        }
        let wsURL = try makeWSURL("/api/admin/client/\(node.remoteID)/terminal", query: query)
        return KomariTerminalSession(wsURL: wsURL, http: http, secrets: secrets, extraCookies: extraCookies)
    }

    // MARK: - Mapping Helpers

    static func parseInt(_ any: Any?) -> Int? {
        if let num = any as? NSNumber { return num.intValue }
        if let str = any as? String, let v = Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) { return v }
        return nil
    }

    static func parseRoundedInt(_ any: Any?) -> Int? {
        if let num = any as? NSNumber { return Int(round(num.doubleValue)) }
        if let str = any as? String, let d = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return Int(round(d))
        }
        return nil
    }

    static func extractNodeDicts(from any: Any) -> [[String: Any]] {
        if let arr = any as? [[String: Any]] {
            return arr
        }
        if let map = any as? [String: Any] {
            if let dataArr = (map["data"] as? [[String: Any]])
                ?? (map["nodes"] as? [[String: Any]])
                ?? (map["clients"] as? [[String: Any]])
                ?? (map["list"] as? [[String: Any]]) {
                return dataArr
            }
            if let dataMap = map["data"] as? [String: Any] {
                let nested = dataMap.values.compactMap { $0 as? [String: Any] }
                    .filter { $0["uuid"] != nil || $0["id"] != nil || $0["name"] != nil }
                if !nested.isEmpty { return nested }
            }
            return map.values.compactMap { $0 as? [String: Any] }
                .filter { $0["uuid"] != nil || $0["id"] != nil || $0["name"] != nil }
        }
        return []
    }

    static func flattenWSReport(_ report: [String: Any]) -> [String: Any] {
        var flat = report
        if let cpu = (report["cpu"] as? [String: Any])?["usage"] { flat["cpu"] = cpu }
        if let ram = report["ram"] as? [String: Any] {
            if let used = ram["used"] { flat["ram"] = used }
            if let total = ram["total"] { flat["ram_total"] = total }
        }
        if let swap = report["swap"] as? [String: Any] {
            if let used = swap["used"] { flat["swap"] = used }
            if let total = swap["total"] { flat["swap_total"] = total }
        }
        if let disk = report["disk"] as? [String: Any] {
            if let used = disk["used"] { flat["disk"] = used }
            if let total = disk["total"] { flat["disk_total"] = total }
        }
        if let net = report["network"] as? [String: Any] {
            if let up = net["up"] { flat["net_out"] = up }
            if let down = net["down"] { flat["net_in"] = down }
            if let tUp = net["totalUp"] { flat["net_total_up"] = tUp }
            if let tDown = net["totalDown"] { flat["net_total_down"] = tDown }
        }
        if let load = report["load"] as? [String: Any] {
            if let l1 = load["load1"] { flat["load"] = l1 }
            if let l5 = load["load5"] { flat["load5"] = l5 }
            if let l15 = load["load15"] { flat["load15"] = l15 }
        }
        if let conn = report["connections"] as? [String: Any] {
            if let tcp = conn["tcp"] { flat["connections"] = tcp }
            if let udp = conn["udp"] { flat["connections_udp"] = udp }
        }
        return flat
    }

    static func mergeMetadataPreservingHistory(existing: [ServerNode], incoming: [ServerNode]) -> [ServerNode] {
        guard !existing.isEmpty else { return incoming }
        let prevByID = Dictionary(uniqueKeysWithValues: existing.map { ($0.id, $0) })
        return incoming.map { item in
            guard let prev = prevByID[item.id] else { return item }
            var merged = item
            merged.cpuHistory = prev.cpuHistory
            merged.ramHistory = prev.ramHistory
            merged.netHistory = prev.netHistory
            merged.connHistory = prev.connHistory
            if merged.pingTasks.isEmpty {
                merged.pingTasks = prev.pingTasks
            } else if !prev.pingTasks.isEmpty {
                merged.pingTasks = mergePingSummaries(
                    nodeUUID: merged.remoteID,
                    existing: prev.pingTasks,
                    taskDefs: [],
                    stats: merged.pingTasks,
                    bundleTasks: [],
                    recordsByTask: [:]
                )
            }
            if merged.metrics.latencyMs == nil {
                merged.metrics.latencyMs = prev.metrics.latencyMs
                    ?? merged.pingTasks.first(where: { $0.latestMs >= 0 })?.latestMs
            }
            return merged
        }
    }

    private static func parsePingTaskDefinitions(from any: Any?) -> [PingTaskDefinition] {
        guard let arr = (any as? [[String: Any]]) ?? ((any as? [String: Any])?["data"] as? [[String: Any]]) else {
            return []
        }
        return arr.compactMap { item in
            let id = parseInt(item["id"] ?? item["task_id"]) ?? 0
            guard id > 0 else { return nil }
            let clients = (item["clients"] as? [String]) ?? []
            let summary = PingTaskSummary(
                id: id,
                name: (item["name"] as? String) ?? "Ping #\(id)",
                type: (item["type"] as? String) ?? "icmp",
                target: (item["target"] as? String) ?? "",
                intervalSeconds: parseInt(item["interval"]) ?? 60,
                latestMs: parseRoundedInt(item["latest"]) ?? -1,
                avgMs: parseRoundedInt(item["avg"]) ?? 0,
                minMs: parseRoundedInt(item["min"]) ?? 0,
                maxMs: parseRoundedInt(item["max"]) ?? 0,
                p50Ms: parseRoundedInt(item["p50"]),
                p99Ms: parseRoundedInt(item["p99"]),
                lossPercent: (item["loss"] as? NSNumber)?.doubleValue ?? 0
            )
            return PingTaskDefinition(summary: summary, clients: clients)
        }
    }

    static func parsePingTasks(from any: Any?, filterNodeUUID: String? = nil) -> [PingTaskSummary] {
        let defs = parsePingTaskDefinitions(from: any)
        guard let filterNodeUUID else { return defs.map(\.summary) }
        return defs.filter { $0.applies(to: filterNodeUUID) }.map(\.summary)
    }

    static func parsePingQueryMetrics(_ any: Any?) -> [Int: [PingPoint]] {
        let seriesList: [[String: Any]]
        if let arr = any as? [[String: Any]] {
            seriesList = arr
        } else if let dict = any as? [String: Any] {
            seriesList = (dict["series"] as? [[String: Any]]) ?? (dict["data"] as? [[String: Any]]) ?? []
        } else {
            seriesList = []
        }
        var grouped: [Int: [PingPoint]] = [:]
        for series in seriesList {
            let tags = (series["tags"] as? [String: Any]) ?? [:]
            let tidFromSeries = parseInt(tags["task_id"] ?? series["task_id"])
            guard let points = series["points"] as? [[String: Any]] else { continue }
            for pt in points {
                let ptTags = (pt["tags"] as? [String: Any]) ?? (pt["labels"] as? [String: Any]) ?? [:]
                guard let tid = tidFromSeries ?? parseInt(ptTags["task_id"] ?? pt["task_id"]), tid > 0 else { continue }
                let timeStr = (pt["time"] as? String) ?? (pt["created_at"] as? String) ?? ""
                guard let date = parseISO8601(timeStr) else { continue }
                let val: Int
                if let numVal = (pt["value"] as? NSNumber)?.doubleValue {
                    val = numVal < 0 ? -1 : Int(round(numVal))
                } else {
                    val = -1
                }
                grouped[tid, default: []].append(PingPoint(time: date, latencyMs: val))
            }
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.time < $1.time }
        }
        return grouped
    }

    static func parseLatestStatusPing(_ pingObj: [String: Any], tasks: [PingTaskSummary]) -> [PingTaskSummary] {
        var out: [PingTaskSummary] = []
        for (tidStr, raw) in pingObj {
            guard let stat = raw as? [String: Any], let tid = Int(tidStr) else { continue }
            let matched = tasks.first(where: { $0.id == tid })
            let latest = parseRoundedInt(stat["latest"]) ?? -1
            let avg = parseRoundedInt(stat["avg"]) ?? 0
            let minV = parseRoundedInt(stat["min"]) ?? 0
            let maxV = parseRoundedInt(stat["max"]) ?? 0
            let loss = (stat["loss"] as? NSNumber)?.doubleValue ?? 0
            out.append(PingTaskSummary(
                id: tid,
                name: (stat["name"] as? String) ?? matched?.name ?? "Ping #\(tid)",
                type: matched?.type ?? "icmp",
                target: matched?.target ?? "",
                intervalSeconds: matched?.intervalSeconds ?? 60,
                latestMs: latest,
                avgMs: avg,
                minMs: minV,
                maxMs: maxV,
                lossPercent: loss,
                history: matched?.history ?? []
            ))
        }
        return out.sorted { $0.id < $1.id }
    }

    static func parsePingHistory(_ records: [[String: Any]]) -> [PingPoint] {
        records.compactMap { r in
            let numVal = (r["value"] as? NSNumber)?.doubleValue
            let val: Int
            if let numVal {
                val = numVal < 0 ? -1 : Int(round(numVal))
            } else {
                val = -1
            }
            let timeStr = (r["time"] as? String) ?? (r["created_at"] as? String) ?? ""
            guard let date = parseISO8601(timeStr) else { return nil }
            return PingPoint(time: date, latencyMs: val)
        }
        .sorted { $0.time < $1.time }
    }

    static func groupPingRecords(_ records: [[String: Any]]) -> [Int: [PingPoint]] {
        var grouped: [Int: [PingPoint]] = [:]
        for r in records {
            guard let tid = parseInt(r["task_id"]), tid > 0 else { continue }
            let numVal = (r["value"] as? NSNumber)?.doubleValue
            let val: Int
            if let numVal {
                val = numVal < 0 ? -1 : Int(round(numVal))
            } else {
                val = -1
            }
            let timeStr = (r["time"] as? String) ?? (r["created_at"] as? String) ?? ""
            guard let date = parseISO8601(timeStr) else { continue }
            grouped[tid, default: []].append(PingPoint(time: date, latencyMs: val))
        }
        for key in grouped.keys {
            grouped[key]?.sort { $0.time < $1.time }
        }
        return grouped
    }

    static func mergePingSummaries(
        nodeUUID: String,
        existing: [PingTaskSummary],
        taskDefs: [PingTaskSummary],
        stats: [PingTaskSummary],
        bundleTasks: [PingTaskSummary],
        recordsByTask: [Int: [PingPoint]]
    ) -> [PingTaskSummary] {
        var byID: [Int: PingTaskSummary] = [:]

        for t in existing where t.id > 0 {
            byID[t.id] = t
        }
        for t in taskDefs where t.id > 0 {
            if var prev = byID[t.id] {
                if prev.target.isEmpty { prev.target = t.target }
                if prev.name.hasPrefix("Ping #") && !t.name.isEmpty { prev.name = t.name }
                byID[t.id] = prev
            } else {
                byID[t.id] = t
            }
        }
        for t in bundleTasks where t.id > 0 {
            if var prev = byID[t.id] {
                if !t.name.isEmpty { prev.name = t.name }
                if !t.target.isEmpty { prev.target = t.target }
                if t.latestMs >= 0 { prev.latestMs = t.latestMs }
                if t.avgMs > 0 { prev.avgMs = t.avgMs }
                if t.minMs > 0 { prev.minMs = t.minMs }
                if t.maxMs > 0 { prev.maxMs = t.maxMs }
                if t.lossPercent > 0 { prev.lossPercent = t.lossPercent }
                byID[t.id] = prev
            } else {
                byID[t.id] = t
            }
        }
        for t in stats where t.id > 0 {
            if var prev = byID[t.id] {
                if !t.name.isEmpty && !t.name.hasPrefix("Ping #") { prev.name = t.name }
                if !t.type.isEmpty { prev.type = t.type }
                if !t.target.isEmpty { prev.target = t.target }
                if t.latestMs >= 0 || prev.latestMs < 0 {
                    prev.latestMs = t.latestMs
                }
                if t.avgMs > 0 || t.maxMs > 0 || prev.avgMs == 0 {
                    prev.avgMs = t.avgMs
                    prev.minMs = t.minMs
                    prev.maxMs = t.maxMs
                }
                if let p50 = t.p50Ms { prev.p50Ms = p50 }
                if let p99 = t.p99Ms { prev.p99Ms = p99 }
                if t.lossPercent > 0 || t.latestMs >= 0 {
                    prev.lossPercent = t.lossPercent
                }
                byID[t.id] = prev
            } else {
                byID[t.id] = t
            }
        }
        for (tid, points) in recordsByTask where !points.isEmpty {
            var item = byID[tid] ?? PingTaskSummary(
                id: tid,
                name: "Ping #\(tid)",
                type: "icmp",
                target: "",
                intervalSeconds: 60,
                latestMs: -1,
                avgMs: 0,
                minMs: 0,
                maxMs: 0,
                lossPercent: 0
            )
            item.history = points
            let validValues = points.map(\.latencyMs).filter { $0 >= 0 }
            if item.latestMs < 0, let lastValid = validValues.last {
                item.latestMs = lastValid
            }
            if item.avgMs == 0, !validValues.isEmpty {
                item.avgMs = validValues.reduce(0, +) / validValues.count
                item.minMs = validValues.min() ?? 0
                item.maxMs = validValues.max() ?? 0
                let lossCount = points.filter { $0.latencyMs < 0 }.count
                item.lossPercent = Double(lossCount) / Double(points.count) * 100.0
            }
            byID[tid] = item
        }

        // Preserve task order: stats/bundle order first, then remaining by id
        return byID.values.sorted { lhs, rhs in
            if (lhs.latestMs >= 0) != (rhs.latestMs >= 0) {
                return lhs.latestMs >= 0
            }
            return lhs.id < rhs.id
        }
    }

    private func mapKomariNode(clientDict: [String: Any], statusDict: [String: Any], pingTasks: [PingTaskSummary]) -> ServerNode {
        let uuid = (clientDict["uuid"] as? String) ?? UUID().uuidString
        let name = (clientDict["name"] as? String) ?? uuid
        let os = (clientDict["os"] as? String) ?? "Linux"
        let tagsStr = (clientDict["tags"] as? String) ?? ""
        let tags = tagsStr.split(separator: ";").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        let memTotal = (statusDict["ram_total"] as? NSNumber)?.int64Value ?? (clientDict["mem_total"] as? NSNumber)?.int64Value ?? 0
        let swapTotal = (statusDict["swap_total"] as? NSNumber)?.int64Value ?? (clientDict["swap_total"] as? NSNumber)?.int64Value ?? 0
        let diskTotal = (statusDict["disk_total"] as? NSNumber)?.int64Value ?? (clientDict["disk_total"] as? NSNumber)?.int64Value ?? 0

        let statusPingSummaries: [PingTaskSummary]
        if let pingMap = statusDict["ping"] as? [String: Any], !pingMap.isEmpty {
            statusPingSummaries = Self.parseLatestStatusPing(pingMap, tasks: pingTasks)
        } else {
            statusPingSummaries = []
        }

        let initialLatency = statusPingSummaries.first(where: { $0.latestMs >= 0 })?.latestMs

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
            tcpConnections: (statusDict["connections"] as? NSNumber)?.intValue ?? 0,
            udpConnections: (statusDict["connections_udp"] as? NSNumber)?.intValue ?? 0,
            processCount: (statusDict["process"] as? NSNumber)?.intValue ?? 0,
            uptimeSeconds: (statusDict["uptime"] as? NSNumber)?.int64Value ?? 0,
            temperatureCelsius: (statusDict["temp"] as? NSNumber)?.doubleValue,
            gpuAveragePercent: (statusDict["gpu"] as? NSNumber)?.doubleValue,
            gpus: [],
            latencyMs: initialLatency,
            updatedAt: Self.parseReportTimestamp(from: statusDict) ?? Date()
        )

        let billing = Self.parseBillingConfig(from: clientDict)

        let isOnline = (statusDict["online"] as? Bool) ?? (metrics.uptimeSeconds > 0 && abs(Date().timeIntervalSince(metrics.updatedAt)) < 120)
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
            weight: Self.parseInt(clientDict["weight"]) ?? 0,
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
            pingTasks: statusPingSummaries,
            capabilities: .full
        )
    }

    public static let realtimeHistoryLimit = 90

    private func mergeWSReport(_ report: [String: Any], into existing: ServerNode) -> ServerNode {
        Self.mergeWSReport(report, into: existing, maxCount: Self.realtimeHistoryLimit)
    }

    static func mergeWSReport(
        _ report: [String: Any],
        into existing: ServerNode,
        maxCount: Int = realtimeHistoryLimit
    ) -> ServerNode {
        var node = existing
        let cpu = (report["cpu"] as? [String: Any])?["usage"] as? NSNumber
        let ram = report["ram"] as? [String: Any]
        let swap = report["swap"] as? [String: Any]
        let disk = report["disk"] as? [String: Any]
        let load = report["load"] as? [String: Any]
        let net = report["network"] as? [String: Any]
        let conn = report["connections"] as? [String: Any]
        let gpu = report["gpu"] as? [String: Any]

        let sampleTime = Self.parseReportTimestamp(from: report) ?? Date()
        if let cpuVal = cpu?.doubleValue ?? (report["cpu"] as? NSNumber)?.doubleValue { node.metrics.cpuPercent = cpuVal }
        if let rUsed = (ram?["used"] as? NSNumber)?.int64Value ?? (report["ram"] as? NSNumber)?.int64Value { node.metrics.ramUsedBytes = rUsed }
        if let rTot = (ram?["total"] as? NSNumber)?.int64Value ?? (report["ram_total"] as? NSNumber)?.int64Value, rTot > 0 { node.metrics.ramTotalBytes = rTot }
        if let sUsed = (swap?["used"] as? NSNumber)?.int64Value ?? (report["swap"] as? NSNumber)?.int64Value { node.metrics.swapUsedBytes = sUsed }
        if let sTot = (swap?["total"] as? NSNumber)?.int64Value ?? (report["swap_total"] as? NSNumber)?.int64Value, sTot > 0 { node.metrics.swapTotalBytes = sTot }
        if let dUsed = (disk?["used"] as? NSNumber)?.int64Value ?? (report["disk"] as? NSNumber)?.int64Value { node.metrics.diskUsedBytes = dUsed }
        if let dTot = (disk?["total"] as? NSNumber)?.int64Value ?? (report["disk_total"] as? NSNumber)?.int64Value, dTot > 0 { node.metrics.diskTotalBytes = dTot }
        if let up = (net?["up"] as? NSNumber)?.int64Value ?? (report["net_out"] as? NSNumber)?.int64Value { node.metrics.netUpBps = up }
        if let down = (net?["down"] as? NSNumber)?.int64Value ?? (report["net_in"] as? NSNumber)?.int64Value { node.metrics.netDownBps = down }
        if let tUp = (net?["totalUp"] as? NSNumber)?.int64Value ?? (report["net_total_up"] as? NSNumber)?.int64Value { node.metrics.totalUpBytes = tUp }
        if let tDown = (net?["totalDown"] as? NSNumber)?.int64Value ?? (report["net_total_down"] as? NSNumber)?.int64Value { node.metrics.totalDownBytes = tDown }
        if let l1 = (load?["load1"] as? NSNumber)?.doubleValue ?? (report["load"] as? NSNumber)?.doubleValue { node.metrics.load1 = l1 }
        if let l5 = (load?["load5"] as? NSNumber)?.doubleValue ?? (report["load5"] as? NSNumber)?.doubleValue { node.metrics.load5 = l5 }
        if let l15 = (load?["load15"] as? NSNumber)?.doubleValue ?? (report["load15"] as? NSNumber)?.doubleValue { node.metrics.load15 = l15 }
        if let tcp = (conn?["tcp"] as? NSNumber)?.intValue ?? (report["connections"] as? NSNumber)?.intValue { node.metrics.tcpConnections = tcp }
        if let udp = (conn?["udp"] as? NSNumber)?.intValue ?? (report["connections_udp"] as? NSNumber)?.intValue { node.metrics.udpConnections = udp }
        if let proc = (report["process"] as? NSNumber)?.intValue { node.metrics.processCount = proc }
        if let uptime = (report["uptime"] as? NSNumber)?.int64Value { node.metrics.uptimeSeconds = uptime }
        if let tempVal = (report["temp"] as? NSNumber)?.doubleValue { node.metrics.temperatureCelsius = tempVal }
        if let avgGpu = (gpu?["average_usage"] as? NSNumber)?.doubleValue { node.metrics.gpuAveragePercent = avgGpu }
        if let pingMap = report["ping"] as? [String: Any], !pingMap.isEmpty {
            let parsedPing = Self.parseLatestStatusPing(pingMap, tasks: node.pingTasks)
            if !parsedPing.isEmpty {
                node.pingTasks = Self.mergePingSummaries(
                    nodeUUID: node.remoteID,
                    existing: node.pingTasks,
                    taskDefs: [],
                    stats: parsedPing,
                    bundleTasks: [],
                    recordsByTask: [:]
                )
                if let first = node.pingTasks.first(where: { $0.latestMs >= 0 }) {
                    node.metrics.latencyMs = first.latestMs
                }
            }
        }
        node.metrics.updatedAt = sampleTime

        Self.appendHistory(&node.cpuHistory, sample: MetricSample(timestamp: sampleTime, value: node.metrics.cpuPercent), maxCount: maxCount)
        Self.appendHistory(&node.ramHistory, sample: MetricSample(timestamp: sampleTime, value: node.metrics.ramPercent, secondaryValue: node.metrics.swapPercent), maxCount: maxCount)
        Self.appendHistory(&node.netHistory, sample: MetricSample(timestamp: sampleTime, value: Double(node.metrics.netDownBps), secondaryValue: Double(node.metrics.netUpBps)), maxCount: maxCount)
        Self.appendHistory(&node.connHistory, sample: MetricSample(timestamp: sampleTime, value: Double(node.metrics.tcpConnections), secondaryValue: Double(node.metrics.udpConnections), tertiaryValue: Double(node.metrics.processCount)), maxCount: maxCount)
        return node
    }

    private func applyRecentRecords(_ records: [[String: Any]], to node: ServerNode) -> ServerNode {
        var updated = node
        var cpuSamples: [MetricSample] = []
        var ramSamples: [MetricSample] = []
        var netSamples: [MetricSample] = []
        var connSamples: [MetricSample] = []

        for r in records {
            let ts = Self.parseReportTimestamp(from: r) ?? Date()

            let cpu: Double
            if let cpuDict = r["cpu"] as? [String: Any] {
                cpu = (cpuDict["usage"] as? NSNumber)?.doubleValue ?? 0
            } else {
                cpu = (r["cpu"] as? NSNumber)?.doubleValue ?? 0
            }

            let ramUsed: Double
            let ramTot: Double
            if let ramDict = r["ram"] as? [String: Any] {
                ramUsed = (ramDict["used"] as? NSNumber)?.doubleValue ?? 0
                ramTot = max(1, (ramDict["total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.ramTotalBytes))
            } else {
                ramUsed = (r["ram"] as? NSNumber)?.doubleValue ?? 0
                ramTot = max(1, (r["ram_total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.ramTotalBytes))
            }

            let swapUsed: Double
            let swapTot: Double
            if let swapDict = r["swap"] as? [String: Any] {
                swapUsed = (swapDict["used"] as? NSNumber)?.doubleValue ?? 0
                swapTot = max(1, (swapDict["total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.swapTotalBytes))
            } else {
                swapUsed = (r["swap"] as? NSNumber)?.doubleValue ?? 0
                swapTot = max(1, (r["swap_total"] as? NSNumber)?.doubleValue ?? Double(updated.metrics.swapTotalBytes))
            }

            let netIn: Double
            let netOut: Double
            if let netDict = r["network"] as? [String: Any] {
                netIn = (netDict["down"] as? NSNumber)?.doubleValue ?? 0
                netOut = (netDict["up"] as? NSNumber)?.doubleValue ?? 0
            } else {
                netIn = (r["net_in"] as? NSNumber)?.doubleValue ?? 0
                netOut = (r["net_out"] as? NSNumber)?.doubleValue ?? 0
            }

            let tcp: Double
            let udp: Double
            if let connDict = r["connections"] as? [String: Any] {
                tcp = (connDict["tcp"] as? NSNumber)?.doubleValue ?? 0
                udp = (connDict["udp"] as? NSNumber)?.doubleValue ?? 0
            } else {
                tcp = (r["connections"] as? NSNumber)?.doubleValue ?? 0
                udp = (r["connections_udp"] as? NSNumber)?.doubleValue ?? 0
            }

            let proc = (r["process"] as? NSNumber)?.doubleValue ?? 0

            cpuSamples.append(MetricSample(timestamp: ts, value: cpu))
            ramSamples.append(MetricSample(timestamp: ts, value: ramUsed / ramTot * 100.0, secondaryValue: swapUsed / swapTot * 100.0))
            netSamples.append(MetricSample(timestamp: ts, value: netIn, secondaryValue: netOut))
            connSamples.append(MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: proc))
        }

        if !cpuSamples.isEmpty { updated.cpuHistory = Self.deduplicatedSortedFIFO(cpuSamples, maxCount: Self.realtimeHistoryLimit) }
        if !ramSamples.isEmpty { updated.ramHistory = Self.deduplicatedSortedFIFO(ramSamples, maxCount: Self.realtimeHistoryLimit) }
        if !netSamples.isEmpty { updated.netHistory = Self.deduplicatedSortedFIFO(netSamples, maxCount: Self.realtimeHistoryLimit) }
        if !connSamples.isEmpty { updated.connHistory = Self.deduplicatedSortedFIFO(connSamples, maxCount: Self.realtimeHistoryLimit) }
        return updated
    }

    static func parseReportTimestamp(from dict: [String: Any]) -> Date? {
        for key in ["updated_at", "time", "created_at"] {
            if let str = dict[key] as? String, let parsed = Self.parseISO8601(str) {
                return parsed
            }
            if let num = dict[key] as? NSNumber {
                let raw = num.doubleValue
                if raw > 1_000_000_000_000 {
                    return Date(timeIntervalSince1970: raw / 1000.0)
                } else if raw > 1_000_000_000 {
                    return Date(timeIntervalSince1970: raw)
                }
            }
        }
        return nil
    }

    static func deduplicatedSortedFIFO(_ samples: [MetricSample], maxCount: Int = realtimeHistoryLimit) -> [MetricSample] {
        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        var deduped: [MetricSample] = []
        deduped.reserveCapacity(min(sorted.count, maxCount))
        for sample in sorted {
            if let last = deduped.last, last.timestamp == sample.timestamp {
                deduped[deduped.count - 1] = sample
            } else {
                deduped.append(sample)
            }
        }
        return Array(deduped.suffix(maxCount))
    }

    static func appendHistory(
        _ array: inout [MetricSample],
        sample: MetricSample,
        maxCount: Int = realtimeHistoryLimit
    ) {
        if let last = array.last, sample.timestamp <= last.timestamp {
            return
        }
        array.append(sample)
        if array.count > maxCount {
            array.removeFirst(array.count - maxCount)
        }
    }

    public static let historicalDownsampleThreshold = 240
    public static let historicalTargetBuckets = 200

    static func parseLoadQueryMetrics(_ any: Any?) -> [[String: Any]] {
        let seriesList: [[String: Any]]
        if let arr = any as? [[String: Any]] {
            seriesList = arr
        } else if let dict = any as? [String: Any] {
            seriesList = (dict["series"] as? [[String: Any]]) ?? (dict["data"] as? [[String: Any]]) ?? []
        } else {
            seriesList = []
        }
        guard !seriesList.isEmpty else { return [] }

        var recordsByTime: [String: [String: Any]] = [:]
        for series in seriesList {
            guard let metricKey = series["metric_key"] as? String,
                  let points = series["points"] as? [[String: Any]] else {
                continue
            }
            for pt in points {
                let timeStr = (pt["time"] as? String) ?? (pt["created_at"] as? String) ?? ""
                guard !timeStr.isEmpty, let num = pt["value"] as? NSNumber else { continue }
                var rec = recordsByTime[timeStr] ?? ["time": timeStr]
                switch metricKey {
                case "cpu.usage": rec["cpu"] = num
                case "memory.used": rec["ram"] = num
                case "swap.used": rec["swap"] = num
                case "load.average": rec["load"] = num
                case "net.in.rate": rec["net_in"] = num
                case "net.out.rate": rec["net_out"] = num
                case "connections.tcp": rec["connections"] = num
                case "connections.udp": rec["connections_udp"] = num
                case "process.count": rec["process"] = num
                default: break
                }
                recordsByTime[timeStr] = rec
            }
        }
        return recordsByTime.values.sorted { lhs, rhs in
            let lDate = parseReportTimestamp(from: lhs) ?? .distantPast
            let rDate = parseReportTimestamp(from: rhs) ?? .distantPast
            return lDate < rDate
        }
    }

    static func extractLoadHistories(
        from records: [[String: Any]],
        ramTotalBytes: Int64,
        swapTotalBytes: Int64,
        rangeHours: Int
    ) -> (cpu: [MetricSample], ram: [MetricSample], net: [MetricSample], conn: [MetricSample], load: [MetricSample]) {
        guard !records.isEmpty else { return ([], [], [], [], []) }

        var cpuSamples: [MetricSample] = []
        var ramSamples: [MetricSample] = []
        var netSamples: [MetricSample] = []
        var connSamples: [MetricSample] = []
        var loadSamples: [MetricSample] = []
        cpuSamples.reserveCapacity(records.count)
        ramSamples.reserveCapacity(records.count)
        netSamples.reserveCapacity(records.count)
        connSamples.reserveCapacity(records.count)
        loadSamples.reserveCapacity(records.count)

        for r in records {
            guard let ts = Self.parseReportTimestamp(from: r) else { continue }

            let cpu: Double
            if let cpuDict = r["cpu"] as? [String: Any] {
                cpu = (cpuDict["usage"] as? NSNumber)?.doubleValue ?? 0
            } else {
                cpu = (r["cpu"] as? NSNumber)?.doubleValue ?? 0
            }

            let ramUsed: Double
            let ramTot: Double
            if let ramDict = r["ram"] as? [String: Any] {
                ramUsed = (ramDict["used"] as? NSNumber)?.doubleValue ?? 0
                ramTot = max(1, (ramDict["total"] as? NSNumber)?.doubleValue ?? Double(ramTotalBytes))
            } else {
                ramUsed = (r["ram"] as? NSNumber)?.doubleValue ?? 0
                ramTot = max(1, (r["ram_total"] as? NSNumber)?.doubleValue ?? Double(ramTotalBytes))
            }

            let swapUsed: Double
            let swapTot: Double
            if let swapDict = r["swap"] as? [String: Any] {
                swapUsed = (swapDict["used"] as? NSNumber)?.doubleValue ?? 0
                swapTot = max(1, (swapDict["total"] as? NSNumber)?.doubleValue ?? Double(swapTotalBytes))
            } else {
                swapUsed = (r["swap"] as? NSNumber)?.doubleValue ?? 0
                swapTot = max(1, (r["swap_total"] as? NSNumber)?.doubleValue ?? Double(swapTotalBytes))
            }

            let netIn: Double
            let netOut: Double
            if let netDict = r["network"] as? [String: Any] {
                netIn = (netDict["down"] as? NSNumber)?.doubleValue ?? 0
                netOut = (netDict["up"] as? NSNumber)?.doubleValue ?? 0
            } else {
                netIn = (r["net_in"] as? NSNumber)?.doubleValue ?? 0
                netOut = (r["net_out"] as? NSNumber)?.doubleValue ?? 0
            }

            let tcp: Double
            let udp: Double
            if let connDict = r["connections"] as? [String: Any] {
                tcp = (connDict["tcp"] as? NSNumber)?.doubleValue ?? 0
                udp = (connDict["udp"] as? NSNumber)?.doubleValue ?? 0
            } else {
                tcp = (r["connections"] as? NSNumber)?.doubleValue ?? 0
                udp = (r["connections_udp"] as? NSNumber)?.doubleValue ?? 0
            }

            let proc = (r["process"] as? NSNumber)?.doubleValue ?? 0

            let load1: Double
            let load5: Double?
            let load15: Double?
            if let loadDict = r["load"] as? [String: Any] {
                load1 = (loadDict["load1"] as? NSNumber)?.doubleValue ?? 0
                load5 = (loadDict["load5"] as? NSNumber)?.doubleValue
                load15 = (loadDict["load15"] as? NSNumber)?.doubleValue
            } else {
                load1 = (r["load"] as? NSNumber)?.doubleValue ?? 0
                load5 = (r["load5"] as? NSNumber)?.doubleValue
                load15 = (r["load15"] as? NSNumber)?.doubleValue
            }

            let hasSwapTotal = swapTotalBytes > 0 || (((r["swap_total"] as? NSNumber)?.doubleValue ?? 0) > 0)
            let swapPct = hasSwapTotal ? min(100, max(0, swapUsed / swapTot * 100.0)) : 0
            cpuSamples.append(MetricSample(timestamp: ts, value: cpu))
            ramSamples.append(MetricSample(timestamp: ts, value: min(100, max(0, ramUsed / ramTot * 100.0)), secondaryValue: swapPct))
            netSamples.append(MetricSample(timestamp: ts, value: netIn, secondaryValue: netOut))
            connSamples.append(MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: proc))
            loadSamples.append(MetricSample(timestamp: ts, value: load1, secondaryValue: load5, tertiaryValue: load15))
        }

        return (
            cpu: downsampleMetricSamples(cpuSamples, rangeHours: rangeHours),
            ram: downsampleMetricSamples(ramSamples, rangeHours: rangeHours),
            net: downsampleMetricSamples(netSamples, rangeHours: rangeHours),
            conn: downsampleMetricSamples(connSamples, rangeHours: rangeHours),
            load: downsampleMetricSamples(loadSamples, rangeHours: rangeHours)
        )
    }

    /// Deterministic fixed wall-clock bucket downsampling (`floor(ts / bucketSec) * bucketSec`).
    static func downsampleMetricSamples(
        _ samples: [MetricSample],
        rangeHours: Int,
        maxPoints: Int = historicalDownsampleThreshold,
        targetBuckets: Int = historicalTargetBuckets
    ) -> [MetricSample] {
        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        guard sorted.count > maxPoints, targetBuckets > 0 else { return sorted }

        let spanSeconds: TimeInterval
        if let first = sorted.first?.timestamp, let last = sorted.last?.timestamp, last > first {
            spanSeconds = max(last.timeIntervalSince(first), Double(max(1, rangeHours)) * 3600.0 * 0.25)
        } else {
            spanSeconds = Double(max(1, rangeHours)) * 3600.0
        }
        let bucketSec = max(1.0, ceil(spanSeconds / Double(targetBuckets)))

        struct Accumulator {
            var count: Int = 0
            var sumPrimary: Double = 0
            var countSecondary: Int = 0
            var sumSecondary: Double = 0
            var countTertiary: Int = 0
            var sumTertiary: Double = 0
        }

        var buckets: [TimeInterval: Accumulator] = [:]
        buckets.reserveCapacity(targetBuckets + 2)

        for sample in sorted {
            let key = floor(sample.timestamp.timeIntervalSince1970 / bucketSec) * bucketSec
            var acc = buckets[key] ?? Accumulator()
            acc.count += 1
            acc.sumPrimary += sample.value
            if let sec = sample.secondaryValue {
                acc.countSecondary += 1
                acc.sumSecondary += sec
            }
            if let tert = sample.tertiaryValue {
                acc.countTertiary += 1
                acc.sumTertiary += tert
            }
            buckets[key] = acc
        }

        return buckets.keys.sorted().compactMap { key -> MetricSample? in
            guard let acc = buckets[key], acc.count > 0 else { return nil }
            return MetricSample(
                timestamp: Date(timeIntervalSince1970: key),
                value: acc.sumPrimary / Double(acc.count),
                secondaryValue: acc.countSecondary > 0 ? acc.sumSecondary / Double(acc.countSecondary) : nil,
                tertiaryValue: acc.countTertiary > 0 ? acc.sumTertiary / Double(acc.countTertiary) : nil
            )
        }
    }

    /// Deterministic fixed wall-clock bucket downsampling for ping points (`floor(ts / bucketSec) * bucketSec`).
    /// Averages valid latencies (`>= 0`) per bucket; emits `-1` when all points in the bucket are packet loss.
    static func downsamplePingPoints(
        _ points: [PingPoint],
        rangeHours: Int,
        maxPoints: Int = historicalDownsampleThreshold,
        targetBuckets: Int = historicalTargetBuckets
    ) -> [PingPoint] {
        let sorted = points.sorted { $0.time < $1.time }
        guard sorted.count > maxPoints, targetBuckets > 0 else { return sorted }

        let spanSeconds: TimeInterval
        if let first = sorted.first?.time, let last = sorted.last?.time, last > first {
            spanSeconds = max(last.timeIntervalSince(first), Double(max(1, rangeHours)) * 3600.0 * 0.25)
        } else {
            spanSeconds = Double(max(1, rangeHours)) * 3600.0
        }
        let bucketSec = max(1.0, ceil(spanSeconds / Double(targetBuckets)))

        struct PingAcc {
            var validSum: Int = 0
            var validCount: Int = 0
            var totalCount: Int = 0
        }

        var buckets: [TimeInterval: PingAcc] = [:]
        buckets.reserveCapacity(targetBuckets + 2)

        for pt in sorted {
            let key = floor(pt.time.timeIntervalSince1970 / bucketSec) * bucketSec
            var acc = buckets[key] ?? PingAcc()
            acc.totalCount += 1
            if pt.latencyMs >= 0 {
                acc.validSum += pt.latencyMs
                acc.validCount += 1
            }
            buckets[key] = acc
        }

        return buckets.keys.sorted().compactMap { key -> PingPoint? in
            guard let acc = buckets[key], acc.totalCount > 0 else { return nil }
            let latency = acc.validCount > 0 ? Int(round(Double(acc.validSum) / Double(acc.validCount))) : -1
            return PingPoint(time: Date(timeIntervalSince1970: key), latencyMs: latency)
        }
    }

    static func buildHistoricalPingSummaries(
        taskDefs: [PingTaskSummary],
        metadataHints: [PingTaskSummary] = [],
        stats: [PingTaskSummary],
        bundleTasks: [PingTaskSummary],
        rawRecordsByTask: [Int: [PingPoint]],
        rangeHours: Int
    ) -> [PingTaskSummary] {
        var byID: [Int: PingTaskSummary] = [:]

        func mergeMetadata(into item: inout PingTaskSummary, from meta: PingTaskSummary) {
            if !meta.name.isEmpty && (!meta.name.hasPrefix("Ping #") || item.name.isEmpty || item.name.hasPrefix("Ping #")) {
                item.name = meta.name
            }
            if !meta.type.isEmpty { item.type = meta.type }
            if !meta.target.isEmpty { item.target = meta.target }
            if meta.intervalSeconds > 0 { item.intervalSeconds = meta.intervalSeconds }
        }

        for meta in metadataHints where meta.id > 0 {
            byID[meta.id] = PingTaskSummary(
                id: meta.id,
                name: meta.name,
                type: meta.type,
                target: meta.target,
                intervalSeconds: meta.intervalSeconds,
                latestMs: -1,
                avgMs: 0,
                minMs: 0,
                maxMs: 0,
                lossPercent: 0
            )
        }
        for def in taskDefs where def.id > 0 {
            if var existing = byID[def.id] {
                mergeMetadata(into: &existing, from: def)
                byID[def.id] = existing
            } else {
                byID[def.id] = PingTaskSummary(
                    id: def.id,
                    name: def.name,
                    type: def.type,
                    target: def.target,
                    intervalSeconds: def.intervalSeconds,
                    latestMs: -1,
                    avgMs: 0,
                    minMs: 0,
                    maxMs: 0,
                    lossPercent: 0
                )
            }
        }
        for bt in bundleTasks where bt.id > 0 {
            if var existing = byID[bt.id] {
                mergeMetadata(into: &existing, from: bt)
                if bt.latestMs >= 0 { existing.latestMs = bt.latestMs }
                if bt.avgMs > 0 {
                    existing.avgMs = bt.avgMs
                    existing.minMs = bt.minMs
                    existing.maxMs = bt.maxMs
                }
                if bt.lossPercent > 0 { existing.lossPercent = bt.lossPercent }
                byID[bt.id] = existing
            } else {
                byID[bt.id] = bt
            }
        }
        for st in stats where st.id > 0 {
            if var existing = byID[st.id] {
                mergeMetadata(into: &existing, from: st)
                existing.latestMs = st.latestMs
                existing.avgMs = st.avgMs
                existing.minMs = st.minMs
                existing.maxMs = st.maxMs
                existing.p50Ms = st.p50Ms
                existing.p99Ms = st.p99Ms
                existing.lossPercent = st.lossPercent
                byID[st.id] = existing
            } else {
                byID[st.id] = st
            }
        }

        let statsTaskIDs = Set(stats.map(\.id))
        for (tid, rawPoints) in rawRecordsByTask where !rawPoints.isEmpty {
            var item = byID[tid] ?? PingTaskSummary(
                id: tid,
                name: "Ping #\(tid)",
                type: "icmp",
                target: "",
                intervalSeconds: 60,
                latestMs: -1,
                avgMs: 0,
                minMs: 0,
                maxMs: 0,
                lossPercent: 0
            )
            // Compute accurate range-scoped stats from raw points before downsampling when server stats aren't present
            if !statsTaskIDs.contains(tid) {
                let valid = rawPoints.map(\.latencyMs).filter { $0 >= 0 }
                let sortedValid = valid.sorted()
                if let lastValid = valid.last {
                    item.latestMs = lastValid
                }
                if !sortedValid.isEmpty {
                    item.avgMs = valid.reduce(0, +) / valid.count
                    item.minMs = sortedValid.first ?? 0
                    item.maxMs = sortedValid.last ?? 0
                    item.p50Ms = sortedValid[sortedValid.count / 2]
                    item.p99Ms = sortedValid[min(sortedValid.count - 1, Int(Double(sortedValid.count) * 0.99))]
                }
                let lossCount = rawPoints.filter { $0.latencyMs < 0 }.count
                item.lossPercent = Double(lossCount) / Double(rawPoints.count) * 100.0
            }
            item.history = downsamplePingPoints(rawPoints, rangeHours: rangeHours)
            byID[tid] = item
        }

        return byID.values
            .filter { !$0.history.isEmpty || $0.latestMs >= 0 || $0.avgMs > 0 }
            .sorted { lhs, rhs in
                if (lhs.latestMs >= 0) != (rhs.latestMs >= 0) {
                    return lhs.latestMs >= 0
                }
                return lhs.id < rhs.id
            }
    }

    static func parseISO8601(_ str: String) -> Date? {
        guard !str.isEmpty else { return nil }
        let hasFractional = str.contains(".")
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        if hasFractional {
            if let d = isoFormatterWithFractional.date(from: str) { return d }
            return isoFormatterBasic.date(from: str)
        } else {
            if let d = isoFormatterBasic.date(from: str) { return d }
            return isoFormatterWithFractional.date(from: str)
        }
    }

    static func formatISO8601(_ date: Date) -> String {
        isoFormatterLock.lock()
        defer { isoFormatterLock.unlock() }
        return isoFormatterBasic.string(from: date)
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
