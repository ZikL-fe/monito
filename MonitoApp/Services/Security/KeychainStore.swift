import Foundation
import Security

public actor KeychainStore {
    public static let shared = KeychainStore()

    private let service = "com.monito.app.credentials"

    public func saveSecrets(_ secrets: PanelSecrets, for panelID: UUID) throws {
        let data = try JSONEncoder().encode(secrets)
        try saveData(data, account: "panel.\(panelID.uuidString)")
    }

    public func loadSecrets(for panelID: UUID) -> PanelSecrets? {
        guard let data = loadData(account: "panel.\(panelID.uuidString)") else { return nil }
        return try? JSONDecoder().decode(PanelSecrets.self, from: data)
    }

    public func deleteSecrets(for panelID: UUID) {
        deleteData(account: "panel.\(panelID.uuidString)")
    }

    public func saveWebDAVPassword(_ password: String, for targetID: UUID) throws {
        guard let data = password.data(using: .utf8) else { return }
        try saveData(data, account: "webdav.\(targetID.uuidString)")
    }

    public func loadWebDAVPassword(for targetID: UUID) -> String? {
        guard let data = loadData(account: "webdav.\(targetID.uuidString)") else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func deleteWebDAVPassword(for targetID: UUID) {
        deleteData(account: "webdav.\(targetID.uuidString)")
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
