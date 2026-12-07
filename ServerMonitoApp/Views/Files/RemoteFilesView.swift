import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers

struct RemoteFilesView: View {
    @EnvironmentObject private var appState: AppState
    let node: ServerNode

    @State private var currentPath: String = "/"
    @State private var items: [RemoteFileItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var viewMode: FileViewMode = .list

    // Editors / Previews / Modals
    @State private var editingFile: RemoteFileItem?
    @State private var editorText: String = ""
    @State private var isSavingFile = false

    @State private var previewImage: UIImage?
    @State private var previewImageTitle: String = ""

    @State private var isShowingNewFolderAlert = false
    @State private var newFolderName = ""
    @State private var renamingItem: RemoteFileItem?
    @State private var renameTargetName = ""
    @State private var movingItem: RemoteFileItem?
    @State private var moveTargetPath = ""

    @State private var isShowingFileImporter = false
    @State private var isShowingPhotoPicker = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    // Upload conflict handling (v1.2.4)
    @State private var pendingUpload: (name: String, data: Data)?
    @State private var isShowingConflictDialog = false

    // Download export
    @State private var exportedFileURL: URL?

    // Task cancellation tracking
    @State private var loadTask: Task<Void, Never>?
    @State private var loadGeneration = UUID()

    private static let modifiedDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt
    }()

    var body: some View {
        VStack(spacing: 10) {
            // Path Bar + More Menu (Poster 3)
            HStack(spacing: 10) {
                if currentPath != "/" {
                    Button {
                        currentPath = RemotePathHelper.parent(of: currentPath)
                        startLoadDirectory()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 34, height: 34)
                            .serverMonitoPillGlass()
                    }
                }

                HStack {
                    Text(currentPath)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .serverMonitoPillGlass()

                Menu {
                    Button {
                        newFolderName = ""
                        isShowingNewFolderAlert = true
                    } label: {
                        Label("新建文件夹", systemImage: "folder.badge.plus")
                    }
                    Button {
                        isShowingFileImporter = true
                    } label: {
                        Label("从「文件」上传", systemImage: "doc.badge.plus")
                    }
                    Button {
                        isShowingPhotoPicker = true
                    } label: {
                        Label("从相册上传图片", systemImage: "photo.badge.plus")
                    }
                    Divider()
                    Button {
                        viewMode = viewMode == .list ? .grid : .list
                    } label: {
                        Label(viewMode == .list ? "切换为图标网格视图" : "切换为列表视图", systemImage: viewMode == .list ? "square.grid.2x2" : "list.bullet")
                    }
                    Button {
                        startLoadDirectory()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 36, height: 36)
                        .serverMonitoPillGlass()
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            if isLoading {
                VStack(spacing: 10) {
                    HStack {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在连接并加载目录...")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("取消", role: .cancel) {
                            cancelDirectoryLoad()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    skeletonList
                }
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("无法访问文件", systemImage: "folder.badge.questionmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("重试") {
                        startLoadDirectory()
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if items.isEmpty {
                ContentUnavailableView("空目录", systemImage: "folder", description: Text("当前目录没有任何文件"))
            } else {
                ScrollView {
                    if viewMode == .list {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in
                                fileListRow(item)
                                Divider().padding(.leading, 58)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 92)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 14) {
                            ForEach(items) { item in
                                fileGridCell(item)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 92)
                    }
                }
                .refreshable { await loadDirectory() }
            }
        }
        .onAppear {
            if items.isEmpty && !isLoading && errorMessage == nil {
                startLoadDirectory()
            }
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
        .alert("新建文件夹", isPresented: $isShowingNewFolderAlert) {
            TextField("文件夹名称", text: $newFolderName)
            Button("取消", role: .cancel) {}
            Button("创建") {
                Task { await createFolder() }
            }
        }
        .alert("重命名", isPresented: Binding(get: { renamingItem != nil }, set: { if !$0 { renamingItem = nil } })) {
            TextField("新名称", text: $renameTargetName)
            Button("取消", role: .cancel) { renamingItem = nil }
            Button("确认") {
                if let item = renamingItem {
                    Task { await renameItem(item, newName: renameTargetName) }
                }
            }
        }
        .alert("移动到路径", isPresented: Binding(get: { movingItem != nil }, set: { if !$0 { movingItem = nil } })) {
            TextField("目标完整路径", text: $moveTargetPath)
            Button("取消", role: .cancel) { movingItem = nil }
            Button("移动") {
                if let item = movingItem {
                    Task { await moveItem(item, to: moveTargetPath) }
                }
            }
        }
        .confirmationDialog("检测到同名文件", isPresented: $isShowingConflictDialog, titleVisibility: .visible) {
            Button("覆盖已有文件", role: .destructive) {
                if let pending = pendingUpload {
                    Task { await performUpload(name: pending.name, data: pending.data, strategy: .overwrite) }
                }
            }
            Button("自动重命名并保留两者") {
                if let pending = pendingUpload {
                    Task { await performUpload(name: pending.name, data: pending.data, strategy: .rename) }
                }
            }
            Button("跳过", role: .cancel) {
                pendingUpload = nil
            }
        } message: {
            Text("当前目录已存在文件「\(pendingUpload?.name ?? "")」，请选择处理方式。")
        }
        .fileImporter(isPresented: $isShowingFileImporter, allowedContentTypes: [.data, .text, .image]) { result in
            if case .success(let url) = result {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: url) {
                    handleIncomingUpload(name: url.lastPathComponent, data: data)
                }
            }
        }
        .photosPicker(isPresented: $isShowingPhotoPicker, selection: $selectedPhotoItem, matching: .images)
        .onChange(of: selectedPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let data = try? await newItem.loadTransferable(type: Data.self) {
                    let fname = "photo_\(Int(Date().timeIntervalSince1970)).jpg"
                    handleIncomingUpload(name: fname, data: data)
                }
                selectedPhotoItem = nil
            }
        }
        .sheet(item: $editingFile) { file in
            NavigationStack {
                TextEditor(text: $editorText)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .padding(8)
                    .navigationTitle(file.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { editingFile = nil }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button(isSavingFile ? "保存中..." : "保存") {
                                Task { await saveEditedFile(file) }
                            }
                            .disabled(isSavingFile)
                        }
                    }
            }
        }
        .sheet(isPresented: Binding(get: { previewImage != nil }, set: { if !$0 { previewImage = nil } })) {
            NavigationStack {
                if let previewImage {
                    Image(uiImage: previewImage)
                        .resizable()
                        .scaledToFit()
                        .padding()
                        .navigationTitle(previewImageTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button("关闭") { self.previewImage = nil }
                            }
                        }
                }
            }
        }
        .sheet(isPresented: Binding(get: { exportedFileURL != nil }, set: { if !$0 { exportedFileURL = nil } })) {
            if let exportedFileURL {
                ShareActivityView(activityItems: [exportedFileURL])
            }
        }
    }

    // MARK: - List & Grid Cells

    private func fileListRow(_ item: RemoteFileItem) -> some View {
        Button {
            handleOpen(item)
        } label: {
            HStack(spacing: 14) {
                SemanticFolderIcon(item: item)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(metadataLine(for: item))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { itemContextMenu(item) }
    }

    private func fileGridCell(_ item: RemoteFileItem) -> some View {
        Button {
            handleOpen(item)
        } label: {
            VStack(spacing: 8) {
                SemanticFolderIcon(item: item, size: 46)
                Text(item.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(item.isDirectory ? "目录" : Formatters.bytes(item.size))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(10)
            .serverMonitoCard(cornerRadius: 16, isGlass: appState.appearance.enableLiquidGlass)
        }
        .buttonStyle(.plain)
        .contextMenu { itemContextMenu(item) }
    }

    @ViewBuilder
    private func itemContextMenu(_ item: RemoteFileItem) -> some View {
        if !item.isDirectory {
            Button {
                handleOpen(item)
            } label: {
                Label(item.isImage ? "预览图片" : "编辑/查看", systemImage: item.isImage ? "eye" : "pencil")
            }
            Button {
                Task { await downloadAndExport(item) }
            } label: {
                Label("下载文件", systemImage: "arrow.down.circle")
            }
        }
        Button {
            renameTargetName = item.name
            renamingItem = item
        } label: {
            Label("重命名", systemImage: "character.cursor.ibeam")
        }
        Button {
            moveTargetPath = item.path
            movingItem = item
        } label: {
            Label("移动", systemImage: "folder")
        }
        Divider()
        Button(role: .destructive) {
            Task { await deleteItem(item) }
        } label: {
            Label("删除", systemImage: "trash")
        }
    }

    private var skeletonList: some View {
        ScrollView {
            VStack(spacing: 14) {
                ForEach(0..<10, id: \.self) { _ in
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.tertiarySystemFill))
                            .frame(width: 34, height: 30)
                        VStack(alignment: .leading, spacing: 6) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(.tertiarySystemFill))
                                .frame(width: 140, height: 14)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(.quaternarySystemFill))
                                .frame(width: 190, height: 10)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 8)
            .redacted(reason: .placeholder)
        }
    }

    private func metadataLine(for item: RemoteFileItem) -> String {
        let typePart = item.isDirectory ? "目录" : Formatters.bytes(item.size)
        if let mod = item.modifiedAt {
            return "\(typePart) · \(Self.modifiedDateFormatter.string(from: mod))"
        }
        return typePart
    }

    // MARK: - Actions

    private func handleOpen(_ item: RemoteFileItem) {
        if item.isDirectory {
            currentPath = item.path
            startLoadDirectory()
        } else if item.isImage {
            Task { await openImagePreview(item) }
        } else {
            Task { await openTextEditor(item) }
        }
    }

    private func withAdapter<T>(_ work: (PanelAdapter, PanelSecrets?) async throws -> T) async throws -> T {
        guard let panel = appState.panels.first(where: { $0.id == node.panelId }) else {
            throw PanelAdapterError.invalidURL
        }
        let adapter = PanelAdapterFactory.makeAdapter(for: panel)
        let secrets = await KeychainStore.shared.loadSecrets(for: panel.id)
        return try await work(adapter, secrets)
    }

    private func startLoadDirectory() {
        loadTask?.cancel()
        let generation = UUID()
        loadGeneration = generation
        loadTask = Task {
            await loadDirectory(generation: generation)
        }
    }

    private func cancelDirectoryLoad() {
        loadTask?.cancel()
        loadTask = nil
        loadGeneration = UUID()
        isLoading = false
        if items.isEmpty {
            errorMessage = "已取消连接"
        }
    }

    private func loadDirectory() async {
        loadTask?.cancel()
        let generation = UUID()
        loadGeneration = generation
        await loadDirectory(generation: generation)
    }

    private func loadDirectory(generation: UUID) async {
        isLoading = true
        errorMessage = nil
        do {
            let loaded = try await withAdapter { adapter, secrets in
                try await adapter.listFiles(node: node, path: currentPath, secrets: secrets)
            }
            guard !Task.isCancelled, loadGeneration == generation else { return }
            items = loaded
            isLoading = false
        } catch is CancellationError {
            guard loadGeneration == generation else { return }
            isLoading = false
        } catch {
            guard loadGeneration == generation else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    private func openTextEditor(_ item: RemoteFileItem) async {
        do {
            let data = try await withAdapter { adapter, secrets in
                try await adapter.readFile(node: node, path: item.path, secrets: secrets)
            }
            editorText = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            editingFile = item
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openImagePreview(_ item: RemoteFileItem) async {
        do {
            let data = try await withAdapter { adapter, secrets in
                try await adapter.readFile(node: node, path: item.path, secrets: secrets)
            }
            if let img = UIImage(data: data) {
                previewImageTitle = item.name
                previewImage = img
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveEditedFile(_ item: RemoteFileItem) async {
        isSavingFile = true
        defer { isSavingFile = false }
        let data = Data(editorText.utf8)
        do {
            try await withAdapter { adapter, secrets in
                try await adapter.writeFile(node: node, path: item.path, data: data, secrets: secrets)
            }
            editingFile = nil
            await loadDirectory()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func createFolder() async {
        let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let path = RemotePathHelper.join(currentPath, name)
        try? await withAdapter { adapter, secrets in
            try await adapter.createDirectory(node: node, path: path, secrets: secrets)
        }
        await loadDirectory()
    }

    private func renameItem(_ item: RemoteFileItem, newName: String) async {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let dest = RemotePathHelper.join(RemotePathHelper.parent(of: item.path), trimmed)
        try? await withAdapter { adapter, secrets in
            try await adapter.movePath(node: node, from: item.path, to: dest, secrets: secrets)
        }
        renamingItem = nil
        await loadDirectory()
    }

    private func moveItem(_ item: RemoteFileItem, to dest: String) async {
        let trimmed = dest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? await withAdapter { adapter, secrets in
            try await adapter.movePath(node: node, from: item.path, to: trimmed, secrets: secrets)
        }
        movingItem = nil
        await loadDirectory()
    }

    private func deleteItem(_ item: RemoteFileItem) async {
        try? await withAdapter { adapter, secrets in
            try await adapter.deletePath(node: node, path: item.path, isDirectory: item.isDirectory, secrets: secrets)
        }
        await loadDirectory()
    }

    private func handleIncomingUpload(name: String, data: Data) {
        let existingNames = Set(items.map(\.name))
        if existingNames.contains(name) {
            pendingUpload = (name, data)
            isShowingConflictDialog = true
        } else {
            Task { await performUpload(name: name, data: data, strategy: .overwrite) }
        }
    }

    private func performUpload(name: String, data: Data, strategy: UploadConflictAction) async {
        pendingUpload = nil
        if strategy == .skip { return }
        let existingNames = Set(items.map(\.name))
        let targetPath: String
        if strategy == .rename && existingNames.contains(name) {
            targetPath = RemotePathHelper.renamedPath(for: RemotePathHelper.join(currentPath, name), existingNames: existingNames)
        } else {
            targetPath = RemotePathHelper.join(currentPath, name)
        }
        try? await withAdapter { adapter, secrets in
            try await adapter.writeFile(node: node, path: targetPath, data: data, secrets: secrets)
        }
        await loadDirectory()
    }

    private func downloadAndExport(_ item: RemoteFileItem) async {
        do {
            let data = try await withAdapter { adapter, secrets in
                try await adapter.readFile(node: node, path: item.path, secrets: secrets)
            }
            let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent(item.name)
            try data.write(to: tmpURL, options: .atomic)
            exportedFileURL = tmpURL
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct SemanticFolderIcon: View {
    let item: RemoteFileItem
    var size: CGFloat = 34

    var body: some View {
        let info = item.semanticIcon
        ZStack {
            Image(systemName: info.symbol)
                .font(.system(size: size))
                .foregroundStyle(item.isDirectory ? Color(hex: "#58B9EE") : (item.isImage ? .purple : Color(hex: "#3B82F6")))
            if item.isDirectory && item.name.lowercased() == "tmp" {
                Text("tmp")
                    .font(.system(size: size * 0.25, weight: .bold))
                    .foregroundStyle(Color(hex: "#1E6F9F"))
                    .offset(y: size * 0.08)
            } else if let overlay = info.overlay {
                Image(systemName: overlay)
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(item.isDirectory ? Color(hex: "#1E6F9F") : .white.opacity(0.92))
                    .offset(y: size * 0.08)
            }
        }
        .frame(width: size + 4, height: size)
    }
}

private struct ShareActivityView: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
