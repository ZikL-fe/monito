import Foundation

public enum PanelAdapterError: LocalizedError, Sendable {
    case invalidURL
    case authenticationRequired(String)
    case sessionExpired(String)
    case unsupportedOperation(String)
    case networkError(String)
    case serverError(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "面板地址无效"
        case .authenticationRequired(let msg): return "需要认证: \(msg)"
        case .sessionExpired(let msg): return "登录凭证已过期: \(msg)"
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

    func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws
    func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession
}

// MARK: - Default implementations for optional capabilities

public extension PanelAdapter {
    func fetchNodeDetail(node: ServerNode, secrets: PanelSecrets?) async throws -> ServerNode {
        node
    }

    func streamRealtimeUpdates(
        secrets: PanelSecrets?,
        onUpdate: @escaping @Sendable ([ServerNode]) -> Void,
        onStateChange: @escaping @Sendable (ConnectionState) -> Void
    ) async {
        onStateChange(.connecting)
        while !Task.isCancelled {
            do {
                let nodes = try await fetchNodes(secrets: secrets)
                onStateChange(.connected)
                onUpdate(nodes)
                try await Task.sleep(nanoseconds: 5_000_000_000)
            } catch let err as PanelAdapterError {
                switch err {
                case .sessionExpired(let msg), .authenticationRequired(let msg):
                    onStateChange(.expired(msg))
                    return
                default:
                    onStateChange(.reconnecting)
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                }
            } catch {
                if Task.isCancelled { return }
                onStateChange(.reconnecting)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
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

    func updateNodeConfig(node: ServerNode, billing: BillingAndPlanConfig, secrets: PanelSecrets?) async throws {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持修改远程节点配置")
    }

    func createTerminalSession(node: ServerNode, reattachID: String?, secrets: PanelSecrets?) async throws -> TerminalTransportSession {
        throw PanelAdapterError.unsupportedOperation("\(panel.type.displayName) 暂不支持远程终端")
    }
}

// MARK: - HTTP Client with TLS & Auth Support

final class PanelHTTPClient: NSObject, URLSessionDelegate, @unchecked Sendable {
    let allowInsecureTLS: Bool
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    init(allowInsecureTLS: Bool = false) {
        self.allowInsecureTLS = allowInsecureTLS
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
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

    func request(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:]
    ) async throws -> (Data, HTTPURLResponse) {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = body
        if body != nil && headers["Content-Type"] == nil {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        req.setValue("Monito-iOS/1.2.4", forHTTPHeaderField: "User-Agent")

        if let apiKey = secrets?.apiKey, !apiKey.isEmpty, headers["Authorization"] == nil {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }

        var cookieParts: [String] = []
        if let sessionCookie = secrets?.sessionCookie, !sessionCookie.isEmpty {
            if sessionCookie.contains("=") {
                cookieParts.append(sessionCookie)
            } else {
                cookieParts.append("session_token=\(sessionCookie)")
            }
        }
        for (k, v) in extraCookies where !v.isEmpty {
            cookieParts.append("\(k)=\(v)")
        }
        if !cookieParts.isEmpty {
            req.setValue(cookieParts.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }

        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw PanelAdapterError.networkError(error.localizedDescription)
        }
        guard let http = response as? HTTPURLResponse else {
            throw PanelAdapterError.networkError("无效的 HTTP 响应")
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

    func webSocketTask(
        url: URL,
        headers: [String: String] = [:],
        secrets: PanelSecrets? = nil,
        extraCookies: [String: String] = [:]
    ) -> URLSessionWebSocketTask {
        var req = URLRequest(url: url)
        req.setValue("Monito-iOS/1.2.4", forHTTPHeaderField: "User-Agent")
        if let apiKey = secrets?.apiKey, !apiKey.isEmpty, headers["Authorization"] == nil {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var cookieParts: [String] = []
        if let sessionCookie = secrets?.sessionCookie, !sessionCookie.isEmpty {
            cookieParts.append(sessionCookie.contains("=") ? sessionCookie : "session_token=\(sessionCookie)")
        }
        for (k, v) in extraCookies where !v.isEmpty {
            cookieParts.append("\(k)=\(v)")
        }
        if !cookieParts.isEmpty {
            req.setValue(cookieParts.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return session.webSocketTask(with: req)
    }
}

public enum PanelAdapterFactory {
    public static func makeAdapter(for panel: PanelConfig) -> PanelAdapter {
        switch panel.type {
        case .komari: return KomariAdapter(panel: panel)
        case .nezhaV1: return NezhaAdapter(panel: panel, isV1: true)
        case .nezhaV0: return NezhaAdapter(panel: panel, isV1: false)
        case .nodeGet: return NodeGetAdapter(panel: panel)
        case .dstatus: return DStatusAdapter(panel: panel)
        case .beszel: return BeszelAdapter(panel: panel)
        case .bandwagon: return BandwagonAdapter(panel: panel)
        case .cfMonitor: return CFMonitorAdapter(panel: panel)
        case .jijian: return JijianAdapter(panel: panel)
        case .ssh: return SSHPanelAdapter(panel: panel)
        case .demo: return DemoAdapter(panel: panel)
        }
    }
}
