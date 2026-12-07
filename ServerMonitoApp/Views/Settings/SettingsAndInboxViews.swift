import SwiftUI

// MARK: - Settings & Sync View (Matches IMG_0147 & IMG_0149)

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var isEmbeddedInTab: Bool = false

    @State private var isSyncing = false
    @State private var syncFeedbackText: String?
    @State private var iCloudAvailable = false

    var body: some View {
        Group {
            if isEmbeddedInTab {
                settingsBody
            } else {
                NavigationStack {
                    settingsBody
                        .enableInteractivePopGesture()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") {
                                    appState.saveToDisk()
                                    dismiss()
                                }
                            }
                        }
                }
            }
        }
        .task {
            iCloudAvailable = await iCloudSyncService.shared.isAvailable()
        }
        .onChange(of: appState.appearance) { _, _ in
            appState.saveToDisk()
        }
    }

    private var settingsBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header Title
                Text("设置")
                    .font(.headline.weight(.bold))
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 8)

                // Section 1: 面板管理
                settingsSection(title: "面板管理") {
                    NavigationLink {
                        PanelManagementView()
                    } label: {
                        settingsNavRow(
                            icon: "rectangle.stack",
                            tint: Color(hex: "#2563EB"),
                            title: "面板管理",
                            subtitle: "添加、编辑和切换监控面板"
                        )
                    }
                    .buttonStyle(.plain)

                    rowDivider

                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        settingsNavRow(
                            icon: "slider.horizontal.3",
                            tint: Color(hex: "#6366F1"),
                            title: "高级设置",
                            subtitle: "到期提醒、流量统计"
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Section 2: 通知
                settingsSection(title: "通知") {
                    NavigationLink {
                        InboxView()
                    } label: {
                        settingsNavRow(
                            icon: "bell.fill",
                            tint: Color(hex: "#EF4444"),
                            title: "通知",
                            subtitle: "推送 API 与本地收件箱",
                            trailingText: appState.unreadInboxCount > 0 ? "\(appState.unreadInboxCount)" : nil
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Section 3: 数据同步
                settingsSection(title: "数据同步") {
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemName: "icloud.fill", tint: Color(hex: "#38BDF8"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("iCloud 同步")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(iCloudSubtitleText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Toggle("", isOn: $appState.appearance.enableiCloudSync)
                            .labelsHidden()
                            .tint(Color(hex: "#2563EB"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    rowDivider

                    HStack(spacing: 12) {
                        NavigationLink {
                            WebDAVSettingsView()
                        } label: {
                            HStack(spacing: 12) {
                                SettingsIconBadge(systemName: "icloud.and.arrow.up.fill", tint: Color(hex: "#6366F1"))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("WebDAV 同步")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(webdavSubtitleText)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                            }
                        }
                        .buttonStyle(.plain)

                        Toggle("", isOn: $appState.appearance.enableWebDAVSync)
                            .labelsHidden()
                            .tint(Color(hex: "#2563EB"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    rowDivider

                    Button {
                        Task { await triggerManualSync() }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsIconBadge(systemName: "arrow.triangle.2.circlepath", tint: Color(hex: "#2563EB"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("立即同步")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(syncFeedbackText ?? "合并数据并同步到 iCloud 和 WebDAV")
                                    .font(.caption)
                                    .foregroundStyle(syncFeedbackText != nil ? Color(hex: "#2563EB") : .secondary)
                                    .lineLimit(2)
                            }
                            Spacer(minLength: 8)
                            if isSyncing {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isSyncing)
                }

                // Section 4: 工具
                settingsSection(title: "工具") {
                    // Timeout Stepper Row: 超时时间（秒） [- 30 +]
                    HStack(spacing: 12) {
                        SettingsIconBadge(systemName: "timer", tint: Color(hex: "#2563EB"))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("超时时间（秒）")
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("连接、发送与接收请求的等待时间")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        HStack(spacing: 10) {
                            Button {
                                appState.appearance.requestTimeoutSeconds = max(5, appState.appearance.requestTimeoutSeconds - 5)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 28, height: 28)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            Text("\(appState.appearance.requestTimeoutSeconds)")
                                .font(.body.weight(.semibold).monospacedDigit())
                                .frame(minWidth: 24)

                            Button {
                                appState.appearance.requestTimeoutSeconds = min(120, appState.appearance.requestTimeoutSeconds + 5)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.primary)
                                    .frame(width: 28, height: 28)
                                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                        .fixedSize()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)

                    rowDivider

                    NavigationLink {
                        CustomHeadersEditorView()
                    } label: {
                        let enabledCount = appState.appearance.customHeaders.filter(\.isEnabled).count
                        let totalCount = appState.appearance.customHeaders.count
                        settingsNavRow(
                            icon: "text.badge.plus",
                            tint: Color(hex: "#38BDF8"),
                            badgeText: "HEA",
                            title: "自定义 Header",
                            subtitle: totalCount == 0 ? "未配置" : "已启用 \(enabledCount)/\(totalCount) 项",
                            trailingText: totalCount == 0 ? "添加" : "管理"
                        )
                    }
                    .buttonStyle(.plain)

                    rowDivider

                    NavigationLink {
                        TerminalSnippetsView()
                    } label: {
                        settingsNavRow(
                            icon: "chevron.left.forwardslash.chevron.right",
                            tint: Color(hex: "#8B5CF6"),
                            title: "终端脚本",
                            subtitle: "管理可复用的终端命令",
                            trailingText: "\(appState.snippets.count)"
                        )
                    }
                    .buttonStyle(.plain)
                }

                // Section 5: 外观 (IMG_0149)
                settingsSection(title: "外观") {
                    menuPickerRow(
                        icon: "circle.lefthalf.filled",
                        tint: Color(hex: "#6366F1"),
                        title: "外观主题",
                        valueText: appState.appearance.themeMode.title
                    ) {
                        ForEach(AppThemeMode.allCases) { mode in
                            Button {
                                appState.appearance.themeMode = mode
                            } label: {
                                Label(mode.title, systemImage: appState.appearance.themeMode == mode ? "checkmark" : "")
                            }
                        }
                    }

                    rowDivider

                    menuPickerRow(
                        icon: "square.grid.2x2",
                        tint: Color(hex: "#EC4899"),
                        title: "卡片外观",
                        valueText: appState.appearance.cardStyle.title
                    ) {
                        ForEach(CardStyle.allCases) { style in
                            Button {
                                appState.appearance.cardStyle = style
                            } label: {
                                Label(style.title, systemImage: appState.appearance.cardStyle == style ? "checkmark" : "")
                            }
                        }
                    }

                    rowDivider

                    menuPickerRow(
                        icon: "list.bullet.rectangle",
                        tint: Color(hex: "#3B82F6"),
                        title: "文件视图",
                        valueText: appState.appearance.fileViewMode.title
                    ) {
                        ForEach(FileViewMode.allCases, id: \.self) { mode in
                            Button {
                                appState.appearance.fileViewMode = mode
                            } label: {
                                Label(mode.title, systemImage: appState.appearance.fileViewMode == mode ? "checkmark" : "")
                            }
                        }
                    }

                    rowDivider

                    toggleRow(
                        icon: "square.3.layers.3d",
                        tint: Color(hex: "#8B5CF6"),
                        title: "折叠卡片",
                        isOn: $appState.appearance.collapseCards
                    )

                    rowDivider

                    toggleRow(
                        icon: "arrow.up.arrow.down",
                        tint: Color(hex: "#2563EB"),
                        title: "汇总流量",
                        isOn: $appState.appearance.showAggregatedTraffic
                    )

                    rowDivider

                    menuPickerRow(
                        icon: "waveform.path.ecg",
                        tint: Color(hex: "#10B981"),
                        title: "延迟与丢包展示",
                        valueText: appState.appearance.showPingAndLoss ? appState.appearance.pingDisplayMode.title : "已隐藏"
                    ) {
                        ForEach(PingDisplayMode.allCases) { mode in
                            Button {
                                appState.appearance.showPingAndLoss = true
                                appState.appearance.pingDisplayMode = mode
                            } label: {
                                Label(mode.title, systemImage: (appState.appearance.showPingAndLoss && appState.appearance.pingDisplayMode == mode) ? "checkmark" : "")
                            }
                        }
                        Divider()
                        Button {
                            appState.appearance.showPingAndLoss.toggle()
                        } label: {
                            Label(appState.appearance.showPingAndLoss ? "隐藏延迟与丢包卡片" : "显示延迟与丢包卡片", systemImage: appState.appearance.showPingAndLoss ? "eye.slash" : "eye")
                        }
                    }

                    rowDivider

                    menuPickerRow(
                        icon: "flag.fill",
                        tint: Color(hex: "#38BDF8"),
                        title: "旗帜样式",
                        valueText: appState.appearance.flagStyle.title
                    ) {
                        ForEach(FlagStyle.allCases) { style in
                            Button {
                                appState.appearance.flagStyle = style
                            } label: {
                                Label(style.title, systemImage: appState.appearance.flagStyle == style ? "checkmark" : "")
                            }
                        }
                    }

                    rowDivider

                    menuPickerRow(
                        icon: "app.dashed",
                        tint: Color(hex: "#F59E0B"),
                        title: "应用图标",
                        valueText: appState.appearance.appIconStyle.title
                    ) {
                        ForEach(AppIconStyle.allCases) { style in
                            Button {
                                appState.appearance.appIconStyle = style
                            } label: {
                                Label(style.title, systemImage: appState.appearance.appIconStyle == style ? "checkmark" : "")
                            }
                        }
                    }

                    rowDivider

                    menuPickerRow(
                        icon: "globe",
                        tint: Color(hex: "#10B981"),
                        title: "应用语言",
                        valueText: appState.appearance.appLanguage.title
                    ) {
                        ForEach(AppLanguageMode.allCases) { lang in
                            Button {
                                appState.appearance.appLanguage = lang
                            } label: {
                                Label(lang.title, systemImage: appState.appearance.appLanguage == lang ? "checkmark" : "")
                            }
                        }
                    }
                }

                // Section 6: 关于 (IMG_0149)
                settingsSection(title: "关于") {
                    NavigationLink {
                        LegalInfoView(kind: .terms)
                    } label: {
                        settingsNavRow(
                            icon: "doc.text",
                            tint: Color(hex: "#2563EB"),
                            title: "使用协议"
                        )
                    }
                    .buttonStyle(.plain)

                    rowDivider

                    NavigationLink {
                        LegalInfoView(kind: .privacy)
                    } label: {
                        settingsNavRow(
                            icon: "lock.shield",
                            tint: Color(hex: "#16A34A"),
                            title: "隐私政策"
                        )
                    }
                    .buttonStyle(.plain)

                    rowDivider

                    HStack(spacing: 12) {
                        SettingsIconBadge(systemName: "info.circle", tint: .secondary)
                        Text("版本")
                            .font(.body.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.2.8")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, isEmbeddedInTab ? 104 : 32)
        }
        .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
        .toolbar(isEmbeddedInTab ? .hidden : .visible, for: .navigationBar)
    }

    // MARK: - Helpers

    private var iCloudSubtitleText: String {
        if let date = appState.appearance.lastSyncedAt {
            let f = DateFormatter()
            f.dateFormat = "yyyy/MM/dd HH:mm"
            return "上次同步: \(f.string(from: date))"
        }
        if appState.appearance.enableiCloudSync {
            return iCloudAvailable ? "已启用，等待首次同步" : "当前未登录 iCloud 或未签名限制"
        }
        return iCloudAvailable ? "自动同步面板、分组与设置" : "未签名环境受限，建议使用 WebDAV"
    }

    private var webdavSubtitleText: String {
        if appState.appearance.enableWebDAVSync {
            if let date = appState.appearance.lastSyncedAt, !appState.webdavTargets.isEmpty {
                let f = DateFormatter()
                f.dateFormat = "yyyy/MM/dd HH:mm"
                return "上次同步: \(f.string(from: date))"
            }
            return appState.webdavTargets.isEmpty ? "已启用，请点击添加目标" : "已启用，等待首次同步"
        }
        return appState.webdavTargets.isEmpty ? "未配置 WebDAV 目标" : "已配置 \(appState.webdavTargets.count) 个目标"
    }

    private func triggerManualSync() async {
        isSyncing = true
        let message = await appState.performManualSync()
        syncFeedbackText = message
        isSyncing = false
    }

    @ViewBuilder
    private func settingsSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)

            VStack(spacing: 0) {
                content()
            }
            .serverMonitoCard(cornerRadius: 20, isGlass: false)
        }
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 58)
            .opacity(0.45)
    }

    private func settingsNavRow(
        icon: String,
        tint: Color,
        badgeText: String? = nil,
        title: String,
        subtitle: String? = nil,
        trailingText: String? = nil
    ) -> some View {
        HStack(spacing: 12) {
            SettingsIconBadge(systemName: icon, tint: tint, badgeText: badgeText)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let trailingText {
                Text(trailingText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private func toggleRow(
        icon: String,
        tint: Color,
        title: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 12) {
            SettingsIconBadge(systemName: icon, tint: tint)
            Text(title)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Color(hex: "#2563EB"))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func menuPickerRow<MenuContent: View>(
        icon: String,
        tint: Color,
        title: String,
        valueText: String,
        @ViewBuilder menuContent: () -> MenuContent
    ) -> some View {
        Menu {
            menuContent()
        } label: {
            HStack(spacing: 12) {
                SettingsIconBadge(systemName: icon, tint: tint)
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Text(valueText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private extension FileViewMode {
    var title: String {
        switch self {
        case .list: return "列表视图"
        case .grid: return "网格视图"
        }
    }
}

// MARK: - Panel Management View

struct PanelManagementView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var editingPanel: PanelConfig?
    @State private var isShowingAddPanel = false

    var body: some View {
        List {
            Section("已配置的面板与主机") {
                if appState.panels.isEmpty {
                    ContentUnavailableView("暂无面板", systemImage: "server.rack", description: Text("点击右上角 + 添加 Komari、哪吒或 SSH 主机"))
                } else {
                    ForEach(appState.panels) { panel in
                        HStack(spacing: 12) {
                            SettingsIconBadge(
                                systemName: panel.type.symbolName,
                                tint: Color(hex: panel.type.accentHex)
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(panel.name)
                                        .font(.headline)
                                    if !panel.isEnabled {
                                        Text("已停用")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color(.tertiarySystemFill), in: Capsule())
                                    }
                                }
                                Text("\(panel.type.displayName) · \(panel.type == .ssh ? (panel.sshMetadata?.host ?? "") : panel.baseURL)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("编辑") {
                                editingPanel = panel
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            appState.deletePanel(appState.panels[idx].id)
                        }
                    }
                }
            }

            Section {
                Button {
                    isShowingAddPanel = true
                } label: {
                    Label("添加新面板 / SSH 主机", systemImage: "plus.circle.fill")
                }
            }
        }
        .navigationTitle("面板管理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingAddPanel = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(item: $editingPanel) { p in
            AddPanelSheet(editingPanel: p)
        }
        .sheet(isPresented: $isShowingAddPanel) {
            AddPanelSheet()
        }
    }
}

// MARK: - Advanced Settings View (Matches IMG_0148)

struct AdvancedSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private var reminderTimeBinding: Binding<Date> {
        Binding<Date>(
            get: {
                let mins = appState.appearance.expiryReminderTimeMinutes
                let hour = mins / 60
                let minute = mins % 60
                return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
            },
            set: { newDate in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let h = comps.hour ?? 9
                let m = comps.minute ?? 0
                appState.appearance.expiryReminderTimeMinutes = h * 60 + m
                appState.saveToDisk()
            }
        )
    }

    private var reminderDaysSummary: String {
        let sorted = appState.appearance.expiryReminderDays.sorted(by: >)
        if sorted.isEmpty { return "未选择" }
        return sorted.map { day in
            day == 0 ? "当天" : "\(day) 天前"
        }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Top Bar matching IMG_0148
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 38, height: 38)
                            .background(Color.serverMonitoCardBackground, in: Circle())
                            .shadow(color: Color.black.opacity(0.06), radius: 8, x: 0, y: 2)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Text("高级设置")
                        .font(.headline.weight(.bold))

                    Spacer()

                    Color.clear.frame(width: 38, height: 38)
                }
                .padding(.top, 4)

                // Section 1: 到期提醒
                VStack(alignment: .leading, spacing: 8) {
                    Text("到期提醒")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            SettingsIconBadge(systemName: "calendar", tint: Color(hex: "#F59E0B"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("SSH 主机到期提醒")
                                    .font(.body.weight(.medium))
                                Text("到期前用本地通知提醒你")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: $appState.appearance.enableExpiryReminders)
                                .labelsHidden()
                                .tint(Color(hex: "#2563EB"))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)

                        Divider().padding(.leading, 58).opacity(0.45)

                        NavigationLink {
                            ExpiryDaysPickerView()
                        } label: {
                            HStack(spacing: 12) {
                                SettingsIconBadge(systemName: "bell.fill", tint: Color(hex: "#EF4444"))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("提前提醒")
                                        .font(.body.weight(.medium))
                                        .foregroundStyle(.primary)
                                    Text(reminderDaysSummary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Divider().padding(.leading, 58).opacity(0.45)

                        HStack(spacing: 12) {
                            SettingsIconBadge(systemName: "clock.fill", tint: Color(hex: "#2563EB"))
                            Text("提醒时间")
                                .font(.body.weight(.medium))
                            Spacer(minLength: 8)
                            DatePicker("", selection: reminderTimeBinding, displayedComponents: .hourAndMinute)
                                .labelsHidden()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                    .serverMonitoCard(cornerRadius: 20)

                    Text("仅对设置了到期时间的 SSH 主机生效。提醒由系统在本机按时发出，不需要联网，也不需要打开 App。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                }

                // Section 2: 流量统计
                VStack(alignment: .leading, spacing: 8) {
                    Text("流量统计")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            SettingsIconBadge(systemName: "chart.bar.fill", tint: Color(hex: "#2563EB"))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("流量统计卡片")
                                    .font(.body.weight(.medium))
                                Text("在节点详情中显示每日、每月流量")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Toggle("", isOn: $appState.appearance.enableTrafficStatsCard)
                                .labelsHidden()
                                .tint(Color(hex: "#2563EB"))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                    }
                    .serverMonitoCard(cornerRadius: 20)

                    Text("流量数据来自节点上的 vnStat：它在服务器上持续记录，App 没打开、服务器重启都不会漏记。按节点逐个开启，日期按服务器时区划分。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                }

                // Section 3: 面板节点
                VStack(alignment: .leading, spacing: 8) {
                    Text("面板节点")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)

                    VStack(spacing: 0) {
                        ForEach(Array(appState.panels.enumerated()), id: \.element.id) { idx, panel in
                            if idx > 0 {
                                Divider().padding(.leading, 58).opacity(0.45)
                            }
                            NavigationLink {
                                PanelVnStatNodesView(panel: panel)
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(Color(hex: panel.type.accentHex).opacity(0.15))
                                            .frame(width: 34, height: 34)
                                        Image(systemName: panel.type.symbolName)
                                            .font(.system(size: 15, weight: .semibold))
                                            .foregroundStyle(Color(hex: panel.type.accentHex))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(panel.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text("已启用 \(appState.vnStatEnabledCount(for: panel.id)) 个节点")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .serverMonitoCard(cornerRadius: 20)

                    Text("开启后会通过面板的远程执行功能在节点上读取 vnStat。哪吒面板的 API Token 需要有执行命令的权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 100)
        }
        .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .enableInteractivePopGesture()
        .onChange(of: appState.appearance.enableExpiryReminders) { _, enabled in
            appState.saveToDisk()
            if enabled {
                Task {
                    _ = await NotificationService.shared.requestAuthorization()
                    await NotificationService.shared.scheduleExpiryNotifications(
                        for: appState.allNodes,
                        daysBefore: appState.appearance.expiryReminderDaysBefore
                    )
                }
            }
        }
        .onChange(of: appState.appearance.enableTrafficStatsCard) { _, _ in
            appState.saveToDisk()
        }
    }
}

private struct ExpiryDaysPickerView: View {
    @EnvironmentObject private var appState: AppState
    private let candidateDays = [30, 14, 7, 3, 1, 0]

    var body: some View {
        List {
            Section("选择提前提醒节点（可多选）") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                    ForEach(candidateDays, id: \.self) { day in
                        let isSelected = appState.appearance.expiryReminderDays.contains(day)
                        Button {
                            toggleDay(day)
                        } label: {
                            Text(day == 0 ? "当天" : "\(day) 天前")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(isSelected ? Color(hex: "#2563EB") : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundStyle(isSelected ? .white : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("提前提醒")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private func toggleDay(_ day: Int) {
        var set = Set(appState.appearance.expiryReminderDays)
        if set.contains(day) {
            set.remove(day)
        } else {
            set.insert(day)
        }
        appState.appearance.expiryReminderDays = set.sorted(by: >)
        if let maxDay = appState.appearance.expiryReminderDays.first, maxDay > 0 {
            appState.appearance.expiryReminderDaysBefore = maxDay
        }
        appState.saveToDisk()
    }
}

private struct PanelVnStatNodesView: View {
    @EnvironmentObject private var appState: AppState
    let panel: PanelConfig

    var body: some View {
        let nodes = appState.nodesByPanel[panel.id] ?? []
        List {
            if nodes.isEmpty {
                ContentUnavailableView("暂无节点", systemImage: "server.rack", description: Text("连接面板并刷新节点后可在此按节点启用 vnStat 流量统计。"))
            } else {
                Section("按节点开启 vnStat 读取") {
                    ForEach(nodes) { node in
                        Toggle(isOn: Binding(
                            get: { appState.appearance.isVnStatEnabled(for: node.id) },
                            set: { _ in appState.toggleVnStat(for: node.id) }
                        )) {
                            HStack(spacing: 10) {
                                FlagBadge(region: node.region, style: appState.appearance.flagStyle, size: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(node.name).font(.body.weight(.medium))
                                    Text(node.os).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(panel.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - Custom HTTP Headers Editor

struct CustomHeadersEditorView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isShowingAdd = false
    @State private var newName = ""
    @State private var newValue = ""

    var body: some View {
        List {
            Section {
                Text("为面板 HTTP 请求附加全局自定义请求头（如 Cloudflare Access Client-ID / Secret、反向代理认证头等）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("已配置 Header") {
                if appState.appearance.customHeaders.isEmpty {
                    Text("暂未添加自定义 Header")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($appState.appearance.customHeaders) { $header in
                        HStack(spacing: 10) {
                            Toggle("", isOn: $header.isEnabled)
                                .labelsHidden()
                            VStack(alignment: .leading, spacing: 2) {
                                Text(header.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(header.value)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .onDelete { offsets in
                        appState.appearance.customHeaders.remove(atOffsets: offsets)
                        appState.saveToDisk()
                    }
                }
            }
        }
        .navigationTitle("自定义 Header")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .onChange(of: appState.appearance.customHeaders) { _, _ in
            appState.saveToDisk()
        }
        .sheet(isPresented: $isShowingAdd) {
            NavigationStack {
                Form {
                    TextField("Header 名称（如 CF-Access-Client-Id）", text: $newName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Header 值", text: $newValue)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .navigationTitle("添加 Header")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { isShowingAdd = false }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("保存") {
                            let trimmedName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !trimmedName.isEmpty else { return }
                            appState.appearance.customHeaders.append(
                                CustomHTTPHeader(name: trimmedName, value: newValue.trimmingCharacters(in: .whitespacesAndNewlines))
                            )
                            appState.saveToDisk()
                            newName = ""
                            newValue = ""
                            isShowingAdd = false
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: - Terminal Snippets Manager

struct TerminalSnippetsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isShowingAdd = false
    @State private var title = ""
    @State private var command = ""
    @State private var category = "常用运维"

    var body: some View {
        List {
            if appState.snippets.isEmpty {
                ContentUnavailableView("暂无脚本", systemImage: "terminal", description: Text("点击右上角 + 添加常用运维脚本，可在终端中一键执行。"))
            } else {
                ForEach(appState.snippets) { snippet in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(snippet.title)
                                .font(.subheadline.weight(.semibold))
                            Spacer()
                            Text(snippet.category)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                        }
                        Text(snippet.command)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    .padding(.vertical, 2)
                }
                .onDelete { offsets in
                    appState.snippets.remove(atOffsets: offsets)
                    appState.saveToDisk()
                }
            }
        }
        .navigationTitle("终端脚本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingAdd = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $isShowingAdd) {
            NavigationStack {
                Form {
                    TextField("脚本名称", text: $title)
                    TextField("分类（如 网络 / Docker）", text: $category)
                    TextField("命令内容", text: $command, axis: .vertical)
                        .lineLimit(3...6)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .navigationTitle("新增终端脚本")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("取消") { isShowingAdd = false } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("保存") {
                            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            let c = command.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !t.isEmpty && !c.isEmpty else { return }
                            appState.snippets.append(TerminalSnippet(title: t, command: c, category: category.isEmpty ? "常用运维" : category))
                            appState.saveToDisk()
                            title = ""
                            command = ""
                            isShowingAdd = false
                        }
                    }
                }
            }
        }
    }
}

// MARK: - WebDAV Settings View

struct WebDAVSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var isShowingAddWebDAV = false
    @State private var syncStatusText: String?

    var body: some View {
        List {
            Section("同步选项") {
                Toggle("同步时包含受支持的 API 凭据", isOn: $appState.appearance.includeCredentialsInSync)
            }

            Section("WebDAV 目标") {
                if appState.webdavTargets.isEmpty {
                    Text("暂未添加 WebDAV 同步目标")
                        .foregroundStyle(.secondary)
                } else {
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
                }

                Button {
                    isShowingAddWebDAV = true
                } label: {
                    Label("添加 WebDAV 同步目标", systemImage: "externaldrive.badge.plus")
                }
            }

            if let syncStatusText {
                Section {
                    Text(syncStatusText)
                        .font(.caption)
                        .foregroundStyle(.blue)
                }
            }
        }
        .navigationTitle("WebDAV 同步")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(isPresented: $isShowingAddWebDAV) {
            AddWebDAVSheet()
        }
    }

    private func pushWebDAV(_ target: WebDAVSyncTarget) async {
        let payload = await appState.buildSyncPayload()
        let pwd = await KeychainStore.shared.loadWebDAVPassword(for: target.id) ?? ""
        do {
            try await WebDAVSyncService.shared.upload(payload: payload, to: target, password: pwd)
            appState.appearance.lastSyncedAt = Date()
            appState.saveToDisk()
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
    @State private var remotePath = "/servermonito-sync.json"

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
                        appState.appearance.enableWebDAVSync = true
                        appState.saveToDisk()
                        Task { try? await KeychainStore.shared.saveWebDAVPassword(password, for: target.id) }
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Legal Info View

private struct LegalInfoView: View {
    enum Kind {
        case terms
        case privacy

        var title: String {
            switch self {
            case .terms: return "使用协议"
            case .privacy: return "隐私政策"
            }
        }

        var bodyText: String {
            switch self {
            case .terms:
                return """
                ServerMonito 是一款开源的服务器监控与运维客户端工具，支持对接 Komari、哪吒监控、NodeGet、DStatus、Beszel、搬瓦工 KiwiVM 及独立 SSH 主机。

                1. 您对接入的监控面板地址、API Token、SSH 凭据及远程运维指令负有管理与安全责任。
                2. 请勿在不受信任的网络环境下传输未加密的明文凭据。
                3. 本应用按“现状”提供，开发者不对因服务器配置、网络波动或误操作造成的数据损失承担责任。
                """
            case .privacy:
                return """
                ServerMonito 高度重视您的数据与隐私安全：

                1. 本地存储：所有面板配置、API 密钥与 SSH 私钥均保存在您设备本地及系统 Keychain 中，不会上传至任何第三方统计或分析服务器。
                2. 同步服务：仅在您主动启用 iCloud 或配置 WebDAV 后，配置快照才会加密或按您的配置同步至您的个人存储空间。
                3. 网络通信：应用仅向您显式添加的监控面板、SSH 主机及同步目标发起网络请求。
                """
            }
        }
    }

    let kind: Kind

    var body: some View {
        ScrollView {
            Text(kind.bodyText)
                .font(.body)
                .foregroundStyle(.primary)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .serverMonitoCard(cornerRadius: 20)
                .padding(16)
        }
        .background(Color.serverMonitoCanvasBackground.ignoresSafeArea())
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}

// MARK: - Local Notification Inbox View

struct InboxView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    var isModal: Bool = false

    @State private var testTitle = ""
    @State private var testBody = ""

    var body: some View {
        Group {
            if isModal {
                NavigationStack {
                    inboxList
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("全部已读") {
                                    markAllRead()
                                }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("完成") { dismiss() }
                            }
                        }
                }
            } else {
                inboxList
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("全部已读") {
                                markAllRead()
                            }
                        }
                    }
            }
        }
    }

    private func markAllRead() {
        for idx in appState.inbox.indices { appState.inbox[idx].isRead = true }
        appState.saveToDisk()
    }

    private var inboxList: some View {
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

            Section("推送 API Token") {
                HStack {
                    Text(appState.appearance.webhookReceiveToken)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("复制") {
                        UIPasteboard.general.string = appState.appearance.webhookReceiveToken
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            Section("本地测试推送 / Webhook 模拟") {
                TextField("通知标题", text: $testTitle)
                TextField("通知正文", text: $testBody)
                Button("发送测试通知到本地收件箱") {
                    let t = testTitle.isEmpty ? "节点告警测试" : testTitle
                    let b = testBody.isEmpty ? "来自 ServerMonito 脚本的测试推送消息" : testBody
                    appState.appendInboxMessage(title: t, body: b, source: "webhook")
                    testTitle = ""
                    testBody = ""
                }
            }
        }
        .navigationTitle("通知收件箱")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
