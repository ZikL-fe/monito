import SwiftUI

struct NodeConfigView: View {
    @EnvironmentObject private var appState: AppState
    let node: ServerNode

    enum RemarkMode: Int, CaseIterable {
        case customFields = 0
        case rawText = 1
    }

    @State private var remarkMode: RemarkMode = .customFields
    @State private var startDate: Date = Date()
    @State private var hasExpiry: Bool = true
    @State private var expiredAt: Date = Date().addingTimeInterval(86_400 * 30)
    @State private var autoRenewal: Bool = false
    @State private var billingCycleDays: Int = 30
    @State private var priceText: String = "0"
    @State private var currency: String = "USD"

    // Plan Config
    @State private var bandwidth: String = ""
    @State private var trafficQuotaText: String = ""
    @State private var trafficLimitType: TrafficLimitType = .max
    @State private var hasPublicIPv4: Bool = true
    @State private var hasPublicIPv6: Bool = false
    @State private var routesText: String = ""
    @State private var extraTagsText: String = ""
    @State private var rawRemarkText: String = ""
    @State private var adminRemarkText: String = ""

    @State private var loadedBilling: BillingAndPlanConfig?
    @State private var isLoadingRemote = false
    @State private var isSaving = false
    @State private var saveFeedback: String?
    @State private var saveSucceeded = true

    private static let presetCycleDays: [(Int, String)] = [
        (0, "一次性"),
        (1, "天"),
        (7, "周"),
        (30, "月"),
        (90, "季"),
        (180, "半年"),
        (365, "年"),
        (730, "两年")
    ]

    private static let presetCurrencies: [String] = [
        "$", "¥", "€", "£", "HK$", "NT$", "USD", "CNY", "EUR", "HKD"
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                HStack(spacing: 10) {
                    if isLoadingRemote {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("同步最新配置...")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button {
                        Task { await saveChanges() }
                    } label: {
                        Text(isSaving ? "保存中..." : "保存")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .serverMonitoPillGlass()
                    }
                    .disabled(isSaving || isLoadingRemote || !node.capabilities.supportsConfigEdit)
                }

                if let saveFeedback {
                    let color: Color = saveSucceeded ? .green : .red
                    Text(saveFeedback)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(color)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(color.opacity(0.12), in: Capsule())
                }

                // Public Remark Mode Selector (Poster 5)
                HStack(spacing: 8) {
                    Text("公开备注")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 4)
                    Picker("公开备注模式", selection: $remarkMode) {
                        Text("自定义字段").tag(RemarkMode.customFields)
                        Text("原始文本").tag(RemarkMode.rawText)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
                .padding(16)
                .serverMonitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)

                if remarkMode == .rawText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("原始文本 / JSON")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $rawRemarkText)
                            .font(.system(.footnote, design: .monospaced))
                            .frame(minHeight: 140)
                    }
                    .padding(16)
                    .serverMonitoCard(cornerRadius: 20, isGlass: appState.appearance.enableLiquidGlass)
                }

                // Billing Info Card (Poster 5)
                VStack(alignment: .leading, spacing: 12) {
                    Text("账单信息")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    DatePicker("开始时间", selection: $startDate, displayedComponents: .date)
                        .font(.subheadline)

                    Divider()

                    if hasExpiry {
                        DatePicker("结束时间", selection: $expiredAt, displayedComponents: .date)
                            .font(.subheadline)
                    } else {
                        HStack {
                            Text("结束时间").font(.subheadline)
                            Spacer()
                            Text("不过期").foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        Text("结束时间操作")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Button("不过期") {
                            hasExpiry = false
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .lineLimit(1)
                        .fixedSize()
                        Button("清除日期") {
                            hasExpiry = true
                            expiredAt = Date().addingTimeInterval(86_400 * 30)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .lineLimit(1)
                        .fixedSize()
                    }

                    Divider()

                    Toggle("自动续费", isOn: $autoRenewal)
                        .font(.subheadline)

                    Divider()

                    HStack {
                        Text("周期")
                            .font(.subheadline)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        Picker("周期", selection: $billingCycleDays) {
                            ForEach(Self.presetCycleDays, id: \.0) { item in
                                Text(item.1).tag(item.0)
                            }
                            if !Self.presetCycleDays.contains(where: { $0.0 == billingCycleDays }) {
                                Text("\(billingCycleDays) 天").tag(billingCycleDays)
                            }
                        }
                        .pickerStyle(.menu)
                    }

                    Divider()

                    HStack(spacing: 8) {
                        Text("金额快捷")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 4)
                        Button("免费") { priceText = "0" }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .lineLimit(1)
                            .fixedSize()
                        Button("按量付费") { priceText = "-1" }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .lineLimit(1)
                            .fixedSize()
                    }

                    HStack {
                        Text("金额")
                            .font(.subheadline)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        TextField("0.00", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                        Picker("币种", selection: $currency) {
                            ForEach(Self.presetCurrencies, id: \.self) { sym in
                                Text(sym).tag(sym)
                            }
                            if !Self.presetCurrencies.contains(currency) && !currency.isEmpty {
                                Text(currency).tag(currency)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(16)
                .serverMonitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)

                // Plan Config Card (Poster 5)
                VStack(alignment: .leading, spacing: 12) {
                    Text("套餐配置")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    configTextField("带宽", placeholder: "如 30Mbps / 1Gbps", text: $bandwidth)
                    Divider()
                    configTextField("流量配额 (GB)", placeholder: "如 1000", text: $trafficQuotaText)
                    Divider()
                    HStack {
                        Text("流量类型")
                            .font(.subheadline)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        Picker("流量类型", selection: $trafficLimitType) {
                            ForEach(TrafficLimitType.allCases) { t in
                                Text(t.title).tag(t)
                            }
                        }
                        .labelsHidden()
                    }
                    Divider()
                    Toggle("公网 IPv4", isOn: $hasPublicIPv4).font(.subheadline)
                    Divider()
                    Toggle("公网 IPv6", isOn: $hasPublicIPv6).font(.subheadline)
                    Divider()
                    configTextField("网络路由", placeholder: "以英文逗号分隔多个", text: $routesText)
                    Divider()
                    configTextField("标签", placeholder: "以逗号或分号分隔", text: $extraTagsText)
                    Divider()
                    configTextField("私有备注", placeholder: "仅管理员可见备注", text: $adminRemarkText)
                }
                .padding(16)
                .serverMonitoCard(cornerRadius: 22, isGlass: appState.appearance.enableLiquidGlass)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, 108)
        }
        .task(id: node.id) {
            await loadConfig()
        }
    }

    private func configTextField(_ title: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.subheadline)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 6)
            TextField(placeholder, text: text)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
        }
    }

    private func loadConfig() async {
        loadFromBilling(node.billing)
        guard node.capabilities.supportsConfigEdit,
              let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            return
        }
        isLoadingRemote = true
        defer { isLoadingRemote = false }

        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        if let remoteBilling = try? await adapter.fetchNodeConfig(node: node, secrets: secrets) {
            loadFromBilling(remoteBilling)
        }
    }

    private func loadFromBilling(_ b: BillingAndPlanConfig) {
        loadedBilling = b
        startDate = b.startDate ?? Date()
        if let exp = b.expiredAt {
            hasExpiry = true
            expiredAt = exp
        } else {
            hasExpiry = false
        }
        autoRenewal = b.autoRenewal
        billingCycleDays = max(0, b.billingCycleDays)
        priceText = Self.formatPrice(b.price)
        currency = b.currency.isEmpty ? "$" : b.currency
        bandwidth = b.bandwidth
        trafficQuotaText = Self.formatQuotaGB(bytes: b.trafficLimitBytes)
        trafficLimitType = b.trafficLimitType
        hasPublicIPv4 = b.hasPublicIPv4
        hasPublicIPv6 = b.hasPublicIPv6
        routesText = b.networkRoutes.joined(separator: ",")
        extraTagsText = b.extraTags.joined(separator: ",")
        rawRemarkText = b.publicRemarkRaw
        adminRemarkText = b.adminRemark

        if !b.publicRemarkRaw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !Self.isStructuredRemarkJSON(b.publicRemarkRaw) {
            remarkMode = .rawText
        } else {
            remarkMode = .customFields
        }
    }

    private static func isStructuredRemarkJSON(_ raw: String) -> Bool {
        guard let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return false
        }
        return dict["bandwidth"] != nil || dict["route"] != nil || dict["routes"] != nil || dict["ipv4"] != nil || dict["ipv6"] != nil
    }

    private static func formatPrice(_ price: Double) -> String {
        if price == 0 { return "0" }
        if price == -1 { return "-1" }
        if abs(price.rounded() - price) < 0.0001 {
            return String(format: "%.0f", price)
        }
        return String(format: "%.2f", price)
    }

    private static func formatQuotaGB(bytes: Int64) -> String {
        guard bytes > 0 else { return "" }
        let gb = Double(bytes) / 1_073_741_824.0
        if abs(gb.rounded() - gb) < 0.001 {
            return String(format: "%.0f", gb.rounded())
        }
        let formatted = String(format: "%.2f", gb)
        return formatted
            .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
    }

    private func saveChanges() async {
        isSaving = true
        saveFeedback = nil
        defer { isSaving = false }

        let trimmedQuota = trafficQuotaText.trimmingCharacters(in: .whitespacesAndNewlines)
        let quotaBytes: Int64
        if let loaded = loadedBilling,
           trimmedQuota == Self.formatQuotaGB(bytes: loaded.trafficLimitBytes) {
            // Preserve exact byte count when user didn't modify traffic quota
            quotaBytes = loaded.trafficLimitBytes
        } else {
            let quotaGB = Double(trimmedQuota) ?? 0
            quotaBytes = Int64((max(0, quotaGB) * 1_073_741_824.0).rounded())
        }

        let routes = routesText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let tags = extraTagsText
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var remarkOut = rawRemarkText
        if remarkMode == .customFields {
            let trimmedRaw = rawRemarkText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = trimmedRaw.data(using: .utf8),
               var existingDict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                existingDict["bandwidth"] = bandwidth
                existingDict["route"] = routes.joined(separator: ",")
                existingDict["ipv4"] = hasPublicIPv4
                existingDict["ipv6"] = hasPublicIPv6
                if let merged = try? JSONSerialization.data(withJSONObject: existingDict),
                   let str = String(data: merged, encoding: .utf8) {
                    remarkOut = str
                }
            } else if !bandwidth.isEmpty || !routes.isEmpty || !trimmedRaw.isEmpty {
                let dict: [String: Any] = [
                    "bandwidth": bandwidth,
                    "route": routes.joined(separator: ","),
                    "ipv4": hasPublicIPv4,
                    "ipv6": hasPublicIPv6
                ]
                if let data = try? JSONSerialization.data(withJSONObject: dict),
                   let str = String(data: data, encoding: .utf8) {
                    remarkOut = str
                }
            } else {
                remarkOut = ""
            }
        }

        let trimmedPrice = priceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPrice = Double(trimmedPrice) ?? (loadedBilling?.price ?? 0)

        let updatedBilling = BillingAndPlanConfig(
            startDate: startDate,
            expiredAt: hasExpiry ? expiredAt : nil,
            autoRenewal: autoRenewal,
            billingCycleDays: max(0, billingCycleDays),
            price: parsedPrice,
            currency: currency.isEmpty ? "$" : currency,
            bandwidth: bandwidth,
            trafficLimitBytes: quotaBytes,
            trafficLimitType: trafficLimitType,
            hasPublicIPv4: hasPublicIPv4,
            hasPublicIPv6: hasPublicIPv6,
            networkRoutes: routes,
            extraTags: tags,
            publicRemarkRaw: remarkOut,
            adminRemark: adminRemarkText
        )

        guard let panelIndex = appState.panels.firstIndex(where: { $0.id == node.panelId }) else { return }
        let panel = appState.panels[panelIndex]

        if panel.type == .ssh {
            appState.panels[panelIndex].sshMetadata?.expiredAt = updatedBilling.expiredAt
            appState.panels[panelIndex].sshMetadata?.autoRenewal = updatedBilling.autoRenewal
            appState.panels[panelIndex].sshMetadata?.renewalCycleDays = updatedBilling.billingCycleDays
            appState.panels[panelIndex].sshMetadata?.monthlyTrafficQuotaBytes = updatedBilling.trafficLimitBytes
            appState.panels[panelIndex].sshMetadata?.price = updatedBilling.price
            appState.panels[panelIndex].sshMetadata?.currency = updatedBilling.currency
            appState.saveToDisk()
        }

        let adapter = PanelAdapterFactory.makeAdapter(
            for: panel,
            timeoutSeconds: TimeInterval(appState.appearance.requestTimeoutSeconds),
            customHeaders: appState.appearance.enabledCustomHeaderDictionary
        )
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        do {
            try await adapter.updateNodeConfig(node: node, billing: updatedBilling, secrets: secrets)
            loadedBilling = updatedBilling
            appState.applyLocalNodeBilling(updatedBilling, for: node)
            saveSucceeded = true
            saveFeedback = "已保存并同步"
            await appState.refreshPanel(panel)
        } catch {
            if panel.type == .ssh {
                appState.applyLocalNodeBilling(updatedBilling, for: node)
                saveSucceeded = true
                saveFeedback = "已保存到本地 SSH 配置"
                await appState.refreshPanel(panel)
            } else {
                saveSucceeded = false
                saveFeedback = "保存失败: \(error.localizedDescription)"
            }
        }
    }
}
