import SwiftUI
import SwiftTerm
import UIKit

struct RemoteTerminalView: View {
    @EnvironmentObject private var appState: AppState
    let node: ServerNode

    @State private var session: TerminalSessionContainer?
    @State private var terminalController = TerminalViewControllerBridge()
    @State private var isCtrlActive = false
    @State private var isShowingSnippets = false
    @State private var errorMessage: String?
    @State private var isConnecting = false
    @State private var isCancelling = false
    @State private var connectTask: Task<Void, Never>?
    @State private var connectGeneration = UUID()

    private var canCancelOrDisconnect: Bool {
        guard !isCancelling else { return false }
        if isConnecting { return true }
        guard let session else { return false }
        switch session.state {
        case .closed, .failed:
            return false
        case .connecting, .reconnecting, .connected, .suspended:
            return true
        }
    }

    private var isConnectingState: Bool {
        if isConnecting { return true }
        guard let session else { return false }
        switch session.state {
        case .connecting, .reconnecting:
            return true
        default:
            return false
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            // Top Floating Controls (Matches Poster 4)
            HStack(spacing: 10) {
                Button {
                    cancelOrDisconnect()
                } label: {
                    Text(isConnectingState ? "取消" : "断开")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .serverMonitoPillGlass()
                }
                .disabled(!canCancelOrDisconnect)

                if appState.terminalSessions.count > 1 {
                    Menu {
                        ForEach(appState.terminalSessions) { s in
                            Button {
                                connectTask?.cancel()
                                connectTask = nil
                                connectGeneration = UUID()
                                isConnecting = false
                                errorMessage = nil
                                session = s
                                appState.activeTerminalSessionID = s.id
                            } label: {
                                Label("\(s.node.name) (\(s.state.label))", systemImage: s.id == session?.id ? "checkmark" : "terminal")
                            }
                        }
                    } label: {
                        Label("会话 (\(appState.terminalSessions.count))", systemImage: "square.stack")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .serverMonitoPillGlass()
                    }
                }

                Spacer()

                Button {
                    isShowingSnippets = true
                } label: {
                    Label("脚本", systemImage: "applescript")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .serverMonitoPillGlass()
                }

                Button {
                    Task {
                        if let id = session?.id {
                            await appState.suspendTerminal(id: id)
                        }
                    }
                } label: {
                    Text("挂起")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .serverMonitoPillGlass()
                }
                .disabled(session == nil || isConnectingState || isCancelling)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            if let errorMessage {
                VStack(spacing: 12) {
                    Image(systemName: "terminal")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text(errorMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("重新连接") {
                        startConnect()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else if isConnecting || session == nil {
                connectingPlaceholderView
            } else if let session {
                SessionTerminalContentView(
                    session: session,
                    bridge: terminalController,
                    isCancelling: isCancelling,
                    onCancel: { cancelOrDisconnect() },
                    onReconnect: { startConnect() }
                )
            }

            // Bottom Floating Accessory Keyboard Toolbar (Matches Poster 4)
            terminalAccessoryToolbar
                .padding(.horizontal, 12)
                .padding(.bottom, 76)
        }
        .onAppear {
            if session == nil && !isConnecting && errorMessage == nil {
                startConnect()
            }
        }
        .onDisappear {
            handleDisappear()
        }
        .sheet(isPresented: $isShowingSnippets) {
            TerminalSnippetsSheet(currentNode: node) { command in
                Task {
                    if let data = (command + "\n").data(using: .utf8) {
                        try? await session?.transport.sendInput(data)
                    }
                }
            }
        }
    }

    private var terminalAccessoryToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                accessoryKeyButton("esc") { sendBytes([0x1B]) }
                accessoryKeyButton("tab") { sendBytes([0x09]) }
                Button {
                    isCtrlActive.toggle()
                    terminalController.setControlModifier(isCtrlActive)
                } label: {
                    Text("ctrl")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(isCtrlActive ? Color.blue : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(isCtrlActive ? .white : .primary)
                }
                accessoryKeyButton("◀") { sendBytes([0x1B, 0x5B, 0x44]) }
                accessoryKeyButton("▲") { sendBytes([0x1B, 0x5B, 0x41]) }
                accessoryKeyButton("▼") { sendBytes([0x1B, 0x5B, 0x42]) }
                accessoryKeyButton("▶") { sendBytes([0x1B, 0x5B, 0x43]) }

                Button {
                    pasteFromClipboard()
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.caption)
                        .overlay(Text("粘").font(.system(size: 8, weight: .bold)).offset(x: 6, y: 5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)

                Button {
                    terminalController.copySelectionOrBuffer()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                        .overlay(Text("复").font(.system(size: 8, weight: .bold)).offset(x: 6, y: 5))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)

                Button {
                    terminalController.toggleKeyboard()
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .serverMonitoPillGlass()
    }

    private func accessoryKeyButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var connectingPlaceholderView: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("正在建立安全终端通道...")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button(role: .cancel) {
                cancelOrDisconnect()
            } label: {
                Text(isCancelling ? "正在取消..." : "取消连接")
            }
            .buttonStyle(.bordered)
            .disabled(isCancelling)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func startConnect() {
        connectTask?.cancel()
        let generation = UUID()
        connectGeneration = generation
        isConnecting = true
        isCancelling = false
        errorMessage = nil

        connectTask = Task { @MainActor in
            await connectSession(generation: generation)
        }
    }

    private func connectSession(generation: UUID) async {
        do {
            let s = try await appState.openOrFocusTerminal(
                for: node,
                cols: terminalController.currentCols,
                rows: terminalController.currentRows
            )
            if Task.isCancelled || connectGeneration != generation {
                if !s.state.isActive || s.state == .connecting || s.state == .reconnecting {
                    await appState.closeTerminal(id: s.id)
                }
                return
            }
            session = s
            isConnecting = false
            connectTask = nil
            if case .failed(let msg) = s.state {
                errorMessage = msg
            }
        } catch is CancellationError {
            guard connectGeneration == generation else { return }
            isConnecting = false
            connectTask = nil
            await cleanupOrphanedConnectingSessions()
            if errorMessage == nil {
                errorMessage = "已取消连接"
            }
        } catch {
            guard connectGeneration == generation else { return }
            isConnecting = false
            connectTask = nil
            await cleanupOrphanedConnectingSessions()
            errorMessage = error.localizedDescription
        }
    }

    private func cancelOrDisconnect() {
        guard !isCancelling else { return }
        let wasConnecting = isConnectingState
        let currentSessionID = session?.id
        let matchingConnectingIDs = appState.terminalSessions
            .filter { candidate in
                guard candidate.node.id == node.id else { return false }
                switch candidate.state {
                case .connecting, .reconnecting:
                    return true
                default:
                    return false
                }
            }
            .map(\.id)

        guard wasConnecting || currentSessionID != nil || !matchingConnectingIDs.isEmpty else {
            return
        }

        isCancelling = true
        connectGeneration = UUID()
        let inFlightTask = connectTask
        connectTask = nil
        inFlightTask?.cancel()

        session = nil
        isConnecting = false
        errorMessage = wasConnecting ? "已取消连接" : "已断开连接"

        var targetIDs: [String] = []
        if let currentSessionID {
            targetIDs.append(currentSessionID)
        }
        for id in matchingConnectingIDs where !targetIDs.contains(id) {
            targetIDs.append(id)
        }

        Task { @MainActor in
            defer { isCancelling = false }
            for id in targetIDs {
                await appState.closeTerminal(id: id)
            }
        }
    }

    private func handleDisappear() {
        let inFlightTask = connectTask
        connectTask = nil
        inFlightTask?.cancel()

        if isConnecting {
            connectGeneration = UUID()
            isConnecting = false
            Task { @MainActor in
                await cleanupOrphanedConnectingSessions()
            }
        }
    }

    private func cleanupOrphanedConnectingSessions() async {
        let staleIDs = appState.terminalSessions
            .filter { candidate in
                guard candidate.node.id == node.id else { return false }
                switch candidate.state {
                case .connecting, .reconnecting, .closed, .failed:
                    return true
                case .connected, .suspended:
                    return false
                }
            }
            .map(\.id)
        for id in staleIDs {
            await appState.closeTerminal(id: id)
        }
    }

    private func sendBytes(_ bytes: [UInt8]) {
        Task {
            try? await session?.transport.sendInput(Data(bytes))
        }
    }

    private func pasteFromClipboard() {
        guard let raw = UIPasteboard.general.string else { return }
        // Normalize CRLF/LF newlines properly for remote shells (v1.2.4 fix)
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if let data = normalized.data(using: .utf8) {
            Task {
                try? await session?.transport.sendInput(data)
            }
        }
    }
}

// MARK: - SwiftTerm UIViewRepresentable Bridge

@MainActor
final class TerminalViewControllerBridge {
    weak var terminalView: TerminalView?
    var currentCols: Int = 80
    var currentRows: Int = 24

    func setControlModifier(_ active: Bool) {
        terminalView?.controlModifier = active
    }

    func toggleKeyboard() {
        guard let tv = terminalView, tv.window != nil else { return }
        if tv.isFirstResponder {
            _ = tv.resignFirstResponder()
        } else {
            _ = tv.becomeFirstResponder()
        }
    }

    func copySelectionOrBuffer() {
        guard let tv = terminalView else { return }
        if let selected = tv.getSelection(), !selected.isEmpty {
            UIPasteboard.general.string = selected
        } else {
            let term = tv.getTerminal()
            let data = term.getBufferAsData(kind: .normal, encoding: .utf8)
            UIPasteboard.general.string = String(data: data, encoding: .utf8) ?? ""
        }
    }
}

private struct SessionTerminalContentView: View {
    @ObservedObject var session: TerminalSessionContainer
    let bridge: TerminalViewControllerBridge
    let isCancelling: Bool
    let onCancel: () -> Void
    let onReconnect: () -> Void

    var body: some View {
        switch session.state {
        case .connecting, .reconnecting:
            VStack(spacing: 14) {
                ProgressView()
                Text("正在建立安全终端通道...")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(role: .cancel) {
                    onCancel()
                } label: {
                    Text(isCancelling ? "正在取消..." : "取消连接")
                }
                .buttonStyle(.bordered)
                .disabled(isCancelling)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "terminal")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重新连接") {
                    onReconnect()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        case .closed(let reason):
            VStack(spacing: 12) {
                Image(systemName: "terminal")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(reason ?? "终端会话已断开")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重新连接") {
                    onReconnect()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding()
        case .connected, .suspended:
            SwiftTermRepresentable(session: session, bridge: bridge)
                .background(Color(uiColor: UIColor { trait in
                    trait.userInterfaceStyle == .dark
                        ? UIColor(red: 0.09, green: 0.11, blue: 0.10, alpha: 1.0)
                        : UIColor(red: 0.945, green: 0.968, blue: 0.948, alpha: 1.0)
                }))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 12)
        }
    }
}

private struct SwiftTermRepresentable: UIViewRepresentable {
    @ObservedObject var session: TerminalSessionContainer
    let bridge: TerminalViewControllerBridge

    func makeUIView(context: Context) -> TerminalView {
        let tv = TerminalView(frame: .zero)
        tv.font = UIFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        tv.nativeBackgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.09, green: 0.11, blue: 0.10, alpha: 1.0)
                : UIColor(red: 0.945, green: 0.968, blue: 0.948, alpha: 1.0)
        }
        tv.nativeForegroundColor = UIColor.label
        tv.caretColor = UIColor.systemBlue
        tv.terminalDelegate = context.coordinator
        bridge.terminalView = tv

        if !session.transcriptBuffer.isEmpty {
            tv.feed(byteArray: ArraySlice(session.transcriptBuffer))
        }
        session.onLiveBytes = { [weak tv] data in
            tv?.feed(byteArray: ArraySlice(data))
        }
        Task { @MainActor [weak tv, weak bridge] in
            guard let tv, tv.window != nil, bridge?.terminalView === tv else { return }
            _ = tv.becomeFirstResponder()
        }
        return tv
    }

    func updateUIView(_ uiView: TerminalView, context: Context) {
        bridge.terminalView = uiView
        if context.coordinator.currentSession.id != session.id {
            context.coordinator.currentSession.onLiveBytes = nil
            context.coordinator.updateSession(session)
            if !session.transcriptBuffer.isEmpty {
                uiView.feed(byteArray: ArraySlice(session.transcriptBuffer))
            }
        }
        session.onLiveBytes = { [weak uiView] data in
            uiView?.feed(byteArray: ArraySlice(data))
        }
    }

    static func dismantleUIView(_ uiView: TerminalView, coordinator: Coordinator) {
        coordinator.markDismantled()
        if coordinator.bridge.terminalView === uiView {
            coordinator.bridge.terminalView = nil
        }
        coordinator.currentSession.onLiveBytes = nil
        uiView.terminalDelegate = nil
        if uiView.isFirstResponder {
            _ = uiView.resignFirstResponder()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, bridge: bridge)
    }

    final class Coordinator: NSObject, TerminalViewDelegate {
        private let lock = NSLock()
        private var _session: TerminalSessionContainer
        private var _isDismantled = false
        let bridge: TerminalViewControllerBridge

        init(session: TerminalSessionContainer, bridge: TerminalViewControllerBridge) {
            self._session = session
            self.bridge = bridge
        }

        var currentSession: TerminalSessionContainer {
            lock.lock()
            defer { lock.unlock() }
            return _session
        }

        var isDismantled: Bool {
            lock.lock()
            defer { lock.unlock() }
            return _isDismantled
        }

        func updateSession(_ session: TerminalSessionContainer) {
            lock.lock()
            _session = session
            lock.unlock()
        }

        func markDismantled() {
            lock.lock()
            _isDismantled = true
            lock.unlock()
        }

        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
            guard !isDismantled, newCols > 0, newRows > 0 else { return }
            let targetSession = currentSession
            let targetBridge = bridge
            Task { @MainActor in
                targetBridge.currentCols = newCols
                targetBridge.currentRows = newRows
            }
            Task {
                try? await targetSession.transport.resize(cols: newCols, rows: newRows)
            }
        }

        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

        func send(source: TerminalView, data: ArraySlice<UInt8>) {
            guard !isDismantled else { return }
            let transport = currentSession.transport
            let payload = Data(data)
            Task {
                try? await transport.sendInput(payload)
            }
        }

        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String : String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {
            if let str = String(data: content, encoding: .utf8) {
                UIPasteboard.general.string = str
            }
        }
        func clipboardRead(source: TerminalView) -> Data? {
            UIPasteboard.general.string?.data(using: .utf8)
        }
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }
}

// MARK: - Terminal Snippets Library & Multi-Server Runner (v1.2.1)

private struct TerminalSnippetsSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    let currentNode: ServerNode
    let onRunInCurrentTerminal: (String) -> Void

    @State private var newTitle = ""
    @State private var newCommand = ""
    @State private var batchOutput: String?
    @State private var isRunningBatch = false

    var body: some View {
        NavigationStack {
            List {
                Section("常用脚本（点击发送到当前终端）") {
                    ForEach(appState.snippets) { snippet in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(snippet.title)
                                    .font(.headline)
                                Spacer()
                                Text(snippet.category)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.blue.opacity(0.1), in: Capsule())
                            }
                            Text(snippet.command)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                            HStack {
                                Button("当前终端运行") {
                                    onRunInCurrentTerminal(snippet.command)
                                    dismiss()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.mini)

                                Button("批量多机执行") {
                                    Task { await runAcrossAllNodes(command: snippet.command) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(isRunningBatch)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onDelete { offsets in
                        appState.snippets.remove(atOffsets: offsets)
                        appState.saveToDisk()
                    }
                }

                Section("新增常用脚本") {
                    TextField("脚本名称（如：重启 Nginx）", text: $newTitle)
                    TextField("Shell 命令", text: $newCommand, axis: .vertical)
                        .font(.system(.footnote, design: .monospaced))
                    Button("保存到脚本库") {
                        guard !newTitle.isEmpty, !newCommand.isEmpty else { return }
                        appState.snippets.append(TerminalSnippet(title: newTitle, command: newCommand))
                        appState.saveToDisk()
                        newTitle = ""
                        newCommand = ""
                    }
                }

                if let batchOutput {
                    Section("批量执行结果") {
                        Text(batchOutput)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("终端脚本库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func runAcrossAllNodes(command: String) async {
        isRunningBatch = true
        defer { isRunningBatch = false }
        var log = ""
        for node in appState.allNodes where node.isOnline && node.capabilities.supportsTerminal {
            guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else { continue }
            let adapter = PanelAdapterFactory.makeAdapter(for: panel)
            let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
            log += "=== \(node.name) ===\n"
            do {
                let res = try await adapter.executeCommand(node: node, command: command, secrets: secrets)
                log += (res.isEmpty ? "(ok)\n" : res + "\n")
            } catch {
                log += "Error: \(error.localizedDescription)\n"
            }
        }
        batchOutput = log
    }
}
