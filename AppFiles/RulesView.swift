import SwiftUI

struct RulesView: View {
    @EnvironmentObject var state: AppState
    @State private var whitelistOnly = false
    @State private var siteClosed = false
    @State private var blacklist: [RuleEntry] = []
    @State private var whitelist: [RuleEntry] = []
    @State private var newList = "black"
    @State private var newIP = ""
    @State private var newRemark = ""
    @State private var busy = false
    @State private var loading = false
    @State private var hydrated = false
    @State private var confirmSiteClose = false
    @State private var toastText: String?
    @State private var errorMessage: String?

    private var trimmedIP: String {
        newIP.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("关闭全部访问", isOn: Binding(
                        get: { siteClosed },
                        set: { value in
                            if value {
                                confirmSiteClose = true
                            } else {
                                Task { await patchSiteClosed(false) }
                            }
                        }
                    ))
                    .tint(.red)
                    .disabled(busy)

                    Toggle("仅白名单可下载", isOn: Binding(
                        get: { whitelistOnly },
                        set: { value in
                            Task { await patchWhitelistOnly(value) }
                        }
                    ))
                    .disabled(busy)
                } header: {
                    Text("下载规则")
                } footer: {
                    Text("关闭全部访问后，所有公开链接、一次性链接和安装链接都不可达（404），App 管理不受影响。")
                }

                Section {
                    Picker("名单", selection: $newList) {
                        Text("黑名单").tag("black")
                        Text("白名单").tag("white")
                    }
                    .pickerStyle(.segmented)
                    TextField("IP 或 CIDR（如 1.2.3.4 或 1.2.3.0/24）", text: $newIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !trimmedIP.isEmpty && !Fmt.isValidIPOrCIDR(trimmedIP) {
                        Text("IP / CIDR 格式看起来不对，请检查")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    TextField("备注（可选）", text: $newRemark)
                    Button("添加") {
                        Task { await addRule() }
                    }
                    .disabled(busy || trimmedIP.isEmpty)
                } header: {
                    Text("添加规则")
                }

                Section("黑名单（\(blacklist.count)）") {
                    if blacklist.isEmpty {
                        Text("暂无").foregroundStyle(.secondary)
                    }
                    ForEach(blacklist) { rule in
                        ruleRow(rule, list: "black")
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await deleteRule(list: "black", ip: rule.ip) }
                                } label: { Label("删除", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button {
                                    copyToPasteboard(rule.ip)
                                    withAnimation { toastText = "IP 已复制" }
                                } label: {
                                    Label("复制 IP", systemImage: "doc.on.doc")
                                }
                            }
                    }
                }

                Section("白名单（\(whitelist.count)）") {
                    if whitelist.isEmpty {
                        Text("暂无").foregroundStyle(.secondary)
                    }
                    ForEach(whitelist) { rule in
                        ruleRow(rule, list: "white")
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await deleteRule(list: "white", ip: rule.ip) }
                                } label: { Label("删除", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button {
                                    copyToPasteboard(rule.ip)
                                    withAnimation { toastText = "IP 已复制" }
                                } label: {
                                    Label("复制 IP", systemImage: "doc.on.doc")
                                }
                            }
                    }
                }
            }
            .navigationTitle("规则")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        if loading {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(loading)
                }
            }
            .refreshable { await load() }
            .onAppear {
                hydrateIfNeeded()
            }
            .task {
                hydrateIfNeeded()
                await load()
            }
            .confirmationDialog("关闭全部访问？", isPresented: $confirmSiteClose, titleVisibility: .visible) {
                Button("确认关闭", role: .destructive) {
                    Task { await patchSiteClosed(true) }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("开启后所有对外链接将立即返回 404，可随时在此重新打开。")
            }
            .alert("出错了", isPresented: Binding(get: { errorMessage != nil },
                                                 set: { if !$0 { errorMessage = nil } })) {
                Button("好") {}
            } message: {
                Text(errorMessage ?? "")
            }
            .toast($toastText)
        }
    }

    private func ruleRow(_ rule: RuleEntry, list: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.ip)
                    .font(.body.weight(.medium))
                    .monospacedDigit()
                HStack(spacing: 6) {
                    if !rule.remark.isEmpty { Text(rule.remark) }
                    if !rule.createdAt.isEmpty { Text(Fmt.date(rule.createdAt)) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive) {
                Task { await deleteRule(list: list, ip: rule.ip) }
            } label: {
                Image(systemName: "trash")
                    .padding(6)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("删除")
        }
    }

    private func hydrateIfNeeded() {
        guard !hydrated else { return }
        hydrated = true
        let scope = state.cacheScope
        if let settings = LocalCache.load(ServerSettings.self, key: "settings", scope: scope) {
            whitelistOnly = settings.whitelistOnly
            siteClosed = settings.siteClosed
        }
        if let rules = LocalCache.load(RulesResponse.self, key: "rules", scope: scope) {
            blacklist = rules.blacklist
            whitelist = rules.whitelist
        }
    }

    @MainActor
    func load() async {
        loading = true
        defer { loading = false }
        let scope = state.cacheScope
        do {
            async let settingsTask = state.client.settings()
            async let rulesTask = state.client.rules()
            let settings = try await settingsTask
            let rules = try await rulesTask
            whitelistOnly = settings.whitelistOnly
            siteClosed = settings.siteClosed
            blacklist = rules.blacklist
            whitelist = rules.whitelist
            LocalCache.save(settings, key: "settings", scope: scope)
            LocalCache.save(rules, key: "rules", scope: scope)
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func patchSiteClosed(_ value: Bool) async {
        busy = true
        defer { busy = false }
        let prev = siteClosed
        siteClosed = value
        do {
            try await state.client.patchSettings(fields: ["site_closed": value])
            withAnimation { toastText = value ? "已关闭全部访问" : "已恢复访问" }
        } catch {
            siteClosed = prev
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func patchWhitelistOnly(_ value: Bool) async {
        busy = true
        defer { busy = false }
        let prev = whitelistOnly
        whitelistOnly = value
        do {
            try await state.client.patchSettings(fields: ["whitelist_only": value])
            withAnimation { toastText = "已保存" }
        } catch {
            whitelistOnly = prev
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func addRule() async {
        let ip = trimmedIP
        guard !ip.isEmpty else { return }
        guard Fmt.isValidIPOrCIDR(ip) else {
            errorMessage = "请输入有效的 IPv4 / IPv6 或 CIDR 地址"
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await state.client.addRule(list: newList, ip: ip,
                                           remark: newRemark.trimmingCharacters(in: .whitespaces))
            newIP = ""
            newRemark = ""
            withAnimation { toastText = "已添加" }
            await load()
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func deleteRule(list: String, ip: String) async {
        do {
            try await state.client.deleteRule(list: list, ip: ip)
            if list == "black" {
                blacklist.removeAll { $0.ip == ip }
            } else {
                whitelist.removeAll { $0.ip == ip }
            }
            LocalCache.save(RulesResponse(blacklist: blacklist, whitelist: whitelist),
                            key: "rules", scope: state.cacheScope)
            withAnimation { toastText = "已删除" }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }
}
