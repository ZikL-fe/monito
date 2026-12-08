import Foundation

public enum PanelAdapterError: LocalizedError, Sendable {
    case invalidURL
    case authenticationRequired(String)
    case sessionExpired(String)
    case cloudflareChallenge(url: URL, message: String)
    case unsupportedOperation(String)
    case networkError(String)
    case serverError(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "面板地址无效"
        case .authenticationRequired(let msg): return "需要认证: \(msg)"
        case .sessionExpired(let msg): return "登录凭证已过期: \(msg)"
        case .cloudflareChallenge(_, let msg): return msg.isEmpty ? "触发 Cloudflare 防护盾，需要手动点击验证" : msg
        case .unsupportedOperation(let msg): return msg
        case .networkError(let msg): return "网络错误: \(msg)"
        case .serverError(let msg): return "服务端错误: \(msg)"
        case .decodingError(let msg): return "数据解析失败: \(msg)"
        }
    }
}

public protocol TerminalTransportSession: AnyObject, Sendable {
    var sessionID: String { get }
    var onOutput: (@Sendable (Data) -> Void)? { get set }
    var onStateChange: (@Sendable (TerminalTransportState) -> Void)? { get set }

    func connect(cols: Int, rows: Int) async throws
    func sendInput(_ data: Data) async throws
    func resize(cols: Int, rows: Int) async throws
    func suspend() async
    func disconnect() async
}

public enum TerminalTransportState: Equatable, Sendable {
    case connecting
    case connected(reattachID: String?)
    case suspended(reattachID: String?)
    case reconnecting
    case closed(reason: String?)
    case failed(String)

    public var label: String {
        switch self {
        case .connecting: return "连接中..."
        case .connected: return "已连接"
        case .suspended: return "已挂起"
        case .reconnecting: return "重连中..."
        case .closed(let reason): return reason ?? "已断开"
        case .failed(let msg): return "失败: \(msg)"
        }
    }

    public var isActive: Bool {
        switch self {
        case .connected, .connecting, .reconnecting: return true
        default: return false
        }
    }
}

public protocol PanelAdapter: Sendable {
    var panel: PanelConfig { get }

    func authenticate(secrets: PanelSecrets?) async throws -> PanelSecrets?
    func fetchNodes(secrets: PanelSecrets?) async throws -> [ServerNode]
    func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode
    func fetchNodeHistory(node: ServerNode, range: MetricTimeRange, secrets: PanelSecrets?) async throws -> NodeHistorySnapshot?
    func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async

    // Remote capabilities
    func listFiles(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> [RemoteFileItem]
    func readFile(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> Data
    func writeFile(node: ServerNode, path: String, data: Data, secrets: PanelSecrets?) async throws
    func createDirectory(node: ServerNode, path: String, secrets: PanelSecrets?) async throws
    func deletePath(node: ServerNode, path: String, isDirectory: Bool, secrets: PanelSecrets?) async throws
    func movePath(node: ServerNode, from source: String, to destination: String, secrets: PanelSecrets?) async throws

    func fetchProcesses(node: ServerNode, secrets: PanelSecrets?) async throws -> [ProcessInfoItem]
    func killProcess(node: ServerNode, pid: Int, secrets: PanelSecrets?) async throws

    func fetchDockerOverview(node: ServerNode, secrets: PanelSecrets?) async throws -> DockerOverview
    func performDockerAction(node: ServerNode, containerID: String, action: DockerContainerAction, secrets: PanelSecrets?) async throws
    func fetchDockerLogs(node: ServerNode, containerID: String, tail: Int, secrets: PanelSecrets?) async throws -> String

    func fetchVnStat(node: ServerNode, secrets: PanelSecrets?) async throws -> VnStatSummary
    func executeCommand(node: ServerNode, command: String, secrets: PanelSecrets?) async throws -> String

    var supportsServerOrdering: Bool { get }
    func fetchNodeConfig(node: ServerNode, secrets: PanelSecrets?) async throws -> BillingAndPlanConfig
    func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws
    func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws
    func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession
}

// MARK: - Default implementations for optional capabilities

public extension PanelAdapter {
    func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        node
    }

    func fetchNodeHistory(node: ServerNode, range: MetricTimeRange, secrets: PanelSecrets?) async throws -> NodeHistorySnapshot? {
        nil
    }

    func streamRealtimeUpdates(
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
                let nodes = try await fetchNodes(secrets: activeSecrets)
                didAttemptReauth = false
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
                    if !didAttemptReauth && (panel.authMode == .credentials || panel.authMode == .apiKey || panel.authMode == .githubOrEmergency) {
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

    func listFiles(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> [RemoteFileItem] {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持文件管理")
    }

    func readFile(node: ServerNode, path: String, secrets: PanelSecrets?) async throws -> Data {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持读取文件")
    }

    func writeFile(node: ServerNode, path: String, data: Data, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持写入文件")
    }

    func createDirectory(node: ServerNode, path: String, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持创建目录")
    }

    func deletePath(node: ServerNode, path: String, isDirectory: Bool, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持删除文件")
    }

    func movePath(node: ServerNode, from source: String, to destination: String, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持移动/重命名")
    }

    func fetchProcesses(node: ServerNode, secrets: PanelSecrets?) async throws -> [ProcessInfoItem] {
        let cmd = node.osKind == .windows ? RemoteProbes.windowsProcessCommand : RemoteProbes.linuxProcessCommand
        let output = try await executeCommand(node: node, command: cmd, secrets: secrets)
        return node.osKind == .windows
            ? RemoteProbes.parseWindowsProcesses(output)
            : RemoteProbes.parseLinuxProcesses(output)
    }

    func killProcess(node: ServerNode, pid: Int, secrets: PanelSecrets?) async throws {
        let cmd = node.osKind == .windows ? "Stop-Process -Id \(pid) -Force" : "kill -9 \(pid)"
        _ = try await executeCommand(node: node, command: cmd, secrets: secrets)
    }

    func fetchDockerOverview(node: ServerNode, secrets: PanelSecrets?) async throws -> DockerOverview {
        let output = try await executeCommand(node: node, command: RemoteProbes.dockerOverviewCommand, secrets: secrets)
        return RemoteProbes.parseDockerOverview(output)
    }

    func performDockerAction(node: ServerNode, containerID: String, action: DockerContainerAction, secrets: PanelSecrets?) async throws {
        let cmd: String
        switch action {
        case .start: cmd = "docker start \(containerID)"
        case .stop: cmd = "docker stop \(containerID)"
        case .restart: cmd = "docker restart \(containerID)"
        case .remove: cmd = "docker rm -f \(containerID)"
        }
        _ = try await executeCommand(node: node, command: cmd, secrets: secrets)
    }

    func fetchDockerLogs(node: ServerNode, containerID: String, tail: Int, secrets: PanelSecrets?) async throws -> String {
        try await executeCommand(node: node, command: "docker logs --tail \(tail) \(containerID) 2>&1", secrets: secrets)
    }

    func fetchVnStat(node: ServerNode, secrets: PanelSecrets?) async throws -> VnStatSummary {
        let output = try await executeCommand(node: node, command: RemoteProbes.vnStatCommand, secrets: secrets)
        return RemoteProbes.parseVnStat(output, quotaBytes: node.billing.trafficLimitBytes)
    }

    func executeCommand(node: ServerNode, command: String, secrets: PanelSecrets?) async throws -> String {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持远程命令执行")
    }

    var supportsServerOrdering: Bool { false }

    func fetchNodeConfig(node: ServerNode, secrets: PanelSecrets?) async throws -> BillingAndPlanConfig {
        node.billing
    }

    func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持修改远程节点配置")
    }

    func updateNodeOrder(weightsByRemoteID: [String: Int], secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持同步服务器排序")
    }

    func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持远程终端")
    }
}

// MARK: - Global Network Settings & Isolated Cookie Jars

public final class NetworkSettingsStore: @unchecked Sendable {
    public static let shared = NetworkSettingsStore()

    private let lock = NSLock()
    private var _timeoutSeconds: TimeInterval = 30
    private var _customHeaders: [String: String] = [:]

    private init() {}

    public var timeoutSeconds: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return _timeoutSeconds
    }

    public var customHeaders: [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return _customHeaders
    }

    public func update(timeoutSeconds: Int, customHeaders: [String: String]) {
        lock.lock()
        _timeoutSeconds = TimeInterval(min(120, max(5, timeoutSeconds)))
        _customHeaders = customHeaders
        lock.unlock()
    }
}

final class PanelCookieJarRegistry: @unchecked Sendable {
    static let shared = PanelCookieJarRegistry()

    private let lock = NSLock()
    private var jars: [UUID: HTTPCookieStorage] = [:]
    private var cfUserAgents: [UUID: String] = [:]

    private init() {}

    static func isCloudflareCookieName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower == "cf_clearance"
            || lower == "__cf_bm"
            || lower.hasPrefix("cf_chl_")
    }

    func cookieStorage(for panelID: UUID?) -> HTTPCookieStorage {
        guard let panelID else {
            return URLSessionConfiguration.ephemeral.httpCookieStorage ?? HTTPCookieStorage()
        }
        lock.lock()
        defer { lock.unlock() }
        if let existing = jars[panelID] {
            return existing
        }
        let storage = URLSessionConfiguration.ephemeral.httpCookieStorage ?? HTTPCookieStorage()
        jars[panelID] = storage
        return storage
    }

    func storeCloudflareClearance(cookies: [HTTPCookie], userAgent: String?, for panelID: UUID) {
        let storage = cookieStorage(for: panelID)
        for cookie in cookies {
            storage.setCookie(cookie)
        }
        if let ua = userAgent?.trimmingCharacters(in: .whitespacesAndNewlines), !ua.isEmpty {
            lock.lock()
            cfUserAgents[panelID] = ua
            lock.unlock()
        }
    }

    func cloudflareUserAgent(for panelID: UUID?) -> String? {
        guard let panelID else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cfUserAgents[panelID]
    }

    func reset(for panelID: UUID, preservingCloudflare: Bool = false) {
        if preservingCloudflare {
            lock.lock()
            let existing = jars[panelID]
            lock.unlock()
            existing?.cookies?.forEach { cookie in
                if !Self.isCloudflareCookieName(cookie.name) {
                    existing?.deleteCookie(cookie)
                }
            }
            return
        }
        lock.lock()
        let existing = jars.removeValue(forKey: panelID)
        cfUserAgents.removeValue(forKey: panelID)
        lock.unlock()
        existing?.cookies?.forEach { existing?.deleteCookie($0) }
    }
}

func withAsyncTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let clamped = max(1, seconds)
    return try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask {
            try await operation()
        }
        group.addTask {
            let ns = UInt64(clamped * 1_000_000_000)
            try await Task.sleep(nanoseconds: ns)
            throw PanelAdapterError.networkError("请求超时（\(Int(clamped))秒）")
        }
        guard let first = try await group.next() else {
            throw PanelAdapterError.networkError("请求已取消")
        }
        group.cancelAll()
        return first
    }
}

// MARK: - HTTP Client with TLS, Redirect, Cookie Isolation & WebSocket Support

final class PanelHTTPClient: NSObject, URLSessionDelegate, URLSessionTaskDelegate, URLSessionWebSocketDelegate, @unchecked Sendable {
    let allowInsecureTLS: Bool
    let panelID: UUID?
    private let explicitTimeoutSeconds: TimeInterval?
    private let panelCustomHeaders: [String: String]
    private let cookieStorage: HTTPCookieStorage

    private let stateLock = NSLock()
    private var cachedSession: URLSession?
    private var cachedSessionTimeout: TimeInterval = 0
    private var wsOpenContinuations: [Int: CheckedContinuation<Void, Error>] = [:]
    private var wsOpenedTaskIDs: Set<Int> = []
    private var wsEarlyFailures: [Int: Error] = [:]

    init(
        allowInsecureTLS: Bool = false,
        panelID: UUID? = nil,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) {
        self.allowInsecureTLS = allowInsecureTLS
        self.panelID = panelID
        self.explicitTimeoutSeconds = timeoutSeconds.map { TimeInterval(min(120, max(5, $0))) }
        self.panelCustomHeaders = customHeaders
        self.cookieStorage = PanelCookieJarRegistry.shared.cookieStorage(for: panelID)
    }

    deinit {
        stateLock.lock()
        let oldSession = cachedSession
        cachedSession = nil
        stateLock.unlock()
        oldSession?.finishTasksAndInvalidate()
    }

    var effectiveTimeout: TimeInterval {
        explicitTimeoutSeconds ?? NetworkSettingsStore.shared.timeoutSeconds
    }

    private func currentSession() -> URLSession {
        let timeout = effectiveTimeout
        stateLock.lock()
        if let existing = cachedSession, abs(cachedSessionTimeout - timeout) < 0.1 {
            stateLock.unlock()
            return existing
        }
        let previous = cachedSession
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 2, 30)
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 12
        config.allowsCellularAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.httpCookieStorage = cookieStorage
        let next = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        cachedSession = next
        cachedSessionTimeout = timeout
        stateLock.unlock()
        previous?.finishTasksAndInvalidate()
        return next
    }

    // MARK: - URLSession Delegates (TLS, Redirect, WebSocket Handshake)

    private func handleServerTrustChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInsecureTLS,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleServerTrustChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleServerTrustChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let original = task.originalRequest {
            let sameHost = original.url?.host?.lowercased() == request.url?.host?.lowercased()
            let origHeaders = original.allHTTPHeaderFields ?? [:]
            for (k, v) in origHeaders {
                let lower = k.lowercased()
                if (lower == "authorization" || lower == "cookie") && !sameHost {
                    continue
                }
                if redirected.allHTTPHeaderFields?.keys.contains(where: { $0.caseInsensitiveCompare(k) == .orderedSame }) != true {
                    redirected.setValue(v, forHTTPHeaderField: k)
                }
            }
            let code = response.statusCode
            let origMethod = original.httpMethod?.uppercased() ?? "GET"
            if code == 307 || code == 308 || ((code == 301 || code == 302) && sameHost && origMethod != "GET" && origMethod != "HEAD") {
                redirected.httpMethod = origMethod
                if redirected.httpBody == nil {
                    redirected.httpBody = original.httpBody
                }
            }
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        let tid = webSocketTask.taskIdentifier
        stateLock.lock()
        wsOpenedTaskIDs.insert(tid)
        let cont = wsOpenContinuations.removeValue(forKey: tid)
        stateLock.unlock()
        cont?.resume(returning: ())
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        let tid = webSocketTask.taskIdentifier
        let reasonText = reason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        let err = PanelAdapterError.networkError(
            reasonText.isEmpty ? "WebSocket 连接关闭 (\(closeCode.rawValue))" : "WebSocket 关闭 (\(closeCode.rawValue)): \(reasonText)"
        )
        stateLock.lock()
        wsOpenedTaskIDs.remove(tid)
        let cont = wsOpenContinuations.removeValue(forKey: tid)
        if cont == nil {
            wsEarlyFailures[tid] = err
        }
        stateLock.unlock()
        cont?.resume(throwing: err)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        guard let error else { return }
        let tid = task.taskIdentifier
        let mappedError: Error
        if let http = task.response as? HTTPURLResponse {
            if Self.isCloudflareChallenge(response: http, data: nil) {
                let pageURL = Self.cloudflareChallengePageURL(from: http.url ?? task.originalRequest?.url)
                mappedError = PanelAdapterError.cloudflareChallenge(
                    url: pageURL,
                    message: "触发 Cloudflare 防护盾，需要手动点击验证"
                )
            } else if http.statusCode == 401 || http.statusCode == 403 {
                mappedError = PanelAdapterError.sessionExpired("HTTP \(http.statusCode)")
            } else {
                mappedError = PanelAdapterError.networkError(error.localizedDescription)
            }
        } else {
            mappedError = PanelAdapterError.networkError(error.localizedDescription)
        }
        stateLock.lock()
        wsOpenedTaskIDs.remove(tid)
        let cont = wsOpenContinuations.removeValue(forKey: tid)
        if cont == nil {
            wsEarlyFailures[tid] = mappedError
        }
        stateLock.unlock()
        cont?.resume(throwing: mappedError)
    }

    // MARK: - Request Construction

    func buildURLRequest(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:],
        timeout: TimeInterval? = nil,
        isWebSocket: Bool = false
    ) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = timeout ?? effectiveTimeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.assumesHTTP3Capable = false

        func removeHeader(_ key: String) {
            if let existingKey = req.allHTTPHeaderFields?.keys.first(where: { $0.caseInsensitiveCompare(key) == .orderedSame }) {
                req.setValue(nil, forHTTPHeaderField: existingKey)
            }
        }

        func setHeader(_ key: String, _ value: String) {
            removeHeader(key)
            req.setValue(value, forHTTPHeaderField: key)
        }

        let effectiveUA = PanelCookieJarRegistry.shared.cloudflareUserAgent(for: panelID)
            ?? (secrets?.cfUserAgent?.isEmpty == false ? secrets?.cfUserAgent : nil)
            ?? "ServerMonito-iOS/1.2.13"
        setHeader("User-Agent", effectiveUA)
        if !isWebSocket {
            setHeader("Accept", "application/json, */*")
            if body != nil {
                setHeader("Content-Type", "application/json")
            }
        } else if let origin = Self.deriveOriginHeader(from: url) {
            setHeader("Origin", origin)
        }

        if let apiKey = secrets?.apiKey, !apiKey.isEmpty {
            setHeader("Authorization", "Bearer \(apiKey)")
        }

        var mergedCookies: [String: String] = [:]
        if let cfCookies = secrets?.cfCookies, !cfCookies.isEmpty {
            for part in cfCookies.components(separatedBy: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
                let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { mergedCookies[k] = v }
            }
        }
        let cookieLookupURL = Self.httpCookieLookupURL(from: url)
        for cookie in cookieStorage.cookies(for: cookieLookupURL) ?? [] {
            mergedCookies[cookie.name] = cookie.value
        }
        if let sessionCookie = secrets?.sessionCookie, !sessionCookie.isEmpty {
            for part in sessionCookie.components(separatedBy: ";") {
                let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                if let eq = trimmed.firstIndex(of: "=") {
                    let k = String(trimmed[..<eq]).trimmingCharacters(in: .whitespaces)
                    let v = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    if !k.isEmpty { mergedCookies[k] = v }
                } else {
                    mergedCookies["session_token"] = trimmed
                }
            }
        }
        for (k, v) in extraCookies where !v.isEmpty {
            mergedCookies[k] = v
        }
        if !mergedCookies.isEmpty {
            let cookieHeader = mergedCookies
                .sorted { $0.key < $1.key }
                .map { "\($0.key)=\($0.value)" }
                .joined(separator: "; ")
            setHeader("Cookie", cookieHeader)
        }

        // Apply global custom headers -> per-panel custom headers -> per-request headers
        for (k, v) in NetworkSettingsStore.shared.customHeaders where !k.isEmpty {
            setHeader(k, v)
        }
        for (k, v) in panelCustomHeaders where !k.isEmpty {
            setHeader(k, v)
        }
        for (k, v) in headers where !k.isEmpty {
            if v.isEmpty {
                removeHeader(k)
            } else {
                setHeader(k, v)
            }
        }

        return req
    }

    static func httpCookieLookupURL(from url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "ws" || scheme == "wss" else {
            return url
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = (scheme == "wss") ? "https" : "http"
        return components?.url ?? url
    }

    private static func deriveOriginHeader(from url: URL) -> String? {
        guard let host = url.host, !host.isEmpty else { return nil }
        let scheme: String
        switch url.scheme?.lowercased() {
        case "wss", "https": scheme = "https"
        case "ws", "http": scheme = "http"
        default: scheme = "https"
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    func cookieValue(named name: String, for url: URL) -> String? {
        cookieStorage.cookies(for: url)?
            .first(where: { $0.name == name })?
            .value
    }

    func extractCookie(named name: String, from response: HTTPURLResponse, for url: URL) -> String? {
        if let headerFields = response.allHeaderFields as? [String: String] {
            let parsed = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: response.url ?? url)
            if let match = parsed.first(where: { $0.name == name }), !match.value.isEmpty {
                return match.value
            }
        }
        return cookieValue(named: name, for: url)
    }

    // MARK: - HTTP & WebSocket Execution

    func request(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:],
        timeout: TimeInterval? = nil
    ) async throws -> (Data, HTTPURLResponse) {
        let effective = timeout ?? effectiveTimeout
        let req = buildURLRequest(
            url: url,
            method: method,
            headers: headers,
            body: body,
            secrets: secrets,
            extraCookies: extraCookies,
            timeout: effective,
            isWebSocket: false
        )
        let session = currentSession()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await withAsyncTimeout(seconds: effective + 2) {
                try await session.data(for: req)
            }
        } catch let err as PanelAdapterError {
            throw err
        } catch {
            throw PanelAdapterError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw PanelAdapterError.networkError("无效的 HTTP 响应")
        }
        if let headerFields = http.allHeaderFields as? [String: String], let respURL = http.url ?? req.url {
            let parsedCookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: respURL)
            for cookie in parsedCookies {
                cookieStorage.setCookie(cookie)
            }
        }
        if Self.isCloudflareChallenge(response: http, data: data) {
            let pageURL = Self.cloudflareChallengePageURL(from: http.url ?? req.url ?? url)
            throw PanelAdapterError.cloudflareChallenge(
                url: pageURL,
                message: "触发 Cloudflare 防护盾，需要手动点击验证"
            )
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw PanelAdapterError.sessionExpired(msg)
        }
        if http.statusCode >= 400 {
            let msg = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw PanelAdapterError.serverError("HTTP \(http.statusCode): \(msg)")
        }
        return (data, http)
    }

    static func isCloudflareChallenge(response: HTTPURLResponse, data: Data?) -> Bool {
        if let mitigated = response.value(forHTTPHeaderField: "cf-mitigated"),
           mitigated.lowercased().contains("challenge") {
            return true
        }
        guard response.statusCode == 403 || response.statusCode == 503 || response.statusCode == 429 else {
            return false
        }
        guard let data, !data.isEmpty,
              let body = String(data: data.prefix(16_384), encoding: .utf8) else {
            return false
        }
        let lower = body.lowercased()
        if lower.contains("/cdn-cgi/challenge-platform/")
            || lower.contains("window._cf_chl_opt")
            || lower.contains("cf-turnstile")
            || lower.contains("challenges.cloudflare.com")
            || lower.contains("attention required! | cloudflare")
            || lower.contains("checking your browser before accessing") {
            return true
        }
        if lower.contains("just a moment...")
            && (lower.contains("cloudflare") || lower.contains("cf-browser-verification") || lower.contains("ray id")) {
            return true
        }
        return false
    }

    static func cloudflareChallengePageURL(from requestURL: URL?) -> URL {
        guard let requestURL, let host = requestURL.host, !host.isEmpty else {
            return URL(string: "https://cloudflare.com")!
        }
        let scheme: String
        switch requestURL.scheme?.lowercased() {
        case "ws", "http": scheme = "http"
        default: scheme = "https"
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = requestURL.port
        components.path = "/"
        return components.url ?? requestURL
    }

    func webSocketTask(
        url: URL,
        headers: [String: String] = [:],
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:]
    ) -> URLSessionWebSocketTask {
        let req = buildURLRequest(
            url: url,
            method: "GET",
            headers: headers,
            body: nil,
            secrets: secrets,
            extraCookies: extraCookies,
            timeout: effectiveTimeout,
            isWebSocket: true
        )
        return currentSession().webSocketTask(with: req)
    }

    func openWebSocketTask(
        url: URL,
        headers: [String: String] = [:],
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:],
        timeout: TimeInterval? = nil
    ) async throws -> URLSessionWebSocketTask {
        let task = webSocketTask(url: url, headers: headers, secrets: secrets, extraCookies: extraCookies)
        let tid = task.taskIdentifier
        let connectTimeout = timeout ?? effectiveTimeout

        do {
            try await withAsyncTimeout(seconds: connectTimeout) {
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        self.stateLock.lock()
                        if Task.isCancelled {
                            self.stateLock.unlock()
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        if self.wsOpenedTaskIDs.contains(tid) {
                            self.stateLock.unlock()
                            continuation.resume(returning: ())
                            return
                        }
                        if let earlyErr = self.wsEarlyFailures.removeValue(forKey: tid) {
                            self.stateLock.unlock()
                            continuation.resume(throwing: earlyErr)
                            return
                        }
                        self.wsOpenContinuations[tid] = continuation
                        self.stateLock.unlock()
                        task.resume()
                    }
                } onCancel: {
                    self.stateLock.lock()
                    let cont = self.wsOpenContinuations.removeValue(forKey: tid)
                    self.stateLock.unlock()
                    task.cancel(with: .goingAway, reason: nil)
                    cont?.resume(throwing: CancellationError())
                }
            }
            return task
        } catch {
            stateLock.lock()
            wsOpenContinuations.removeValue(forKey: tid)
            wsEarlyFailures.removeValue(forKey: tid)
            wsOpenedTaskIDs.remove(tid)
            stateLock.unlock()
            task.cancel(with: .goingAway, reason: nil)
            throw error
        }
    }
}

public enum PanelAdapterFactory {
    public static func makeAdapter(
        for panel: PanelConfig,
        timeoutSeconds: TimeInterval? = nil,
        customHeaders: [String: String] = [:]
    ) -> PanelAdapter {
        switch panel.type {
        case .komari: return KomariAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .nezhaV1: return NezhaAdapter(panel: panel, isV1: true, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .nezhaV0: return NezhaAdapter(panel: panel, isV1: false, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .nodeGet: return NodeGetAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .dstatus: return DStatusAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .beszel: return BeszelAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .bandwagon: return BandwagonAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .cfMonitor: return CFMonitorAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .jijian: return JijianAdapter(panel: panel, timeoutSeconds: timeoutSeconds, customHeaders: customHeaders)
        case .ssh: return SSHPanelAdapter(panel: panel)
        case .demo: return DemoAdapter(panel: panel)
        }
    }
}
