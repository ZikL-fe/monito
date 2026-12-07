import Foundation
import Security

public actor KeychainStore {
    public static let shared = KeychainStore()

    private let service = "com.zikl.servermonito.app.credentials"
    private var secretsCache: [UUID: PanelSecrets?] = [:]
    private var webdavPasswordCache: [UUID: String?] = [:]

    public func saveSecrets(_ secrets: PanelSecrets, for panelID: UUID) throws {
        let data = try JSONEncoder().encode(secrets)
        try saveData(data, account: "panel.\(panelID.uuidString)")
        secretsCache[panelID] = .some(secrets)
    }

    public func loadSecrets(for panelID: UUID) -> PanelSecrets? {
        if let cached = secretsCache[panelID] {
            return cached
        }
        guard let data = loadData(account: "panel.\(panelID.uuidString)") else {
            secretsCache[panelID] = .some(nil)
            return nil
        }
        let decoded = try? JSONDecoder().decode(PanelSecrets.self, from: data)
        secretsCache[panelID] = .some(decoded)
        return decoded
    }

    public func deleteSecrets(for panelID: UUID) {
        deleteData(account: "panel.\(panelID.uuidString)")
        secretsCache[panelID] = .some(nil)
    }

    public func saveWebDAVPassword(_ password: String, for targetID: UUID) throws {
        guard let data = password.data(using: .utf8) else { return }
        try saveData(data, account: "webdav.\(targetID.uuidString)")
        webdavPasswordCache[targetID] = .some(password)
    }

    public func loadWebDAVPassword(for targetID: UUID) -> String? {
        if let cached = webdavPasswordCache[targetID] {
            return cached
        }
        guard let data = loadData(account: "webdav.\(targetID.uuidString)") else {
            webdavPasswordCache[targetID] = .some(nil)
            return nil
        }
        let decoded = String(data: data, encoding: .utf8)
        webdavPasswordCache[targetID] = .some(decoded)
        return decoded
    }

    public func deleteWebDAVPassword(for targetID: UUID) {
        deleteData(account: "webdav.\(targetID.uuidString)")
        webdavPasswordCache[targetID] = .some(nil)
    }

    // MARK: - Raw Keychain Operations

    private func saveData(_ data: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)

        var insertQuery = query
        insertQuery[kSecValueData as String] = data
        insertQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let status = SecItemAdd(insertQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    private func loadData(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteData(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
