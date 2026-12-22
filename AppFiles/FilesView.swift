import SwiftUI

struct FilesView: View {
    @EnvironmentObject var state: AppState
    @StateObject private var uploader = UploadManager()
    @State private var files: [FileItem] = []
    @State private var loading = false
    @State private var loadedOnce = false
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var pendingDelete: FileItem?
    @State private var searchText = ""
    @State private var uploadExpanded = false
    @State private var busyIDs: Set<String> = []

    private var filteredFiles: [FileItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return files }
        return files.filter {
            $0.filename.localizedCaseInsensitiveContains(q)
                || $0.remark.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("文件") {
                    if loading && files.isEmpty {
                        HStack {
                            ProgressView()
                            Text("加载中…").foregroundStyle(.secondary)
                        }
                    } else if files.isEmpty {
                        Text("暂无文件，点右上角「上传」添加，可多选")
                            .foregroundStyle(.secondary)
                    } else if filteredFiles.isEmpty {
                        Text("没有找到「\(searchText)」相关的文件")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filteredFiles) { file in
                        NavigationLink {
                            FileDetailView(file: file) { Task { await load() } }
                        } label: {
                            row(file)
                        }
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                pendingDelete = file
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索文件名或备注")
            .navigationTitle("文件")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        pickFiles()
                    } label: {
                        Label("上传", systemImage: "plus.circle.fill")
                    }
                }
            }
            .refreshable { await load() }
            .task { if !loadedOnce { await load() } }
            .onAppear {
                uploader.onFileUploaded = { Task { await load() } }
                if loadedOnce { Task { await load() } }
            }
            .confirmationDialog("删除这个文件？",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                presenting: pendingDelete) { file in
                Button("删除「\(file.displayTitle)」", role: .destructive) {
                    Task { await delete(file) }
                }
                Button("取消", role: .cancel) {}
            } message: { file in
                Text("删除后公开链接立即失效，无法恢复。")
            }
            .alert("出错了", isPresented: Binding(get: { errorMessage != nil },
                                                 set: { if !$0 { errorMessage = nil } })) {
                Button("好") {}
            } message: {
                Text(errorMessage ?? "")
            }
            .toast($toastText)
            .overlay(alignment: .bottom) {
                if !uploader.items.isEmpty {
                    uploadFloatingCard
                        .padding(.horizontal, 12)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: uploader.items.isEmpty)
            .onChange(of: uploader.items.isEmpty) { _, empty in
                if empty { uploadExpanded = false }
            }
        }
    }

    // MARK: - Floating upload card

    private var uploadFloatingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { uploadExpanded.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        floatingStatusIcon
                        VStack(alignment: .leading, spacing: 2) {
                            Text(floatingTitle)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(floatingSubtitle)
                                .font(.caption)
                                .foregroundStyle(uploader.hasFailed && !uploader.isActive ? .red : .secondary)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
                Text("\(Int(uploader.overallProgress * 100))%")
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                if uploader.isActive {
                    Button {
                        uploader.cancelAll()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("取消全部上传")
                } else {
                    Button {
                        uploader.dismissFinished()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("关闭上传卡片")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { uploadExpanded.toggle() }
                } label: {
                    Image(systemName: uploadExpanded ? "chevron.down" : "chevron.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(4)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(uploadExpanded ? "收起上传详情" : "展开上传详情")
            }
            ProgressView(value: uploader.overallProgress)
                .tint(uploader.hasFailed && !uploader.isActive ? .red : .accentColor)

            if uploadExpanded {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(uploader.items) { item in
                            uploadRow(item)
                        }
                    }
                }
                .frame(maxHeight: 260)
                if uploader.isActive {
                    Button("取消全部", role: .destructive) { uploader.cancelAll() }
                        .font(.subheadline)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
    }

    private var floatingStatusIcon: some View {
        Group {
            if uploader.isActive {
                ProgressView().controlSize(.small)
            } else if uploader.hasFailed {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
        .frame(width: 24)
    }

    private var floatingTitle: String {
        if uploader.isActive {
            return uploader.currentItem?.filename ?? "上传中"
        }
        if uploader.hasFailed {
            return "上传失败 \(uploader.failedCount) 个"
        }
        return "上传完成"
    }

    private var floatingSubtitle: String {
        if uploader.isActive {
            return "上传中 \(uploader.doneCount)/\(uploader.items.count) · 点按查看详情"
        }
        if uploader.hasFailed {
            return "点按展开查看原因，可重试"
        }
        return "共 \(uploader.items.count) 个文件"
    }

    // MARK: - Upload rows (expanded floating card)

    private func uploadRow(_ item: UploadItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                statusIcon(item)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.filename)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Text(statusText(item))
                        .font(.caption)
                        .foregroundStyle(statusColor(item))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if case .failed = item.status {
                    Button("重试") {
                        uploader.retry(id: item.id)
                    }
                    .font(.subheadline)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            if item.status == .uploading {
                ProgressView(value: item.progress)
            } else if item.status == .preparing {
                ProgressView()
                    .progressViewStyle(.linear)
            }
        }
        .padding(.vertical, 2)
    }

    private func statusIcon(_ item: UploadItem) -> some View {
        Group {
            switch item.status {
            case .waiting:
                Image(systemName: "clock").foregroundStyle(.secondary)
            case .preparing, .uploading:
                ProgressView().controlSize(.small)
            case .done:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .cancelled:
                Image(systemName: "xmark.circle").foregroundStyle(.secondary)
            }
        }
        .frame(width: 24)
    }

    private func statusText(_ item: UploadItem) -> String {
        let size = item.size > 0 ? Fmt.size(item.size) : ""
        switch item.status {
        case .waiting:
            return size.isEmpty ? "等待上传" : "等待上传 · \(size)"
        case .preparing:
            return size.isEmpty ? "读取文件中…" : "读取文件中… · \(size)"
        case .uploading:
            return "上传中 \(Int(item.progress * 100))%\(size.isEmpty ? "" : " · \(size)")"
        case .done:
            return size.isEmpty ? "上传完成" : "上传完成 · \(size)"
        case .failed(let message):
            return message
        case .cancelled:
            return "已取消"
        }
    }

    private func statusColor(_ item: UploadItem) -> Color {
        switch item.status {
        case .failed: return .red
        case .done: return .green
        default: return .secondary
        }
    }

    // MARK: - File rows

    private func row(_ file: FileItem) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(
                get: { !file.downloadDisabled },
                set: { newValue in Task { await setFile(file, on: newValue) } }
            ))
            .labelsHidden()
            .controlSize(.mini)
            .scaleEffect(0.72, anchor: .leading)
            .frame(width: 48, alignment: .leading)
            .disabled(busyIDs.contains(file.id))
            .accessibilityLabel("下载开关")
            VStack(alignment: .leading, spacing: 3) {
                Text(file.displayTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                if !file.remark.isEmpty {
                    Text(file.filename)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(Fmt.size(file.size))
                    Text("下载 \(file.downloadCount)")
                    if file.perIPLimit > 0 {
                        Text("每IP限 \(file.perIPLimit)")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                actionButton(icon: "doc.on.doc", label: "复制公开链接") {
                    copyToPasteboard(state.client.absolute(file.publicURL))
                    withAnimation { toastText = "公开链接已复制" }
                }
                actionButton(icon: "link.badge.plus", label: "复制一次性链接") {
                    Task { await makeOneTime(file) }
                }
                actionButton(icon: "arrow.triangle.2.circlepath", label: "刷新公开链接") {
                    Task { await refreshLink(file) }
                }
            }
            .disabled(busyIDs.contains(file.id))
        }
        .padding(.vertical, 2)
    }

    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    // MARK: - Download switch

    @MainActor
    private func setFile(_ file: FileItem, on: Bool) async {
        guard !busyIDs.contains(file.id) else { return }
        busyIDs.insert(file.id)
        defer { busyIDs.remove(file.id) }
        do {
            try await state.client.patchFile(id: file.id,
                                             fields: ["download_disabled": !on])
            if let i = files.firstIndex(where: { $0.id == file.id }) {
                files[i].downloadDisabled = !on
            }
            withAnimation { toastText = on ? "已打开该文件下载" : "已关闭该文件下载" }
        } catch {
            errorMessage = errorText(error)
            await load()
        }
    }

    @MainActor
    private func makeOneTime(_ file: FileItem) async {
        guard !busyIDs.contains(file.id) else { return }
        busyIDs.insert(file.id)
        defer { busyIDs.remove(file.id) }
        do {
            let url = try await state.client.oneTimeLink(id: file.id)
            copyToPasteboard(url)
            withAnimation { toastText = "一次性链接已复制" }
        } catch {
            errorMessage = errorText(error)
        }
    }

    /// Refresh = reset the public link; the old link dies immediately.
    @MainActor
    private func refreshLink(_ file: FileItem) async {
        guard !busyIDs.contains(file.id) else { return }
        busyIDs.insert(file.id)
        defer { busyIDs.remove(file.id) }
        do {
            let newURL = try await state.client.resetLink(id: file.id)
            if let i = files.firstIndex(where: { $0.id == file.id }) {
                files[i].publicURL = newURL
            }
            copyToPasteboard(newURL)
            withAnimation { toastText = "公开链接已刷新并复制，旧链接失效" }
        } catch {
            errorMessage = errorText(error)
        }
    }

    /// UIKit picker (SwiftUI fileImporter never delivered the selection on
    /// device), then a UIKit-presented remark prompt, then the queue.
    private func pickFiles() {
        DocumentPickerPresenter.present { urls in
            if urls.isEmpty {
                errorMessage = "没有选中文件，请重试"
                return
            }
            RemarkPromptPresenter.present(urls: urls) { entries in
                uploader.enqueue(entries: entries, client: state.client)
            } onCancel: {
                // Clean up the asCopy sandbox copies; nothing uploads.
                for url in urls { try? FileManager.default.removeItem(at: url) }
            }
        } onCancel: {
            // User backed out of the picker; nothing to do.
        }
    }

    @MainActor
    func load() async {
        loading = true
        defer { loading = false; loadedOnce = true }
        do {
            files = try await state.client.listFiles()
        } catch {
            errorMessage = errorText(error)
        }
    }

    @MainActor
    private func delete(_ file: FileItem) async {
        pendingDelete = nil
        do {
            try await state.client.deleteFile(id: file.id)
            files.removeAll { $0.id == file.id }
            withAnimation { toastText = "已删除" }
        } catch {
            errorMessage = errorText(error)
        }
    }
}
