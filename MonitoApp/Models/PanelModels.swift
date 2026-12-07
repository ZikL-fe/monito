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
    case expired(String)
    case failed(String)

    public var badgeText: String {
        switch self {
        case .idle: return "未连接"
        case .connecting: return "连接中"
        case .connected: return "实时在线"
        case .reconnecting: return "重连中"
        case .expired: return "会话已过期"
        case .failed: return "连接失败"
        }
    }

    public var isExpiredOrFailed: Bool {
        switch self {
        case .expired, .failed: return true
        default: return false
        }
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
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var normalizedBaseURL: String {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if !trimmed.isEmpty && !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        return trimmed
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

    public init(
        password: String? = nil,
        apiKey: String? = nil,
        sessionCookie: String? = nil,
        privateKeyPEM: String? = nil,
        privateKeyPassphrase: String? = nil,
        twoFactorSecret: String? = nil
    ) {
        self.password = password
        self.apiKey = apiKey
        self.sessionCookie = sessionCookie
        self.privateKeyPEM = privateKeyPEM
        self.privateKeyPassphrase = privateKeyPassphrase
        self.twoFactorSecret = twoFactorSecret
    }
}
