import SwiftUI

struct RulesView: View {
    @EnvironmentObject var state: AppState
    @State private var whitelistOnly = false
    @State private var siteClosed = false
    @State private var settingsLoaded = false
    @State private var blacklist: [RuleEntry] = []
    @State private var whitelist: [RuleEntry] = []
    @State private var newList = "black"
    @State private var newIP = ""
    @State private var newRemark = ""
    @State private var busy = false
    @State private var toastText: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("关闭全部访问", isOn: $siteClosed)
                        .tint(.red)
                        .onChange(of: siteClosed) { _, value in
                            guard settingsLoaded else { return }
                            Task { await patchSettings(["site_closed": value],
                                                       revert: { siteClosed = !value }) }
                        }
                    Toggle("仅白名单可下载", isOn: $whitelistOnly)
                        .onChange(of: whitelistOnly) { _, value in
                            guard settingsLoaded else { return }
                            Task { await patchSettings(["whitelist_only": value],
                                                       revert: { whitelistOnly = !value }) }
                        }
                } header: {
                    Text("下载规则")
                } footer: {
                    Text("关闭全部访问后，所有公开链接、一次性链接和安装链接都不可达（404），App 管理不受影响。")
                }

                Section("添加规则") {
                    Picker("名单", selection: $newList) {
                        Text("黑名单").tag("black")
                        Text("白名单").tag("white")
                    }
                    .pickerStyle(.segmented)
                    TextField("IP 地址", text: $newIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("备注（可选）", text: $newRemark)
                    Button("添加") {
                        Task { await addRule() }
                    }
                    .disabled(busy || newIP.trimmingCharacters(in: .whitespaces).isEmpty)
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
                    }
                }
            }
            .navigationTitle("规则")
            .refreshable { await load() }
            .task { await load() }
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
                Text(rule.ip).font(.body.weight(.medium))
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

    @MainActor
    func load() async {
        do {
            async let settingsTask = state.client.settings()
            async let rulesTask = state.client.rules()
            let settings = try await settingsTask
            let rules = try await rulesTask
            settingsLoaded = false
            whitelistOnly = settings.whitelistOnly
            siteClosed = settings.siteClosed
            blacklist = rules.blacklist
            whitelist = rules.whitelist
            // Let onChange from the assignments above settle before arming.
            DispatchQueue.main.async { settingsLoaded = true }
        } catch {
            errorMessage = errorText(error)
        }
    }

    @MainActor
    private func patchSettings(_ fields: [String: Any], revert: @escaping () -> Void) async {
        do {
            try await state.client.patchSettings(fields: fields)
            withAnimation { toastText = "已保存" }
        } catch {
            settingsLoaded = false
            revert()
            DispatchQueue.main.async { settingsLoaded = true }
            errorMessage = errorText(error)
        }
    }

    @MainActor
    private func addRule() async {
        let ip = newIP.trimmingCharacters(in: .whitespaces)
        guard !ip.isEmpty else { return }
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
            errorMessage = errorText(error)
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
            withAnimation { toastText = "已删除" }
        } catch {
            errorMessage = errorText(error)
        }
    }
}
