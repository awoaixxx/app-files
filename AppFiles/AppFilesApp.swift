import SwiftUI
import UIKit

@MainActor
final class AppState: ObservableObject {
    @Published var server: String
    @Published var token: String
    @Published var isConfigured: Bool

    init() {
        let savedServer = Keychain.get("server") ?? ""
        let savedToken = Keychain.get("token") ?? ""
        server = savedServer
        token = savedToken
        isConfigured = !savedServer.isEmpty && !savedToken.isEmpty
    }

    var client: APIClient { APIClient(server: server, token: token) }

    var cacheScope: String {
        URL(string: client.baseURL)?.host?.lowercased() ?? server
    }

    func save(server: String, token: String) {
        let newServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let newToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let hostChanged = URL(string: APIClient(server: newServer, token: "").baseURL)?.host?.lowercased() != cacheScope
        self.server = newServer
        self.token = newToken
        Keychain.set(self.server, for: "server")
        Keychain.set(self.token, for: "token")
        if hostChanged { LocalCache.clearAll() }
        isConfigured = !self.server.isEmpty && !self.token.isEmpty
    }

    func logout() {
        Keychain.delete("server")
        Keychain.delete("token")
        LocalCache.clearAll()
        server = ""
        token = ""
        isConfigured = false
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Reconnect to any in-flight background URLSession tasks immediately on launch.
        _ = BackgroundUploader.shared
        return true
    }

    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        if identifier == BackgroundUploader.sessionIdentifier {
            BackgroundUploader.shared.setBackgroundCompletionHandler(completionHandler)
        } else {
            completionHandler()
        }
    }
}

@main
struct AppFilesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(state)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if state.isConfigured {
            TabView {
                FilesView()
                    .tabItem { Label("文件", systemImage: "folder") }
                LogsView()
                    .tabItem { Label("日志", systemImage: "list.bullet.rectangle") }
                RulesView()
                    .tabItem { Label("规则", systemImage: "shield") }
                SettingsView()
                    .tabItem { Label("设置", systemImage: "gearshape") }
            }
        } else {
            SetupView()
        }
    }
}

// MARK: - Shared bits

func copyToPasteboard(_ text: String) {
    UIPasteboard.general.string = text
}

struct ToastView: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.8), in: Capsule())
            .foregroundStyle(.white)
            .shadow(radius: 6)
    }
}

extension View {
    func toast(_ text: Binding<String?>) -> some View {
        overlay(alignment: .bottom) {
            if let value = text.wrappedValue {
                ToastView(text: value)
                    .padding(.bottom, 32)
                    .transition(.opacity)
                    .task(id: value) {
                        try? await Task.sleep(nanoseconds: 1_600_000_000)
                        withAnimation { text.wrappedValue = nil }
                    }
            }
        }
    }
}

func isCancelledError(_ error: Error) -> Bool {
    if error is CancellationError { return true }
    if let e = error as? URLError, e.code == .cancelled { return true }
    return false
}

func errorText(_ error: Error) -> String {
    if let e = error as? APIError { return e.message }
    if let e = error as? URLError {
        switch e.code {
        case .notConnectedToInternet: return "无网络连接"
        case .timedOut: return "请求超时"
        case .cannotFindHost, .cannotConnectToHost: return "连不上服务器，检查地址"
        default: return e.localizedDescription
        }
    }
    return error.localizedDescription
}
