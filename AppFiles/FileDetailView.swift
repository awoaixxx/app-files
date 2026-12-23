import SwiftUI

struct FileDetailView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) var dismiss
    var onChanged: () -> Void

    @State private var file: FileItem
    @State private var filenameText: String
    @State private var remark: String
    @State private var perIPText: String
    @State private var publicURL: String
    @State private var oneTimeURL: String?
    @State private var installInfo: InstallLinkResponse?
    @State private var logs: [LogEntry] = []
    @State private var logsLoading = false
    @State private var blacklistIPs: Set<String> = []
    @State private var whitelistIPs: Set<String> = []
    @State private var busy = false
    @State private var toastText: String?
    @State private var errorMessage: String?
    @State private var confirmReset = false
    @State private var confirmDelete = false

    init(file: FileItem, onChanged: @escaping () -> Void) {
        self.onChanged = onChanged
        _file = State(initialValue: file)
        _filenameText = State(initialValue: file.filename)
        _remark = State(initialValue: file.remark)
        _perIPText = State(initialValue: String(file.perIPLimit))
        _publicURL = State(initialValue: file.publicURL)
    }

    private var perIPUnchanged: Bool {
        Int64(perIPText.trimmingCharacters(in: .whitespaces)) == file.perIPLimit
    }

    private var resolvedPublicURL: String {
        state.client.absolute(publicURL)
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.accentColor.opacity(0.14))
                            .frame(width: 48, height: 48)
                        Image(systemName: Fmt.fileSymbol(for: file.filename))
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(file.displayTitle)
                            .font(.headline)
                            .lineLimit(2)
                        HStack(spacing: 8) {
                            Text(Fmt.size(file.size))
                            Text("下载 \(file.downloadCount)")
                            if file.downloadDisabled {
                                Text("已关闭").foregroundStyle(.orange)
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    }
                }
                .padding(.vertical, 2)
                if !file.createdAt.isEmpty {
                    LabeledContent("上传时间", value: Fmt.date(file.createdAt))
                }
                if !file.contentType.isEmpty {
                    LabeledContent("类型", value: file.contentType)
                }
            }

            Section("文件名") {
                TextField("文件名", text: $filenameText)
                    .autocorrectionDisabled()
                Text("改名后下载保存为新名字，链接不变。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("保存文件名") {
                    Task { await saveFilename() }
                }
                .disabled(busy || filenameText.trimmingCharacters(in: .whitespaces) == file.filename
                          || filenameText.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Section("备注") {
                TextField("备注（列表里显示）", text: $remark)
                Button("保存备注") {
                    Task { await saveRemark() }
                }
                .disabled(busy || remark.trimmingCharacters(in: .whitespaces) == file.remark)
            }

            Section("公开链接") {
                Text(resolvedPublicURL)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                Button {
                    copyToPasteboard(resolvedPublicURL)
                    withAnimation { toastText = "链接已复制" }
                } label: {
                    Label("复制公开链接", systemImage: "doc.on.doc")
                }
                if let url = URL(string: resolvedPublicURL) {
                    Link(destination: url) {
                        Label("在浏览器打开", systemImage: "safari")
                    }
                }
                Button(role: .destructive) {
                    confirmReset = true
                } label: {
                    Label("重置链接", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(busy)
            }

            Section("一次性链接") {
                if let oneTimeURL {
                    HStack(spacing: 8) {
                        Text(oneTimeURL)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button {
                            copyToPasteboard(oneTimeURL)
                            withAnimation { toastText = "已复制" }
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                    }
                }
                Button {
                    Task { await makeOneTime() }
                } label: {
                    Label(oneTimeURL == nil ? "生成一次性链接并复制" : "再生成一个并复制",
                          systemImage: "link.badge.plus")
                }
                .disabled(busy)
            }

            if file.isIPA {
                Section("安装链接") {
                    if let installInfo {
                        LabeledContent("应用", value: installInfo.title)
                        LabeledContent("版本", value: installInfo.version)
                        LabeledContent("包名", value: installInfo.bundleID)
                        HStack(spacing: 8) {
                            Text(installInfo.installURL)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Spacer()
                            Button {
                                copyToPasteboard(installInfo.installURL)
                                withAnimation { toastText = "安装链接已复制" }
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    Button {
                        Task { await makeInstallLink() }
                    } label: {
                        Label(installInfo == nil ? "生成安装链接并复制" : "重新生成并复制（旧链接失效）",
                              systemImage: "iphone.and.arrow.down")
                    }
                    .disabled(busy)
                    Text("朋友在 Safari 打开链接即可直接安装。该文件开关要打开；个人证书签的包只有 UDID 已注册的设备能装。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("下载限制") {
                HStack {
                    Text("每 IP 上限")
                    Spacer()
                    TextField("0", text: $perIPText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                    Text("次").foregroundStyle(.secondary)
                }
                Text("0 表示不限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("保存上限") {
                    Task { await savePerIP() }
                }
                .disabled(busy || perIPUnchanged)
                Toggle("关闭该文件下载", isOn: Binding(
                    get: { file.downloadDisabled },
                    set: { newValue in Task { await saveDisabled(newValue) } }
                ))
                .disabled(busy)
            }

            Section {
                if logsLoading && logs.isEmpty {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("加载日志…").foregroundStyle(.secondary)
                    }
                } else if logs.isEmpty {
                    Text("暂无记录").foregroundStyle(.secondary)
                } else {
                    ForEach(logs) { log in
                        LogRow(log: log,
                               blacklisted: blacklistIPs.contains(log.ip),
                               whitelisted: whitelistIPs.contains(log.ip)) { list in
                            Task { await toggleRule(list: list, ip: log.ip) }
                        }
                        .contextMenu {
                            if !log.ip.isEmpty {
                                Button {
                                    copyToPasteboard(log.ip)
                                    withAnimation { toastText = "IP 已复制" }
                                } label: {
                                    Label("复制 IP", systemImage: "doc.on.doc")
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("下载日志（\(logs.count)）")
            }

            Section {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除文件", systemImage: "trash")
                }
                .disabled(busy)
            }
        }
        .navigationTitle(file.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if busy {
                ToolbarItem(placement: .topBarTrailing) {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .task { await loadLogs() }
        .refreshable { await loadLogs() }
        .confirmationDialog("重置公开链接？", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("重置", role: .destructive) { Task { await resetLink() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("旧链接立即失效，需要把新链接重新发出去。")
        }
        .confirmationDialog("删除这个文件？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive) { Task { await deleteFile() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后公开链接立即失效，无法恢复。")
        }
        .alert("出错了", isPresented: Binding(get: { errorMessage != nil },
                                             set: { if !$0 { errorMessage = nil } })) {
            Button("好") {}
        } message: {
            Text(errorMessage ?? "")
        }
        .toast($toastText)
    }

    @MainActor
    private func loadLogs() async {
        logsLoading = true
        defer { logsLoading = false }
        do {
            async let logsTask = state.client.logs(fileID: file.id, limit: 50)
            async let rulesTask = state.client.rules()
            logs = try await logsTask
            let rules = try await rulesTask
            blacklistIPs = Set(rules.blacklist.map(\.ip))
            whitelistIPs = Set(rules.whitelist.map(\.ip))
        } catch {
            // Non-fatal: keep detail page usable.
        }
    }

    @MainActor
    private func run(toast: String, action: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await action()
            withAnimation { toastText = toast }
            onChanged()
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func saveFilename() async {
        let value = filenameText.trimmingCharacters(in: .whitespaces)
        await run(toast: "文件名已修改") {
            try await state.client.patchFile(id: file.id, fields: ["filename": value])
            file.filename = value
            filenameText = value
        }
    }

    @MainActor
    private func saveRemark() async {
        let value = remark.trimmingCharacters(in: .whitespaces)
        await run(toast: "备注已保存") {
            try await state.client.patchFile(id: file.id, fields: ["remark": value])
            file.remark = value
            remark = value
        }
    }

    @MainActor
    private func savePerIP() async {
        let value = Int64(perIPText.trimmingCharacters(in: .whitespaces)) ?? -1
        guard value >= 0 else {
            errorMessage = "每 IP 上限要填 0 或正整数"
            return
        }
        await run(toast: "已保存") {
            try await state.client.patchFile(id: file.id, fields: ["per_ip_limit": value])
            file.perIPLimit = value
        }
    }

    @MainActor
    private func saveDisabled(_ value: Bool) async {
        guard value != file.downloadDisabled else { return }
        busy = true
        defer { busy = false }
        do {
            try await state.client.patchFile(id: file.id, fields: ["download_disabled": value])
            file.downloadDisabled = value
            withAnimation { toastText = value ? "已关闭该文件下载" : "已开启该文件下载" }
            onChanged()
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func resetLink() async {
        await run(toast: "新链接已生成并复制") {
            let newURL = try await state.client.resetLink(id: file.id)
            publicURL = newURL
            file.publicURL = newURL
            copyToPasteboard(newURL)
        }
    }

    @MainActor
    private func makeOneTime() async {
        await run(toast: "一次性链接已复制") {
            let url = try await state.client.oneTimeLink(id: file.id)
            oneTimeURL = url
            copyToPasteboard(url)
        }
    }

    @MainActor
    private func makeInstallLink() async {
        await run(toast: "安装链接已复制") {
            let info = try await state.client.installLink(id: file.id)
            installInfo = info
            copyToPasteboard(info.installURL)
        }
    }

    @MainActor
    private func toggleRule(list: String, ip: String) async {
        let isIn = list == "black" ? blacklistIPs.contains(ip) : whitelistIPs.contains(ip)
        do {
            if isIn {
                try await state.client.deleteRule(list: list, ip: ip)
                if list == "black" { blacklistIPs.remove(ip) } else { whitelistIPs.remove(ip) }
                withAnimation { toastText = list == "black" ? "已解除黑名单" : "已解除白名单" }
            } else {
                try await state.client.addRule(list: list, ip: ip, remark: "")
                if list == "black" { blacklistIPs.insert(ip) } else { whitelistIPs.insert(ip) }
                withAnimation { toastText = list == "black" ? "已拉黑，边缘拦截已同步" : "已加入白名单" }
            }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func deleteFile() async {
        busy = true
        defer { busy = false }
        do {
            try await state.client.deleteFile(id: file.id)
            onChanged()
            dismiss()
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }
}

struct LogRow: View {
    var log: LogEntry
    var blacklisted: Bool = false
    var whitelisted: Bool = false
    var onToggleRule: ((String) -> Void)? = nil

    private var icon: (name: String, color: Color) {
        switch log.eventType {
        case "upload": return ("arrow.up.circle.fill", .blue)
        case "blocked": return ("hand.raised.fill", .red)
        default: return ("arrow.down.circle.fill", .green)
        }
    }

    private var typeLabel: String {
        switch log.eventType {
        case "upload": return "上传"
        case "blocked": return "已拦截"
        default: return "已下载"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon.name)
                .foregroundStyle(icon.color)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(log.ip.isEmpty ? "未知 IP" : log.ip)
                        .font(.subheadline.weight(.medium))
                    if !log.locationText.isEmpty {
                        Text(log.locationText).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !log.org.isEmpty {
                    Text(log.org)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(Fmt.date(log.createdAt))
                    Text(typeLabel)
                        .foregroundStyle(icon.color)
                    if log.eventType == "upload" && log.size > 0 {
                        Text(Fmt.size(log.size))
                    }
                    if log.eventType == "download" && !log.linkType.isEmpty {
                        Text(log.linkType == "one-time" ? "一次性链接" : "公开链接")
                    }
                    if log.eventType == "blocked" && !log.reason.isEmpty {
                        Text(log.reason).foregroundStyle(.red)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            if let onToggleRule, !log.ip.isEmpty, log.eventType != "upload" {
                HStack(spacing: 4) {
                    Button {
                        onToggleRule("black")
                    } label: {
                        Image(systemName: blacklisted ? "nosign" : "hand.raised.circle")
                            .font(.title3)
                            .foregroundStyle(blacklisted ? .red : .secondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(blacklisted ? "解除黑名单" : "拉黑")
                    Button {
                        onToggleRule("white")
                    } label: {
                        Image(systemName: whitelisted ? "checkmark.circle.fill" : "plus.circle")
                            .font(.title3)
                            .foregroundStyle(whitelisted ? .green : .secondary)
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(whitelisted ? "解除白名单" : "加入白名单")
                }
            }
        }
        .padding(.vertical, 2)
    }
}
