import SwiftUI

struct LogsView: View {
    @EnvironmentObject var state: AppState
    @State private var logs: [LogEntry] = []
    @State private var loading = false
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var filter: LogFilter = .all
    @State private var searchText = ""
    @State private var blacklistIPs: Set<String> = []
    @State private var whitelistIPs: Set<String> = []
    @State private var dailyStats: [DailyStat] = []
    @State private var activeToken = UUID()
    @State private var hydrated = false

    enum LogFilter: String, CaseIterable, Identifiable {
        case all, download, upload, blocked, stats
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: return "全部"
            case .download: return "下载"
            case .upload: return "上传"
            case .blocked: return "拦截"
            case .stats: return "统计"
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

    private var filteredLogs: [LogEntry] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return logs }
        return logs.filter {
            $0.ip.localizedCaseInsensitiveContains(q)
                || $0.filename.localizedCaseInsensitiveContains(q)
                || $0.locationText.localizedCaseInsensitiveContains(q)
                || $0.org.localizedCaseInsensitiveContains(q)
                || $0.reason.localizedCaseInsensitiveContains(q)
        }
    }

    private var maxDailyDownloads: Int64 {
        max(dailyStats.map(\.downloads).max() ?? 1, 1)
    }

    private var total14DayDownloads: Int64 {
        dailyStats.reduce(0) { $0 + $1.downloads }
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
                .onChange(of: filter) { _, newFilter in
                    hydrateFilter(newFilter)
                    Task { await load(target: newFilter) }
                }

                Group {
                    if filter == .stats {
                        statsContent
                    } else {
                        logsContent
                    }
                }
            }
            .navigationTitle("日志")
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: "搜索 IP、文件名或地区")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await load(target: filter) }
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
            .refreshable { await load(target: filter) }
            .onAppear {
                if !hydrated {
                    hydrated = true
                    hydrateFilter(filter)
                }
            }
            .task {
                if !hydrated {
                    hydrated = true
                    hydrateFilter(filter)
                }
                await load(target: filter)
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

    @ViewBuilder
    private var statsContent: some View {
        if dailyStats.isEmpty && loading {
            Spacer()
            ProgressView("加载中…")
            Spacer()
        } else if dailyStats.isEmpty {
            Spacer()
            ContentUnavailableView {
                Label("暂无每日统计", systemImage: "chart.bar")
            } description: {
                Text("有下载后会按天统计在这里")
            }
            Spacer()
        } else {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("最近 14 天总下载")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(total14DayDownloads)")
                                .font(.title2.bold())
                                .monospacedDigit()
                        }
                        Spacer()
                        if let peak = dailyStats.max(by: { $0.downloads < $1.downloads }), peak.downloads > 0 {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text("峰值（\(peak.day)）")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text("\(peak.downloads) 次")
                                    .font(.headline)
                                    .foregroundStyle(Color.accentColor)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("每日下载量") {
                    ForEach(dailyStats) { stat in
                        let ratio = Double(stat.downloads) / Double(maxDailyDownloads)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(stat.day)
                                    .font(.subheadline)
                                    .monospacedDigit()
                                Spacer()
                                Text("\(stat.downloads) 次")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(stat.downloads > 0 ? .primary : .secondary)
                                    .monospacedDigit()
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color(.tertiarySystemFill))
                                    Capsule()
                                        .fill(Color.accentColor)
                                        .frame(width: max(stat.downloads > 0 ? 6 : 0, geo.size.width * ratio))
                                }
                            }
                            .frame(height: 6)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    @ViewBuilder
    private var logsContent: some View {
        if loading && logs.isEmpty {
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
        } else if filteredLogs.isEmpty {
            Spacer()
            ContentUnavailableView {
                Label("没有匹配日志", systemImage: "magnifyingglass")
            } description: {
                Text("换个关键词试试")
            }
            Spacer()
        } else {
            List {
                ForEach(filteredLogs) { log in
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

    private func hydrateFilter(_ target: LogFilter) {
        let scope = state.cacheScope
        if target == .stats {
            if let cached = LocalCache.load([DailyStat].self, key: "daily_stats", scope: scope) {
                dailyStats = cached
            }
        } else {
            if let cached = LocalCache.load([LogEntry].self, key: "logs_\(target.rawValue)", scope: scope) {
                logs = cached
            }
            if let rules = LocalCache.load(RulesResponse.self, key: "rules", scope: scope) {
                blacklistIPs = Set(rules.blacklist.map(\.ip))
                whitelistIPs = Set(rules.whitelist.map(\.ip))
            }
        }
    }

    @MainActor
    func load(target: LogFilter) async {
        let token = UUID()
        activeToken = token
        loading = true
        defer { if activeToken == token { loading = false } }

        let scope = state.cacheScope
        do {
            if target == .stats {
                let stats = try await state.client.dailyStats()
                guard activeToken == token else { return }
                dailyStats = stats
                LocalCache.save(stats, key: "daily_stats", scope: scope)
            } else {
                async let rulesTask = state.client.rules()
                async let logsTask = state.client.logs(type: target.rawValue, limit: 100)
                let newLogs = try await logsTask
                let newRules = try await rulesTask
                guard activeToken == token else { return }
                logs = newLogs
                blacklistIPs = Set(newRules.blacklist.map(\.ip))
                whitelistIPs = Set(newRules.whitelist.map(\.ip))
                LocalCache.save(newLogs, key: "logs_\(target.rawValue)", scope: scope)
                LocalCache.save(newRules, key: "rules", scope: scope)
            }
        } catch {
            if activeToken == token && !isCancelledError(error) {
                errorMessage = errorText(error)
            }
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
