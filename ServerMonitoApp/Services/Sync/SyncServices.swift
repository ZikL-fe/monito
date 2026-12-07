import Foundation

public enum SyncServiceError: LocalizedError, Sendable {
    case invalidEndpoint
    case iCloudUnavailable
    case networkError(String)
    case decodingError

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "WebDAV 地址或路径无效"
        case .iCloudUnavailable: return "当前设备或无签名包无法访问 iCloud 容器（请使用 WebDAV 同步）"
        case .networkError(let msg): return "同步失败: \(msg)"
        case .decodingError: return "远端同步文件格式无效"
        }
    }
}

public actor WebDAVSyncService {
    public static let shared = WebDAVSyncService()

    public func upload(payload: SyncSnapshotPayload, to target: WebDAVSyncTarget, password: String) async throws {
        guard let url = buildTargetURL(target) else {
            throw SyncServiceError.invalidEndpoint
        }
        let data = try JSONEncoder.prettyISO8601.encode(payload)
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        applyBasicAuth(&req, username: target.username, password: password)

        let (respData, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = String(data: respData, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw SyncServiceError.networkError(msg)
        }
    }

    public func download(from target: WebDAVSyncTarget, password: String) async throws -> SyncSnapshotPayload {
        guard let url = buildTargetURL(target) else {
            throw SyncServiceError.invalidEndpoint
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        applyBasicAuth(&req, username: target.username, password: password)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw SyncServiceError.networkError("HTTP \(http.statusCode)")
        }
        guard let decoded = try? JSONDecoder.iso8601.decode(SyncSnapshotPayload.self, from: data) else {
            throw SyncServiceError.decodingError
        }
        return decoded
    }

    private func buildTargetURL(_ target: WebDAVSyncTarget) -> URL? {
        var base = target.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        var path = target.remotePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if path.isEmpty { path = "/servermonito-sync.json" }
        if !path.hasPrefix("/") { path = "/" + path }
        return URL(string: base + path)
    }

    private func applyBasicAuth(_ req: inout URLRequest, username: String, password: String) {
        let token = Data("\(username):\(password)".utf8).base64EncodedString()
        req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
    }
}

public actor iCloudSyncService {
    public static let shared = iCloudSyncService()
    private let kvsKey = "servermonito.icloud.snapshot.v1"

    public func isAvailable() -> Bool {
        FileManager.default.ubiquityIdentityToken != nil
    }

    public func upload(payload: SyncSnapshotPayload) throws {
        guard isAvailable() else { throw SyncServiceError.iCloudUnavailable }
        let data = try JSONEncoder.prettyISO8601.encode(payload)
        let store = NSUbiquitousKeyValueStore.default
        store.set(data, forKey: kvsKey)
        store.synchronize()
    }

    public func download() throws -> SyncSnapshotPayload {
        guard isAvailable() else { throw SyncServiceError.iCloudUnavailable }
        let store = NSUbiquitousKeyValueStore.default
        store.synchronize()
        guard let data = store.data(forKey: kvsKey),
              let decoded = try? JSONDecoder.iso8601.decode(SyncSnapshotPayload.self, from: data) else {
            throw SyncServiceError.decodingError
        }
        return decoded
    }
}

extension JSONEncoder {
    static var prettyISO8601: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }
}

extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
