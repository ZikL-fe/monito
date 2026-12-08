import Foundation

// MARK: - Shared Adapter Parsing Helpers

private enum AdapterParseHelpers {
    static func double(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    static func int64(_ value: Any?) -> Int64? {
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    static func int(_ value: Any?) -> Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    static func bool(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.intValue != 0 }
        if let s = value as? String {
            let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if lower == "true" || lower == "1" { return true }
            if lower == "false" || lower == "0" { return false }
        }
        return nil
    }

    static func normalizeRFC3339FractionalSeconds(_ raw: String) -> String {
        // Go's time.Time marshals RFC3339Nano with up to 9 fractional digits (e.g. .123456789+08:00).
        // Truncate fractional part to 3 digits so ISO8601DateFormatter parses reliably on all iOS versions.
        guard let tIdx = raw.firstIndex(of: "T") ?? raw.firstIndex(of: "t") ?? raw.firstIndex(of: " "),
              let dotIdx = raw[tIdx...].firstIndex(of: ".") else {
            return raw
        }
        let fracStart = raw.index(after: dotIdx)
        var fracEnd = fracStart
        while fracEnd < raw.endIndex, raw[fracEnd].isNumber {
            fracEnd = raw.index(after: fracEnd)
        }
        let digitCount = raw.distance(from: fracStart, to: fracEnd)
        guard digitCount > 3 else { return raw }
        let keptEnd = raw.index(fracStart, offsetBy: 3)
        return String(raw[..<keptEnd]) + String(raw[fracEnd...])
    }

    static func parseRFC3339(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalized = normalizeRFC3339FractionalSeconds(trimmed)

        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = fractional.date(from: normalized) { return d }

        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        if let d = standard.date(from: normalized) { return d }

        let pbFormatter = DateFormatter()
        pbFormatter.locale = Locale(identifier: "en_US_POSIX")
        pbFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        for fmt in ["yyyy-MM-dd HH:mm:ss.SSSZ", "yyyy-MM-dd HH:mm:ssZ", "yyyy-MM-dd HH:mm:ss"] {
            pbFormatter.dateFormat = fmt
            if let d = pbFormatter.date(from: normalized) { return d }
        }
        return nil
    }

    static func parseHTTPDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 0)
        fmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return fmt.date(from: trimmed)
    }

    static func parseTimestampSeconds(_ value: Any?) -> Date? {
        if let s = value as? String {
            if let d = parseRFC3339(s) {
                return d.timeIntervalSince1970 > 0 ? d : nil
            }
            if let num = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)), num > 0 {
                return dateFromNumericTimestamp(num)
            }
            return nil
        }
        if let num = double(value), num > 0 {
            return dateFromNumericTimestamp(num)
        }
        return nil
    }

    private static func dateFromNumericTimestamp(_ num: Double) -> Date {
        if num > 10_000_000_000_000_000 { // nanoseconds
            return Date(timeIntervalSince1970: num / 1_000_000_000.0)
        } else if num > 10_000_000_000_000 { // microseconds
            return Date(timeIntervalSince1970: num / 1_000_000.0)
        } else if num > 10_000_000_000 { // milliseconds
            return Date(timeIntervalSince1970: num / 1000.0)
        }
        return Date(timeIntervalSince1970: num)
    }

    static func parseDoubleList(_ value: Any?) -> [Double] {
        if let arr = value as? [Any] {
            return arr.compactMap { double($0) }
        }
        if let s = value as? String {
            return s
                .components(separatedBy: CharacterSet(charactersIn: ",/ "))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .compactMap { Double($0) }
        }
        return []
    }

    static func sanitizeRegion(_ raw: String?, fallback: String = "US") -> String {
        let trimmed = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !trimmed.isEmpty else { return fallback }
        if trimmed.count == 2 { return trimmed }
        let prefix = String(trimmed.prefix(2))
        return prefix.isEmpty ? fallback : prefix
    }
}

// MARK: - 1. Nezha Adapter (V0 & V1)

public final class NezhaAdapter: PanelAdapter, @unchecked Sendable {
    public let panel: PanelConfig
    public let isV1: Bool
    private let http: PanelHTTPClient
    private let clockLock = NSLock()
    private var cachedServerClockOffset: TimeInterval?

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

    private func recordServerNow(_ serverNow: Date?) {
        guard let serverNow else { return }
        let offset = serverNow.timeIntervalSince(Date())
        clockLock.lock()
        cachedServerClockOffset = offset
        clockLock.unlock()
    }

    private func estimatedServerNow(httpResponse: HTTPURLResponse?) -> Date {
        clockLock.lock()
        let offset = cachedServerClockOffset
        clockLock.unlock()
        if let offset {
            return Date().addingTimeInterval(offset)
        }
        if let httpDate = AdapterParseHelpers.parseHTTPDate(httpResponse?.value(forHTTPHeaderField: "Date")) {
            return httpDate
        }
        return Date()
    }

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    private func wsURL(_ path: String) throws -> URL {
        guard !panel.websocketBaseURL.isEmpty, let u = URL(string: panel.websocketBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    private func authHeaders(for secrets: PanelSecrets?, isWrite: Bool = false, targetURL: URL? = nil) -> [String: String] {
        var headers: [String: String] = [:]
        if !isV1 {
            // Nezha V0 compares the raw Authorization header without "Bearer "
            headers["Authorization"] = secrets?.apiKey ?? ""
        } else if isWrite, let targetURL {
            let token = secrets?.apiKey ?? ""
            if !token.hasPrefix("nzp_"), let csrf = http.cookieValue(named: "nz-csrf", for: targetURL), !csrf.isEmpty {
                headers["X-CSRF-Token"] = csrf
            }
        }
        return headers
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard isV1 else { return secrets }
        guard panel.authMode == .credentials else { return secrets }
        guard !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请填写 Nezha V1 用户名与密码")
        }

        let body = try JSONSerialization.data(withJSONObject: [
            "username": panel.username,
            "password": password
        ])
        let (data, _) = try await http.request(
            url: try url("/api/v1/login"),
            method: "POST",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets?.cloudflareOnly
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("Nezha V1 登录响应解析失败")
        }
        if let success = json["success"] as? Bool, !success {
            let errMsg = (json["error"] as? String) ?? (json["message"] as? String) ?? "Nezha V1 登录失败"
            throw PanelAdapterError.authenticationRequired(errMsg)
        }
        guard let d = json["data"] as? [String: Any],
              let token = d["token"] as? String,
              !token.isEmpty else {
            throw PanelAdapterError.authenticationRequired("Nezha V1 未返回有效 Token")
        }
        var next = secrets ?? PanelSecrets()
        next.apiKey = token
        return next
    }

    private func fetchGroupMap(secrets: PanelSecrets?) async -> [String: String] {
        guard isV1, panel.authMode != .guest else { return [:] }
        guard let groupURL = try? url("/api/v1/server-group"),
              let (data, _) = try? await http.request(url: groupURL, secrets: secrets),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["success"] as? Bool) != false,
              let groups = root["data"] as? [[String: Any]] else {
            return [:]
        }
        var map: [String: String] = [:]
        for item in groups {
            let groupObj = (item["group"] as? [String: Any]) ?? item
            guard let groupName = groupObj["name"] as? String, !groupName.isEmpty else { continue }
            let serverIDs = (item["servers"] as? [Any]) ?? []
            for sid in serverIDs {
                let key = "\(sid)"
                if !key.isEmpty && map[key] == nil {
                    map[key] = groupName
                }
            }
        }
        return map
    }

    static func parseWebSocketSnapshot(_ payloadData: Data) -> (servers: [[String: Any]], serverNow: Date?)? {
        guard let root = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let servers = root["servers"] as? [[String: Any]] else {
            return nil
        }
        let serverNow = AdapterParseHelpers.parseTimestampSeconds(root["now"])
        return (servers, serverNow)
    }

    private func fetchGuestWebSocketSnapshot(secrets: PanelSecrets?) async throws -> (servers: [[String: Any]], serverNow: Date?) {
        let path = isV1 ? "/api/v1/ws/server" : "/ws"
        let socketURL = try wsURL(path)
        let headers = authHeaders(for: secrets)
        let ws = try await http.openWebSocketTask(
            url: socketURL,
            headers: headers,
            secrets: isV1 ? secrets : secrets?.cloudflareOnly,
            timeout: min(http.effectiveTimeout, 12)
        )
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        let message = try await withAsyncTimeout(seconds: min(http.effectiveTimeout, 10)) {
            try await ws.receive()
        }
        let payloadData: Data?
        switch message {
        case .string(let text): payloadData = text.data(using: .utf8)
        case .data(let d): payloadData = d
        @unknown default: payloadData = nil
        }
        guard let payloadData,
              let snapshot = Self.parseWebSocketSnapshot(payloadData) else {
            throw PanelAdapterError.decodingError("哪吒 WebSocket 返回格式异常")
        }
        recordServerNow(snapshot.serverNow)
        return snapshot
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        if panel.authMode == .guest {
            let snapshot = try await fetchGuestWebSocketSnapshot(secrets: secrets)
            let referenceNow = snapshot.serverNow ?? Date()
            return snapshot.servers.map { item in
                isV1
                    ? Self.mapNezhaV1Node(item, panel: panel, groupMap: [:], now: referenceNow)
                    : Self.mapNezhaV0Node(item, panel: panel, now: referenceNow)
            }
        }

        if isV1 {
            func performV1(_ activeSecrets: PanelSecrets?) async throws -> (Data, HTTPURLResponse) {
                let (data, resp) = try await http.request(url: try url("/api/v1/server"), secrets: activeSecrets)
                if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let success = root["success"] as? Bool, !success {
                    let msg = (root["error"] as? String) ?? (root["message"] as? String) ?? "Nezha V1 会话已过期"
                    throw PanelAdapterError.sessionExpired(msg)
                }
                return (data, resp)
            }

            let data: Data
            let response: HTTPURLResponse
            var effectiveSecrets = secrets
            do {
                (data, response) = try await performV1(secrets)
            } catch PanelAdapterError.sessionExpired where panel.authMode == .credentials {
                let refreshed = try await authenticate(secrets: secrets)
                effectiveSecrets = refreshed
                if let refreshed {
                    try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
                }
                (data, response) = try await performV1(refreshed)
            }

            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw PanelAdapterError.decodingError("Nezha V1 节点列表返回格式异常")
            }
            let list = (root["data"] as? [[String: Any]]) ?? []
            let groupMap = await fetchGroupMap(secrets: effectiveSecrets)
            let referenceNow = estimatedServerNow(httpResponse: response)
            return list.map { Self.mapNezhaV1Node($0, panel: panel, groupMap: groupMap, now: referenceNow) }
        } else {
            let detailsURL = try url("/api/v1/server/details")
            let (data, response) = try await http.request(
                url: detailsURL,
                headers: authHeaders(for: secrets),
                secrets: secrets
            )
            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw PanelAdapterError.decodingError("Nezha V0 节点列表返回格式异常")
            }
            if let code = AdapterParseHelpers.int(root["code"]), code != 0 && code != 200 {
                let msg = (root["message"] as? String) ?? "Nezha V0 错误 (\(code))"
                if code == 401 || code == 403 {
                    throw PanelAdapterError.sessionExpired(msg)
                }
                throw PanelAdapterError.serverError(msg)
            }
            let list = (root["result"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]) ?? []
            let referenceNow = estimatedServerNow(httpResponse: response)
            return list.map { Self.mapNezhaV0Node($0, panel: panel, now: referenceNow) }
        }
    }

    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        // Nezha V0 with API token polls /api/v1/server/details cleanly; V1 and V0 guest stream via WebSocket
        if !isV1 && panel.authMode != .guest {
            onStateChange(.connecting)
            var backoffSeconds: UInt64 = 2
            while !Task.isCancelled {
                do {
                    let nodes = try await fetchNodes(secrets: secrets)
                    backoffSeconds = 2
                    onStateChange(.connected)
                    onUpdate(nodes)
                    try await Task.sleep(nanoseconds: 4_000_000_000)
                } catch let err as PanelAdapterError {
                    switch err {
                    case .cloudflareChallenge(let challengeURL, let msg):
                        onStateChange(.cloudflareChallenge(challengeURL, msg))
                        return
                    case .sessionExpired(let msg), .authenticationRequired(let msg):
                        onStateChange(.expired(msg))
                        return
                    default:
                        onStateChange(.reconnecting)
                        try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                        backoffSeconds = min(20, backoffSeconds * 2)
                    }
                } catch {
                    if Task.isCancelled { return }
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                    backoffSeconds = min(20, backoffSeconds * 2)
                }
            }
            return
        }

        onStateChange(.connecting)
        var activeSecrets = secrets
        var didAttemptReauth = false
        var backoffSeconds: UInt64 = 2
        var groupMap = await fetchGroupMap(secrets: activeSecrets)
        var lastSeenActiveByID: [String: Date] = [:]
        var lastObservedActivityAt: [String: Date] = [:]

        while !Task.isCancelled {
            do {
                let path = isV1 ? "/api/v1/ws/server" : "/ws"
                let socketURL = try wsURL(path)
                let ws = try await http.openWebSocketTask(
                    url: socketURL,
                    headers: authHeaders(for: activeSecrets),
                    secrets: isV1 ? activeSecrets : activeSecrets?.cloudflareOnly,
                    timeout: min(http.effectiveTimeout, 15)
                )
                didAttemptReauth = false
                backoffSeconds = 2
                onStateChange(.connected)

                defer { ws.cancel(with: .normalClosure, reason: nil) }

                while !Task.isCancelled {
                    let msg = try await withAsyncTimeout(seconds: min(http.effectiveTimeout, 15)) {
                        try await withTaskCancellationHandler {
                            try await ws.receive()
                        } onCancel: {
                            ws.cancel(with: .goingAway, reason: nil)
                        }
                    }
                    let payloadData: Data?
                    switch msg {
                    case .string(let text): payloadData = text.data(using: .utf8)
                    case .data(let d): payloadData = d
                    @unknown default: payloadData = nil
                    }
                    if let payloadData,
                       let snapshot = Self.parseWebSocketSnapshot(payloadData) {
                        recordServerNow(snapshot.serverNow)
                        let localNow = Date()
                        let referenceNow = snapshot.serverNow ?? localNow
                        let mapped = snapshot.servers.map { item -> ServerNode in
                            let idStr = "\(item["id"] ?? item["ID"] ?? "")"
                            let parsedActive = AdapterParseHelpers.parseTimestampSeconds(item["last_active"] ?? item["LastActive"])
                            if !idStr.isEmpty, let parsedActive {
                                if let prev = lastSeenActiveByID[idStr], parsedActive > prev {
                                    lastObservedActivityAt[idStr] = localNow
                                }
                                lastSeenActiveByID[idStr] = parsedActive
                            }
                            let recentlyActive = !idStr.isEmpty
                                && lastObservedActivityAt[idStr].map({ localNow.timeIntervalSince($0) <= 30 }) == true
                            return isV1
                                ? Self.mapNezhaV1Node(
                                    item,
                                    panel: panel,
                                    groupMap: groupMap,
                                    now: referenceNow,
                                    recentlyObservedActive: recentlyActive
                                )
                                : Self.mapNezhaV0Node(
                                    item,
                                    panel: panel,
                                    now: referenceNow,
                                    recentlyObservedActive: recentlyActive
                                )
                        }
                        onUpdate(mapped)
                    }
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .cloudflareChallenge(let challengeURL, let msg):
                    onStateChange(.cloudflareChallenge(challengeURL, msg))
                    return
                case .sessionExpired(let msg), .authenticationRequired(let msg):
                    if !didAttemptReauth && isV1 && panel.authMode == .credentials {
                        didAttemptReauth = true
                        onStateChange(.reconnecting)
                        do {
                            if let refreshed = try await authenticate(secrets: activeSecrets) {
                                activeSecrets = refreshed
                                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
                                groupMap = await fetchGroupMap(secrets: activeSecrets)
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
                default:
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                    backoffSeconds = min(20, backoffSeconds * 2)
                }
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                backoffSeconds = min(20, backoffSeconds * 2)
            }
        }
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        guard isV1 else {
            throw PanelAdapterError.unsupportedOperation("Nezha V0 不支持通过 API 编辑配置")
        }

        // PATCH /api/v1/server/:id overwrites ServerForm fields on Nezha V1; read existing server first to avoid wiping metadata
        var payload: [String: Any] = [
            "name": node.name,
            "public_note": billing.publicRemarkRaw,
            "note": billing.adminRemark
        ]
        if let listURL = try? url("/api/v1/server"),
           let (listData, _) = try? await http.request(url: listURL, secrets: secrets),
           let root = try? JSONSerialization.jsonObject(with: listData) as? [String: Any],
           let list = root["data"] as? [[String: Any]],
           let existing = list.first(where: { "\($0["id"] ?? "")" == node.remoteID }) {
            for key in ["display_index", "hide_for_guest", "enable_ddns", "ddns_profiles", "override_ddns_domains"] {
                if let val = existing[key] {
                    payload[key] = val
                }
            }
        }

        let patchURL = try url("/api/v1/server/\(node.remoteID)")
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (respData, _) = try await http.request(
            url: patchURL,
            method: "PATCH",
            headers: authHeaders(for: secrets, isWrite: true, targetURL: patchURL),
            body: body,
            secrets: secrets
        )
        if let root = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
           let success = root["success"] as? Bool, !success {
            let msg = (root["error"] as? String) ?? (root["message"] as? String) ?? "更新节点配置失败"
            throw PanelAdapterError.serverError(msg)
        }
    }

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        guard isV1 else {
            throw PanelAdapterError.unsupportedOperation("Nezha V0 不支持通过 API 建立终端")
        }
        guard let serverID = UInt64(node.remoteID) else {
            throw PanelAdapterError.serverError("无效的 Nezha V1 节点 ID: \(node.remoteID)")
        }

        let createURL = try url("/api/v1/terminal")
        let body = try JSONSerialization.data(withJSONObject: ["server_id": serverID])
        let (data, _) = try await http.request(
            url: createURL,
            method: "POST",
            headers: authHeaders(for: secrets, isWrite: true, targetURL: createURL),
            body: body,
            secrets: secrets
        )
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("Nezha V1 创建终端会话返回异常")
        }
        if let success = root["success"] as? Bool, !success {
            let msg = (root["error"] as? String) ?? (root["message"] as? String) ?? "创建终端会话失败"
            throw PanelAdapterError.serverError(msg)
        }
        let sessionID: String?
        if let dataObj = root["data"] as? [String: Any] {
            sessionID = (dataObj["session_id"] as? String) ?? (dataObj["id"] as? String)
        } else {
            sessionID = root["data"] as? String
        }
        guard let sid = sessionID, !sid.isEmpty else {
            throw PanelAdapterError.decodingError("Nezha V1 未返回终端 session_id")
        }

        let socketURL = try wsURL("/api/v1/ws/terminal/\(sid)")
        return WebSocketRawTerminalSession(
            wsURL: socketURL,
            http: http,
            secrets: secrets,
            framingMode: .nezhaV1Binary
        )
    }

    // MARK: - Nezha Static Parsing Hooks

    static func parseCPUCoreCount(from cpuStrings: [String]?) -> Int {
        guard let cpuStrings, !cpuStrings.isEmpty else { return 1 }
        if let regex = try? NSRegularExpression(pattern: #"(\d+)\s+(?:Virtual|Physical)\s+Core"#, options: [.caseInsensitive]) {
            var total = 0
            for entry in cpuStrings {
                let nsRange = NSRange(entry.startIndex..<entry.endIndex, in: entry)
                if let match = regex.firstMatch(in: entry, range: nsRange),
                   match.numberOfRanges >= 2,
                   let countRange = Range(match.range(at: 1), in: entry),
                   let count = Int(entry[countRange]), count > 0 {
                    total += count
                }
            }
            if total > 0 { return total }
        }
        return max(1, cpuStrings.count)
    }

    static func mapNezhaV1Node(
        _ item: [String: Any],
        panel: PanelConfig,
        groupMap: [String: String],
        now: Date = Date(),
        recentlyObservedActive: Bool = false
    ) -> ServerNode {
        let idStr = "\(item["id"] ?? UUID().uuidString)"
        let name = (item["name"] as? String) ?? "Server \(idStr)"
        let host = (item["host"] as? [String: Any]) ?? [:]
        let state = (item["state"] as? [String: Any]) ?? [:]
        let geoip = item["geoip"] as? [String: Any]
        let geoIPAddrs = geoip?["ip"] as? [String: Any]

        let platform = (host["platform"] as? String) ?? (host["os"] as? String) ?? "Linux"
        let platformVersion = (host["platform_version"] as? String) ?? ""
        let osDisplay = platformVersion.isEmpty || platform.localizedCaseInsensitiveContains(platformVersion)
            ? platform
            : "\(platform) \(platformVersion)"

        let rawRegion = (geoip?["country_code"] as? String)
            ?? (item["country_code"] as? String)
            ?? (host["country_code"] as? String)
            ?? "US"
        let region = AdapterParseHelpers.sanitizeRegion(rawRegion)

        let cpuArr = host["cpu"] as? [String]
        let cpuName = cpuArr?.first ?? (host["cpu_model"] as? String) ?? "Unknown CPU"
        let cpuCores = parseCPUCoreCount(from: cpuArr)
        let memTotal = AdapterParseHelpers.int64(host["mem_total"]) ?? 0
        let swapTotal = AdapterParseHelpers.int64(host["swap_total"]) ?? 0
        let diskTotal = AdapterParseHelpers.int64(host["disk_total"]) ?? 0

        let temps = state["temperatures"] as? [[String: Any]]
        let temp = AdapterParseHelpers.double(temps?.first?["Temperature"] ?? temps?.first?["temperature"])

        let gpuValues = (state["gpu"] as? [Any])?.compactMap { AdapterParseHelpers.double($0) } ?? []
        let gpuModels = (host["gpu"] as? [String]) ?? []
        let gpuMetrics: [GPUDeviceMetric] = gpuValues.enumerated().map { idx, util in
            let gpuName = idx < gpuModels.count ? gpuModels[idx] : "GPU \(idx)"
            return GPUDeviceMetric(
                name: gpuName,
                memoryTotalBytes: 0,
                memoryUsedBytes: 0,
                utilizationPercent: util,
                temperatureCelsius: 0
            )
        }
        let gpuAvg: Double? = gpuValues.isEmpty ? nil : (gpuValues.reduce(0, +) / Double(gpuValues.count))

        let lastActive = AdapterParseHelpers.parseTimestampSeconds(item["last_active"] ?? item["LastActive"])
        let uptimeSeconds = AdapterParseHelpers.int64(state["uptime"]) ?? 0
        let isOnline: Bool
        if let lastActive {
            isOnline = abs(now.timeIntervalSince(lastActive)) <= 30 || recentlyObservedActive
        } else {
            isOnline = uptimeSeconds > 0 || recentlyObservedActive
        }

        let metrics = NodeMetrics(
            cpuPercent: AdapterParseHelpers.double(state["cpu"]) ?? 0,
            ramUsedBytes: AdapterParseHelpers.int64(state["mem_used"]) ?? 0,
            ramTotalBytes: memTotal,
            swapUsedBytes: AdapterParseHelpers.int64(state["swap_used"]) ?? 0,
            swapTotalBytes: swapTotal,
            diskUsedBytes: AdapterParseHelpers.int64(state["disk_used"]) ?? 0,
            diskTotalBytes: diskTotal,
            netUpBps: AdapterParseHelpers.int64(state["net_out_speed"]) ?? 0,
            netDownBps: AdapterParseHelpers.int64(state["net_in_speed"]) ?? 0,
            totalUpBytes: AdapterParseHelpers.int64(state["net_out_transfer"]) ?? 0,
            totalDownBytes: AdapterParseHelpers.int64(state["net_in_transfer"]) ?? 0,
            load1: AdapterParseHelpers.double(state["load_1"]) ?? 0,
            load5: AdapterParseHelpers.double(state["load_5"]) ?? 0,
            load15: AdapterParseHelpers.double(state["load_15"]) ?? 0,
            tcpConnections: AdapterParseHelpers.int(state["tcp_conn_count"]) ?? 0,
            udpConnections: AdapterParseHelpers.int(state["udp_conn_count"]) ?? 0,
            processCount: AdapterParseHelpers.int(state["process_count"]) ?? 0,
            uptimeSeconds: uptimeSeconds,
            temperatureCelsius: temp,
            gpuAveragePercent: gpuAvg,
            gpus: gpuMetrics,
            latencyMs: nil,
            updatedAt: lastActive ?? now
        )

        let publicNote = (item["public_note"] as? String) ?? ""
        let adminNote = (item["note"] as? String) ?? ""
        let ipv4 = (geoIPAddrs?["ipv4_addr"] as? String) ?? (item["ipv4"] as? String) ?? ""
        let ipv6 = (geoIPAddrs?["ipv6_addr"] as? String) ?? (item["ipv6"] as? String) ?? ""
        let displayIndex = AdapterParseHelpers.int(item["display_index"]) ?? 0

        let caps = NodeCapabilities(
            supportsTerminal: true,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: true,
            supportsPingTasks: false,
            supportsPowerControl: false
        )

        return ServerNode(
            id: "\(panel.id.uuidString):\(idStr)",
            panelId: panel.id,
            panelType: panel.type,
            panelName: panel.name,
            remoteID: idStr,
            name: name,
            region: region,
            group: groupMap[idStr] ?? (item["tag"] as? String) ?? "",
            tags: [],
            weight: -displayIndex,
            isOnline: isOnline,
            isHidden: AdapterParseHelpers.bool(item["hide_for_guest"]) ?? false,
            cpuName: cpuName,
            cpuCores: cpuCores,
            arch: (host["arch"] as? String) ?? "x86_64",
            os: osDisplay,
            kernelVersion: (host["kernel_version"] as? String) ?? "",
            virtualization: (host["virtualization"] as? String) ?? "",
            ipv4: ipv4,
            ipv6: ipv6,
            version: (host["version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: platform),
            metrics: metrics,
            billing: BillingAndPlanConfig(
                hasPublicIPv4: !ipv4.isEmpty,
                hasPublicIPv6: !ipv6.isEmpty,
                publicRemarkRaw: publicNote,
                adminRemark: adminNote
            ),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: caps
        )
    }

    static func mapNezhaV0Node(
        _ item: [String: Any],
        panel: PanelConfig,
        now: Date = Date(),
        recentlyObservedActive: Bool = false
    ) -> ServerNode {
        let idStr = "\(item["id"] ?? item["ID"] ?? UUID().uuidString)"
        let name = (item["name"] as? String) ?? (item["Name"] as? String) ?? "Server \(idStr)"
        let host = (item["host"] as? [String: Any]) ?? (item["Host"] as? [String: Any]) ?? [:]
        let state = (item["status"] as? [String: Any])
            ?? (item["State"] as? [String: Any])
            ?? (item["state"] as? [String: Any])
            ?? [:]

        let platform = (host["Platform"] as? String) ?? (host["platform"] as? String) ?? (host["os"] as? String) ?? "Linux"
        let platformVersion = (host["PlatformVersion"] as? String) ?? (host["platform_version"] as? String) ?? ""
        let osDisplay = platformVersion.isEmpty || platform.localizedCaseInsensitiveContains(platformVersion)
            ? platform
            : "\(platform) \(platformVersion)"

        let rawRegion = (host["CountryCode"] as? String)
            ?? (host["country_code"] as? String)
            ?? (item["country_code"] as? String)
            ?? "US"
        let region = AdapterParseHelpers.sanitizeRegion(rawRegion)

        let cpuArr = (host["CPU"] as? [String]) ?? (host["cpu"] as? [String])
        let cpuName = cpuArr?.first ?? (host["cpu_model"] as? String) ?? "Unknown CPU"
        let cpuCores = parseCPUCoreCount(from: cpuArr)

        let memTotal = AdapterParseHelpers.int64(host["MemTotal"] ?? host["mem_total"]) ?? 0
        let swapTotal = AdapterParseHelpers.int64(host["SwapTotal"] ?? host["swap_total"]) ?? 0
        let diskTotal = AdapterParseHelpers.int64(host["DiskTotal"] ?? host["disk_total"]) ?? 0

        let temps = (state["Temperatures"] as? [[String: Any]]) ?? (state["temperatures"] as? [[String: Any]])
        let temp = AdapterParseHelpers.double(temps?.first?["Temperature"] ?? temps?.first?["temperature"])

        let lastActive = AdapterParseHelpers.parseTimestampSeconds(item["last_active"] ?? item["LastActive"])
        let uptimeSeconds = AdapterParseHelpers.int64(state["Uptime"] ?? state["uptime"]) ?? 0
        let isOnline: Bool
        if let lastActive {
            isOnline = abs(now.timeIntervalSince(lastActive)) <= 30 || recentlyObservedActive
        } else {
            isOnline = uptimeSeconds > 0 || recentlyObservedActive
        }

        let metrics = NodeMetrics(
            cpuPercent: AdapterParseHelpers.double(state["CPU"] ?? state["cpu"]) ?? 0,
            ramUsedBytes: AdapterParseHelpers.int64(state["MemUsed"] ?? state["mem_used"]) ?? 0,
            ramTotalBytes: memTotal,
            swapUsedBytes: AdapterParseHelpers.int64(state["SwapUsed"] ?? state["swap_used"]) ?? 0,
            swapTotalBytes: swapTotal,
            diskUsedBytes: AdapterParseHelpers.int64(state["DiskUsed"] ?? state["disk_used"]) ?? 0,
            diskTotalBytes: diskTotal,
            netUpBps: AdapterParseHelpers.int64(state["NetOutSpeed"] ?? state["net_out_speed"]) ?? 0,
            netDownBps: AdapterParseHelpers.int64(state["NetInSpeed"] ?? state["net_in_speed"]) ?? 0,
            totalUpBytes: AdapterParseHelpers.int64(state["NetOutTransfer"] ?? state["net_out_transfer"]) ?? 0,
            totalDownBytes: AdapterParseHelpers.int64(state["NetInTransfer"] ?? state["net_in_transfer"]) ?? 0,
            load1: AdapterParseHelpers.double(state["Load1"] ?? state["load_1"]) ?? 0,
            load5: AdapterParseHelpers.double(state["Load5"] ?? state["load_5"]) ?? 0,
            load15: AdapterParseHelpers.double(state["Load15"] ?? state["load_15"]) ?? 0,
            tcpConnections: AdapterParseHelpers.int(state["TcpConnCount"] ?? state["tcp_conn_count"]) ?? 0,
            udpConnections: AdapterParseHelpers.int(state["UdpConnCount"] ?? state["udp_conn_count"]) ?? 0,
            processCount: AdapterParseHelpers.int(state["ProcessCount"] ?? state["process_count"]) ?? 0,
            uptimeSeconds: uptimeSeconds,
            temperatureCelsius: temp,
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: nil,
            updatedAt: lastActive ?? now
        )

        let ipv4 = (item["ipv4"] as? String) ?? (item["IPv4"] as? String) ?? ""
        let ipv6 = (item["ipv6"] as? String) ?? (item["IPv6"] as? String) ?? ""
        let displayIndex = AdapterParseHelpers.int(item["display_index"] ?? item["DisplayIndex"]) ?? 0

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: false,
            supportsPingTasks: false,
            supportsPowerControl: false
        )

        return ServerNode(
            id: "\(panel.id.uuidString):\(idStr)",
            panelId: panel.id,
            panelType: panel.type,
            panelName: panel.name,
            remoteID: idStr,
            name: name,
            region: region,
            group: (item["tag"] as? String) ?? (item["Tag"] as? String) ?? "",
            tags: [],
            weight: -displayIndex,
            isOnline: isOnline,
            isHidden: AdapterParseHelpers.bool(item["hide_for_guest"] ?? item["HideForGuest"]) ?? false,
            cpuName: cpuName,
            cpuCores: cpuCores,
            arch: (host["Arch"] as? String) ?? (host["arch"] as? String) ?? "x86_64",
            os: osDisplay,
            kernelVersion: (host["KernelVersion"] as? String) ?? (host["kernel_version"] as? String) ?? "",
            virtualization: (host["Virtualization"] as? String) ?? (host["virtualization"] as? String) ?? "",
            ipv4: ipv4,
            ipv6: ipv6,
            version: (host["Version"] as? String) ?? (host["version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: platform),
            metrics: metrics,
            billing: BillingAndPlanConfig(
                hasPublicIPv4: !ipv4.isEmpty,
                hasPublicIPv6: !ipv6.isEmpty,
                publicRemarkRaw: (item["public_note"] as? String) ?? ""
            ),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: caps
        )
    }
}

// MARK: - 2. NodeGet Adapter (JSON-RPC 2.0)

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

    static func buildToken(panel: PanelConfig, secrets: PanelSecrets?) -> String? {
        switch panel.authMode {
        case .apiKey:
            let key = secrets?.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return key.isEmpty ? nil : key
        case .credentials:
            let user = panel.username.trimmingCharacters(in: .whitespacesAndNewlines)
            let pass = secrets?.password ?? ""
            guard !user.isEmpty, !pass.isEmpty else { return nil }
            return "\(user)|\(pass)"
        default:
            if let key = secrets?.apiKey, !key.isEmpty { return key }
            if !panel.username.isEmpty, let pass = secrets?.password, !pass.isEmpty {
                return "\(panel.username)|\(pass)"
            }
            return nil
        }
    }

    private func rpcURL() throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty,
              let url = URL(string: panel.normalizedBaseURL + "/nodeget/rpc") else {
            throw PanelAdapterError.invalidURL
        }
        return url
    }

    private func rpcCall(
        method: String,
        params: [String: Any] = [:],
        secrets: PanelSecrets?
    ) async throws -> (result: Any, serverNow: Date?) {
        var mergedParams = params
        if mergedParams["token"] == nil, let token = Self.buildToken(panel: panel, secrets: secrets) {
            mergedParams["token"] = token
        }
        let payload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": Int.random(in: 1...999_999),
            "method": method,
            "params": mergedParams
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await http.request(
            url: try rpcURL(),
            method: "POST",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets?.cloudflareOnly
        )
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("NodeGet JSON-RPC 返回格式异常")
        }
        if let errObj = root["error"] as? [String: Any] {
            let code = AdapterParseHelpers.int(errObj["code"]) ?? -1
            let message = (errObj["message"] as? String) ?? "JSON-RPC Error (\(code))"
            let lower = message.lowercased()
            if code == -32001 || code == 401 || code == 403 || lower.contains("auth") || lower.contains("token") || lower.contains("unauthorized") {
                throw PanelAdapterError.authenticationRequired(message)
            }
            throw PanelAdapterError.serverError(message)
        }
        let serverNow = AdapterParseHelpers.parseHTTPDate(response.value(forHTTPHeaderField: "Date"))
        return (root["result"] ?? NSNull(), serverNow)
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard panel.authMode != .guest else { return secrets }
        guard Self.buildToken(panel: panel, secrets: secrets) != nil else {
            throw PanelAdapterError.authenticationRequired("请填写 NodeGet 账号密码或 API Token")
        }
        do {
            _ = try await rpcCall(method: "nodeget-server_version", secrets: secrets)
        } catch PanelAdapterError.serverError(let msg) where msg.localizedCaseInsensitiveContains("method not found") {
            _ = try await rpcCall(method: "nodeget-server_hello", secrets: secrets)
        }
        return secrets
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let candidateMethods = ["agent_get_all_status", "agent_list", "agent-uuid_list"]
        var lastMethodError: Error?

        for method in candidateMethods {
            do {
                let (result, serverNow) = try await rpcCall(method: method, secrets: secrets)
                let nodes = Self.parseNodesResponse(result, panel: panel, now: serverNow ?? Date())
                if !nodes.isEmpty || method == candidateMethods.last {
                    return nodes
                }
            } catch let err as PanelAdapterError {
                if case .cloudflareChallenge = err { throw err }
                if case .authenticationRequired = err { throw err }
                if case .sessionExpired = err { throw err }
                lastMethodError = err
            } catch {
                lastMethodError = error
            }
        }
        if let lastMethodError {
            throw lastMethodError
        }
        return []
    }

    public func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        let terminalID = UUID().uuidString.lowercased()
        let taskParams: [String: Any] = [
            "target_uuid": node.remoteID,
            "task_type": [
                "web_shell": [
                    "terminal_id": terminalID
                ]
            ]
        ]
        _ = try await rpcCall(method: "task_create_task", params: taskParams, secrets: secrets)

        guard !panel.websocketBaseURL.isEmpty,
              var components = URLComponents(string: panel.websocketBaseURL + "/terminal") else {
            throw PanelAdapterError.invalidURL
        }
        var queryItems = [
            URLQueryItem(name: "agent_uuid", value: node.remoteID),
            URLQueryItem(name: "terminal_id", value: terminalID)
        ]
        if let token = Self.buildToken(panel: panel, secrets: secrets) {
            queryItems.append(URLQueryItem(name: "token", value: token))
        }
        components.queryItems = queryItems
        guard let wsURL = components.url else {
            throw PanelAdapterError.invalidURL
        }
        return WebSocketRawTerminalSession(wsURL: wsURL, http: http, secrets: secrets?.cloudflareOnly, framingMode: .raw)
    }

    // MARK: - NodeGet Parsing

    static func parseNodesResponse(_ result: Any, panel: PanelConfig, now: Date = Date()) -> [ServerNode] {
        var rawItems: [(uuidHint: String?, item: [String: Any])] = []

        if let arr = result as? [[String: Any]] {
            rawItems = arr.map { (nil, $0) }
        } else if let obj = result as? [String: Any] {
            if let arr = (obj["agents"] as? [[String: Any]])
                ?? (obj["nodes"] as? [[String: Any]])
                ?? (obj["list"] as? [[String: Any]])
                ?? (obj["data"] as? [[String: Any]]) {
                rawItems = arr.map { (nil, $0) }
            } else {
                for (key, value) in obj {
                    if let dict = value as? [String: Any] {
                        rawItems.append((key, dict))
                    }
                }
            }
        }

        return rawItems.map { (uuidHint, item) in
            let staticInfo = (item["static"] as? [String: Any])
                ?? (item["static_info"] as? [String: Any])
                ?? (item["info"] as? [String: Any])
                ?? item
            let dynamicInfo = (item["dynamic"] as? [String: Any])
                ?? (item["dynamic_info"] as? [String: Any])
                ?? (item["status"] as? [String: Any])
                ?? (item["metrics"] as? [String: Any])
                ?? item

            let id = (item["uuid"] as? String)
                ?? (item["agent_uuid"] as? String)
                ?? (staticInfo["uuid"] as? String)
                ?? (item["id"] as? String)
                ?? uuidHint
                ?? UUID().uuidString

            let os = (staticInfo["os"] as? String)
                ?? (staticInfo["platform"] as? String)
                ?? "Linux"
            let osVersion = (staticInfo["os_version"] as? String) ?? (staticInfo["platform_version"] as? String) ?? ""
            let osDisplay = osVersion.isEmpty ? os : "\(os) \(osVersion)"

            let lastSeen = AdapterParseHelpers.parseTimestampSeconds(
                dynamicInfo["timestamp"] ?? dynamicInfo["updated_at"] ?? item["last_seen"] ?? item["updated_at"]
            )
            let isOnline: Bool
            if let explicit = AdapterParseHelpers.bool(item["online"] ?? item["is_online"] ?? dynamicInfo["online"]) {
                isOnline = explicit
            } else if let lastSeen {
                isOnline = abs(now.timeIntervalSince(lastSeen)) <= 60
            } else {
                isOnline = false
            }

            let loads = AdapterParseHelpers.parseDoubleList(dynamicInfo["load"] ?? dynamicInfo["load_avg"])
            let load1 = AdapterParseHelpers.double(dynamicInfo["load1"] ?? dynamicInfo["load_1"]) ?? loads.first ?? 0
            let load5 = AdapterParseHelpers.double(dynamicInfo["load5"] ?? dynamicInfo["load_5"]) ?? (loads.count > 1 ? loads[1] : 0)
            let load15 = AdapterParseHelpers.double(dynamicInfo["load15"] ?? dynamicInfo["load_15"]) ?? (loads.count > 2 ? loads[2] : 0)

            let metrics = NodeMetrics(
                cpuPercent: AdapterParseHelpers.double(dynamicInfo["cpu"] ?? dynamicInfo["cpu_usage"]) ?? 0,
                ramUsedBytes: AdapterParseHelpers.int64(dynamicInfo["mem_used"] ?? dynamicInfo["memory_used"]) ?? 0,
                ramTotalBytes: AdapterParseHelpers.int64(staticInfo["mem_total"] ?? staticInfo["memory_total"] ?? dynamicInfo["mem_total"]) ?? 0,
                swapUsedBytes: AdapterParseHelpers.int64(dynamicInfo["swap_used"]) ?? 0,
                swapTotalBytes: AdapterParseHelpers.int64(staticInfo["swap_total"] ?? dynamicInfo["swap_total"]) ?? 0,
                diskUsedBytes: AdapterParseHelpers.int64(dynamicInfo["disk_used"]) ?? 0,
                diskTotalBytes: AdapterParseHelpers.int64(staticInfo["disk_total"] ?? dynamicInfo["disk_total"]) ?? 0,
                netUpBps: AdapterParseHelpers.int64(dynamicInfo["net_out"] ?? dynamicInfo["net_tx"] ?? dynamicInfo["net_out_speed"]) ?? 0,
                netDownBps: AdapterParseHelpers.int64(dynamicInfo["net_in"] ?? dynamicInfo["net_rx"] ?? dynamicInfo["net_in_speed"]) ?? 0,
                totalUpBytes: AdapterParseHelpers.int64(dynamicInfo["total_out"] ?? dynamicInfo["total_tx"] ?? dynamicInfo["net_out_total"]) ?? 0,
                totalDownBytes: AdapterParseHelpers.int64(dynamicInfo["total_in"] ?? dynamicInfo["total_rx"] ?? dynamicInfo["net_in_total"]) ?? 0,
                load1: load1,
                load5: load5,
                load15: load15,
                tcpConnections: AdapterParseHelpers.int(dynamicInfo["tcp"] ?? dynamicInfo["tcp_conn"]) ?? 0,
                udpConnections: AdapterParseHelpers.int(dynamicInfo["udp"] ?? dynamicInfo["udp_conn"]) ?? 0,
                processCount: AdapterParseHelpers.int(dynamicInfo["process"] ?? dynamicInfo["processes"]) ?? 0,
                uptimeSeconds: AdapterParseHelpers.int64(dynamicInfo["uptime"]) ?? 0,
                temperatureCelsius: AdapterParseHelpers.double(dynamicInfo["temp"] ?? dynamicInfo["temperature"]),
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: AdapterParseHelpers.int(dynamicInfo["latency"]),
                updatedAt: lastSeen ?? now
            )

            let ipv4 = (staticInfo["ipv4"] as? String) ?? (staticInfo["ip"] as? String) ?? ""
            let ipv6 = (staticInfo["ipv6"] as? String) ?? ""
            let caps = NodeCapabilities(
                supportsTerminal: true,
                supportsFiles: false,
                supportsDocker: false,
                supportsProcesses: false,
                supportsVnStat: false,
                supportsConfigEdit: false,
                supportsPingTasks: false,
                supportsPowerControl: false
            )

            return ServerNode(
                id: "\(panel.id.uuidString):\(id)",
                panelId: panel.id,
                panelType: .nodeGet,
                panelName: panel.name,
                remoteID: id,
                name: (item["name"] as? String) ?? (staticInfo["hostname"] as? String) ?? id,
                region: AdapterParseHelpers.sanitizeRegion((item["region"] as? String) ?? (staticInfo["country"] as? String)),
                group: (item["group"] as? String) ?? "",
                tags: [],
                weight: AdapterParseHelpers.int(item["weight"] ?? item["sort"]) ?? 0,
                isOnline: isOnline,
                isHidden: false,
                cpuName: (staticInfo["cpu_name"] as? String) ?? (staticInfo["cpu_model"] as? String) ?? "CPU",
                cpuCores: AdapterParseHelpers.int(staticInfo["cores"] ?? staticInfo["cpu_cores"]) ?? 1,
                arch: (staticInfo["arch"] as? String) ?? "x86_64",
                os: osDisplay,
                kernelVersion: (staticInfo["kernel"] as? String) ?? (staticInfo["kernel_version"] as? String) ?? "",
                virtualization: (staticInfo["virtualization"] as? String) ?? "",
                ipv4: ipv4,
                ipv6: ipv6,
                version: (staticInfo["version"] as? String) ?? "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(hasPublicIPv4: !ipv4.isEmpty, hasPublicIPv6: !ipv6.isEmpty),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: caps
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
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

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard panel.authMode == .credentials else { return secrets }
        guard !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请填写 DStatus 用户名与密码")
        }
        let loginURL = try url("/login")
        let body = try JSONSerialization.data(withJSONObject: [
            "username": panel.username,
            "password": password
        ])
        let (data, response) = try await http.request(
            url: loginURL,
            method: "POST",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets?.cloudflareOnly
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let success = json["success"] as? Bool, !success {
            let msg = (json["message"] as? String) ?? (json["error"] as? String) ?? "DStatus 登录失败"
            throw PanelAdapterError.authenticationRequired(msg)
        }
        var next = secrets ?? PanelSecrets()
        if let cookies = response.allHeaderFields as? [String: String] {
            let parsed = HTTPCookie.cookies(withResponseHeaderFields: cookies, for: response.url ?? loginURL)
            if !parsed.isEmpty {
                next.sessionCookie = parsed.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            }
        }
        return next
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let serversURL = try url("/api/servers")
        let statusURL = try url("/api/allnode_status")

        async let serversTask = http.request(url: serversURL, secrets: secrets)
        async let statusTask: (Data, HTTPURLResponse)? = try? await http.request(url: statusURL, secrets: secrets)

        let (serversData, serversResp) = try await serversTask
        let statusResult = await statusTask
        let statusData = statusResult?.0
        let serverNow = AdapterParseHelpers.parseHTTPDate(
            statusResult?.1.value(forHTTPHeaderField: "Date") ?? serversResp.value(forHTTPHeaderField: "Date")
        ) ?? Date()

        let serversJSON = try? JSONSerialization.jsonObject(with: serversData)
        let statusJSON = statusData.flatMap { try? JSONSerialization.jsonObject(with: $0) }
        return Self.mergeServersAndStatus(serversJSON: serversJSON, statusJSON: statusJSON, panel: panel, now: serverNow)
    }

    // MARK: - DStatus Parsing

    static func mergeServersAndStatus(
        serversJSON: Any?,
        statusJSON: Any?,
        panel: PanelConfig,
        now: Date = Date()
    ) -> [ServerNode] {
        let serversObj = serversJSON as? [String: Any]
        let serverList = (serversObj?["data"] as? [[String: Any]])
            ?? (serversObj?["servers"] as? [[String: Any]])
            ?? (serversJSON as? [[String: Any]])
            ?? []

        var metaByID: [String: [String: Any]] = [:]
        for item in serverList {
            let sid = "\(item["sid"] ?? item["id"] ?? "")"
            if !sid.isEmpty {
                metaByID[sid] = item
            }
        }

        let statusObj = statusJSON as? [String: Any]
        var orderWeight: [String: Int] = [:]
        if let orderArr = statusObj?["order"] as? [Any] {
            for (idx, rawID) in orderArr.enumerated() {
                orderWeight["\(rawID)"] = idx
            }
        }

        var statusByID: [String: [String: Any]] = [:]
        if let dataMap = statusObj?["data"] as? [String: Any] {
            for (sid, value) in dataMap {
                if let entry = value as? [String: Any] {
                    statusByID[sid] = entry
                }
            }
        } else if let dataArr = statusObj?["data"] as? [[String: Any]] {
            for entry in dataArr {
                let sid = "\(entry["sid"] ?? entry["id"] ?? "")"
                if !sid.isEmpty {
                    statusByID[sid] = entry
                }
            }
        }

        var orderedIDs: [String] = []
        var seen = Set<String>()
        for item in serverList {
            let sid = "\(item["sid"] ?? item["id"] ?? "")"
            if !sid.isEmpty && seen.insert(sid).inserted {
                orderedIDs.append(sid)
            }
        }
        for sid in statusByID.keys.sorted() where seen.insert(sid).inserted {
            orderedIDs.append(sid)
        }

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: false,
            supportsPingTasks: false,
            supportsPowerControl: false
        )

        return orderedIDs.map { sid in
            let meta = metaByID[sid] ?? [:]
            let statusEntry = statusByID[sid] ?? [:]
            let dataObj = (statusEntry["data"] as? [String: Any]) ?? statusEntry
            let stat = (dataObj["stat"] as? [String: Any])
                ?? (statusEntry["stat"] as? [String: Any])
            let host = (dataObj["host"] as? [String: Any])
                ?? (meta["host"] as? [String: Any])
                ?? [:]

            let cpuObj = stat?["cpu"] as? [String: Any]
            let rawCPUMulti = AdapterParseHelpers.double(cpuObj?["multi"] ?? stat?["cpu"] ?? dataObj["cpu"] ?? meta["cpu"]) ?? 0
            let cpuPercent = (cpuObj?["multi"] != nil && rawCPUMulti <= 1.0) ? rawCPUMulti * 100.0 : rawCPUMulti

            let memObj = stat?["mem"] as? [String: Any]
            let virtualMem = (memObj?["virtual"] as? [String: Any]) ?? memObj
            let swapMem = memObj?["swap"] as? [String: Any]
            let diskObj = stat?["disk"] as? [String: Any]
            let netObj = stat?["net"] as? [String: Any]
            let netDelta = (netObj?["delta"] as? [String: Any]) ?? netObj
            let netTotal = netObj?["total"] as? [String: Any]

            let loads = AdapterParseHelpers.parseDoubleList(stat?["load"] ?? dataObj["load"])
            let load1 = AdapterParseHelpers.double(stat?["load1"]) ?? loads.first ?? 0
            let load5 = AdapterParseHelpers.double(stat?["load5"]) ?? (loads.count > 1 ? loads[1] : 0)
            let load15 = AdapterParseHelpers.double(stat?["load15"]) ?? (loads.count > 2 ? loads[2] : 0)

            let sampleDate = AdapterParseHelpers.parseTimestampSeconds(
                statusEntry["sampleUpdatedAt"] ?? dataObj["sampleUpdatedAt"] ?? statusEntry["updatedAt"]
            )
            let explicitOnline = AdapterParseHelpers.bool(statusEntry["online"] ?? dataObj["online"] ?? meta["online"])
            let isOnline: Bool
            if let explicitOnline {
                if let sampleDate {
                    isOnline = explicitOnline && abs(now.timeIntervalSince(sampleDate)) <= 60
                } else {
                    isOnline = explicitOnline
                }
            } else if let sampleDate {
                isOnline = abs(now.timeIntervalSince(sampleDate)) <= 60
            } else {
                isOnline = false
            }

            let os = (host["os"] as? String) ?? (meta["os"] as? String) ?? "Linux"
            let rawRegion = (dataObj["country"] as? String) ?? (meta["country"] as? String) ?? "US"
            let metrics = NodeMetrics(
                cpuPercent: cpuPercent,
                ramUsedBytes: AdapterParseHelpers.int64(virtualMem?["used"] ?? meta["mem_used"]) ?? 0,
                ramTotalBytes: AdapterParseHelpers.int64(virtualMem?["total"] ?? host["mem_total"] ?? meta["mem_total"]) ?? 0,
                swapUsedBytes: AdapterParseHelpers.int64(swapMem?["used"]) ?? 0,
                swapTotalBytes: AdapterParseHelpers.int64(swapMem?["total"] ?? host["swap_total"]) ?? 0,
                diskUsedBytes: AdapterParseHelpers.int64(diskObj?["used"] ?? meta["disk_used"]) ?? 0,
                diskTotalBytes: AdapterParseHelpers.int64(diskObj?["total"] ?? host["disk_total"] ?? meta["disk_total"]) ?? 0,
                netUpBps: AdapterParseHelpers.int64(netDelta?["out"] ?? netDelta?["tx"] ?? meta["net_out"]) ?? 0,
                netDownBps: AdapterParseHelpers.int64(netDelta?["in"] ?? netDelta?["rx"] ?? meta["net_in"]) ?? 0,
                totalUpBytes: AdapterParseHelpers.int64(netTotal?["out"] ?? netTotal?["tx"] ?? meta["total_out"]) ?? 0,
                totalDownBytes: AdapterParseHelpers.int64(netTotal?["in"] ?? netTotal?["rx"] ?? meta["total_in"]) ?? 0,
                load1: load1,
                load5: load5,
                load15: load15,
                tcpConnections: AdapterParseHelpers.int(stat?["tcp"]) ?? 0,
                udpConnections: AdapterParseHelpers.int(stat?["udp"]) ?? 0,
                processCount: AdapterParseHelpers.int(stat?["processes"]) ?? 0,
                uptimeSeconds: AdapterParseHelpers.int64(stat?["uptime"] ?? meta["uptime"]) ?? 0,
                temperatureCelsius: AdapterParseHelpers.double(stat?["temperature"]),
                gpuAveragePercent: nil,
                gpus: [],
                latencyMs: AdapterParseHelpers.int(meta["latency"]),
                updatedAt: sampleDate ?? now
            )

            let name = (meta["name"] as? String) ?? (dataObj["name"] as? String) ?? sid
            let ipv4 = (meta["ip"] as? String) ?? (host["ipv4"] as? String) ?? ""

            return ServerNode(
                id: "\(panel.id.uuidString):\(sid)",
                panelId: panel.id,
                panelType: .dstatus,
                panelName: panel.name,
                remoteID: sid,
                name: name,
                region: AdapterParseHelpers.sanitizeRegion(rawRegion),
                group: (meta["group"] as? String) ?? (dataObj["group"] as? String) ?? "",
                tags: [],
                weight: orderWeight[sid] ?? AdapterParseHelpers.int(meta["top"] ?? meta["weight"]) ?? 0,
                isOnline: isOnline,
                isHidden: false,
                cpuName: (host["cpu_name"] as? String) ?? (meta["cpu_name"] as? String) ?? "CPU",
                cpuCores: AdapterParseHelpers.int(cpuObj?["cores"] ?? host["cores"] ?? meta["cores"]) ?? 1,
                arch: (host["arch"] as? String) ?? (meta["arch"] as? String) ?? "x86_64",
                os: os,
                kernelVersion: (host["kernel"] as? String) ?? "",
                virtualization: "",
                ipv4: ipv4,
                ipv6: (host["ipv6"] as? String) ?? "",
                version: (host["version"] as? String) ?? "",
                osKind: NodeOSKind.detect(from: os),
                metrics: metrics,
                billing: BillingAndPlanConfig(hasPublicIPv4: !ipv4.isEmpty),
                cpuHistory: [],
                ramHistory: [],
                netHistory: [],
                connHistory: [],
                pingTasks: [],
                capabilities: caps
            )
        }
    }
}

// MARK: - 4. Beszel Adapter (PocketBase REST API, 0.9+ / 0.16+ Compatible)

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

    private func authHeaders(for secrets: PanelSecrets?) -> [String: String] {
        guard let token = secrets?.apiKey, !token.isEmpty else { return [:] }
        return ["Authorization": token]
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard panel.authMode == .credentials else { return secrets }
        guard !panel.username.isEmpty, let password = secrets?.password, !password.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请填写 Beszel 用户名/邮箱与密码")
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "identity": panel.username,
            "password": password
        ])

        let endpoints = [
            "/api/collections/users/auth-with-password",
            "/api/collections/_superusers/auth-with-password"
        ]
        var lastError: Error?

        for endpoint in endpoints {
            do {
                let (data, _) = try await http.request(
                    url: try url(endpoint),
                    method: "POST",
                    headers: ["Authorization": ""],
                    body: body,
                    secrets: secrets?.cloudflareOnly
                )
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let token = json["token"] as? String, !token.isEmpty {
                    var next = secrets ?? PanelSecrets()
                    next.apiKey = token
                    return next
                }
            } catch let err as PanelAdapterError {
                lastError = err
                switch err {
                case .sessionExpired, .serverError:
                    continue
                default:
                    throw err
                }
            } catch {
                lastError = error
            }
        }
        if let lastError {
            throw PanelAdapterError.authenticationRequired(lastError.localizedDescription)
        }
        throw PanelAdapterError.authenticationRequired("Beszel 登录失败，未返回 Token")
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        func perform(_ activeSecrets: PanelSecrets?) async throws -> (Data, Data?) {
            let headers = authHeaders(for: activeSecrets)
            async let systemsTask = http.request(
                url: try url("/api/collections/systems/records?perPage=200"),
                headers: headers,
                secrets: activeSecrets
            )
            async let detailsTask: (Data, HTTPURLResponse)? = try? await http.request(
                url: try url("/api/collections/system_details/records?perPage=200"),
                headers: headers,
                secrets: activeSecrets
            )
            let (systemsData, _) = try await systemsTask
            let detailsResult = await detailsTask
            let detailsData = detailsResult?.0
            return (systemsData, detailsData)
        }

        let systemsData: Data
        let detailsData: Data?
        do {
            (systemsData, detailsData) = try await perform(secrets)
        } catch PanelAdapterError.sessionExpired where panel.authMode == .credentials && !panel.username.isEmpty && !(secrets?.password ?? "").isEmpty {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (systemsData, detailsData) = try await perform(refreshed)
        }

        guard let root = try? JSONSerialization.jsonObject(with: systemsData) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return []
        }

        var detailsBySystem: [String: [String: Any]] = [:]
        if let detailsData,
           let detailsRoot = try? JSONSerialization.jsonObject(with: detailsData) as? [String: Any],
           let detailItems = detailsRoot["items"] as? [[String: Any]] {
            for d in detailItems {
                let systemID = (d["system"] as? String) ?? (d["id"] as? String) ?? ""
                if !systemID.isEmpty {
                    detailsBySystem[systemID] = d
                }
            }
        }

        return items.map { item in
            let id = (item["id"] as? String) ?? ""
            return Self.mapSystem(item, details: detailsBySystem[id], panel: panel)
        }
    }

    public func fetchNodeHistory(
        node: ServerNode,
        range: MetricTimeRange,
        secrets: PanelSecrets?
    ) async throws -> NodeHistorySnapshot? {
        guard range != .realtime else { return nil }
        let bucket: String
        switch range {
        case .realtime: return nil
        case .hours6: bucket = "1m"
        case .hours12: bucket = "10m"
        case .day1: bucket = "20m"
        case .day30: bucket = "480m"
        }

        let filter = "(system='\(node.remoteID)'&&type='\(bucket)')"
        guard !panel.normalizedBaseURL.isEmpty,
              var components = URLComponents(string: panel.normalizedBaseURL + "/api/collections/system_stats/records") else {
            throw PanelAdapterError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "perPage", value: "200"),
            URLQueryItem(name: "sort", value: "-created"),
            URLQueryItem(name: "filter", value: filter)
        ]
        guard let historyURL = components.url else { throw PanelAdapterError.invalidURL }

        let (data, _) = try await http.request(
            url: historyURL,
            headers: authHeaders(for: secrets),
            secrets: secrets
        )
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["items"] as? [[String: Any]] else {
            return nil
        }

        var cpuHistory: [MetricSample] = []
        var ramHistory: [MetricSample] = []
        var netHistory: [MetricSample] = []
        var loadHistory: [MetricSample] = []

        for row in items.reversed() {
            guard let ts = AdapterParseHelpers.parseRFC3339(row["created"] as? String),
                  let stats = row["stats"] as? [String: Any] else { continue }
            if let cpu = AdapterParseHelpers.double(stats["cpu"]) {
                cpuHistory.append(MetricSample(timestamp: ts, value: cpu))
            }
            if let mp = AdapterParseHelpers.double(stats["mp"]) {
                ramHistory.append(MetricSample(timestamp: ts, value: mp))
            }
            let downBps = AdapterParseHelpers.double(stats["nr"]) ?? 0
            let upBps = AdapterParseHelpers.double(stats["ns"]) ?? 0
            if stats["nr"] != nil || stats["ns"] != nil {
                netHistory.append(MetricSample(timestamp: ts, value: downBps, secondaryValue: upBps))
            }
            let loads = AdapterParseHelpers.parseDoubleList(stats["la"])
            if let l1 = loads.first ?? AdapterParseHelpers.double(stats["l1"]) {
                loadHistory.append(MetricSample(timestamp: ts, value: l1))
            }
        }

        return NodeHistorySnapshot(
            range: range,
            fetchedAt: Date(),
            cpuHistory: cpuHistory,
            ramHistory: ramHistory,
            netHistory: netHistory,
            connHistory: [],
            loadHistory: loadHistory,
            pingTasks: []
        )
    }

    // MARK: - Beszel Parsing

    static func mapOSKindName(_ raw: Any?) -> String {
        if let code = AdapterParseHelpers.int(raw) {
            switch code {
            case 0: return "Linux"
            case 1: return "macOS"
            case 2: return "Windows"
            case 3: return "FreeBSD"
            default: return "Linux"
            }
        }
        if let str = raw as? String, !str.isEmpty {
            return str
        }
        return "Linux"
    }

    static func mapSystem(
        _ item: [String: Any],
        details: [String: Any]?,
        panel: PanelConfig
    ) -> ServerNode {
        let id = (item["id"] as? String) ?? UUID().uuidString
        let info = (item["info"] as? [String: Any]) ?? [:]
        let statusStr = (item["status"] as? String) ?? "down"

        let cpuPct = AdapterParseHelpers.double(info["cpu"]) ?? 0
        let mp = AdapterParseHelpers.double(info["mp"]) ?? 0
        let dp = AdapterParseHelpers.double(info["dp"]) ?? 0

        let ramTotalBytes: Int64
        if let memBytes = AdapterParseHelpers.int64(details?["memory"]), memBytes > 0 {
            ramTotalBytes = memBytes
        } else if let memGB = info["m"] as? NSNumber {
            ramTotalBytes = Int64(memGB.doubleValue * 1_073_741_824.0)
        } else {
            ramTotalBytes = 0
        }
        let ramUsedBytes = Int64(Double(ramTotalBytes) * (mp / 100.0))

        let diskTotalBytes: Int64
        if let diskBytes = AdapterParseHelpers.int64(details?["disk"]), diskBytes > 0 {
            diskTotalBytes = diskBytes
        } else if let diskGB = info["d"] as? NSNumber {
            diskTotalBytes = Int64(diskGB.doubleValue * 1_073_741_824.0)
        } else {
            diskTotalBytes = 0
        }
        let diskUsedBytes = Int64(Double(diskTotalBytes) * (dp / 100.0))

        let osBase = mapOSKindName(info["os"])
        let osDetailName = (details?["os_name"] as? String) ?? (details?["osName"] as? String)
        let osDisplay = (osDetailName?.isEmpty == false) ? osDetailName! : osBase

        let loads = AdapterParseHelpers.parseDoubleList(info["la"])
        let load1 = loads.first ?? AdapterParseHelpers.double(info["l1"]) ?? 0
        let load5 = loads.count > 1 ? loads[1] : (AdapterParseHelpers.double(info["l5"]) ?? 0)
        let load15 = loads.count > 2 ? loads[2] : (AdapterParseHelpers.double(info["l15"]) ?? 0)

        let netUpBps: Int64
        let netDownBps: Int64
        if info["ns"] != nil || info["nr"] != nil {
            netUpBps = AdapterParseHelpers.int64(info["ns"]) ?? 0
            netDownBps = AdapterParseHelpers.int64(info["nr"]) ?? 0
        } else if let bb = AdapterParseHelpers.int64(info["bb"]) {
            netDownBps = bb
            netUpBps = 0
        } else if let b = AdapterParseHelpers.double(info["b"]) {
            netDownBps = Int64(b * 1_048_576.0)
            netUpBps = 0
        } else {
            netUpBps = 0
            netDownBps = 0
        }

        // In Beszel `system.Info`, `dt` is DashboardTemp whereas `t` is Threads
        let temperatureCelsius = AdapterParseHelpers.double(info["dt"])

        let cpuName = (details?["cpu"] as? String)
            ?? (details?["cpuModel"] as? String)
            ?? (info["m"] as? String)
            ?? "CPU"
        let cpuCores = AdapterParseHelpers.int(details?["cores"] ?? info["c"] ?? info["t"]) ?? 1
        let kernelVersion = (details?["kernel"] as? String) ?? (info["k"] as? String) ?? ""
        let arch = (details?["arch"] as? String) ?? "x86_64"
        let hostAddr = (item["host"] as? String) ?? ""

        let metrics = NodeMetrics(
            cpuPercent: cpuPct,
            ramUsedBytes: ramUsedBytes,
            ramTotalBytes: ramTotalBytes,
            swapUsedBytes: 0,
            swapTotalBytes: 0,
            diskUsedBytes: diskUsedBytes,
            diskTotalBytes: diskTotalBytes,
            netUpBps: netUpBps,
            netDownBps: netDownBps,
            totalUpBytes: 0,
            totalDownBytes: 0,
            load1: load1,
            load5: load5,
            load15: load15,
            tcpConnections: 0,
            udpConnections: 0,
            processCount: 0,
            uptimeSeconds: AdapterParseHelpers.int64(info["u"]) ?? 0,
            temperatureCelsius: temperatureCelsius,
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: nil,
            updatedAt: Date()
        )

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: false,
            supportsPingTasks: false,
            supportsPowerControl: false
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
            cpuName: cpuName,
            cpuCores: max(1, cpuCores),
            arch: arch,
            os: osDisplay,
            kernelVersion: kernelVersion,
            virtualization: "",
            ipv4: hostAddr,
            ipv6: "",
            version: (info["v"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: osDisplay),
            metrics: metrics,
            billing: BillingAndPlanConfig(hasPublicIPv4: !hostAddr.isEmpty),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: caps
        )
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
        guard var components = URLComponents(string: "\(base)/v1/getLiveServiceInfo") else {
            throw PanelAdapterError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "veid", value: panel.veid),
            URLQueryItem(name: "api_key", value: apiKey)
        ]
        guard let url = components.url else {
            throw PanelAdapterError.invalidURL
        }
        let (data, _) = try await http.request(url: url, secrets: secrets?.cloudflareOnly)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("KiwiVM 返回解析失败")
        }
        if let err = AdapterParseHelpers.int(json["error"]), err != 0 {
            throw PanelAdapterError.serverError((json["message"] as? String) ?? "KiwiVM Error \(err)")
        }
        return [Self.mapKiwiVMNode(json, panel: panel)]
    }

    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        // KiwiVM getLiveServiceInfo polls the hypervisor directly (up to 15s) and is rate-limited
        onStateChange(.connecting)
        var backoffSeconds: UInt64 = 15
        while !Task.isCancelled {
            do {
                let nodes = try await fetchNodes(secrets: secrets)
                backoffSeconds = 15
                onStateChange(.connected)
                onUpdate(nodes)
                try await Task.sleep(nanoseconds: 45_000_000_000)
            } catch let err as PanelAdapterError {
                switch err {
                case .cloudflareChallenge(let challengeURL, let msg):
                    onStateChange(.cloudflareChallenge(challengeURL, msg))
                    return
                case .sessionExpired(let msg), .authenticationRequired(let msg):
                    onStateChange(.expired(msg))
                    return
                default:
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                    backoffSeconds = min(60, backoffSeconds * 2)
                }
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                backoffSeconds = min(60, backoffSeconds * 2)
            }
        }
    }

    // MARK: - KiwiVM Parsing

    static func mapKiwiVMNode(_ json: [String: Any], panel: PanelConfig) -> ServerNode {
        let vzStatus = (json["vz_status"] as? [String: Any]) ?? [:]
        let statusStr = (json["ve_status"] as? String) ?? (vzStatus["status"] as? String) ?? ""
        let isRunning = statusStr.lowercased() == "running"

        let ramTotal = AdapterParseHelpers.int64(json["plan_ram"]) ?? 0
        let ramUsed: Int64
        if let memAvailKB = AdapterParseHelpers.int64(json["mem_available_kb"]) {
            ramUsed = max(0, ramTotal - memAvailKB * 1024)
        } else if let oomPages = AdapterParseHelpers.int64(vzStatus["oomguarpages"]) {
            ramUsed = max(0, ramTotal - oomPages * 4096)
        } else {
            ramUsed = 0
        }

        let swapTotal: Int64
        let swapUsed: Int64
        if let swapTotalKB = AdapterParseHelpers.int64(json["swap_total_kb"]),
           let swapAvailKB = AdapterParseHelpers.int64(json["swap_available_kb"]) {
            swapTotal = swapTotalKB * 1024
            swapUsed = max(0, (swapTotalKB - swapAvailKB) * 1024)
        } else {
            swapTotal = AdapterParseHelpers.int64(json["plan_swap"]) ?? 0
            swapUsed = 0
        }

        let diskTotal = AdapterParseHelpers.int64(json["plan_disk"]) ?? 0
        let diskUsed = AdapterParseHelpers.int64(json["ve_used_disk_space_b"]) ?? 0

        let multiplier = AdapterParseHelpers.double(json["monthly_data_multiplier"]) ?? 1.0
        let rawMonthlyQuota = AdapterParseHelpers.double(json["plan_monthly_data"]) ?? 0
        let rawDataCounter = AdapterParseHelpers.double(json["data_counter"]) ?? 0
        let monthlyQuota = Int64(rawMonthlyQuota * multiplier)
        let dataCounter = Int64(rawDataCounter * multiplier)

        let ips = (json["ip_addresses"] as? [String]) ?? []
        let ipv4 = ips.first(where: { !$0.contains(":") }) ?? ""
        let ipv6 = ips.first(where: { $0.contains(":") }) ?? ""

        let loads = AdapterParseHelpers.parseDoubleList(json["load_average"] ?? vzStatus["load_average"])

        let nextResetDate = AdapterParseHelpers.parseTimestampSeconds(json["data_next_reset"])
        let vmType = (json["vm_type"] as? String) ?? "kvm"
        let datacenter = (json["node_datacenter"] as? String) ?? ""
        let region = extractKiwiVMRegion(datacenter: datacenter, location: json["node_location"] as? String)

        let metrics = NodeMetrics(
            cpuPercent: 0,
            ramUsedBytes: ramUsed,
            ramTotalBytes: ramTotal,
            swapUsedBytes: swapUsed,
            swapTotalBytes: swapTotal,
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
            processCount: AdapterParseHelpers.int(vzStatus["nproc"]) ?? 0,
            uptimeSeconds: 0,
            temperatureCelsius: nil,
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: nil,
            updatedAt: Date()
        )

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: false,
            supportsPingTasks: false,
            supportsPowerControl: false
        )

        return ServerNode(
            id: "\(panel.id.uuidString):\(panel.veid)",
            panelId: panel.id,
            panelType: .bandwagon,
            panelName: panel.name,
            remoteID: panel.veid,
            name: (json["hostname"] as? String) ?? panel.name,
            region: region,
            group: (json["node_location"] as? String) ?? "KiwiVM",
            tags: [(json["plan"] as? String) ?? ""].filter { !$0.isEmpty },
            weight: 0,
            isOnline: isRunning,
            isHidden: false,
            cpuName: vmType.uppercased() + " Virtual CPU",
            cpuCores: 1,
            arch: "x86_64",
            os: (json["os"] as? String) ?? "Linux",
            kernelVersion: "",
            virtualization: vmType,
            ipv4: ipv4,
            ipv6: ipv6,
            version: "",
            osKind: NodeOSKind.detect(from: (json["os"] as? String) ?? "Linux"),
            metrics: metrics,
            billing: BillingAndPlanConfig(
                expiredAt: nextResetDate,
                trafficLimitBytes: monthlyQuota,
                trafficLimitType: .sum,
                hasPublicIPv4: !ipv4.isEmpty,
                hasPublicIPv6: !ipv6.isEmpty,
                publicRemarkRaw: (json["node_location"] as? String) ?? ""
            ),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: caps
        )
    }

    private static func extractKiwiVMRegion(datacenter: String, location: String?) -> String {
        let upperDC = datacenter.uppercased()
        for code in ["US", "HK", "JP", "NL", "DE", "GB", "SG", "CA", "AU"] where upperDC.hasPrefix(code) {
            return code
        }
        let loc = (location ?? "").lowercased()
        if loc.contains("hong kong") { return "HK" }
        if loc.contains("osaka") || loc.contains("tokyo") || loc.contains("japan") { return "JP" }
        if loc.contains("amsterdam") || loc.contains("netherlands") { return "NL" }
        if loc.contains("singapore") { return "SG" }
        if loc.contains("canada") || loc.contains("vancouver") { return "CA" }
        if loc.contains("london") || loc.contains("uk") { return "GB" }
        if loc.contains("frankfurt") || loc.contains("germany") { return "DE" }
        return AdapterParseHelpers.sanitizeRegion(datacenter, fallback: "US")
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

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    static func authHeaders(panel: PanelConfig, secrets: PanelSecrets?) -> [String: String] {
        guard let key = secrets?.apiKey, !key.isEmpty else { return [:] }
        if panel.authMode == .apiKey && !key.hasPrefix("eyJ") {
            return ["X-App-Password": key, "Authorization": ""]
        }
        return ["Authorization": "Bearer \(key)"]
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard panel.authMode == .credentials else { return secrets }
        guard let password = secrets?.password, !password.isEmpty else {
            throw PanelAdapterError.authenticationRequired("请填写 CF-Server-Monitor 登录密码")
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "login",
            "username": panel.username.isEmpty ? "admin" : panel.username,
            "password": password
        ])
        let (data, _) = try await http.request(
            url: try url("/admin/api"),
            method: "POST",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets?.cloudflareOnly
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PanelAdapterError.decodingError("CF-Server-Monitor 登录响应解析失败")
        }
        if let success = json["success"] as? Bool, !success {
            let msg = (json["error"] as? String) ?? (json["message"] as? String) ?? "CF-Server-Monitor 登录失败"
            throw PanelAdapterError.authenticationRequired(msg)
        }
        guard let token = json["token"] as? String, !token.isEmpty else {
            throw PanelAdapterError.authenticationRequired("CF-Server-Monitor 未返回有效 Token")
        }
        var next = secrets ?? PanelSecrets()
        next.apiKey = token
        return next
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let serversURL = try url("/api/servers")
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await http.request(
                url: serversURL,
                headers: Self.authHeaders(panel: panel, secrets: secrets),
                secrets: secrets
            )
        } catch PanelAdapterError.sessionExpired where panel.authMode == .credentials && !(secrets?.password ?? "").isEmpty {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (data, response) = try await http.request(
                url: serversURL,
                headers: Self.authHeaders(panel: panel, secrets: refreshed),
                secrets: refreshed
            )
        }

        let rawList: [[String: Any]]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rawList = arr
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = (obj["servers"] as? [[String: Any]]) ?? (obj["data"] as? [[String: Any]]) {
            rawList = arr
        } else {
            rawList = []
        }

        let serverNow = AdapterParseHelpers.parseHTTPDate(response.value(forHTTPHeaderField: "Date")) ?? Date()
        return rawList.map { Self.mapCFNode($0, panel: panel, now: serverNow) }
    }

    public func fetchNodeHistory(
        node: ServerNode,
        range: MetricTimeRange,
        secrets: PanelSecrets?
    ) async throws -> NodeHistorySnapshot? {
        guard let hours = range.hours else { return nil }
        let queryHours = min(168, max(1, hours))
        guard !panel.normalizedBaseURL.isEmpty,
              var components = URLComponents(string: panel.normalizedBaseURL + "/api/history/all") else {
            throw PanelAdapterError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "id", value: node.remoteID),
            URLQueryItem(name: "hours", value: "\(queryHours)")
        ]
        guard let historyURL = components.url else { throw PanelAdapterError.invalidURL }

        let (data, _) = try await http.request(
            url: historyURL,
            headers: Self.authHeaders(panel: panel, secrets: secrets),
            secrets: secrets
        )
        let rows: [[String: Any]]
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            rows = arr
        } else if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = (obj["data"] as? [[String: Any]]) ?? (obj["history"] as? [[String: Any]]) {
            rows = arr
        } else {
            return nil
        }

        var cpuHistory: [MetricSample] = []
        var ramHistory: [MetricSample] = []
        var netHistory: [MetricSample] = []
        var loadHistory: [MetricSample] = []
        let ramTotalMB = Double(node.metrics.ramTotalBytes) / 1_048_576.0

        for row in rows {
            guard let ts = AdapterParseHelpers.parseTimestampSeconds(row["timestamp"] ?? row["created_at"] ?? row["time"]) else { continue }
            if let cpu = AdapterParseHelpers.double(row["cpu"]) {
                cpuHistory.append(MetricSample(timestamp: ts, value: cpu))
            }
            if let ramUsedMB = AdapterParseHelpers.double(row["ram_used"]), ramTotalMB > 0 {
                ramHistory.append(MetricSample(timestamp: ts, value: min(100, max(0, ramUsedMB / ramTotalMB * 100.0))))
            }
            let inSpeed = AdapterParseHelpers.double(row["net_in_speed"]) ?? 0
            let outSpeed = AdapterParseHelpers.double(row["net_out_speed"]) ?? 0
            if row["net_in_speed"] != nil || row["net_out_speed"] != nil {
                netHistory.append(MetricSample(timestamp: ts, value: inSpeed, secondaryValue: outSpeed))
            }
            let loads = AdapterParseHelpers.parseDoubleList(row["load_avg"])
            if let l1 = loads.first ?? AdapterParseHelpers.double(row["load1"]) {
                loadHistory.append(MetricSample(timestamp: ts, value: l1))
            }
        }

        return NodeHistorySnapshot(
            range: range,
            fetchedAt: Date(),
            cpuHistory: cpuHistory,
            ramHistory: ramHistory,
            netHistory: netHistory,
            connHistory: [],
            loadHistory: loadHistory,
            pingTasks: []
        )
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        var payload: [String: Any] = [
            "action": "edit",
            "id": node.remoteID,
            "name": node.name,
            "server_group": node.group,
            "price": billing.price,
            "currency": billing.currency,
            "billing_cycle": billing.billingCycleDays,
            "traffic_limit": billing.trafficLimitBytes,
            "remark": billing.publicRemarkRaw
        ]
        if let expiredAt = billing.expiredAt {
            let fmt = ISO8601DateFormatter()
            fmt.formatOptions = [.withFullDate]
            payload["expire_date"] = fmt.string(from: expiredAt)
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, _) = try await http.request(
            url: try url("/admin/api"),
            method: "POST",
            headers: Self.authHeaders(panel: panel, secrets: secrets),
            body: body,
            secrets: secrets
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let success = json["success"] as? Bool, !success {
            throw PanelAdapterError.serverError((json["error"] as? String) ?? "更新 CF-Server-Monitor 节点失败")
        }
    }

    public var supportsServerOrdering: Bool { true }

    public func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws {
        let orderedIDs = weightsByRemoteID
            .sorted { $0.value < $1.value }
            .map(\.key)
        let body = try JSONSerialization.data(withJSONObject: [
            "action": "save_order",
            "orders": orderedIDs
        ])
        let (data, _) = try await http.request(
            url: try url("/admin/api"),
            method: "POST",
            headers: Self.authHeaders(panel: panel, secrets: secrets),
            body: body,
            secrets: secrets
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let success = json["success"] as? Bool, !success {
            throw PanelAdapterError.serverError((json["error"] as? String) ?? "同步 CF-Server-Monitor 排序失败")
        }
    }

    // MARK: - CF-Server-Monitor Parsing

    static func mapCFNode(
        _ item: [String: Any],
        panel: PanelConfig,
        now: Date = Date()
    ) -> ServerNode {
        let id = (item["id"] as? String) ?? UUID().uuidString
        let status = (item["status"] as? [String: Any]) ?? item
        let os = (item["os"] as? String) ?? "Linux"
        let mb: Int64 = 1_048_576

        let ramUsedBytes: Int64
        if let ramUsedMB = AdapterParseHelpers.double(status["ram_used"]) {
            ramUsedBytes = Int64(ramUsedMB * Double(mb))
        } else {
            ramUsedBytes = AdapterParseHelpers.int64(status["mem_used"]) ?? 0
        }

        let ramTotalBytes: Int64
        if let ramTotalMB = AdapterParseHelpers.double(status["ram_total"] ?? item["ram_total"]) {
            ramTotalBytes = Int64(ramTotalMB * Double(mb))
        } else {
            ramTotalBytes = AdapterParseHelpers.int64(status["mem_total"] ?? item["mem_total"]) ?? 0
        }

        let swapUsedBytes = Int64((AdapterParseHelpers.double(status["swap_used"]) ?? 0) * Double(mb))
        let swapTotalBytes = Int64((AdapterParseHelpers.double(status["swap_total"] ?? item["swap_total"]) ?? 0) * Double(mb))
        let diskUsedBytes = Int64((AdapterParseHelpers.double(status["disk_used"]) ?? 0) * Double(mb))
        let diskTotalBytes = Int64((AdapterParseHelpers.double(status["disk_total"] ?? item["disk_total"]) ?? 0) * Double(mb))

        let loads = AdapterParseHelpers.parseDoubleList(status["load_avg"])
        let load1 = loads.first ?? AdapterParseHelpers.double(status["load1"]) ?? 0
        let load5 = loads.count > 1 ? loads[1] : (AdapterParseHelpers.double(status["load5"]) ?? 0)
        let load15 = loads.count > 2 ? loads[2] : (AdapterParseHelpers.double(status["load15"]) ?? 0)

        let uptimeSeconds: Int64
        if let bootDate = AdapterParseHelpers.parseTimestampSeconds(status["boot_time"] ?? item["boot_time"]) {
            uptimeSeconds = max(0, Int64(now.timeIntervalSince(bootDate)))
        } else {
            uptimeSeconds = AdapterParseHelpers.int64(status["uptime"]) ?? 0
        }

        let lastUpdated = AdapterParseHelpers.parseTimestampSeconds(item["last_updated"] ?? status["last_updated"])
        let isOnline: Bool
        if let explicit = AdapterParseHelpers.bool(item["is_online"] ?? item["online"]) {
            isOnline = explicit
        } else if let lastUpdated {
            isOnline = abs(now.timeIntervalSince(lastUpdated)) <= 300
        } else {
            isOnline = false
        }

        let pingDefs: [(id: Int, name: String, pingKey: String, lossKey: String)] = [
            (1, "电信 CT", "ping_ct", "loss_ct"),
            (2, "联通 CU", "ping_cu", "loss_cu"),
            (3, "移动 CM", "ping_cm", "loss_cm"),
            (4, "教育/宽带 BD", "ping_bd", "loss_bd")
        ]
        var pingTasks: [PingTaskSummary] = []
        for def in pingDefs {
            if let ms = AdapterParseHelpers.double(status[def.pingKey] ?? item[def.pingKey]), ms > 0 {
                let rounded = Int(ms.rounded())
                let loss = AdapterParseHelpers.double(status[def.lossKey] ?? item[def.lossKey]) ?? 0
                pingTasks.append(PingTaskSummary(
                    id: def.id,
                    name: def.name,
                    type: "icmp",
                    target: "",
                    intervalSeconds: 60,
                    latestMs: rounded,
                    avgMs: rounded,
                    minMs: rounded,
                    maxMs: rounded,
                    lossPercent: loss
                ))
            }
        }
        let latencyMs = pingTasks.first?.latestMs ?? AdapterParseHelpers.int(status["latency"])

        let metrics = NodeMetrics(
            cpuPercent: AdapterParseHelpers.double(status["cpu"]) ?? 0,
            ramUsedBytes: ramUsedBytes,
            ramTotalBytes: ramTotalBytes,
            swapUsedBytes: swapUsedBytes,
            swapTotalBytes: swapTotalBytes,
            diskUsedBytes: diskUsedBytes,
            diskTotalBytes: diskTotalBytes,
            netUpBps: AdapterParseHelpers.int64(status["net_out_speed"] ?? status["net_out"]) ?? 0,
            netDownBps: AdapterParseHelpers.int64(status["net_in_speed"] ?? status["net_in"]) ?? 0,
            totalUpBytes: AdapterParseHelpers.int64(status["net_tx"] ?? status["total_out"]) ?? 0,
            totalDownBytes: AdapterParseHelpers.int64(status["net_rx"] ?? status["total_in"]) ?? 0,
            load1: load1,
            load5: load5,
            load15: load15,
            tcpConnections: AdapterParseHelpers.int(status["tcp_conn"]) ?? 0,
            udpConnections: AdapterParseHelpers.int(status["udp_conn"]) ?? 0,
            processCount: AdapterParseHelpers.int(status["processes"]) ?? 0,
            uptimeSeconds: uptimeSeconds,
            temperatureCelsius: AdapterParseHelpers.double(status["temperature"]),
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: latencyMs,
            updatedAt: lastUpdated ?? now
        )

        let ipv4 = (item["ip_v4"] as? String) ?? (item["ipv4"] as? String) ?? ""
        let ipv6 = (item["ip_v6"] as? String) ?? (item["ipv6"] as? String) ?? ""
        let expireDate = AdapterParseHelpers.parseTimestampSeconds(item["expire_date"])

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: true,
            supportsPingTasks: !pingTasks.isEmpty,
            supportsPowerControl: false
        )

        return ServerNode(
            id: "\(panel.id.uuidString):\(id)",
            panelId: panel.id,
            panelType: .cfMonitor,
            panelName: panel.name,
            remoteID: id,
            name: (item["name"] as? String) ?? id,
            region: AdapterParseHelpers.sanitizeRegion(item["region"] as? String),
            group: (item["server_group"] as? String) ?? (item["group"] as? String) ?? "CF-Monitor",
            tags: (item["tags"] as? [String]) ?? [],
            weight: AdapterParseHelpers.int(item["sort_order"] ?? item["weight"]) ?? 0,
            isOnline: isOnline,
            isHidden: AdapterParseHelpers.bool(item["is_hidden"]) ?? false,
            cpuName: (item["cpu_info"] as? String) ?? (item["cpu_name"] as? String) ?? "CPU",
            cpuCores: AdapterParseHelpers.int(item["cpu_cores"]) ?? 1,
            arch: (item["arch"] as? String) ?? "x86_64",
            os: os,
            kernelVersion: (item["kernel_version"] as? String) ?? "",
            virtualization: "",
            ipv4: ipv4,
            ipv6: ipv6,
            version: (item["agent_version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: os),
            metrics: metrics,
            billing: BillingAndPlanConfig(
                expiredAt: expireDate,
                billingCycleDays: AdapterParseHelpers.int(item["billing_cycle"]) ?? 30,
                price: AdapterParseHelpers.double(item["price"]) ?? 0,
                currency: (item["currency"] as? String) ?? "USD",
                trafficLimitBytes: AdapterParseHelpers.int64(item["traffic_limit"]) ?? 0,
                hasPublicIPv4: !ipv4.isEmpty,
                hasPublicIPv6: !ipv6.isEmpty,
                publicRemarkRaw: (item["remark"] as? String) ?? ""
            ),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: pingTasks,
            capabilities: caps
        )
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

    private func url(_ path: String) throws -> URL {
        guard !panel.normalizedBaseURL.isEmpty, let u = URL(string: panel.normalizedBaseURL + path) else {
            throw PanelAdapterError.invalidURL
        }
        return u
    }

    static func emergencyPassword(from secrets: PanelSecrets?) -> String? {
        if let pw = secrets?.password, !pw.isEmpty { return pw }
        if let key = secrets?.apiKey, !key.isEmpty { return key }
        return nil
    }

    public func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets? {
        guard panel.authMode == .githubOrEmergency || panel.authMode == .credentials else { return secrets }
        guard let password = Self.emergencyPassword(from: secrets) else {
            throw PanelAdapterError.authenticationRequired("请填写极简探针应急密码")
        }
        let loginURL = try url("/api/auth/login")
        let body = try JSONSerialization.data(withJSONObject: ["password": password])
        let (data, response) = try await http.request(
            url: loginURL,
            method: "POST",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets?.cloudflareOnly
        )
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ok = json["ok"] as? Bool, !ok {
            let msg = (json["error"] as? String) ?? (json["message"] as? String) ?? "极简探针登录失败"
            throw PanelAdapterError.authenticationRequired(msg)
        }
        var next = secrets ?? PanelSecrets()
        next.password = password
        next.apiKey = nil
        if let sessionVal = http.extractCookie(named: "monitor_session", from: response, for: loginURL) {
            next.sessionCookie = "monitor_session=\(sessionVal)"
        } else if (next.sessionCookie ?? "").isEmpty {
            throw PanelAdapterError.authenticationRequired("极简探针未下发 monitor_session Cookie")
        }
        return next
    }

    public func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode] {
        let nodesURL = try url("/api/nodes")
        let data: Data
        do {
            (data, _) = try await http.request(
                url: nodesURL,
                headers: ["Authorization": ""],
                secrets: secrets
            )
        } catch PanelAdapterError.sessionExpired where Self.emergencyPassword(from: secrets) != nil {
            let refreshed = try await authenticate(secrets: secrets)
            if let refreshed {
                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
            }
            (data, _) = try await http.request(
                url: nodesURL,
                headers: ["Authorization": ""],
                secrets: refreshed
            )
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

        return list.map { Self.mapJijianNode($0, panel: panel) }
    }

    public func fetchNodeHistory(
        node: ServerNode,
        range: MetricTimeRange,
        secrets: PanelSecrets?
    ) async throws -> NodeHistorySnapshot? {
        guard let hours = range.hours else { return nil }
        guard !panel.normalizedBaseURL.isEmpty,
              var components = URLComponents(string: panel.normalizedBaseURL + "/api/nodes/\(node.remoteID)/metrics") else {
            throw PanelAdapterError.invalidURL
        }
        components.queryItems = [
            URLQueryItem(name: "hours", value: "\(hours)"),
            URLQueryItem(name: "points", value: "240"),
            URLQueryItem(name: "series", value: "metrics")
        ]
        guard let metricsURL = components.url else { throw PanelAdapterError.invalidURL }

        let (data, _) = try await http.request(
            url: metricsURL,
            headers: ["Authorization": ""],
            secrets: secrets
        )
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root["metrics"] as? [[String: Any]] else {
            return nil
        }

        var cpuHistory: [MetricSample] = []
        var ramHistory: [MetricSample] = []
        var netHistory: [MetricSample] = []
        var connHistory: [MetricSample] = []
        var loadHistory: [MetricSample] = []

        for row in rows {
            guard let ts = AdapterParseHelpers.parseTimestampSeconds(row["ts"] ?? row["time"] ?? row["timestamp"]) else { continue }
            if let cpu = AdapterParseHelpers.double(row["cpu"]) {
                cpuHistory.append(MetricSample(timestamp: ts, value: cpu))
            }
            if let memUsed = AdapterParseHelpers.double(row["mem_used"]), node.metrics.ramTotalBytes > 0 {
                let pct = min(100, max(0, memUsed / Double(node.metrics.ramTotalBytes) * 100.0))
                ramHistory.append(MetricSample(timestamp: ts, value: pct))
            }
            let rx = AdapterParseHelpers.double(row["net_rx"]) ?? 0
            let tx = AdapterParseHelpers.double(row["net_tx"]) ?? 0
            if row["net_rx"] != nil || row["net_tx"] != nil {
                netHistory.append(MetricSample(timestamp: ts, value: rx, secondaryValue: tx))
            }
            let tcp = AdapterParseHelpers.double(row["tcp"]) ?? 0
            let udp = AdapterParseHelpers.double(row["udp"]) ?? 0
            let procs = AdapterParseHelpers.double(row["procs"]) ?? 0
            if row["tcp"] != nil || row["udp"] != nil || row["procs"] != nil {
                connHistory.append(MetricSample(timestamp: ts, value: tcp, secondaryValue: udp, tertiaryValue: procs))
            }
            let loads = AdapterParseHelpers.parseDoubleList(row["load"])
            if let l1 = loads.first ?? AdapterParseHelpers.double(row["load1"]) {
                loadHistory.append(MetricSample(timestamp: ts, value: l1))
            }
        }

        return NodeHistorySnapshot(
            range: range,
            fetchedAt: Date(),
            cpuHistory: cpuHistory,
            ramHistory: ramHistory,
            netHistory: netHistory,
            connHistory: connHistory,
            loadHistory: loadHistory,
            pingTasks: []
        )
    }

    public func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        var payload: [String: Any] = [
            "name": node.name,
            "group": node.group,
            "price": billing.price,
            "currency": billing.currency,
            "billing_cycle": billing.billingCycleDays,
            "traffic_limit": billing.trafficLimitBytes,
            "public": !node.isHidden
        ]
        if let expiredAt = billing.expiredAt {
            payload["expires_at"] = ISO8601DateFormatter().string(from: expiredAt)
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        _ = try await http.request(
            url: try url("/api/nodes/\(node.remoteID)"),
            method: "PUT",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets
        )
    }

    public var supportsServerOrdering: Bool { true }

    public func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws {
        let sortedKeys = weightsByRemoteID.sorted { $0.value < $1.value }.map(\.key)
        let intIDs = sortedKeys.compactMap { Int64($0) }
        let idsPayload: [Any] = intIDs.count == sortedKeys.count ? intIDs : sortedKeys
        let body = try JSONSerialization.data(withJSONObject: ["ids": idsPayload])
        _ = try await http.request(
            url: try url("/api/nodes/order"),
            method: "PUT",
            headers: ["Authorization": ""],
            body: body,
            secrets: secrets
        )
    }

    public func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        onStateChange(.connecting)
        var activeSecrets = secrets
        var didAttemptReauth = false
        var backoffSeconds: UInt64 = 2

        while !Task.isCancelled {
            do {
                guard !panel.websocketBaseURL.isEmpty,
                      let wsURL = URL(string: panel.websocketBaseURL + "/api/ws") else {
                    throw PanelAdapterError.invalidURL
                }
                let ws = try await http.openWebSocketTask(
                    url: wsURL,
                    headers: ["Authorization": ""],
                    secrets: activeSecrets,
                    timeout: min(http.effectiveTimeout, 15)
                )
                didAttemptReauth = false
                backoffSeconds = 2
                onStateChange(.connected)

                defer { ws.cancel(with: .normalClosure, reason: nil) }

                while !Task.isCancelled {
                    let msg = try await withAsyncTimeout(seconds: min(http.effectiveTimeout, 15)) {
                        try await withTaskCancellationHandler {
                            try await ws.receive()
                        } onCancel: {
                            ws.cancel(with: .goingAway, reason: nil)
                        }
                    }
                    let payloadData: Data?
                    switch msg {
                    case .string(let text): payloadData = text.data(using: .utf8)
                    case .data(let d): payloadData = d
                    @unknown default: payloadData = nil
                    }
                    if let payloadData,
                       let root = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
                       let nodes = (root["nodes"] as? [[String: Any]]) ?? (root["data"] as? [[String: Any]]) {
                        onUpdate(nodes.map { Self.mapJijianNode($0, panel: panel) })
                    }
                }
            } catch let err as PanelAdapterError {
                switch err {
                case .cloudflareChallenge(let challengeURL, let msg):
                    onStateChange(.cloudflareChallenge(challengeURL, msg))
                    return
                case .sessionExpired(let msg), .authenticationRequired(let msg):
                    if !didAttemptReauth && Self.emergencyPassword(from: activeSecrets) != nil {
                        didAttemptReauth = true
                        onStateChange(.reconnecting)
                        do {
                            if let refreshed = try await authenticate(secrets: activeSecrets) {
                                activeSecrets = refreshed
                                try? await KeychainStore.shared.saveSecrets(refreshed, for: panel.id)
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
                default:
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                    backoffSeconds = min(20, backoffSeconds * 2)
                }
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: backoffSeconds * 1_000_000_000)
                backoffSeconds = min(20, backoffSeconds * 2)
            }
        }
    }

    // MARK: - Jijian-Monitor Parsing

    static func mapJijianNode(_ item: [String: Any], panel: PanelConfig) -> ServerNode {
        let id = "\(item["id"] ?? item["uuid"] ?? UUID().uuidString)"
        let m = item["metrics"] as? [String: Any]
        let os = (item["os"] as? String) ?? "Linux"

        let loads = AdapterParseHelpers.parseDoubleList(m?["load"] ?? item["load"])
        let load1 = loads.first ?? AdapterParseHelpers.double(m?["load1"] ?? item["load1"]) ?? 0
        let load5 = loads.count > 1 ? loads[1] : (AdapterParseHelpers.double(m?["load5"]) ?? 0)
        let load15 = loads.count > 2 ? loads[2] : (AdapterParseHelpers.double(m?["load15"]) ?? 0)

        let ramTotal = AdapterParseHelpers.int64(item["mem_total"] ?? m?["mem_total"]) ?? 0
        let swapTotal = AdapterParseHelpers.int64(item["swap_total"] ?? m?["swap_total"]) ?? 0
        let diskTotal = AdapterParseHelpers.int64(item["disk_total"] ?? m?["disk_total"]) ?? 0

        let isOnline = AdapterParseHelpers.bool(item["online"]) ?? (m != nil)

        let metrics = NodeMetrics(
            cpuPercent: AdapterParseHelpers.double(m?["cpu"] ?? item["cpu"]) ?? 0,
            ramUsedBytes: AdapterParseHelpers.int64(m?["mem_used"] ?? item["mem_used"]) ?? 0,
            ramTotalBytes: ramTotal,
            swapUsedBytes: AdapterParseHelpers.int64(m?["swap_used"] ?? item["swap_used"]) ?? 0,
            swapTotalBytes: swapTotal,
            diskUsedBytes: AdapterParseHelpers.int64(m?["disk_used"] ?? item["disk_used"]) ?? 0,
            diskTotalBytes: diskTotal,
            netUpBps: AdapterParseHelpers.int64(m?["net_tx"] ?? item["net_tx"]) ?? 0,
            netDownBps: AdapterParseHelpers.int64(m?["net_rx"] ?? item["net_rx"]) ?? 0,
            totalUpBytes: AdapterParseHelpers.int64(item["total_tx"] ?? item["month_tx"]) ?? 0,
            totalDownBytes: AdapterParseHelpers.int64(item["total_rx"] ?? item["month_rx"]) ?? 0,
            load1: load1,
            load5: load5,
            load15: load15,
            tcpConnections: AdapterParseHelpers.int(m?["tcp"] ?? item["tcp"]) ?? 0,
            udpConnections: AdapterParseHelpers.int(m?["udp"] ?? item["udp"]) ?? 0,
            processCount: AdapterParseHelpers.int(m?["procs"] ?? item["procs"]) ?? 0,
            uptimeSeconds: AdapterParseHelpers.int64(m?["uptime"] ?? item["uptime"]) ?? 0,
            temperatureCelsius: AdapterParseHelpers.double(m?["temp"] ?? m?["temperature"]),
            gpuAveragePercent: nil,
            gpus: [],
            latencyMs: AdapterParseHelpers.int(m?["latency"] ?? item["latency"]),
            updatedAt: Date()
        )

        let ipv4 = (item["ipv4"] as? String) ?? ""
        let ipv6 = (item["ipv6"] as? String) ?? ""
        let isPublic = AdapterParseHelpers.bool(item["public"]) ?? true
        let expiresAt = AdapterParseHelpers.parseTimestampSeconds(item["expires_at"])

        let caps = NodeCapabilities(
            supportsTerminal: false,
            supportsFiles: false,
            supportsDocker: false,
            supportsProcesses: false,
            supportsVnStat: false,
            supportsConfigEdit: true,
            supportsPingTasks: true,
            supportsPowerControl: false
        )

        return ServerNode(
            id: "\(panel.id.uuidString):\(id)",
            panelId: panel.id,
            panelType: .jijian,
            panelName: panel.name,
            remoteID: id,
            name: (item["name"] as? String) ?? id,
            region: AdapterParseHelpers.sanitizeRegion((item["country"] as? String) ?? (item["region"] as? String), fallback: "HK"),
            group: (item["group"] as? String) ?? "极简探针",
            tags: [],
            weight: AdapterParseHelpers.int(item["sort"] ?? item["weight"]) ?? 0,
            isOnline: isOnline,
            isHidden: !isPublic,
            cpuName: (item["cpu_name"] as? String) ?? "CPU",
            cpuCores: AdapterParseHelpers.int(item["cpu_cores"]) ?? 1,
            arch: (item["arch"] as? String) ?? "x86_64",
            os: os,
            kernelVersion: (item["kernel"] as? String) ?? "",
            virtualization: (item["virt"] as? String) ?? "",
            ipv4: ipv4,
            ipv6: ipv6,
            version: (item["agent_version"] as? String) ?? "",
            osKind: NodeOSKind.detect(from: os),
            metrics: metrics,
            billing: BillingAndPlanConfig(
                expiredAt: expiresAt,
                billingCycleDays: AdapterParseHelpers.int(item["billing_cycle"]) ?? 30,
                price: AdapterParseHelpers.double(item["price"]) ?? 0,
                currency: (item["currency"] as? String) ?? "USD",
                trafficLimitBytes: AdapterParseHelpers.int64(item["traffic_limit"]) ?? 0,
                hasPublicIPv4: !ipv4.isEmpty,
                hasPublicIPv6: !ipv6.isEmpty
            ),
            cpuHistory: [],
            ramHistory: [],
            netHistory: [],
            connHistory: [],
            pingTasks: [],
            capabilities: caps
        )
    }
}

// MARK: - Generic WebSocket Terminal Fallback (Nezha V1 Binary / Raw WebSSH)

public final class WebSocketRawTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public enum FramingMode: Sendable {
        case raw
        case nezhaV1Binary
    }

    public let sessionID = UUID().uuidString
    public var onOutput: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private let wsURL: URL
    private let http: PanelHTTPClient
    private let secrets: PanelSecrets?
    private let framingMode: FramingMode
    private let extraHeaders: [String: String]
    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?

    init(
        wsURL: URL,
        http: PanelHTTPClient,
        secrets: PanelSecrets?,
        framingMode: FramingMode = .raw,
        extraHeaders: [String: String] = [:]
    ) {
        self.wsURL = wsURL
        self.http = http
        self.secrets = secrets
        self.framingMode = framingMode
        self.extraHeaders = extraHeaders
    }

    static func encodeNezhaV1Input(_ data: Data) -> Data {
        var payload = Data([0x00])
        payload.append(data)
        return payload
    }

    static func encodeNezhaV1Resize(cols: Int, rows: Int) -> Data {
        var payload = Data([0x01])
        payload.append(Data(#"{"Cols":\#(cols),"Rows":\#(rows)}"#.utf8))
        return payload
    }

    public func connect(cols: Int, rows: Int) async throws {
        onStateChange?(.connecting)
        let ws = try await http.openWebSocketTask(
            url: wsURL,
            headers: extraHeaders,
            secrets: secrets,
            timeout: min(http.effectiveTimeout, 15)
        )
        task = ws
        onStateChange?(.connected(reattachID: sessionID))
        try? await resize(cols: cols, rows: rows)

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
        switch framingMode {
        case .raw:
            try await task?.send(.data(data))
        case .nezhaV1Binary:
            try await task?.send(.data(Self.encodeNezhaV1Input(data)))
        }
    }

    public func resize(cols: Int, rows: Int) async throws {
        switch framingMode {
        case .raw:
            let json = #"{"cols":\#(cols),"rows":\#(rows)}"#
            try? await task?.send(.string(json))
        case .nezhaV1Binary:
            try? await task?.send(.data(Self.encodeNezhaV1Resize(cols: cols, rows: rows)))
        }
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
