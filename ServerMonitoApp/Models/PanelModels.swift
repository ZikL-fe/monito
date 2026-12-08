import Foundation

public enum AuthMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case guest
    case credentials
    case apiKey
    case privateKey
    case githubOrEmergency

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .guest: return "公开访客"
        case .credentials: return "账号密码"
        case .apiKey: return "API Token / Key"
        case .privateKey: return "SSH 私钥"
        case .githubOrEmergency: return "GitHub / 应急密码"
        }
    }
}

public enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case reconnecting
    case cloudflareChallenge(URL, String)
    case expired(String)
    case failed(String)

    public var badgeText: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "实时在线"
        case .reconnecting: return "重连中"
        case .cloudflareChallenge: return "需要过盾验证"
        case .expired: return "会话已过期"
        case .failed: return "连接失败"
        }
    }

    public var isExpiredOrFailed: Bool {
        switch self {
        case .cloudflareChallenge, .expired, .failed: return true
        default: return false
        }
    }

    public var isCloudflareChallenge: Bool {
        if case .cloudflareChallenge = self { return true }
        return false
    }
}

public struct SSHHostMetadata: Codable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var username: String
    public var usePrivateKey: Bool
    public var trustedFingerprintSHA256: String?
    public var osKind: NodeOSKind
    public var expiredAt: Date?
    public var autoRenewal: Bool
    public var renewalCycleDays: Int
    public var monthlyTrafficQuotaBytes: Int64
    public var region: String
    public var group: String
    public var tags: [String]
    public var price: Double
    public var currency: String

    public init(
        host: String = "",
        port: Int = 22,
        username: String = "root",
        usePrivateKey: Bool = false,
        trustedFingerprintSHA256: String? = nil,
        osKind: NodeOSKind = .linux,
        expiredAt: Date? = nil,
        autoRenewal: Bool = false,
        renewalCycleDays: Int = 30,
        monthlyTrafficQuotaBytes: Int64 = 0,
        region: String = "US",
        group: String = "SSH",
        tags: [String] = [],
        price: Double = 0,
        currency: String = "USD"
    ) {
        self.host = host
        self.port = port
        self.username = username
        self.usePrivateKey = usePrivateKey
        self.trustedFingerprintSHA256 = trustedFingerprintSHA256
        self.osKind = osKind
        self.expiredAt = expiredAt
        self.autoRenewal = autoRenewal
        self.renewalCycleDays = renewalCycleDays
        self.monthlyTrafficQuotaBytes = monthlyTrafficQuotaBytes
        self.region = region
        self.group = group
        self.tags = tags
        self.price = price
        self.currency = currency
    }
}

public struct PanelConfig: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var type: PanelType
    public var baseURL: String
    public var authMode: AuthMode
    public var username: String
    public var veid: String // For BandwagonHost KiwiVM
    public var tempShareToken: String
    public var allowInsecureTLS: Bool
    public var isEnabled: Bool
    public var sshMetadata: SSHHostMetadata?
    public var customHeaders: [CustomHTTPHeader]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        type: PanelType,
        baseURL: String = "",
        authMode: AuthMode = .guest,
        username: String = "",
        veid: String = "",
        tempShareToken: String = "",
        allowInsecureTLS: Bool = false,
        isEnabled: Bool = true,
        sshMetadata: SSHHostMetadata? = nil,
        customHeaders: [CustomHTTPHeader] = [],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.baseURL = baseURL
        self.authMode = authMode
        self.username = username
        self.veid = veid
        self.tempShareToken = tempShareToken
        self.allowInsecureTLS = allowInsecureTLS
        self.isEnabled = isEnabled
        self.sshMetadata = sshMetadata
        self.customHeaders = customHeaders
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case type
        case baseURL
        case authMode
        case username
        case veid
        case tempShareToken
        case allowInsecureTLS
        case isEnabled
        case sshMetadata
        case customHeaders
        case createdAt
        case updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try c.decode(PanelType.self, forKey: .type)
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        authMode = try c.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .guest
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        veid = try c.decodeIfPresent(String.self, forKey: .veid) ?? ""
        tempShareToken = try c.decodeIfPresent(String.self, forKey: .tempShareToken) ?? ""
        allowInsecureTLS = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureTLS) ?? false
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        sshMetadata = try c.decodeIfPresent(SSHHostMetadata.self, forKey: .sshMetadata)
        customHeaders = try c.decodeIfPresent([CustomHTTPHeader].self, forKey: .customHeaders) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public var customHeaderDictionary: [String: String] {
        var result: [String: String] = [:]
        for header in customHeaders where header.isEnabled {
            let trimmedKey = header.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedValue = header.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                result[trimmedKey] = trimmedValue
            }
        }
        return result
    }

    public var hasExplicitScheme: Bool {
        let lower = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("http://")
            || lower.hasPrefix("https://")
            || lower.hasPrefix("ws://")
            || lower.hasPrefix("wss://")
    }

    public var normalizedBaseURL: String {
        Self.normalizeBaseURL(baseURL)
    }

    public static func normalizeBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        if let hashIdx = trimmed.firstIndex(of: "#") {
            trimmed = String(trimmed[..<hashIdx])
        }
        if let queryIdx = trimmed.firstIndex(of: "?") {
            trimmed = String(trimmed[..<queryIdx])
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        guard !trimmed.isEmpty else { return "" }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") {
            trimmed = "http://" + trimmed.dropFirst("http://".count)
        } else if lower.hasPrefix("https://") {
            trimmed = "https://" + trimmed.dropFirst("https://".count)
        } else if lower.hasPrefix("ws://") {
            trimmed = "http://" + trimmed.dropFirst("ws://".count)
        } else if lower.hasPrefix("wss://") {
            trimmed = "https://" + trimmed.dropFirst("wss://".count)
        } else {
            let scheme = shouldDefaultToHTTP(trimmed) ? "http://" : "https://"
            trimmed = scheme + trimmed
        }

        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    private static func shouldDefaultToHTTP(_ hostAndMaybePort: String) -> Bool {
        let hostPart = hostAndMaybePort.split(separator: "/", maxSplits: 1).first.map(String.init) ?? hostAndMaybePort
        if hostPart.hasPrefix("[") {
            return true
        }
        let pieces = hostPart.split(separator: ":", maxSplits: 1).map(String.init)
        let host = pieces.first?.lowercased() ?? ""
        let port = pieces.count > 1 ? Int(pieces[1]) : nil

        if host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" {
            return true
        }
        if let port, port != 443 {
            // Bare IP literal + custom port (e.g. 192.168.1.10:25774 or 1.2.3.4:8080) defaults to http://
            if isIPv4Address(host) || port == 80 {
                return true
            }
        }
        if isIPv4Address(host) {
            return true
        }
        return false
    }

    private static func isIPv4Address(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        guard octets.count == 4 else { return false }
        return octets.allSatisfy { part in
            guard let n = Int(part), n >= 0, n <= 255 else { return false }
            return !part.isEmpty
        }
    }

    public var websocketBaseURL: String {
        let http = normalizedBaseURL
        if http.hasPrefix("https://") {
            return "wss://" + http.dropFirst("https://".count)
        } else if http.hasPrefix("http://") {
            return "ws://" + http.dropFirst("http://".count)
        }
        return http
    }
}

public struct PanelSecrets: Codable, Sendable {
    public var password: String?
    public var apiKey: String?
    public var sessionCookie: String?
    public var privateKeyPEM: String?
    public var privateKeyPassphrase: String?
    public var twoFactorSecret: String?
    public var cfCookies: String?
    public var cfUserAgent: String?

    public init(
        password: String? = nil,
        apiKey: String? = nil,
        sessionCookie: String? = nil,
        privateKeyPEM: String? = nil,
        privateKeyPassphrase: String? = nil,
        twoFactorSecret: String? = nil,
        cfCookies: String? = nil,
        cfUserAgent: String? = nil
    ) {
        self.password = password
        self.apiKey = apiKey
        self.sessionCookie = sessionCookie
        self.privateKeyPEM = privateKeyPEM
        self.privateKeyPassphrase = privateKeyPassphrase
        self.twoFactorSecret = twoFactorSecret
        self.cfCookies = cfCookies
        self.cfUserAgent = cfUserAgent
    }

    public var cloudflareOnly: PanelSecrets? {
        guard (cfCookies?.isEmpty == false) || (cfUserAgent?.isEmpty == false) else { return nil }
        return PanelSecrets(cfCookies: cfCookies, cfUserAgent: cfUserAgent)
    }
}
