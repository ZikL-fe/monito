import SwiftUI

// MARK: - Settings & Sync View

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var editingPanel: PanelConfig?
    @State private var isShowingAddPanel = false
    @State private var isShowingAddWebDAV = false
    @State private var syncStatusText: String?
    @State private var iCloudAvailable = false

    var body: some View {
        NavigationStack {
            Form {
                Section("外观设置") {
                    Picker("主题模式", selection: $appState.appearance.themeMode) {
                        ForEach(AppThemeMode.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    Picker("节点卡片样式", selection: $appState.appearance.cardStyle) {
                        ForEach(CardStyle.allCases) { s in
                            Text(s.title).tag(s)
                        }
                    }
                    Picker("国家旗帜样式", selection: $appState.appearance.flagStyle) {
                        ForEach(FlagStyle.allCases) { f in
                            Text(f.title).tag(f)
                        }
                    }
                    Toggle("节点页显示汇总流量", isOn: $appState.appearance.showAggregatedTraffic)
                    Toggle("显示 CPU 温度", isOn: $appState.appearance.showCPUTemperature)
                    Toggle("Liquid Glass 毛玻璃材质", isOn: $appState.appearance.enableLiquidGlass)
                }

                Section("已添加的面板与主机") {
                    ForEach(appState.panels) { panel in
                        HStack {
                            Image(systemName: panel.type.symbolName)
                                .foregroundStyle(.blue)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(panel.name).font(.headline)
                                Text("\(panel.type.displayName) · \(panel.type == .ssh ? (panel.sshMetadata?.host ?? "") : panel.baseURL)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("编辑") { editingPanel = panel }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            appState.deletePanel(appState.panels[idx].id)
                        }
                    }
                    Button {
                        isShowingAddPanel = true
                    } label: {
                        Label("添加新面板 / SSH 主机", systemImage: "plus.circle")
                    }
                }

                Section("数据同步（iCloud 与 WebDAV）") {
                    Toggle("同步时包含受支持的 API 凭据", isOn: $appState.appearance.includeCredentialsInSync)

                    HStack {
                        Label("iCloud 同步", systemImage: "icloud")
                        Spacer()
                        Text(iCloudAvailable ? "可用" : "不可用（未签名包限制）")
                            .font(.caption)
                            .foregroundStyle(iCloudAvailable ? .green : .secondary)
                    }
                    if iCloudAvailable {
                        HStack {
                            Button("上传到 iCloud") { Task { await syncUploadiCloud() } }
                            Spacer()
                            Button("从 iCloud 恢复") { Task { await syncDownloadiCloud() } }
                        }
                    }

                    ForEach(appState.webdavTargets) { target in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(target.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Button("上传") { Task { await pushWebDAV(target) } }
                                    .buttonStyle(.bordered).controlSize(.mini)
                                Button("拉取") { Task { await pullWebDAV(target) } }
                                    .buttonStyle(.bordered).controlSize(.mini)
                            }
                            Text(target.endpointURL + target.remotePath)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            let id = appState.webdavTargets[idx].id
                            Task { await KeychainStore.shared.deleteWebDAVPassword(for: id) }
                        }
                        appState.webdavTargets.remove(atOffsets: offsets)
                        appState.saveToDisk()
                    }

                    Button {
                        isShowingAddWebDAV = true
                    } label: {
                        Label("添加 WebDAV 同步目标", systemImage: "externaldrive.badge.plus")
                    }

                    if let syncStatusText {
                        Text(syncStatusText)
                            .font(.caption)
                            .foregroundStyle(.blue)
                    }
                }

                Section("高级设置 · 通知与到期提醒") {
                    Toggle("开启服务器到期前本地通知", isOn: $appState.appearance.enableExpiryReminders)
                    if appState.appearance.enableExpiryReminders {
                        Stepper("提前 \(appState.appearance.expiryReminderDaysBefore) 天提醒", value: $appState.appearance.expiryReminderDaysBefore, in: 1...30)
                        Button("请求通知权限并立即调度") {
                            Task {
                                let granted = await NotificationService.shared.requestAuthorization()
                                await NotificationService.shared.scheduleExpiryNotifications(
                                    for: appState.allNodes,
                                    daysBefore: appState.appearance.expiryReminderDaysBefore
                                )
                                syncStatusText = granted ? "通知权限已开启并更新提醒计划" : "请在系统设置中允许通知"
                            }
                        }
                    }
                }

                Section("关于 Monito") {
                    LabeledContent("版本", value: "1.2.4 (Open Clone)")
                    LabeledContent("高级功能", value: "全部内置已解锁")
                    LabeledContent("构建方式", value: "GitHub Actions Unsigned IPA")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        appState.saveToDisk()
                        dismiss()
                    }
                }
            }
            .task {
                iCloudAvailable = await iCloudSyncService.shared.isAvailable()
            }
            .onChange(of: appState.appearance) { _, _ in
                appState.saveToDisk()
            }
            .sheet(item: $editingPanel) { p in
                AddPanelSheet(editingPanel: p)
            }
            .sheet(isPresented: $isShowingAddPanel) {
                AddPanelSheet()
            }
            .sheet(isPresented: $isShowingAddWebDAV) {
                AddWebDAVSheet()
            }
        }
    }

    private func syncUploadiCloud() async {
        let payload = await appState.buildSyncPayload()
        do {
            try await iCloudSyncService.shared.upload(payload: payload)
            syncStatusText = "已上传到 iCloud"
        } catch {
            syncStatusText = error.localizedDescription
        }
    }

    private func syncDownloadiCloud() async {
        do {
            let payload = try await iCloudSyncService.shared.download()
            await appState.applySyncPayload(payload)
            syncStatusText = "已从 iCloud 恢复"
        } catch {
            syncStatusText = error.localizedDescription
        }
    }

    private func pushWebDAV(_ target: WebDAVSyncTarget) async {
        let payload = await appState.buildSyncPayload()
        let pwd = await KeychainStore.shared.loadWebDAVPassword(for: target.id) ?? ""
        do {
            try await WebDAVSyncService.shared.upload(payload: payload, to: target, password: pwd)
            syncStatusText = "已同步到 \(target.name)"
        } catch {
            syncStatusText = error.localizedDescription
        }
    }

    private func pullWebDAV(_ target: WebDAVSyncTarget) async {
        let pwd = await KeychainStore.shared.loadWebDAVPassword(for: target.id) ?? ""
        do {
            let payload = try await WebDAVSyncService.shared.download(from: target, password: pwd)
            await appState.applySyncPayload(payload)
            syncStatusText = "已从 \(target.name) 拉取配置"
        } catch {
            syncStatusText = error.localizedDescription
        }
    }
}

private struct AddWebDAVSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var name = "我的 WebDAV"
    @State private var endpointURL = "https://dav.example.com/dav"
    @State private var username = ""
    @State private var password = ""
    @State private var remotePath = "/monito-sync.json"

    var body: some View {
        NavigationStack {
            Form {
                TextField("名称", text: $name)
                TextField("WebDAV 服务器地址", text: $endpointURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                SecureField("密码", text: $password)
                TextField("远端路径", text: $remotePath)
                    .textInputAutocapitalization(.never)
            }
            .navigationTitle("添加 WebDAV 目标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let target = WebDAVSyncTarget(name: name, endpointURL: endpointURL, username: username, remotePath: remotePath)
                        appState.webdavTargets.append(target)
                        appState.saveToDisk()
                        Task { try? await KeychainStore.shared.saveWebDAVPassword(password, for: target.id) }
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Local Notification Inbox View (v1.2.1)

struct InboxView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var testTitle = ""
    @State private var testBody = ""

    var body: some View {
        NavigationStack {
            List {
                if appState.inbox.isEmpty {
                    ContentUnavailableView("收件箱为空", systemImage: "tray", description: Text("服务器到期提醒、离线通知与自定义 Webhook 消息将显示在这里。"))
                } else {
                    ForEach(appState.inbox) { msg in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if !msg.isRead {
                                    Circle().fill(.blue).frame(width: 8, height: 8)
                                }
                                Text(msg.title).font(.headline)
                                Spacer()
                                Text(msg.createdAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Text(msg.body).font(.subheadline).foregroundStyle(.secondary)
                            Text("来源: \(msg.source)").font(.caption2).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 3)
                    }
                    .onDelete { offsets in
                        appState.inbox.remove(atOffsets: offsets)
                        appState.saveToDisk()
                    }
                }

                Section("本地测试推送 / Webhook 模拟") {
                    TextField("通知标题", text: $testTitle)
                    TextField("通知正文", text: $testBody)
                    Button("发送测试通知到本地收件箱") {
                        let t = testTitle.isEmpty ? "节点告警测试" : testTitle
                        let b = testBody.isEmpty ? "来自 Monito 脚本的测试推送消息" : testBody
                        appState.appendInboxMessage(title: t, body: b, source: "webhook")
                        testTitle = ""
                        testBody = ""
                    }
                }
            }
            .navigationTitle("通知收件箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("全部已读") {
                        for idx in appState.inbox.indices { appState.inbox[idx].isRead = true }
                        appState.saveToDisk()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
