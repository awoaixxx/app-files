import SwiftUI

struct LogsView: View {
    @EnvironmentObject var state: AppState
    @State private var logs: [LogEntry] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var filter: LogFilter = .all
    @State private var blacklistIPs: Set<String> = []
    @State private var whitelistIPs: Set<String> = []
    @State private var dailyStats: [DailyStat] = []

    enum LogFilter: String, CaseIterable, Identifiable {
        case all, download, upload, blocked, stats
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .download: return "下载"
            case .upload: return "上传"
            case .blocked: return "拦截"
            case .stats: return "每日统计"
            }
        }
        var emptyText: String {
            switch self {
            case .all: return "上传、下载或被拦截后会出现在这里"
            case .download: return "还没有下载记录"
            case .upload: return "还没有上传记录"
            case .blocked: return "还没有拦截记录"
            case .stats: return "还没有下载记录"
            }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("筛选", selection: $filter) {
                    ForEach(LogFilter.allCases) { f in
                        Text(f.title).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .onChange(of: filter) { _, _ in
                    Task { await load() }
                }

                Group {
                if filter == .stats {
                    if dailyStats.isEmpty && !loading {
                        Spacer()
                        ContentUnavailableView {
                            Label("暂无每日统计", systemImage: "chart.bar")
                        } description: {
                            Text("有下载后会按天统计在这里")
                        }
                        Spacer()
                    } else {
                        List {
                            Section("每日下载量（最近 14 天）") {
                                ForEach(dailyStats) { stat in
                                    HStack {
                                        Text(stat.day)
                                        Spacer()
                                        Text("\(stat.downloads) 次")
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                        .listStyle(.insetGrouped)
                    }
                } else if loading && logs.isEmpty {
                    Spacer()
                    ProgressView("加载中…")
                    Spacer()
                } else if logs.isEmpty {
                    Spacer()
                    ContentUnavailableView {
                        Label("暂无\(filter == .all ? "日志" : filter.title + "记录")",
                              systemImage: "list.bullet.rectangle")
                    } description: {
                        Text(filter.emptyText)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(logs) { log in
                            VStack(alignment: .leading, spacing: 2) {
                                if !log.filename.isEmpty {
                                    Text(log.filename)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                LogRow(log: log,
                                       blacklisted: blacklistIPs.contains(log.ip),
                                       whitelisted: whitelistIPs.contains(log.ip)) { list in
                                    Task { await toggleRule(list: list, ip: log.ip) }
                                }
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
                    .listStyle(.insetGrouped)
                }
                }
            }
            .navigationTitle("日志")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await load() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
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

    @MainActor
    func load() async {
        loading = true
        defer { loading = false }
        do {
            let rules = try await state.client.rules()
            blacklistIPs = Set(rules.blacklist.map(\.ip))
            whitelistIPs = Set(rules.whitelist.map(\.ip))
            if filter == .stats {
                dailyStats = try await state.client.dailyStats()
            } else {
                logs = try await state.client.logs(type: filter.rawValue, limit: 100)
            }
        } catch {
            if !isCancelledError(error) { errorMessage = errorText(error) }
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
}
