import Foundation
import Citadel
import Crypto
import NIO
import NIOFoundationCompat
import NIOSSH

public struct UntrustedHostKeyError: LocalizedError, Sendable {
    public let host: String
    public let port: Int

    public var errorDescription: String? {
        "未信任的 SSH 主机密钥 (\(host):\(port))"
    }
}

public struct SSHHostKeyChallenge: Identifiable, Sendable {
    public let id = UUID()
    public let panelID: UUID
    public let host: String
    public let port: Int
    public let newFingerprintSHA256: String
    public let previousFingerprintSHA256: String?
    public let isChangedKey: Bool
}

public final class HostKeyTrustCoordinator: @unchecked Sendable {
    public static let shared = HostKeyTrustCoordinator()

    private let lock = NSLock()
    private var trustedByKey: [String: String] = [:]
    private var pendingContinuations: [UUID: CheckedContinuation<Bool, Never>] = [:]
    public var onChallenge: (@MainActor @Sendable (SSHHostKeyChallenge) -> Void)?

    public func registerTrustedFingerprint(_ fp: String?, for panelID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if let fp, !fp.isEmpty {
            trustedByKey[panelID.uuidString] = fp
        }
    }

    public func trustedFingerprint(for panelID: UUID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return trustedByKey[panelID.uuidString]
    }

    public func resolveChallenge(id: UUID, accepted: Bool, panelID: UUID, fingerprint: String) {
        lock.lock()
        if accepted {
            trustedByKey[panelID.uuidString] = fingerprint
        }
        let cont = pendingContinuations.removeValue(forKey: id)
        lock.unlock()
        cont?.resume(returning: accepted)
    }

    private func getTrusted(for key: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return trustedByKey[key]
    }

    private func setTrusted(_ fp: String, for key: String) {
        lock.lock()
        defer { lock.unlock() }
        trustedByKey[key] = fp
    }

    private func storeContinuation(_ cont: CheckedContinuation<Bool, Never>, id: UUID) {
        lock.lock()
        defer { lock.unlock() }
        pendingContinuations[id] = cont
    }

    func verify(panelID: UUID, host: String, port: Int, hostKey: NIOSSHPublicKey) async -> Bool {
        var buf = ByteBufferAllocator().buffer(capacity: 256)
        _ = hostKey.write(to: &buf)
        let rawBytes = Data(buf.readableBytesView)
        let digest = SHA256.hash(data: rawBytes)
        let fp = "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")

        let existing = getTrusted(for: panelID.uuidString)

        if let existing {
            if existing == fp {
                return true
            }
            // Key changed! Must prompt user with fingerprint confirmation
            return await promptUser(
                panelID: panelID,
                host: host,
                port: port,
                newFingerprint: fp,
                previousFingerprint: existing,
                isChanged: true
            )
        } else {
            // First connect (TOFU): prompt or auto-record if no UI handler attached
            if onChallenge == nil {
                setTrusted(fp, for: panelID.uuidString)
                return true
            }
            return await promptUser(
                panelID: panelID,
                host: host,
                port: port,
                newFingerprint: fp,
                previousFingerprint: nil,
                isChanged: false
            )
        }
    }

    private func promptUser(
        panelID: UUID,
        host: String,
        port: Int,
        newFingerprint: String,
        previousFingerprint: String?,
        isChanged: Bool
    ) async -> Bool {
        let challenge = SSHHostKeyChallenge(
            panelID: panelID,
            host: host,
            port: port,
            newFingerprintSHA256: newFingerprint,
            previousFingerprintSHA256: previousFingerprint,
            isChangedKey: isChanged
        )
        return await withCheckedContinuation { cont in
            storeContinuation(cont, id: challenge.id)
            if let handler = onChallenge {
                Task { @MainActor in
                    handler(challenge)
                }
            } else {
                resolveChallenge(id: challenge.id, accepted: !isChanged, panelID: panelID, fingerprint: newFingerprint)
            }
        }
    }
}

private final class DynamicHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let panelID: UUID
    let host: String
    let port: Int

    init(panelID: UUID, host: String, port: Int) {
        self.panelID = panelID
        self.host = host
        self.port = port
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        Task {
            let ok = await HostKeyTrustCoordinator.shared.verify(
                panelID: panelID,
                host: host,
                port: port,
                hostKey: hostKey
            )
            if ok {
                validationCompletePromise.succeed(())
            } else {
                validationCompletePromise.fail(UntrustedHostKeyError(host: host, port: port))
            }
        }
    }
}

// MARK: - SSH Key Parsing

public enum SSHKeyParser {
    public static func makeAuthMethod(
        username: String,
        password: String?,
        privateKeyPEM: String?,
        passphrase: String?
    ) throws -> SSHAuthenticationMethod {
        if let pem = privateKeyPEM?.trimmingCharacters(in: .whitespacesAndNewlines), !pem.isEmpty {
            let decryption = passphrase?.isEmpty == false ? passphrase?.data(using: .utf8) : nil
            if let edKey = try? Curve25519.Signing.PrivateKey(sshEd25519: pem, decryptionKey: decryption) {
                return .ed25519(username: username, privateKey: edKey)
            }
            if let rsaKey = try? Insecure.RSA.PrivateKey(sshRsa: pem, decryptionKey: decryption) {
                return .rsa(username: username, privateKey: rsaKey)
            }
            if pem.contains("EC PRIVATE KEY") || pem.contains("BEGIN PRIVATE KEY") {
                if let p256 = try? P256.Signing.PrivateKey(pemRepresentation: pem) {
                    return .p256(username: username, privateKey: p256)
                }
                if let p384 = try? P384.Signing.PrivateKey(pemRepresentation: pem) {
                    return .p384(username: username, privateKey: p384)
                }
                if let p521 = try? P521.Signing.PrivateKey(pemRepresentation: pem) {
                    return .p521(username: username, privateKey: p521)
                }
            }
            throw PanelAdapterError.authenticationRequired("无法解析 SSH 私钥（支持 Ed25519 / RSA / ECDSA PEM）")
        }

        if let password, !password.isEmpty {
            return .passwordBased(username: username, password: password)
        }
        throw PanelAdapterError.authenticationRequired("请提供 SSH 密码或私钥")
    }
}

// MARK: - SSH Connection & SFTP Helpers

public actor SSHConnectionHelper {
    public static func connect(panel: PanelConfig, secrets: PanelSecrets?) async throws -> SSHClient {
        guard let meta = panel.sshMetadata, !meta.host.isEmpty else {
            throw PanelAdapterError.invalidURL
        }
        HostKeyTrustCoordinator.shared.registerTrustedFingerprint(meta.trustedFingerprintSHA256, for: panel.id)

        let username = meta.username.isEmpty ? "root" : meta.username
        let password = secrets?.password
        let privateKeyPEM = meta.usePrivateKey ? secrets?.privateKeyPEM : (secrets?.privateKeyPEM?.isEmpty == false ? secrets?.privateKeyPEM : nil)
        let passphrase = secrets?.privateKeyPassphrase
        _ = try SSHKeyParser.makeAuthMethod(
            username: username,
            password: password,
            privateKeyPEM: privateKeyPEM,
            passphrase: passphrase
        )

        let validator = SSHHostKeyValidator.custom(
            DynamicHostKeyValidator(panelID: panel.id, host: meta.host, port: meta.port)
        )
        var settings = SSHClientSettings(
            host: meta.host,
            port: meta.port,
            authenticationMethod: {
                (try? SSHKeyParser.makeAuthMethod(
                    username: username,
                    password: password,
                    privateKeyPEM: privateKeyPEM,
                    passphrase: passphrase
                )) ?? .passwordBased(username: username, password: "")
            },
            hostKeyValidator: validator
        )
        settings.algorithms = .all
        settings.connectTimeout = .seconds(15)
        return try await SSHClient.connect(to: settings)
    }

    public static func execute(panel: PanelConfig, secrets: PanelSecrets?, command: String) async throws -> String {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }
        let buffer = try await client.executeCommand(command, maxResponseSize: 16 * 1024 * 1024, mergeStreams: true, inShell: false)
        return String(buffer: buffer)
    }

    // MARK: - Streaming SFTP Operations

    public static func listDirectory(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws -> [RemoteFileItem] {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }

        return try await client.withSFTP { sftp in
            let normalized = RemotePathHelper.normalize(path)
            let listing = try await sftp.listDirectory(atPath: normalized)
            var items: [RemoteFileItem] = []
            for entry in listing {
                for comp in entry.components {
                    let name = comp.filename
                    if name == "." || name == ".." { continue }
                    let attrs = comp.attributes
                    let perms = attrs.permissions ?? 0
                    let isDir = (perms & 0o040000) == 0o040000 || comp.longname.hasPrefix("d")
                    let isLink = (perms & 0o120000) == 0o120000 || comp.longname.hasPrefix("l")
                    let permText = comp.longname.split(separator: " ").first.map(String.init) ?? String(format: "%o", perms & 0o777)
                    items.append(RemoteFileItem(
                        name: name,
                        path: RemotePathHelper.join(normalized, name),
                        isDirectory: isDir,
                        isSymlink: isLink,
                        size: Int64(attrs.size ?? 0),
                        modifiedAt: attrs.accessModificationTime?.modificationTime,
                        permissions: permText,
                        owner: ""
                    ))
                }
            }
            return items.sorted {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory && !$1.isDirectory }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    public static func readFileStreaming(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws -> Data {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }

        return try await client.withSFTP { sftp in
            try await sftp.withFile(filePath: path, flags: .read) { file in
                let attrs = try? await file.readAttributes()
                let totalSize = attrs?.size ?? 0
                var result = Data()
                if totalSize > 0 && totalSize <= 64 * 1024 * 1024 {
                    result.reserveCapacity(Int(totalSize))
                }
                var offset: UInt64 = 0
                let chunkSize: UInt32 = 128 * 1024
                while true {
                    let buf = try await file.read(from: offset, length: chunkSize)
                    if buf.readableBytes == 0 { break }
                    result.append(contentsOf: buf.readableBytesView)
                    offset += UInt64(buf.readableBytes)
                    if totalSize > 0 && offset >= totalSize { break }
                }
                return result
            }
        }
    }

    public static func writeFileStreaming(panel: PanelConfig, secrets: PanelSecrets?, path: String, data: Data) async throws {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }

        try await client.withSFTP { sftp in
            try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
                var buffer = ByteBufferAllocator().buffer(capacity: data.count)
                buffer.writeBytes(data)
                try await file.write(buffer, at: 0)
            }
        }
    }

    public static func createDirectory(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }
        try await client.withSFTP { sftp in
            try await sftp.createDirectory(atPath: path)
        }
    }

    public static func deletePath(panel: PanelConfig, secrets: PanelSecrets?, path: String, isDirectory: Bool) async throws {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }
        if isDirectory {
            // Recursive safe deletion if non-empty
            _ = try await client.executeCommand("rm -rf \(shellEscape(path))")
        } else {
            try await client.withSFTP { sftp in
                try await sftp.remove(at: path)
            }
        }
    }

    public static func movePath(panel: PanelConfig, secrets: PanelSecrets?, from source: String, to destination: String) async throws {
        let client = try await connect(panel: panel, secrets: secrets)
        defer { Task { try? await client.close() } }
        try await client.withSFTP { sftp in
            try await sftp.rename(at: source, to: destination)
        }
    }

    private static func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Interactive SSH PTY Session

public final class SSHTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public let sessionID: String
    public var onOutput: (@Sendable (Data) -> Void)?
    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private let panel: PanelConfig
    private let secrets: PanelSecrets?
    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var runTask: Task<Void, Never>?
    private var pendingCols: Int = 80
    private var pendingRows: Int = 24

    public init(panel: PanelConfig, secrets: PanelSecrets?) {
        self.sessionID = UUID().uuidString
        self.panel = panel
        self.secrets = secrets
    }

    public func connect(cols: Int, rows: Int) async throws {
        pendingCols = max(20, cols)
        pendingRows = max(10, rows)
        onStateChange?(.connecting)

        let sshClient = try await SSHConnectionHelper.connect(panel: panel, secrets: secrets)
        self.client = sshClient

        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await sshClient.withTTY { inbound, outbound in
                    self.writer = outbound
                    try? await outbound.changeSize(
                        cols: self.pendingCols,
                        rows: self.pendingRows,
                        pixelWidth: self.pendingCols * 9,
                        pixelHeight: self.pendingRows * 18
                    )
                    self.onStateChange?(.connected(reattachID: self.sessionID))

                    for try await chunk in inbound {
                        switch chunk {
                        case .stdout(let buf), .stderr(let buf):
                            let data = Data(buf.readableBytesView)
                            if !data.isEmpty {
                                self.onOutput?(data)
                            }
                        }
                    }
                }
                self.onStateChange?(.closed(reason: "会话已结束"))
            } catch {
                if !Task.isCancelled {
                    self.onStateChange?(.failed(error.localizedDescription))
                }
            }
        }
    }

    public func sendInput(_ data: Data) async throws {
        guard let writer else { return }
        var buf = ByteBufferAllocator().buffer(capacity: data.count)
        buf.writeBytes(data)
        try await writer.write(buf)
    }

    public func resize(cols: Int, rows: Int) async throws {
        pendingCols = max(20, cols)
        pendingRows = max(10, rows)
        guard let writer else { return }
        try await writer.changeSize(
            cols: pendingCols,
            rows: pendingRows,
            pixelWidth: pendingCols * 9,
            pixelHeight: pendingRows * 18
        )
    }

    public func suspend() async {
        onStateChange?(.suspended(reattachID: sessionID))
    }

    public func disconnect() async {
        runTask?.cancel()
        runTask = nil
        writer = nil
        if let client {
            try? await client.close()
        }
        client = nil
        onStateChange?(.closed(reason: "已断开"))
    }
}
