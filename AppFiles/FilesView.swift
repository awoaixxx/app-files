import SwiftUI

struct FilesView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var uploader = UploadManager.shared

    @State private var files: [FileItem] = []
    @State private var stats: Stats?
    @State private var hydrated = false
    @State private var loading = false
    @State private var initialLoadFinished = false
    @State private var loadErrorText: String?
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var pendingDelete: FileItem?
    @State private var searchText = ""
    @State private var uploadExpanded = false
    @State private var busyIDs: Set<String> = []
    @State private var filterMode: FilterMode = .all
    @State private var sortMode: SortMode = .newest
    @State private var lastRefreshAt: Date?

    enum FilterMode: String, CaseIterable, Identifiable {
        case all, enabled, disabled, ipa
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .enabled: return "开启"
            case .disabled: return "已关闭"
            case .ipa: return "IPA"
            }
        }
    }

    enum SortMode: String, CaseIterable, Identifiable {
        case newest, downloads, size, name
        var id: String { rawValue }
        var title: String {
            switch self {
            case .newest: return "最新上传"
            case .downloads: return "下载最多"
            case .size: return "体积最大"
            case .name: return "按名称"
            }
        }
        var icon: String {
            switch self {
            case .newest: return "clock"
            case .downloads: return "arrow.down.circle"
            case .size: return "externaldrive"
            case .name: return "textformat.abc"
            }
        }
    }

    private var filteredFiles: [FileItem] {
        var result = files
        switch filterMode {
        case .all: break
        case .enabled: result = result.filter { !$0.downloadDisabled }
        case .disabled: result = result.filter { $0.downloadDisabled }
        case .ipa: result = result.filter { $0.isIPA }
        }
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            result = result.filter {
                $0.filename.localizedCaseInsensitiveContains(q)
                    || $0.remark.localizedCaseInsensitiveContains(q)
            }
        }
        switch sortMode {
        case .newest:
            result.sort {
                let d0 = Fmt.parseDate($0.createdAt) ?? .distantPast
                let d1 = Fmt.parseDate($1.createdAt) ?? .distantPast
                return d0 == d1 ? $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending : d0 > d1
            }
        case .downloads:
            result.sort { $0.downloadCount != $1.downloadCount ? $0.downloadCount > $1.downloadCount : $0.displayTitle < $1.displayTitle }
        case .size:
            result.sort { $0.size != $1.size ? $0.size > $1.size : $0.displayTitle < $1.displayTitle }
        case .name:
            result.sort { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
        }
        return result
    }

    private var totalStorage: Int64 {
        stats?.storageBytes ?? files.reduce(0) { $0 + $1.size }
    }

    private var totalDownloads: Int64 {
        stats?.totalDownloads ?? files.reduce(0) { $0 + $1.downloadCount }
    }

    private var totalBlocked: Int64 {
        stats?.totalBlocked ?? 0
    }

    private var totalCount: Int64 {
        stats?.fileCount ?? Int64(files.count)
    }

    var body: some View {
        NavigationStack {
            List {
                // 概览统计卡片
                if !files.isEmpty || stats != nil {
                    Section {
                        summaryCard
                            .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }

                // 刷新失败非阻塞提示（已有缓存时仍正常展示列表）
                if let err = loadErrorText, !files.isEmpty {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "wifi.exclamationmark")
                                .foregroundStyle(.orange)
                            Text("刷新失败，当前显示缓存：\(err)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer()
                            Button("重试") {
                                Task { await load(userInitiated: true) }
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                        }
                    }
                }

                // 筛选胶囊栏
                if !files.isEmpty {
                    Section {
                        filterBar
                            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                            .listRowBackground(Color.clear)
                    }
                }

                // 文件列表主体
                Section {
                    if loading && files.isEmpty && !initialLoadFinished {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在加载文件列表…")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 12)
                    } else if let err = loadErrorText, files.isEmpty {
                        ContentUnavailableView {
                            Label("加载失败", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(err)
                        } actions: {
                            Button("重新加载") {
                                Task { await load(userInitiated: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .listRowBackground(Color.clear)
                    } else if files.isEmpty {
                        ContentUnavailableView {
                            Label("暂无文件", systemImage: "folder")
                        } description: {
                            Text("点右上角「+」上传文件，支持多选")
                        } actions: {
                            Button("上传文件") { pickFiles() }
                                .buttonStyle(.borderedProminent)
                        }
                        .listRowBackground(Color.clear)
                    } else if filteredFiles.isEmpty {
                        ContentUnavailableView {
                            Label("没有匹配结果", systemImage: "magnifyingglass")
                        } description: {
                            Text("可以尝试切换筛选或修改搜索词")
                        } actions: {
                            Button("重置筛选") {
                                filterMode = .all
                                searchText = ""
                            }
                        }
                        .listRowBackground(Color.clear)
                    }

                    ForEach(filteredFiles) { file in
                        NavigationLink {
                            FileDetailView(file: file) {
                                Task { await load(userInitiated: false, force: true) }
                            }
                        } label: {
                            fileRow(file)
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: true) {
                            Button {
                                copyPublicLink(file)
                            } label: {
                                Label("复制链接", systemImage: "doc.on.doc")
                            }
                            .tint(.blue)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                pendingDelete = file
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                Task { await setFile(file, on: file.downloadDisabled) }
                            } label: {
                                Label(file.downloadDisabled ? "开启" : "关闭",
                                      systemImage: file.downloadDisabled ? "checkmark.circle" : "pause.circle")
                            }
                            .tint(file.downloadDisabled ? .green : .orange)
                        }
                        .contextMenu {
                            fileContextMenu(file)
                        }
                    }
                } header: {
                    if !files.isEmpty {
                        HStack {
                            Text("文件（\(filteredFiles.count)）")
                            Spacer()
                            if loading {
                                ProgressView().controlSize(.mini)
                            } else if let t = lastRefreshAt {
                                Text("更新于 \(relativeTimeText(t))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: "搜索文件名或备注")
            .navigationTitle("文件")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(SortMode.allCases) { mode in
                            Button {
                                sortMode = mode
                            } label: {
                                Label(mode.title, systemImage: sortMode == mode ? "checkmark" : mode.icon)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                    }
                    .accessibilityLabel("排序方式")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        pickFiles()
                    } label: {
                        Label("上传", systemImage: "plus.circle.fill")
                    }
                }
            }
            .refreshable {
                await load(userInitiated: true, force: true)
            }
            .onAppear {
                hydrateIfNeeded()
                uploader.onFileUploaded = {
                    Task { await load(userInitiated: false, force: true) }
                }
            }
            .task {
                hydrateIfNeeded()
                await load(userInitiated: false)
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    Task { await load(userInitiated: false) }
                }
            }
            .confirmationDialog("删除这个文件？",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                presenting: pendingDelete) { file in
                Button("删除「\(file.displayTitle)」", role: .destructive) {
                    Task { await delete(file) }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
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

    // MARK: - Summary & Filter

    private var summaryCard: some View {
        HStack(spacing: 10) {
            statTile(title: "文件", value: "\(totalCount)", icon: "doc.on.doc.fill", color: .blue)
            statTile(title: "空间", value: Fmt.size(totalStorage), icon: "internaldrive.fill", color: .indigo)
            statTile(title: "下载", value: "\(totalDownloads)", icon: "arrow.down.circle.fill", color: .green)
            statTile(title: "拦截", value: "\(totalBlocked)", icon: "hand.raised.fill", color: .red)
        }
    }

    private func statTile(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .monospacedDigit()
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
        .padding(.horizontal, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(FilterMode.allCases) { mode in
                    let active = filterMode == mode
                    let count = countFor(mode)
                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            filterMode = mode
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(mode.title)
                            Text("\(count)")
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .opacity(active ? 0.9 : 0.6)
                        }
                        .font(.subheadline.weight(active ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            active ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                            in: Capsule()
                        )
                        .foregroundStyle(active ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private func countFor(_ mode: FilterMode) -> Int {
        switch mode {
        case .all: return files.count
        case .enabled: return files.filter { !$0.downloadDisabled }.count
        case .disabled: return files.filter { $0.downloadDisabled }.count
        case .ipa: return files.filter { $0.isIPA }.count
        }
    }

    // MARK: - File rows

    private func fileBadgeColor(_ file: FileItem) -> Color {
        if file.downloadDisabled { return .gray }
        switch file.fileExtension {
        case "ipa": return .blue
        case "zip", "rar", "7z", "tar", "gz", "tgz": return .orange
        case "pdf": return .red
        case "jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "svg": return .pink
        case "mp4", "mov", "mkv", "avi", "webm", "m4v": return .purple
        case "mp3", "m4a", "wav", "flac", "aac", "ogg": return .teal
        default: return .indigo
        }
    }

    private func fileRow(_ file: FileItem) -> some View {
        HStack(spacing: 12) {
            // 彩色文件类型图标
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(fileBadgeColor(file).opacity(0.14))
                    .frame(width: 40, height: 40)
                Image(systemName: Fmt.fileSymbol(for: file.filename))
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(fileBadgeColor(file))
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(file.displayTitle)
                        .font(.body.weight(.medium))
                        .foregroundStyle(file.downloadDisabled ? .secondary : .primary)
                        .lineLimit(1)
                    if file.downloadDisabled {
                        Text("已关")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
                if !file.remark.isEmpty {
                    Text(file.filename)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Text(Fmt.size(file.size))
                    Label("\(file.downloadCount)", systemImage: "arrow.down")
                        .labelStyle(.titleAndIcon)
                    if file.perIPLimit > 0 {
                        Text("限\(file.perIPLimit)/IP")
                            .foregroundStyle(.orange)
                    }
                    if !file.createdAt.isEmpty {
                        Text(Fmt.date(file.createdAt))
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .monospacedDigit()
            }

            Spacer(minLength: 4)

            // 快捷操作按钮组（清晰不拥挤）
            HStack(spacing: 2) {
                Button {
                    copyPublicLink(file)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.callout)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("复制公开链接")

                Menu {
                    fileContextMenu(file)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.callout)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("更多操作")
            }
            .disabled(busyIDs.contains(file.id))
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func fileContextMenu(_ file: FileItem) -> some View {
        Button {
            copyPublicLink(file)
        } label: {
            Label("复制公开链接", systemImage: "doc.on.doc")
        }
        Button {
            Task { await makeOneTime(file) }
        } label: {
            Label("生成一次性链接", systemImage: "link.badge.plus")
        }
        if file.isIPA {
            Button {
                Task { await makeInstallLink(file) }
            } label: {
                Label("生成 IPA 安装链接", systemImage: "iphone.and.arrow.down")
            }
        }
        Divider()
        Button {
            Task { await setFile(file, on: file.downloadDisabled) }
        } label: {
            Label(file.downloadDisabled ? "开启下载" : "关闭下载",
                  systemImage: file.downloadDisabled ? "checkmark.circle" : "pause.circle")
        }
        Button {
            Task { await refreshLink(file) }
        } label: {
            Label("刷新公开链接（旧链接失效）", systemImage: "arrow.triangle.2.circlepath")
        }
        Divider()
        Button(role: .destructive) {
            pendingDelete = file
        } label: {
            Label("删除文件", systemImage: "trash")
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
        if uploader.isActive { return uploader.currentItem?.filename ?? "上传中" }
        if uploader.hasFailed { return "上传失败 \(uploader.failedCount) 个" }
        return "上传完成"
    }

    private var floatingSubtitle: String {
        if uploader.isActive { return "上传中 \(uploader.doneCount)/\(uploader.items.count) · 点按查看详情" }
        if uploader.hasFailed { return "点按展开查看原因，可重试" }
        return "共 \(uploader.items.count) 个文件"
    }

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
                    Button("重试") { uploader.retry(id: item.id) }
                        .font(.subheadline)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            if item.status == .uploading {
                ProgressView(value: item.progress)
            } else if item.status == .preparing {
                ProgressView().progressViewStyle(.linear)
            }
        }
        .padding(.vertical, 2)
    }

    private func statusIcon(_ item: UploadItem) -> some View {
        Group {
            switch item.status {
            case .waiting: Image(systemName: "clock").foregroundStyle(.secondary)
            case .preparing, .uploading: ProgressView().controlSize(.small)
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case .cancelled: Image(systemName: "xmark.circle").foregroundStyle(.secondary)
            }
        }
        .frame(width: 24)
    }

    private func statusText(_ item: UploadItem) -> String {
        let size = item.size > 0 ? Fmt.size(item.size) : ""
        switch item.status {
        case .waiting: return size.isEmpty ? "等待上传" : "等待上传 · \(size)"
        case .preparing: return size.isEmpty ? "读取文件中…" : "读取文件中… · \(size)"
        case .uploading: return "上传中 \(Int(item.progress * 100))%\(size.isEmpty ? "" : " · \(size)")"
        case .done: return size.isEmpty ? "上传完成" : "上传完成 · \(size)"
        case .failed(let message): return message
        case .cancelled: return "已取消"
        }
    }

    private func statusColor(_ item: UploadItem) -> Color {
        switch item.status {
        case .failed: return .red
        case .done: return .green
        default: return .secondary
        }
    }

    // MARK: - Actions

    private func copyPublicLink(_ file: FileItem) {
        copyToPasteboard(state.client.absolute(file.publicURL))
        withAnimation { toastText = "公开链接已复制" }
    }

    private func relativeTimeText(_ date: Date) -> String {
        let secs = Int(Date().timeIntervalSince(date))
        if secs < 10 { return "刚刚" }
        if secs < 60 { return "\(secs)秒前" }
        let mins = secs / 60
        if mins < 60 { return "\(mins)分钟前" }
        let hours = mins / 60
        return "\(hours)小时前"
    }

    private func hydrateIfNeeded() {
        guard !hydrated else { return }
        hydrated = true
        let scope = state.cacheScope
        if let cachedFiles = LocalCache.load([FileItem].self, key: "files", scope: scope) {
            files = cachedFiles
        }
        if let cachedStats = LocalCache.load(Stats.self, key: "stats", scope: scope) {
            stats = cachedStats
        }
    }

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
                LocalCache.save(files, key: "files", scope: state.cacheScope)
            }
            withAnimation { toastText = on ? "已开启下载" : "已关闭下载" }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
            await load(userInitiated: false, force: true)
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
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func makeInstallLink(_ file: FileItem) async {
        guard !busyIDs.contains(file.id) else { return }
        busyIDs.insert(file.id)
        defer { busyIDs.remove(file.id) }
        do {
            let info = try await state.client.installLink(id: file.id)
            copyToPasteboard(info.installURL)
            withAnimation { toastText = "安装链接已复制" }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func refreshLink(_ file: FileItem) async {
        guard !busyIDs.contains(file.id) else { return }
        busyIDs.insert(file.id)
        defer { busyIDs.remove(file.id) }
        do {
            let newURL = try await state.client.resetLink(id: file.id)
            if let i = files.firstIndex(where: { $0.id == file.id }) {
                files[i].publicURL = newURL
                LocalCache.save(files, key: "files", scope: state.cacheScope)
            }
            copyToPasteboard(newURL)
            withAnimation { toastText = "公开链接已刷新并复制" }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    private func pickFiles() {
        DocumentPickerPresenter.present { urls in
            if urls.isEmpty {
                errorMessage = "没有选中文件，请重试"
                return
            }
            RemarkPromptPresenter.present(urls: urls) { entries in
                uploader.enqueue(entries: entries, client: state.client)
            } onCancel: {
                for url in urls { try? FileManager.default.removeItem(at: url) }
            }
        } onCancel: {}
    }

    @MainActor
    func load(userInitiated: Bool, force: Bool = false) async {
        if loading && !force { return }
        loading = true
        defer { loading = false }

        let scope = state.cacheScope
        let client = state.client
        var lastError: Error?

        // 遇到瞬时网络错误或非用户主动取消时自动重试 1 次
        for attempt in 0..<2 {
            do {
                async let filesTask = client.listFiles()
                async let statsTask = client.stats()
                let newFiles = try await filesTask
                files = newFiles
                LocalCache.save(newFiles, key: "files", scope: scope)
                if let newStats = try? await statsTask {
                    stats = newStats
                    LocalCache.save(newStats, key: "stats", scope: scope)
                }
                loadErrorText = nil
                lastRefreshAt = Date()
                initialLoadFinished = true
                return
            } catch {
                if isCancelledError(error) {
                    // 不弹假错误，也不把 initialLoadFinished 错误锁死为成功
                    return
                }
                lastError = error
                let msg = errorText(error)
                if msg.contains("401") || msg.contains("403") {
                    break
                }
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
        }

        if let lastError {
            initialLoadFinished = true
            let msg = errorText(lastError)
            loadErrorText = msg
            if userInitiated && !files.isEmpty {
                errorMessage = msg
            }
        }
    }

    @MainActor
    private func delete(_ file: FileItem) async {
        pendingDelete = nil
        do {
            try await state.client.deleteFile(id: file.id)
            files.removeAll { $0.id == file.id }
            LocalCache.save(files, key: "files", scope: state.cacheScope)
            withAnimation { toastText = "已删除" }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }
}
