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

    private struct PendingChallengeEntry {
        let challenge: SSHHostKeyChallenge
        let attemptID: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private let lock = NSLock()
    private var trustedByKey: [String: String] = [:]
    private var pendingQueue: [PendingChallengeEntry] = []
    private var activeChallengeID: UUID?
    private var cancelledAttemptIDs: Set<UUID> = []
    private var _onChallenge: (@MainActor @Sendable (SSHHostKeyChallenge) -> Void)?

    public var onChallenge: (@MainActor @Sendable (SSHHostKeyChallenge) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onChallenge
        }
        set {
            lock.lock()
            _onChallenge = newValue
            lock.unlock()
        }
    }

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
        var resolvedContinuation: CheckedContinuation<Bool, Never>?
        var autoResolved: [(CheckedContinuation<Bool, Never>, Bool)] = []
        var nextPrompt: (SSHHostKeyChallenge, @MainActor @Sendable (SSHHostKeyChallenge) -> Void)?

        lock.lock()
        if let idx = pendingQueue.firstIndex(where: { $0.challenge.id == id }) {
            let entry = pendingQueue.remove(at: idx)
            resolvedContinuation = entry.continuation
            if accepted {
                trustedByKey[panelID.uuidString] = fingerprint
            }
        }
        if activeChallengeID == id {
            activeChallengeID = nil
        }
        let next = advanceQueueLocked()
        autoResolved = next.autoResolved
        nextPrompt = next.nextPrompt
        lock.unlock()

        resolvedContinuation?.resume(returning: accepted)
        for (cont, value) in autoResolved {
            cont.resume(returning: value)
        }
        if let (challenge, handler) = nextPrompt {
            Task { @MainActor in
                handler(challenge)
            }
        }
    }

    public func cancelChallenges(forAttemptID attemptID: UUID) {
        var cancelledContinuations: [CheckedContinuation<Bool, Never>] = []
        var autoResolved: [(CheckedContinuation<Bool, Never>, Bool)] = []
        var nextPrompt: (SSHHostKeyChallenge, @MainActor @Sendable (SSHHostKeyChallenge) -> Void)?

        lock.lock()
        cancelledAttemptIDs.insert(attemptID)
        var remaining: [PendingChallengeEntry] = []
        remaining.reserveCapacity(pendingQueue.count)
        for entry in pendingQueue {
            if entry.attemptID == attemptID {
                cancelledContinuations.append(entry.continuation)
                if activeChallengeID == entry.challenge.id {
                    activeChallengeID = nil
                }
            } else {
                remaining.append(entry)
            }
        }
        pendingQueue = remaining
        let next = advanceQueueLocked()
        autoResolved = next.autoResolved
        nextPrompt = next.nextPrompt
        lock.unlock()

        for cont in cancelledContinuations {
            cont.resume(returning: false)
        }
        for (cont, value) in autoResolved {
            cont.resume(returning: value)
        }
        if let (challenge, handler) = nextPrompt {
            Task { @MainActor in
                handler(challenge)
            }
        }
    }

    func clearAttemptCancellation(_ attemptID: UUID) {
        lock.lock()
        cancelledAttemptIDs.remove(attemptID)
        lock.unlock()
    }

    private func isAttemptCancelled(_ attemptID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledAttemptIDs.contains(attemptID)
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

    /// Must be called with `lock` held.
    private func advanceQueueLocked() -> (
        autoResolved: [(CheckedContinuation<Bool, Never>, Bool)],
        nextPrompt: (SSHHostKeyChallenge, @MainActor @Sendable (SSHHostKeyChallenge) -> Void)?
    ) {
        var autoResolved: [(CheckedContinuation<Bool, Never>, Bool)] = []

        while activeChallengeID == nil && !pendingQueue.isEmpty {
            let head = pendingQueue[0]
            let key = head.challenge.panelID.uuidString
            if !head.challenge.isChangedKey, trustedByKey[key] == head.challenge.newFingerprintSHA256 {
                pendingQueue.removeFirst()
                autoResolved.append((head.continuation, true))
                continue
            }
            if let handler = _onChallenge {
                activeChallengeID = head.challenge.id
                return (autoResolved, (head.challenge, handler))
            } else {
                pendingQueue.removeFirst()
                let allow = !head.challenge.isChangedKey
                if allow {
                    trustedByKey[key] = head.challenge.newFingerprintSHA256
                }
                autoResolved.append((head.continuation, allow))
            }
        }
        return (autoResolved, nil)
    }

    func verify(panelID: UUID, host: String, port: Int, hostKey: NIOSSHPublicKey, attemptID: UUID = UUID()) async -> Bool {
        if Task.isCancelled || isAttemptCancelled(attemptID) {
            return false
        }

        var buf = ByteBufferAllocator().buffer(capacity: 256)
        _ = hostKey.write(to: &buf)
        let rawBytes = Data(buf.readableBytesView)
        let digest = SHA256.hash(data: rawBytes)
        let fp = "SHA256:" + Data(digest).base64EncodedString().replacingOccurrences(of: "=", with: "")

        return await verifyFingerprint(fp, panelID: panelID, host: host, port: port, attemptID: attemptID)
    }

    func verifyFingerprint(
        _ fp: String,
        panelID: UUID,
        host: String,
        port: Int,
        attemptID: UUID = UUID()
    ) async -> Bool {
        if Task.isCancelled || isAttemptCancelled(attemptID) {
            return false
        }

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
                isChanged: true,
                attemptID: attemptID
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
                isChanged: false,
                attemptID: attemptID
            )
        }
    }

    private func promptUser(
        panelID: UUID,
        host: String,
        port: Int,
        newFingerprint: String,
        previousFingerprint: String?,
        isChanged: Bool,
        attemptID: UUID
    ) async -> Bool {
        let challenge = SSHHostKeyChallenge(
            panelID: panelID,
            host: host,
            port: port,
            newFingerprintSHA256: newFingerprint,
            previousFingerprintSHA256: previousFingerprint,
            isChangedKey: isChanged
        )
        return await withTaskCancellationHandler {
            await withCheckedContinuation { cont in
                var promptToDispatch: (SSHHostKeyChallenge, @MainActor @Sendable (SSHHostKeyChallenge) -> Void)?
                var autoResolved: [(CheckedContinuation<Bool, Never>, Bool)] = []
                var immediateResult: Bool?

                lock.lock()
                if Task.isCancelled || cancelledAttemptIDs.contains(attemptID) {
                    immediateResult = false
                } else if !isChanged, trustedByKey[panelID.uuidString] == newFingerprint {
                    immediateResult = true
                } else {
                    pendingQueue.append(PendingChallengeEntry(
                        challenge: challenge,
                        attemptID: attemptID,
                        continuation: cont
                    ))
                    let next = advanceQueueLocked()
                    autoResolved = next.autoResolved
                    promptToDispatch = next.nextPrompt
                }
                lock.unlock()

                if let immediateResult {
                    cont.resume(returning: immediateResult)
                    return
                }
                for (resolvedCont, value) in autoResolved {
                    resolvedCont.resume(returning: value)
                }
                if let (nextChallenge, handler) = promptToDispatch {
                    Task { @MainActor in
                        handler(nextChallenge)
                    }
                }
            }
        } onCancel: {
            self.cancelChallenges(forAttemptID: attemptID)
        }
    }
}

private final class DynamicHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let panelID: UUID
    let host: String
    let port: Int
    let attemptID: UUID

    init(panelID: UUID, host: String, port: Int, attemptID: UUID) {
        self.panelID = panelID
        self.host = host
        self.port = port
        self.attemptID = attemptID
    }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        Task {
            let ok = await HostKeyTrustCoordinator.shared.verify(
                panelID: panelID,
                host: host,
                port: port,
                hostKey: hostKey,
                attemptID: attemptID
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

// MARK: - Cancellation & Lifecycle Helpers

private final class OnceClientCloser: @unchecked Sendable {
    private let lock = NSLock()
    private var client: SSHClient?

    init(_ client: SSHClient? = nil) {
        self.client = client
    }

    func closeOnce() {
        lock.lock()
        let target = client
        client = nil
        lock.unlock()
        if let target {
            Task.detached(priority: .utility) {
                try? await target.close()
            }
        }
    }
}

private final class CancellableConnectBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<SSHClient, Error>?
    private var earlyResult: Result<SSHClient, Error>?
    private var isCancelled = false
    private var isResolved = false

    func awaitResult(
        attemptID: UUID,
        startConnect: @Sendable () -> Task<Void, Never>
    ) async throws -> SSHClient {
        let task = startConnect()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<SSHClient, Error>) in
                lock.lock()
                if isCancelled || Task.isCancelled {
                    isCancelled = true
                    isResolved = true
                    let lateClient = extractSuccessClientLocked()
                    lock.unlock()
                    task.cancel()
                    HostKeyTrustCoordinator.shared.cancelChallenges(forAttemptID: attemptID)
                    if let lateClient {
                        Task.detached(priority: .utility) { try? await lateClient.close() }
                    }
                    cont.resume(throwing: CancellationError())
                    return
                }
                if let result = earlyResult {
                    earlyResult = nil
                    isResolved = true
                    lock.unlock()
                    cont.resume(with: result)
                    return
                }
                continuation = cont
                lock.unlock()
            }
        } onCancel: {
            self.cancel(attemptID: attemptID, task: task)
        }
    }

    func complete(with result: Result<SSHClient, Error>) {
        lock.lock()
        if isCancelled || isResolved {
            lock.unlock()
            if case .success(let client) = result {
                Task.detached(priority: .utility) { try? await client.close() }
            }
            return
        }
        if let cont = continuation {
            continuation = nil
            isResolved = true
            lock.unlock()
            cont.resume(with: result)
        } else {
            earlyResult = result
            lock.unlock()
        }
    }

    func cancel(attemptID: UUID, task: Task<Void, Never>? = nil) {
        lock.lock()
        if isResolved {
            lock.unlock()
            return
        }
        isCancelled = true
        let cont = continuation
        continuation = nil
        if cont != nil {
            isResolved = true
        }
        let lateClient = extractSuccessClientLocked()
        lock.unlock()

        task?.cancel()
        HostKeyTrustCoordinator.shared.cancelChallenges(forAttemptID: attemptID)
        if let lateClient {
            Task.detached(priority: .utility) { try? await lateClient.close() }
        }
        cont?.resume(throwing: CancellationError())
    }

    private func extractSuccessClientLocked() -> SSHClient? {
        guard let result = earlyResult else { return nil }
        earlyResult = nil
        if case .success(let client) = result {
            return client
        }
        return nil
    }
}

// MARK: - SSH Connection & SFTP Helpers

public actor SSHConnectionHelper {
    public static func connect(panel: PanelConfig, secrets: PanelSecrets?) async throws -> SSHClient {
        try Task.checkCancellation()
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

        let attemptID = UUID()
        let panelID = panel.id
        let host = meta.host
        let port = meta.port
        defer {
            HostKeyTrustCoordinator.shared.clearAttemptCancellation(attemptID)
        }

        let box = CancellableConnectBox()
        return try await box.awaitResult(attemptID: attemptID) {
            Task {
                do {
                    try Task.checkCancellation()
                    let validator = SSHHostKeyValidator.custom(
                        DynamicHostKeyValidator(panelID: panelID, host: host, port: port, attemptID: attemptID)
                    )
                    var settings = SSHClientSettings(
                        host: host,
                        port: port,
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
                    let client = try await SSHClient.connect(to: settings)
                    box.complete(with: .success(client))
                } catch {
                    box.complete(with: .failure(error))
                }
            }
        }
    }

    private static func withClient<T>(
        panel: PanelConfig,
        secrets: PanelSecrets?,
        operation: (SSHClient) async throws -> T
    ) async throws -> T {
        let client = try await connect(panel: panel, secrets: secrets)
        let closer = OnceClientCloser(client)
        defer { closer.closeOnce() }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await operation(client)
        } onCancel: {
            closer.closeOnce()
        }
    }

    public static func execute(panel: PanelConfig, secrets: PanelSecrets?, command: String) async throws -> String {
        try await withClient(panel: panel, secrets: secrets) { client in
            let buffer = try await client.executeCommand(command, maxResponseSize: 16 * 1024 * 1024, mergeStreams: true, inShell: false)
            return String(buffer: buffer)
        }
    }

    // MARK: - Streaming SFTP Operations

    public static func listDirectory(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws -> [RemoteFileItem] {
        try await withClient(panel: panel, secrets: secrets) { client in
            try await client.withSFTP { sftp in
                try Task.checkCancellation()
                let normalized = RemotePathHelper.normalize(path)
                let listing = try await sftp.listDirectory(atPath: normalized)
                var items: [RemoteFileItem] = []
                for entry in listing {
                    try Task.checkCancellation()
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
    }

    public static func readFileStreaming(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws -> Data {
        try await withClient(panel: panel, secrets: secrets) { client in
            try await client.withSFTP { sftp in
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
                        try Task.checkCancellation()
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
    }

    public static func writeFileStreaming(panel: PanelConfig, secrets: PanelSecrets?, path: String, data: Data) async throws {
        try await withClient(panel: panel, secrets: secrets) { client in
            try await client.withSFTP { sftp in
                try await sftp.withFile(filePath: path, flags: [.write, .create, .truncate]) { file in
                    try Task.checkCancellation()
                    var buffer = ByteBufferAllocator().buffer(capacity: data.count)
                    buffer.writeBytes(data)
                    try await file.write(buffer, at: 0)
                }
            }
        }
    }

    public static func createDirectory(panel: PanelConfig, secrets: PanelSecrets?, path: String) async throws {
        try await withClient(panel: panel, secrets: secrets) { client in
            try await client.withSFTP { sftp in
                try await sftp.createDirectory(atPath: path)
            }
        }
    }

    public static func deletePath(panel: PanelConfig, secrets: PanelSecrets?, path: String, isDirectory: Bool) async throws {
        try await withClient(panel: panel, secrets: secrets) { client in
            if isDirectory {
                // Recursive safe deletion if non-empty
                _ = try await client.executeCommand("rm -rf \(shellEscape(path))")
            } else {
                try await client.withSFTP { sftp in
                    try await sftp.remove(at: path)
                }
            }
        }
    }

    public static func movePath(panel: PanelConfig, secrets: PanelSecrets?, from source: String, to destination: String) async throws {
        try await withClient(panel: panel, secrets: secrets) { client in
            try await client.withSFTP { sftp in
                try await sftp.rename(at: source, to: destination)
            }
        }
    }

    private static func shellEscape(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

// MARK: - Interactive SSH PTY Session

public enum SSHSessionLifecyclePhase: Equatable, Sendable {
    case idle
    case connecting
    case connected
    case suspended
    case closed
    case failed
}

public final class SSHTerminalSession: TerminalTransportSession, @unchecked Sendable {
    public let sessionID: String

    private let lock = NSLock()
    private let panel: PanelConfig
    private let secrets: PanelSecrets?

    private var _onOutput: (@Sendable (Data) -> Void)?
    private var _onStateChange: (@Sendable (TerminalTransportState) -> Void)?

    private var phase: SSHSessionLifecyclePhase = .idle
    private var client: SSHClient?
    private var clientToken: UUID?
    private var writer: TTYStdinWriter?
    private var connectTask: Task<SSHClient, Error>?
    private var connectTaskToken: UUID?
    private var runTask: Task<Void, Never>?
    private var pendingCols: Int = 80
    private var pendingRows: Int = 24
    private var isDisconnecting = false
    private var didEmitClosed = false

    public var onOutput: (@Sendable (Data) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onOutput
        }
        set {
            lock.lock()
            _onOutput = newValue
            lock.unlock()
        }
    }

    public var onStateChange: (@Sendable (TerminalTransportState) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onStateChange
        }
        set {
            lock.lock()
            _onStateChange = newValue
            lock.unlock()
        }
    }

    public var lifecyclePhase: SSHSessionLifecyclePhase {
        lock.lock()
        defer { lock.unlock() }
        return phase
    }

    public init(panel: PanelConfig, secrets: PanelSecrets?) {
        self.sessionID = UUID().uuidString
        self.panel = panel
        self.secrets = secrets
    }

    deinit {
        lock.lock()
        let ct = connectTask
        connectTask = nil
        connectTaskToken = nil
        let rt = runTask
        runTask = nil
        let c = client
        client = nil
        clientToken = nil
        writer = nil
        lock.unlock()

        ct?.cancel()
        rt?.cancel()
        if let c {
            Task.detached(priority: .utility) {
                try? await c.close()
            }
        }
    }

    private func emitOutput(_ data: Data) {
        lock.lock()
        let handler = _onOutput
        lock.unlock()
        handler?(data)
    }

    private func emitState(_ state: TerminalTransportState) {
        lock.lock()
        let handler = _onStateChange
        lock.unlock()
        handler?(state)
    }

    private func emitClosedOnce(reason: String) {
        lock.lock()
        guard !didEmitClosed else {
            lock.unlock()
            return
        }
        didEmitClosed = true
        let handler = _onStateChange
        lock.unlock()
        handler?(.closed(reason: reason))
    }

    public func connect(cols: Int, rows: Int) async throws {
        enum ConnectAction {
            case rejectedClosed
            case reattach(TTYStdinWriter?, Int, Int)
            case joinExisting(Task<SSHClient, Error>, UUID?)
            case startNew(Task<SSHClient, Error>, UUID)
        }

        let panelCopy = panel
        let secretsCopy = secrets

        let action: ConnectAction = {
            lock.lock()
            defer { lock.unlock() }
            pendingCols = max(20, cols)
            pendingRows = max(10, rows)

            if phase == .closed || isDisconnecting {
                return .rejectedClosed
            }
            if (phase == .connected || phase == .suspended), client != nil, runTask != nil {
                phase = .connected
                return .reattach(writer, pendingCols, pendingRows)
            }
            if phase == .connecting, let existingTask = connectTask {
                return .joinExisting(existingTask, connectTaskToken)
            }

            phase = .connecting
            didEmitClosed = false
            let token = UUID()
            let newTask = Task<SSHClient, Error> {
                try await SSHConnectionHelper.connect(panel: panelCopy, secrets: secretsCopy)
            }
            connectTask = newTask
            connectTaskToken = token
            return .startNew(newTask, token)
        }()

        let activeConnectTask: Task<SSHClient, Error>
        let activeConnectToken: UUID?
        switch action {
        case .rejectedClosed:
            throw CancellationError()
        case .reattach(let existingWriter, let targetCols, let targetRows):
            emitState(.connected(reattachID: sessionID))
            if let existingWriter {
                try? await existingWriter.changeSize(
                    cols: targetCols,
                    rows: targetRows,
                    pixelWidth: targetCols * 9,
                    pixelHeight: targetRows * 18
                )
            }
            return
        case .joinExisting(let existingTask, let existingToken):
            activeConnectTask = existingTask
            activeConnectToken = existingToken
        case .startNew(let newTask, let newToken):
            activeConnectTask = newTask
            activeConnectToken = newToken
            emitState(.connecting)
        }

        let sshClient: SSHClient
        do {
            sshClient = try await withTaskCancellationHandler {
                try await activeConnectTask.value
            } onCancel: {
                activeConnectTask.cancel()
            }
        } catch {
            let (shouldEmitFailed, shouldEmitCancelled): (Bool, Bool) = {
                lock.lock()
                defer { lock.unlock() }
                if connectTaskToken == activeConnectToken {
                    connectTask = nil
                    connectTaskToken = nil
                }
                let cancelled = (phase == .closed || isDisconnecting || error is CancellationError || Task.isCancelled)
                if cancelled {
                    phase = .closed
                    return (false, !didEmitClosed)
                } else {
                    phase = .failed
                    return (true, false)
                }
            }()

            if shouldEmitCancelled {
                emitClosedOnce(reason: "已取消")
            } else if shouldEmitFailed {
                emitState(.failed(error.localizedDescription))
            }
            throw error
        }

        let (abortedClient, shouldThrowCancelled): (SSHClient?, Bool) = {
            lock.lock()
            defer { lock.unlock() }
            if connectTaskToken == activeConnectToken {
                connectTask = nil
                connectTaskToken = nil
            }
            if phase == .closed || isDisconnecting || Task.isCancelled {
                phase = .closed
                return (sshClient, true)
            } else if self.client == nil {
                let token = UUID()
                self.client = sshClient
                self.clientToken = token
                let newRunTask = Task { [weak self] in
                    guard let self else { return }
                    await self.runTTYLoop(sshClient: sshClient, token: token)
                }
                self.runTask = newRunTask
                return (nil, false)
            } else {
                // Another concurrent joiner already installed the client
                return (sshClient, false)
            }
        }()

        if let abortedClient {
            Task.detached(priority: .utility) {
                try? await abortedClient.close()
            }
            if shouldThrowCancelled {
                emitClosedOnce(reason: "已取消")
                throw CancellationError()
            }
        }
    }

    private func runTTYLoop(sshClient: SSHClient, token: UUID) async {
        do {
            try await sshClient.withTTY { inbound, outbound in
                let targetSize: (Int, Int)? = {
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    if self.phase == .closed || self.isDisconnecting || Task.isCancelled {
                        return nil
                    }
                    self.writer = outbound
                    self.phase = .connected
                    return (self.pendingCols, self.pendingRows)
                }()

                guard let (cols, rows) = targetSize else { return }

                try? await outbound.changeSize(
                    cols: cols,
                    rows: rows,
                    pixelWidth: cols * 9,
                    pixelHeight: rows * 18
                )
                self.emitState(.connected(reattachID: self.sessionID))

                for try await chunk in inbound {
                    if Task.isCancelled || self.isClosedOrDisconnecting() { break }
                    switch chunk {
                    case .stdout(let buf), .stderr(let buf):
                        let data = Data(buf.readableBytesView)
                        if !data.isEmpty {
                            self.emitOutput(data)
                        }
                    }
                }
            }

            await closeClientIfOwned(sshClient, token: token)
            lock.lock()
            let wasClosed = (phase == .closed || isDisconnecting)
            phase = .closed
            lock.unlock()
            if !wasClosed {
                emitClosedOnce(reason: "会话已结束")
            }
        } catch {
            await closeClientIfOwned(sshClient, token: token)
            var shouldEmitFailed = false
            lock.lock()
            let cancelled = (phase == .closed || isDisconnecting || Task.isCancelled || error is CancellationError)
            if cancelled {
                phase = .closed
            } else {
                phase = .failed
                shouldEmitFailed = true
            }
            lock.unlock()

            if shouldEmitFailed {
                emitState(.failed(error.localizedDescription))
            } else {
                emitClosedOnce(reason: "已断开")
            }
        }
    }

    private func isClosedOrDisconnecting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return phase == .closed || isDisconnecting
    }

    private func closeClientIfOwned(_ target: SSHClient, token: UUID) async {
        let shouldClose: Bool = {
            lock.lock()
            defer { lock.unlock() }
            writer = nil
            runTask = nil
            if clientToken == token, client != nil {
                client = nil
                clientToken = nil
                return true
            }
            return false
        }()
        if shouldClose {
            try? await target.close()
        }
    }

    public func sendInput(_ data: Data) async throws {
        let activeWriter: TTYStdinWriter? = {
            lock.lock()
            defer { lock.unlock() }
            guard phase != .closed, !isDisconnecting else { return nil }
            return writer
        }()
        guard let activeWriter else { return }
        var buf = ByteBufferAllocator().buffer(capacity: data.count)
        buf.writeBytes(data)
        try await activeWriter.write(buf)
    }

    public func resize(cols: Int, rows: Int) async throws {
        let active: (TTYStdinWriter?, Int, Int) = {
            lock.lock()
            defer { lock.unlock() }
            pendingCols = max(20, cols)
            pendingRows = max(10, rows)
            guard phase != .closed, !isDisconnecting else { return (nil, pendingCols, pendingRows) }
            return (writer, pendingCols, pendingRows)
        }()
        guard let activeWriter = active.0 else { return }
        try await activeWriter.changeSize(
            cols: active.1,
            rows: active.2,
            pixelWidth: active.1 * 9,
            pixelHeight: active.2 * 18
        )
    }

    public func suspend() async {
        let shouldSuspend: Bool = {
            lock.lock()
            defer { lock.unlock() }
            guard phase == .connected else { return false }
            phase = .suspended
            return true
        }()
        if shouldSuspend {
            emitState(.suspended(reattachID: sessionID))
        }
    }

    public func disconnect() async {
        let resources: (connectTask: Task<SSHClient, Error>?, runTask: Task<Void, Never>?, client: SSHClient?, shouldEmitClosed: Bool) = {
            lock.lock()
            defer { lock.unlock() }
            phase = .closed
            isDisconnecting = true
            let ct = connectTask
            connectTask = nil
            connectTaskToken = nil
            let rt = runTask
            runTask = nil
            let c = client
            client = nil
            clientToken = nil
            writer = nil
            let shouldEmit = !didEmitClosed
            if shouldEmit {
                didEmitClosed = true
            }
            return (ct, rt, c, shouldEmit)
        }()

        resources.connectTask?.cancel()
        resources.runTask?.cancel()
        if let client = resources.client {
            try? await client.close()
        }
        if resources.shouldEmitClosed {
            emitState(.closed(reason: "已断开"))
        }
    }
}
