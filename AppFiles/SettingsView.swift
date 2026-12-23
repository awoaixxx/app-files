import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState
    @State private var server = ""
    @State private var token = ""
    @State private var testing = false
    @State private var statusText: String?
    @State private var statusOK = false
    @State private var stats: Stats?
    @State private var cacheBytes: Int64 = 0
    @State private var toastText: String?
    @State private var errorMessage: String?
    @State private var confirmLogout = false

    private var canSubmit: Bool {
        !server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
        return "\(short) (\(build))"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("连接") {
                    HStack {
                        Image(systemName: statusOK ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(statusOK ? .green : .secondary)
                        Text(statusText ?? "未检测")
                            .foregroundStyle(.secondary)
                        Spacer()
                        if testing { ProgressView() }
                    }
                    TextField("服务器地址（如 https://example.com）", text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("管理员令牌", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("测试连接") {
                        Task { await test(server: server, token: token) }
                    }
                    .disabled(testing || !canSubmit)
                    Button("保存") {
                        Task { await save() }
                    }
                    .disabled(testing || !canSubmit)
                }

                Section("用量") {
                    if let stats {
                        LabeledContent("存储占用", value: Fmt.size(stats.storageBytes))
                        LabeledContent("文件数", value: "\(stats.fileCount)")
                        LabeledContent("总下载", value: "\(stats.totalDownloads)")
                        LabeledContent("总拦截", value: "\(stats.totalBlocked)")
                    } else {
                        Text("加载中…").foregroundStyle(.secondary)
                    }
                    Button("刷新用量") {
                        Task { await loadStats() }
                    }
                }

                Section("数据") {
                    LabeledContent("本地缓存", value: Fmt.size(cacheBytes))
                    Button("清除本地缓存") {
                        LocalCache.clearAll()
                        cacheBytes = LocalCache.cacheSizeBytes()
                        withAnimation { toastText = "缓存已清除" }
                    }
                    Button("退出并清除配置", role: .destructive) {
                        confirmLogout = true
                    }
                }

                Section("关于") {
                    LabeledContent("版本", value: appVersion)
                }
            }
            .navigationTitle("设置")
            .refreshable {
                await test(server: state.server, token: state.token)
                await loadStats()
                cacheBytes = LocalCache.cacheSizeBytes()
            }
            .onAppear {
                if server.isEmpty { server = state.server }
                if token.isEmpty { token = state.token }
                if stats == nil {
                    stats = LocalCache.load(Stats.self, key: "stats", scope: state.cacheScope)
                }
                cacheBytes = LocalCache.cacheSizeBytes()
            }
            .task {
                await test(server: state.server, token: state.token)
                await loadStats()
            }
            .confirmationDialog("退出并清除配置？", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("退出", role: .destructive) { state.logout() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将清除钥匙串中的服务器地址、管理员令牌与本地缓存，并返回初始设置页。")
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

    @MainActor
    private func test(server: String, token: String) async {
        testing = true
        defer { testing = false }
        do {
            let ok = try await APIClient(server: server, token: token).ping()
            statusOK = ok
            statusText = ok ? "已连接 \(server)" : "服务器返回异常"
        } catch {
            if !isCancelledError(error) {
                statusOK = false
                statusText = errorText(error)
            }
        }
    }

    @MainActor
    private func save() async {
        testing = true
        defer { testing = false }
        do {
            let ok = try await APIClient(server: server, token: token).ping()
            guard ok else {
                errorMessage = "服务器返回异常，未保存"
                return
            }
            state.save(server: server, token: token)
            statusOK = true
            statusText = "已连接 \(state.server)"
            withAnimation { toastText = "已保存" }
            await loadStats()
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
        }
    }

    @MainActor
    private func loadStats() async {
        do {
            let s = try await state.client.stats()
            stats = s
            LocalCache.save(s, key: "stats", scope: state.cacheScope)
        } catch {
            // Keep cached values; connection row already shows issues.
        }
    }
}
