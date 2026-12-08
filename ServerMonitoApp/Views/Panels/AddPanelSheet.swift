import SwiftUI
import UniformTypeIdentifiers

struct AddPanelSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var editingPanel: PanelConfig?

    @State private var selectedType: PanelType = .komari
    @State private var name: String = ""
    @State private var baseURL: String = ""
    @State private var authMode: AuthMode = .credentials
    @State private var username: String = ""
    @State private var password: String = ""
    @State private var apiKey: String = ""
    @State private var twoFactorCode: String = ""
    @State private var tempShareToken: String = ""
    @State private var veid: String = ""
    @State private var allowInsecureTLS: Bool = false

    // SSH Fields
    @State private var sshHost: String = ""
    @State private var sshPort: String = "22"
    @State private var sshUsername: String = "root"
    @State private var sshOSKind: NodeOSKind = .linux
    @State private var sshUsePrivateKey: Bool = false
    @State private var sshPrivateKeyPEM: String = ""
    @State private var sshKeyPassphrase: String = ""
    @State private var sshRegion: String = "US"
    @State private var sshHasExpiry: Bool = false
    @State private var sshExpiredAt: Date = Date().addingTimeInterval(86_400 * 30)
    @State private var sshAutoRenewal: Bool = false
    @State private var sshRenewalDays: Int = 30
    @State private var sshQuotaGB: String = ""

    @State private var draftPanelID: UUID = UUID()
    @State private var cfCookies: String?
    @State private var cfUserAgent: String?
    @State private var cfClearedHost: String?
    @State private var pendingCFChallengeURL: URL?
    @State private var isShowingCFChallenge = false
    @State private var isShowingKeyImporter = false
    @State private var testStatusMessage: String?
    @State private var isTesting = false

    var body: some View {
        NavigationStack {
            Form {
                Section("选择面板 / 主机类型") {
                    Picker("平台类型", selection: $selectedType) {
                        ForEach(PanelType.allCases) { type in
                            Label(type.displayName, systemImage: type.symbolName).tag(type)
                        }
                    }
                    Text(selectedType.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("基本信息") {
                    TextField("显示名称（如 我的 Komari）", text: $name)
                    if selectedType != .ssh && selectedType != .demo {
                        TextField(urlPlaceholder, text: $baseURL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Toggle("允许自签名 HTTPS 证书", isOn: $allowInsecureTLS)
                    }
                }

                if selectedType == .ssh {
                    sshConfigurationSection
                } else if selectedType == .bandwagon {
                    Section("搬瓦工 KiwiVM 凭据") {
                        TextField("VEID", text: $veid)
                            .keyboardType(.numberPad)
                        SecureField("API Key", text: $apiKey)
                    }
                } else if selectedType != .demo {
                    panelAuthSection
                }

                if selectedType == .dstatus {
                    Section("DStatus 接入指引") {
                        Text("支持 DStatus 公开面板与登录态实时节点监控（/api/servers 与 /api/allnode_status）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let testStatusMessage {
                    Section {
                        Text(testStatusMessage)
                            .font(.caption)
                            .foregroundStyle(testStatusMessage.contains("成功") ? .green : .orange)
                        if pendingCFChallengeURL != nil {
                            Button {
                                isShowingCFChallenge = true
                            } label: {
                                Label("手动点击 Cloudflare 盾牌验证", systemImage: "shield.lefthalf.filled")
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }

                Section {
                    Button {
                        Task { await testConnection() }
                    } label: {
                        HStack {
                            Text(isTesting ? "正在测试连接..." : "测试连接")
                            Spacer()
                            if isTesting { ProgressView() }
                        }
                    }
                    .disabled(isTesting)

                    if selectedType != .ssh && selectedType != .demo && !PanelConfig.normalizeBaseURL(baseURL).isEmpty {
                        Button {
                            if let u = URL(string: PanelConfig.normalizeBaseURL(baseURL)) {
                                pendingCFChallengeURL = u
                                isShowingCFChallenge = true
                            }
                        } label: {
                            HStack {
                                Label(
                                    (cfCookies?.isEmpty == false) ? "重新过 Cloudflare 盾（已获取凭证）" : "站点有 CF 盾？手动点击过盾验证",
                                    systemImage: "shield.lefthalf.filled"
                                )
                                .foregroundStyle(.orange)
                            }
                        }
                        .disabled(isTesting)
                    }
                }
            }
            .navigationTitle(editingPanel == nil ? "添加监控数据源" : "编辑数据源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        Task { await saveAndClose() }
                    }
                    .fontWeight(.semibold)
                }
            }
            .fileImporter(isPresented: $isShowingKeyImporter, allowedContentTypes: [.data, .text, .plainText]) { result in
                if case .success(let url) = result {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let content = try? String(contentsOf: url, encoding: .utf8) {
                        sshPrivateKeyPEM = content
                        sshUsePrivateKey = true
                    }
                }
            }
            .sheet(isPresented: $isShowingCFChallenge) {
                if let cfURL = pendingCFChallengeURL ?? URL(string: PanelConfig.normalizeBaseURL(baseURL)) {
                    CloudflareChallengeSheet(
                        panelName: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? selectedType.displayName : name,
                        targetURL: cfURL,
                        allowInsecureTLS: allowInsecureTLS
                    ) { result in
                        cfCookies = result.cookieHeader
                        cfUserAgent = result.userAgent
                        cfClearedHost = URL(string: PanelConfig.normalizeBaseURL(baseURL))?.host?.lowercased()
                        PanelCookieJarRegistry.shared.storeCloudflareClearance(
                            cookies: result.cookies,
                            userAgent: result.userAgent,
                            for: draftPanelID
                        )
                        pendingCFChallengeURL = nil
                        Task { await testConnection() }
                    }
                }
            }
            .onAppear { loadExisting() }
            .onChange(of: selectedType) { _, newType in
                let modes = supportedAuthModes(for: newType)
                if !modes.contains(authMode), let fallback = modes.first {
                    authMode = fallback
                }
            }
            .onChange(of: baseURL) { _, newValue in
                let newHost = URL(string: PanelConfig.normalizeBaseURL(newValue))?.host?.lowercased()
                if let clearedHost = cfClearedHost, newHost != clearedHost {
                    cfCookies = nil
                    cfUserAgent = nil
                    cfClearedHost = nil
                    pendingCFChallengeURL = nil
                    PanelCookieJarRegistry.shared.reset(for: draftPanelID)
                }
            }
        }
    }

    private var urlPlaceholder: String {
        switch selectedType {
        case .komari: return "https://komari.example.com"
        case .nezhaV1, .nezhaV0: return "https://nezha.example.com"
        case .cfMonitor: return "https://cf-monitor.workers.dev"
        case .beszel: return "https://beszel.example.com"
        case .bandwagon: return "留空默认 https://api.64clouds.com"
        default: return "https://panel.example.com"
        }
    }

    private func supportedAuthModes(for type: PanelType) -> [AuthMode] {
        switch type {
        case .nezhaV0:
            return [.guest, .apiKey]
        case .jijian:
            return [.guest, .githubOrEmergency]
        case .dstatus:
            return [.guest, .credentials, .apiKey]
        case .komari, .nezhaV1, .nodeGet, .beszel, .cfMonitor:
            return [.guest, .credentials, .apiKey]
        case .bandwagon:
            return [.apiKey]
        case .ssh:
            return [.credentials, .privateKey]
        case .demo:
            return [.guest]
        }
    }

    private func authModeLabel(_ mode: AuthMode) -> String {
        switch mode {
        case .guest:
            return "公开访客（只读监控）"
        case .credentials:
            return "账号密码登录"
        case .apiKey:
            return "API Key / Token"
        case .githubOrEmergency:
            return "应急密码"
        case .privateKey:
            return "SSH 私钥"
        }
    }

    private var apiKeyFieldPlaceholder: String {
        switch selectedType {
        case .komari:
            return "Komari API Key (Bearer)"
        case .nezhaV0:
            return "Nezha V0 API Token"
        case .cfMonitor:
            return "App 访问口令 (X-App-Password) 或管理员 JWT"
        default:
            return "API Token / Key"
        }
    }

    @ViewBuilder
    private var panelAuthSection: some View {
        let modes = supportedAuthModes(for: selectedType)
        Section("认证方式") {
            Picker("认证模式", selection: $authMode) {
                ForEach(modes) { mode in
                    Text(authModeLabel(mode)).tag(mode)
                }
            }

            if authMode == .credentials {
                TextField("用户名 / 邮箱", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $password)
                if selectedType == .komari {
                    TextField("2FA 验证码（若未开启可留空）", text: $twoFactorCode)
                        .keyboardType(.numberPad)
                }
            } else if authMode == .githubOrEmergency {
                SecureField("应急密码", text: $password)
            } else if authMode == .apiKey {
                SecureField(apiKeyFieldPlaceholder, text: $apiKey)
            } else if selectedType == .komari {
                TextField("私有站点临时分享 Token (可选 temp_key)", text: $tempShareToken)
                    .textInputAutocapitalization(.never)
            }
        }
    }

    @ViewBuilder
    private var sshConfigurationSection: some View {
        Section("SSH / SFTP 连接参数") {
            TextField("主机地址（支持 IPv4 / IPv6 / 域名）", text: $sshHost)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Text("端口")
                Spacer()
                TextField("22", text: $sshPort)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
            }
            TextField("用户名", text: $sshUsername)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Picker("系统类型", selection: $sshOSKind) {
                Text("Linux / Unix").tag(NodeOSKind.linux)
                Text("Windows (OpenSSH)").tag(NodeOSKind.windows)
            }
            Toggle("使用 SSH 私钥认证", isOn: $sshUsePrivateKey)
            if sshUsePrivateKey {
                Button {
                    isShowingKeyImporter = true
                } label: {
                    Label(sshPrivateKeyPEM.isEmpty ? "从「文件」导入私钥文件 (Ed25519 / RSA)" : "已导入私钥（点击更换）", systemImage: "key.fill")
                }
                TextEditor(text: $sshPrivateKeyPEM)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 90)
                SecureField("私钥密码（Passphrase，无则留空）", text: $sshKeyPassphrase)
            } else {
                SecureField("SSH 登录密码", text: $password)
            }
        }

        Section("主机到期提醒与月流量配额") {
            TextField("地区代码（如 US / HK / DE / JP）", text: $sshRegion)
                .textInputAutocapitalization(.characters)
            Toggle("设置到期日", isOn: $sshHasExpiry)
            if sshHasExpiry {
                DatePicker("到期日期", selection: $sshExpiredAt, displayedComponents: .date)
                Toggle("自动续费", isOn: $sshAutoRenewal)
                Stepper("续费周期: \(sshRenewalDays) 天", value: $sshRenewalDays, in: 1...365)
            }
            TextField("月流量配额 GB（可选，如 1000）", text: $sshQuotaGB)
                .keyboardType(.decimalPad)
        }
    }

    private func buildPanelAndSecrets() -> (PanelConfig, PanelSecrets) {
        let finalName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (selectedType == .ssh ? (sshHost.isEmpty ? "SSH 主机" : sshHost) : selectedType.displayName)
            : name

        let quotaBytes = Int64((Double(sshQuotaGB) ?? 0) * 1_073_741_824.0)
        let sshMeta: SSHHostMetadata? = selectedType == .ssh ? SSHHostMetadata(
            host: sshHost.trimmingCharacters(in: .whitespacesAndNewlines),
            port: Int(sshPort) ?? 22,
            username: sshUsername.isEmpty ? "root" : sshUsername,
            usePrivateKey: sshUsePrivateKey,
            trustedFingerprintSHA256: editingPanel?.sshMetadata?.trustedFingerprintSHA256,
            osKind: sshOSKind,
            expiredAt: sshHasExpiry ? sshExpiredAt : nil,
            autoRenewal: sshAutoRenewal,
            renewalCycleDays: sshRenewalDays,
            monthlyTrafficQuotaBytes: quotaBytes,
            region: sshRegion.isEmpty ? "US" : sshRegion
        ) : nil

        let resolvedAuthMode: AuthMode
        if selectedType == .ssh {
            resolvedAuthMode = sshUsePrivateKey ? .privateKey : .credentials
        } else if selectedType == .bandwagon {
            resolvedAuthMode = .apiKey
        } else {
            let allowed = supportedAuthModes(for: selectedType)
            resolvedAuthMode = allowed.contains(authMode) ? authMode : (allowed.first ?? .guest)
        }

        let panel = PanelConfig(
            id: editingPanel?.id ?? draftPanelID,
            name: finalName,
            type: selectedType,
            baseURL: baseURL,
            authMode: resolvedAuthMode,
            username: username,
            veid: veid,
            tempShareToken: tempShareToken,
            allowInsecureTLS: allowInsecureTLS,
            isEnabled: true,
            sshMetadata: sshMeta
        )

        let secrets = PanelSecrets(
            password: password.isEmpty ? nil : password,
            apiKey: apiKey.isEmpty ? nil : apiKey,
            sessionCookie: nil,
            privateKeyPEM: sshPrivateKeyPEM.isEmpty ? nil : sshPrivateKeyPEM,
            privateKeyPassphrase: sshKeyPassphrase.isEmpty ? nil : sshKeyPassphrase,
            twoFactorSecret: twoFactorCode.isEmpty ? nil : twoFactorCode,
            cfCookies: cfCookies,
            cfUserAgent: cfUserAgent
        )
        return (panel, secrets)
    }

    private func testConnection() async {
        isTesting = true
        testStatusMessage = nil
        pendingCFChallengeURL = nil
        defer { isTesting = false }
        let (panel, secrets) = buildPanelAndSecrets()
        let adapter = PanelAdapterFactory.makeAdapter(for: panel)
        do {
            let authedSecrets = try await adapter.authenticate(secrets: secrets)
            let nodes = try await adapter.fetchNodes(secrets: authedSecrets)
            testStatusMessage = "连接成功！共发现 \(nodes.count) 个节点。"
        } catch PanelAdapterError.cloudflareChallenge(let challengeURL, let msg) {
            pendingCFChallengeURL = URL(string: panel.normalizedBaseURL) ?? challengeURL
            testStatusMessage = "\(msg)。请点击下方按钮手动完成验证。"
        } catch {
            testStatusMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    private func saveAndClose() async {
        let (panel, secrets) = buildPanelAndSecrets()
        await appState.addOrUpdatePanel(panel, secrets: secrets)
        dismiss()
    }

    private func loadExisting() {
        guard let p = editingPanel else { return }
        draftPanelID = p.id
        selectedType = p.type
        name = p.name
        baseURL = p.baseURL
        authMode = p.authMode
        username = p.username
        veid = p.veid
        tempShareToken = p.tempShareToken
        allowInsecureTLS = p.allowInsecureTLS
        if let meta = p.sshMetadata {
            sshHost = meta.host
            sshPort = "\(meta.port)"
            sshUsername = meta.username
            sshOSKind = meta.osKind
            sshUsePrivateKey = meta.usePrivateKey
            sshRegion = meta.region
            sshHasExpiry = meta.expiredAt != nil
            sshExpiredAt = meta.expiredAt ?? Date()
            sshAutoRenewal = meta.autoRenewal
            sshRenewalDays = meta.renewalCycleDays
            if meta.monthlyTrafficQuotaBytes > 0 {
                sshQuotaGB = String(format: "%.0f", Double(meta.monthlyTrafficQuotaBytes) / 1_073_741_824.0)
            }
        }
        Task {
            if let sec = await KeychainStore.shared.loadSecrets(for: p.id) {
                password = sec.password ?? ""
                apiKey = sec.apiKey ?? ""
                sshPrivateKeyPEM = sec.privateKeyPEM ?? ""
                sshKeyPassphrase = sec.privateKeyPassphrase ?? ""
                cfCookies = sec.cfCookies
                cfUserAgent = sec.cfUserAgent
                if (sec.cfCookies?.isEmpty == false) || (sec.cfUserAgent?.isEmpty == false) {
                    cfClearedHost = URL(string: p.normalizedBaseURL)?.host?.lowercased()
                }
            }
        }
    }
}
